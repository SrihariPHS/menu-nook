//! Only watch the Spotify session while its page is visible. Decode artwork off the UI thread.
use std::sync::mpsc::{self, Receiver, Sender};
use windows::{
    core::Result,
    Foundation::TypedEventHandler,
    Graphics::Imaging::*,
    Media::Control::*,
    Win32::{Foundation::HWND, System::WinRT::*},
};
use GlobalSystemMediaTransportControlsSession as Session;
use GlobalSystemMediaTransportControlsSessionManager as Manager;
use GlobalSystemMediaTransportControlsSessionPlaybackStatus as Status;
pub const UPDATED: u32 = crate::win::WM_APP_EVENT + 1;
#[derive(Clone, Copy)]
pub enum Command {
    Refresh,
    Toggle,
    Seek(i64),
    Next,
    Previous,
    Stop,
}
#[derive(Default)]
pub struct Track {
    pub title: String,
    pub artist: String,
    pub art: Vec<u8>,
    pub playing: bool,
    pub available: bool,
    pub timeline: Option<(i64, i64, std::time::Instant)>,
}
pub struct Player {
    pub track: Track,
    pub commands: Sender<Command>,
    pub updates: Receiver<Track>,
}
impl Player {
    pub fn start(h: HWND) -> Self {
        let (commands, requests) = mpsc::channel();
        let (out, updates) = mpsc::channel();
        let notify = commands.clone();
        let handle = h.0 as usize;
        std::thread::spawn(move || {
            let send = |track| {
                if out.send(track).is_ok() {
                    crate::win::post(HWND(handle as _), UPDATED, 0, 0)
                }
            };
            if unsafe { RoInitialize(RO_INIT_MULTITHREADED) }.is_err() {
                send(unavailable());
                return;
            }
            if watch(notify, requests, &send).is_err() {
                send(unavailable())
            }
            unsafe { RoUninitialize() }
        });
        Self {
            commands,
            updates,
            track: Track {
                title: "Looking for Spotify…".into(),
                ..Default::default()
            },
        }
    }
}
impl Drop for Player {
    fn drop(&mut self) {
        let _ = self.commands.send(Command::Stop);
    }
}
fn unavailable() -> Track {
    Track {
        title: "Spotify controls unavailable".into(),
        artist: "Open Spotify and start a track".into(),
        ..Default::default()
    }
}
fn watch(tx: Sender<Command>, rx: Receiver<Command>, send: impl Fn(Track)) -> Result<()> {
    let manager = Manager::RequestAsync()?.join()?;
    let notify = tx.clone();
    let listener = manager.SessionsChanged(&TypedEventHandler::new(move |_, _| {
        let _ = notify.send(Command::Refresh);
        Ok(())
    }))?;
    let _ = tx.send(Command::Refresh);
    let mut current = None::<(Session, Option<i64>, Option<i64>)>;
    while let Ok(cmd) = rx.recv() {
        if let Some((s, p, m)) = current.take() {
            if let Some(t) = p {
                let _ = s.RemovePlaybackInfoChanged(t);
            }
            if let Some(t) = m {
                let _ = s.RemoveMediaPropertiesChanged(t);
            }
        }
        if matches!(cmd, Command::Stop) {
            break;
        }
        let Some(s) = manager.GetSessions()?.into_iter().find(|s| {
            s.SourceAppUserModelId()
                .is_ok_and(|id| is_spotify(&id.to_string_lossy()))
        }) else {
            send(Track {
                title: "No Spotify track yet".into(),
                artist: "Start a track in Spotify to control it here".into(),
                ..Default::default()
            });
            continue;
        };
        let notify = tx.clone();
        let p = s
            .PlaybackInfoChanged(&TypedEventHandler::new(move |_, _| {
                let _ = notify.send(Command::Refresh);
                Ok(())
            }))
            .ok();
        let notify = tx.clone();
        let m = s
            .MediaPropertiesChanged(&TypedEventHandler::new(move |_, _| {
                let _ = notify.send(Command::Refresh);
                Ok(())
            }))
            .ok();
        let action = match cmd {
            Command::Seek(ticks) => Some(s.TryChangePlaybackPositionAsync(ticks)),
            Command::Toggle => Some(s.TryTogglePlayPauseAsync()),
            Command::Previous => Some(s.TrySkipPreviousAsync()),
            Command::Next => Some(s.TrySkipNextAsync()),
            _ => None,
        };
        let failed = action.is_some_and(|op| !op.and_then(|op| op.join()).unwrap_or(false));
        let mut track = read(&s).unwrap_or_else(|_| unavailable());
        if failed {
            track.artist = "Spotify couldn’t perform that action".into()
        }
        send(track);
        current = Some((s, p, m));
    }
    manager.RemoveSessionsChanged(listener)
}
fn is_spotify(id: &str) -> bool {
    let id = id.to_ascii_lowercase();
    matches!(
        id.as_str(),
        "spotify.exe" | "spotify" | "spotifyab.spotifymusic_zpdnekdrzrea0!spotify"
    ) || id.ends_with("\\spotify.exe")
}
fn read(s: &Session) -> Result<Track> {
    let info = s.TryGetMediaPropertiesAsync()?.join()?;
    let playing = s.GetPlaybackInfo()?.PlaybackStatus()? == Status::Playing;
    Ok(Track {
        timeline: s.GetTimelineProperties().ok().and_then(|t| {
            let end = t.EndTime().ok()?.duration;
            let at = t.Position().ok()?.duration;
            (end > 0 && at >= 0 && at <= end).then(|| (at, end, std::time::Instant::now()))
        }),
        available: true,
        playing,
        title: info.Title()?.to_string_lossy(),
        artist: info.Artist()?.to_string_lossy(),
        art: artwork(&info).unwrap_or_default(),
    })
}
fn artwork(info: &GlobalSystemMediaTransportControlsSessionMediaProperties) -> Result<Vec<u8>> {
    let input = info.Thumbnail()?.OpenReadAsync()?.join()?;
    let decoder = BitmapDecoder::CreateAsync(&input)?.join()?;
    let transform = BitmapTransform::new()?;
    transform.SetScaledWidth(144)?;
    transform.SetScaledHeight(144)?;
    let data = decoder
        .GetPixelDataTransformedAsync(
            BitmapPixelFormat::Bgra8,
            BitmapAlphaMode::Premultiplied,
            &transform,
            ExifOrientationMode::IgnoreExifOrientation,
            ColorManagementMode::DoNotColorManage,
        )?
        .join()?;
    Ok(data.DetachPixelData()?.to_vec())
}
#[cfg(test)]
mod tests {
    #[test]
    fn only_spotify() {
        for id in [
            "Spotify.exe",
            "SpotifyAB.SpotifyMusic_zpdnekdrzrea0!Spotify",
        ] {
            assert!(super::is_spotify(id))
        }
        for id in ["Chrome.exe", "NotSpotify.exe", "SpotifyHelper.exe"] {
            assert!(!super::is_spotify(id))
        }
    }
}

// Index order matches the keyboard default (toggle, previous, next, back).
pub fn button(index: usize, available: bool) -> crate::ui::Rect {
    use crate::ui::Rect;
    match (index, available) {
        (0, true) => Rect::new(190., 174., 60., 60.),
        (1, true) => Rect::new(97., 176., 56., 56.),
        (2, true) => Rect::new(287., 176., 56., 56.),
        (0, false) => Rect::new(24., 134., 392., 46.),
        _ => Rect::new(16., 12., 40., 40.),
    }
}
#[test]
fn player_hit_areas_match_transport_order() {
    assert!(button(1, true).contains((125., 204.)));
    assert!(button(0, true).contains((220., 204.)));
    assert!(button(2, true).contains((315., 204.)));
    assert!(button(1, false).contains((36., 32.)));
}
