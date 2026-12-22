//! What is playing, from Windows' own media controls, and turning it up a track.
use crate::util::{self, text};
use crate::{answer, post};
use serde_json::{json, Value};
use std::sync::mpsc::{channel, Sender};
use std::sync::Mutex;
use windows::core::Result;
use windows::Foundation::TypedEventHandler;
use windows::Media::Control::{GlobalSystemMediaTransportControlsSession as Session, GlobalSystemMediaTransportControlsSessionManager as Manager, GlobalSystemMediaTransportControlsSessionPlaybackStatus as Status};
use windows::Storage::Streams::DataReader;
use windows::Win32::System::WinRT::*;

enum Ask {
    Now(String, i64),
    Do(String, &'static str, Sender<bool>),
    Follow,
    Again,
}
static WORK: Mutex<Option<Sender<Ask>>> = Mutex::new(None);

/// The two players Nook knows, by the names it has for them on a Mac.
fn known(id: &str) -> Option<&'static str> {
    let id = id.to_ascii_lowercase();
    if id == "spotify.exe" || id == "spotify" || id.starts_with("spotifyab.spotifymusic_") || id.ends_with("\\spotify.exe") {
        Some("com.spotify.client")
    } else if id.starts_with("appleinc.applemusic") || id == "applemusic.exe" || id.ends_with("\\applemusic.exe") {
        Some("com.apple.Music")
    } else {
        None
    }
}

pub fn call(what: &str, v: &Value) -> Option<Value> {
    match what {
        "now" => {
            send(Ask::Now(text(v, "app").into(), util::int(v, "ask")));
            None
        }
        "follow" => {
            send(Ask::Follow);
            None
        }
        "do" => {
            let e = crate::apps::exe(util::int(v, "id") as u32).unwrap_or_default().to_ascii_lowercase();
            let app = if e.ends_with("\\spotify.exe") { "com.spotify.client" } else if e.ends_with("\\applemusic.exe") { "com.apple.Music" } else { return Some(json!({"ok": false})) };
            let what = match text(v, "what") {
                "back" => "back",
                "next" => "next",
                _ => "play",
            };
            let (tx, rx) = channel();
            send(Ask::Do(app.into(), what, tx));
            // The player answers at once or not at all.
            Some(json!({"ok": rx.recv_timeout(std::time::Duration::from_millis(900)).unwrap_or(false)}))
        }
        _ => None,
    }
}
fn send(a: Ask) {
    let mut w = WORK.lock().unwrap();
    let tx = w.get_or_insert_with(|| {
        let (tx, rx) = channel::<Ask>();
        let again = tx.clone();
        std::thread::spawn(move || unsafe {
            let _ = RoInitialize(RO_INIT_MULTITHREADED);
            let m = Manager::RequestAsync().and_then(|r| r.join());
            if let Err(e) = &m {
                util::log(&format!("music: {e}"));
            }
            let mut hearing: Vec<(Session, i64, i64)> = vec![];
            let mut following = false;
            let mut said: Vec<(String, String)> = vec![];
            while let Ok(a) = rx.recv() {
                match a {
                    Ask::Now(app, ask) => answer(ask, m.as_ref().ok().and_then(|m| find(m, &app)).and_then(|s| read(&s).ok()).unwrap_or(Value::Null)),
                    Ask::Do(app, what, tx) => {
                        let ok = m.as_ref().ok().and_then(|m| find(m, &app)).is_some_and(|s| {
                            let r = match what {
                                "back" => s.TrySkipPreviousAsync(),
                                "next" => s.TrySkipNextAsync(),
                                _ => s.TryTogglePlayPauseAsync(),
                            };
                            r.and_then(|r| r.join()).unwrap_or(false)
                        });
                        let _ = tx.send(ok);
                    }
                    Ask::Follow | Ask::Again => {
                        let Ok(m) = &m else { continue };
                        if matches!(a, Ask::Follow) && !std::mem::replace(&mut following, true) {
                            let t = again.clone();
                            let _ = m.SessionsChanged(&TypedEventHandler::new(move |_, _| {
                                let _ = t.send(Ask::Again);
                                Ok(())
                            }));
                        }
                        // One change is told as several, close together.
                        std::thread::sleep(std::time::Duration::from_millis(60));
                        let mut late = vec![];
                        for x in rx.try_iter() {
                            if !matches!(x, Ask::Again | Ask::Follow) {
                                late.push(x);
                            }
                        }
                        for x in late {
                            let _ = again.send(x);
                        }
                        for (s, a, b) in hearing.drain(..) {
                            let _ = s.RemovePlaybackInfoChanged(a);
                            let _ = s.RemoveMediaPropertiesChanged(b);
                        }
                        let mut now = vec![];
                        for s in m.GetSessions().into_iter().flatten() {
                            let Some(app) = s.SourceAppUserModelId().ok().and_then(|i| known(&i.to_string())) else { continue };
                            let (x, y) = (again.clone(), again.clone());
                            let a = s.PlaybackInfoChanged(&TypedEventHandler::new(move |_, _| {
                                let _ = x.send(Ask::Again);
                                Ok(())
                            }));
                            let b = s.MediaPropertiesChanged(&TypedEventHandler::new(move |_, _| {
                                let _ = y.send(Ask::Again);
                                Ok(())
                            }));
                            if let (Ok(a), Ok(b)) = (a, b) {
                                hearing.push((s.clone(), a, b));
                            }
                            if let Ok(mut v) = read(&s) {
                                v["app"] = json!(app);
                                now.push((app.to_string(), v));
                            }
                        }
                        // A player that was closed has stopped.
                        for (app, _) in &said {
                            if !now.iter().any(|n| n.0 == *app) {
                                post("music", json!({"app": app, "state": "Stopped"}));
                            }
                        }
                        for (app, v) in &now {
                            let s = v.to_string();
                            if !said.iter().any(|x| x.0 == *app && x.1 == s) {
                                post("music", v.clone());
                            }
                        }
                        said = now.into_iter().map(|(a, v)| (a, v.to_string())).collect();
                    }
                }
            }
        });
        tx
    });
    let _ = tx.send(a);
}
fn find(m: &Manager, app: &str) -> Option<Session> {
    m.GetSessions().ok()?.into_iter().find(|s| s.SourceAppUserModelId().is_ok_and(|i| known(&i.to_string()) == Some(app)))
}
fn read(s: &Session) -> Result<Value> {
    let i = s.TryGetMediaPropertiesAsync()?.join()?;
    let state = match s.GetPlaybackInfo()?.PlaybackStatus()? {
        Status::Playing => "Playing",
        Status::Paused => "Paused",
        _ => "Stopped",
    };
    let name = i.Title()?.to_string();
    let cover = i.Thumbnail().and_then(|t| -> Result<Vec<u8>> {
        let s = t.OpenReadAsync()?.join()?;
        let n = s.Size()?.min(8_000_000) as u32;
        let r = DataReader::CreateDataReader(&s)?;
        r.LoadAsync(n)?.join()?;
        let mut b = vec![0; r.UnconsumedBufferLength()? as usize];
        r.ReadBytes(&mut b)?;
        Ok(b)
    });
    Ok(json!({"state": state, "name": name, "artist": i.Artist()?.to_string(), "cover": cover.ok().and_then(|b| kept(&b))}))
}
/// The cover as a file, named by what is in it. Only the last few are kept.
fn kept(b: &[u8]) -> Option<String> {
    if b.len() < 64 {
        return None;
    }
    let k = b.iter().fold(0xcbf29ce484222325u64, |h, c| (h ^ *c as u64).wrapping_mul(0x100000001b3));
    let d = util::data().join("Covers");
    std::fs::create_dir_all(&d).ok()?;
    let f = d.join(format!("{k:016x}.{}", if b.starts_with(b"\x89PNG") { "png" } else { "jpg" }));
    if !f.exists() {
        let mut old: Vec<_> = std::fs::read_dir(&d).ok()?.flatten().filter_map(|f| Some((f.metadata().ok()?.modified().ok()?, f.path()))).collect();
        old.sort();
        let n = old.len().saturating_sub(7);
        old[..n].iter().for_each(|f| {
            let _ = std::fs::remove_file(&f.1);
        });
        std::fs::write(&f, b).ok()?;
    }
    Some(f.to_string_lossy().into())
}
#[cfg(test)]
mod tests {
    #[test]
    fn only_the_two_players() {
        assert_eq!(super::known("Spotify.exe"), Some("com.spotify.client"));
        assert_eq!(super::known("SpotifyAB.SpotifyMusic_zpdnekdrzrea0!Spotify"), Some("com.spotify.client"));
        assert_eq!(super::known("AppleInc.AppleMusicWin_nzyj5cx40ttqa!App"), Some("com.apple.Music"));
        assert_eq!(super::known("Chrome"), None);
        assert_eq!(super::known("SpotifyHelper.exe"), None);
    }
}
