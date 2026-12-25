//! The tray: files kept handy. Only where they are is kept; the originals never move.

use super::{alerts, sync};
use crate::{app, live, notch::notch};
use nook_core::{Command, json::Store, tray::FileTray};
use objc2_app_kit::{NSSharingService, NSSharingServiceNameSendViaAirDrop};
use objc2_foundation::{NSArray, NSString, NSURL};
use std::{
    cell::RefCell,
    fs::File,
    path::{Path, PathBuf},
};

struct Tray {
    items: FileTray,
    store: Store<FileTray>,
    failed: bool,
    /// There was no list to read when Nook started, or it couldn't be read.
    lost: bool,
    /// Who it is shared with is showing, in its place under the files.
    asks: bool,
}
thread_local! {
    static T: RefCell<Tray> = RefCell::new(Tray {
        items: FileTray::default(),
        store: Store::named(&crate::folder(), "tray"),
        failed: false,
        lost: false,
        asks: false,
    });
}

pub fn start() {
    T.with_borrow_mut(|t| {
        let kept = t.store.load().value();
        t.lost = kept.is_none();
        t.items = kept.unwrap_or_default();
    });
}
pub fn lost() -> bool {
    T.with_borrow(|t| t.lost)
}
pub fn look<R>(f: impl FnOnce(&FileTray) -> R) -> R {
    T.with_borrow(|t| f(&t.items))
}
pub fn files() -> Vec<String> {
    look(|t| t.files().to_vec())
}
pub fn selected() -> Option<String> {
    look(|t| t.selected().map(str::to_owned))
}
pub fn asks_to_share() -> bool {
    T.with_borrow(|t| t.asks)
}
pub fn ask_to_share(on: bool) {
    T.with_borrow_mut(|t| t.asks = on);
    notch().refresh(true);
}
/// The last change couldn't be written down.
pub fn failed() -> bool {
    T.with_borrow(|t| t.failed)
}
pub fn change(f: impl FnOnce(&mut FileTray)) {
    let same = T.with_borrow_mut(|t| {
        let before = t.items.clone();
        f(&mut t.items);
        let same = t.items == before;
        if !same {
            t.failed = t.store.save(&t.items).is_err();
        }
        same
    });
    if !same {
        live::changed();
        notch().refresh(true);
        // After this change is done with, and once for several in a row.
        app::soon("tray changed", 0.0, sync::tray_changed);
    }
}

/// Files arrived, however they came: they are shown where they went.
pub fn receive(paths: Vec<String>) {
    let n = paths.len();
    if n == 0 {
        return;
    }
    change(|t| t.add(paths));
    notch().show_page("tray", 4.0);
    notch().confirm(if n == 1 { "Added to the tray".into() } else { format!("{n} files added") }, "tray.fill");
}

/// What a link can do here can all be put back. It never shares the tray: only one you share already changes elsewhere.
pub fn perform(c: &Command) {
    match c.action.to_lowercase().as_str() {
        "add" => receive(c.args.iter().filter(|p| Path::new(p).exists()).cloned().collect()),
        "remove" => change(|t| c.args.iter().for_each(|f| t.remove(f))),
        "clear" => change(FileTray::clear),
        "share" if c.first().is_some_and(|a| a.eq_ignore_ascii_case("off")) => sync::share_tray(false),
        // Web pages can open links, so this only shows the switch. You press it.
        "share" => {
            ask_to_share(sync::there());
            notch().select("tray", false);
        }
        _ => notch().select("tray", false),
    }
}

pub fn name(path: &str) -> String {
    nook_core::clip::last_part(path).to_owned()
}

// AirDrop.

/// Sends them all, or says which are missing and lets you decide.
pub fn airdrop(files: Vec<String>) {
    let (here, gone): (Vec<_>, Vec<_>) = files.into_iter().partition(|f| Path::new(f).exists());
    let Some(first) = gone.first().map(|f| name(f)) else { return share(here) };
    let title = match gone.len() {
        1 => "One file couldn’t be found".into(),
        n => format!("{n} files couldn’t be found"),
    };
    let detail = match gone.len() {
        1 => format!("“{first}” has been moved, renamed or deleted."),
        n => format!("“{first}” and {} more have been moved, renamed or deleted.", n - 1),
    };
    let actions = match here.len() {
        0 => vec![("cancel", "OK".into())],
        1 => vec![("cancel", "Cancel".into()), ("send", "Send the other one".into())],
        n => vec![("cancel", "Cancel".into()), ("send", format!("Send the other {n}"))],
    };
    alerts::card("questionmark.folder.fill", &title, &detail, actions, move |a| {
        if a == "send" {
            share(here.clone());
        }
    });
}

const EPERM: i32 = 1;
const EACCES: i32 = 13;
/// Each file is opened first, away from the main thread: one in Desktop, Documents or Downloads waits there while macOS
/// asks whether Nook may. What can't be sent is named, never just a beep.
fn share(files: Vec<String>) {
    if cfg!(feature = "check") {
        println!("AirDrop: {}", files.iter().map(|f| name(f)).collect::<Vec<_>>().join(", "));
        return;
    }
    let look = move || {
        let why =
            |f: &String| File::open(f).err().and_then(|e| e.raw_os_error()).filter(|e| [EPERM, EACCES].contains(e));
        files.into_iter().map(|f| (why(&f), f)).collect::<Vec<_>>()
    };
    app::aside(look, |all| {
        // SAFETY: a constant that lives as long as AppKit.
        let Some(service) = NSSharingService::sharingServiceNamed(unsafe { NSSharingServiceNameSendViaAirDrop }) else {
            return;
        };
        let items = |f: &[&String]| {
            let urls: Vec<_> = f.iter().map(|f| NSURL::fileURLWithPath(&NSString::from_str(f))).collect();
            NSArray::from_retained_slice(&urls)
        };
        // SAFETY: file addresses are what this service is documented to take.
        let can = |f: &String| unsafe { service.canPerformWithItems(Some(items(&[f]).cast_unchecked())) };
        let (ok, refused): (Vec<_>, Vec<_>) = all.iter().partition(|(why, f)| why.is_none() && can(f));
        if !ok.is_empty() {
            app::come_forward();
            let ok: Vec<&String> = ok.iter().map(|o| &o.1).collect();
            // SAFETY: as above.
            unsafe { service.performWithItems(items(&ok).cast_unchecked()) };
        }
        let Some((why, first)) = refused.first() else { return };
        let what = match refused.len() {
            1 => format!("“{}”", name(first)),
            n => format!("{n} of them"),
        };
        let title =
            if ok.is_empty() { format!("AirDrop can’t send {what}") } else { format!("{what} couldn’t be sent") };
        let folder = refused.iter().find(|r| r.0 == Some(EPERM)).map(|r| PathBuf::from(&r.1));
        let folder = folder.and_then(|f| Some(f.parent()?.file_name()?.to_string_lossy().into_owned()));
        if let Some(f) = folder {
            let detail = format!(
                "Nook isn’t allowed to read the “{f}” folder. Turn it on in System Settings → Privacy & Security → Files & Folders."
            );
            let actions = vec![("ok", "Not now".into()), ("settings", "Open Settings".into())];
            return alerts::card("exclamationmark.triangle.fill", &title, &detail, actions, |a| {
                if a == "settings" {
                    app::open_link("x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders");
                }
            });
        }
        let detail = if why.is_some() {
            "You don’t have permission to read it."
        } else {
            "AirDrop can’t send this kind of file."
        };
        alerts::card("exclamationmark.triangle.fill", &title, detail, vec![("ok", "OK".into())], |_| {});
    });
}

/// What is wrong with a file before it is used, or nothing. Asked away from the main thread, as a disk can be slow.
pub fn trouble(file: &str, then: impl FnOnce(Option<&'static str>) + 'static) {
    let p = PathBuf::from(file);
    let look = move || match std::fs::metadata(&p) {
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Some("File moved or missing"),
        Err(_) => Some("File can’t be read"),
        Ok(m) if m.is_file() && File::open(&p).is_err() => Some("File can’t be read"),
        Ok(_) => None,
    };
    app::aside(look, then);
}
/// Files chosen from the system's own window.
pub fn choose() {
    use objc2_app_kit::{NSModalResponseOK, NSOpenPanel};
    if cfg!(feature = "check") {
        return println!("would ask which files to add");
    }
    let p = NSOpenPanel::openPanel(app::mtm());
    p.setAllowsMultipleSelection(true);
    p.setCanChooseDirectories(true);
    p.setPrompt(Some(&NSString::from_str("Keep in Tray")));
    app::come_forward();
    let q = p.clone();
    let done = block2::RcBlock::new(move |answer| {
        if answer == NSModalResponseOK {
            receive(q.URLs().iter().filter_map(|u| u.path()).map(|p| p.to_string()).collect());
        }
    });
    p.beginWithCompletionHandler(&done);
}
