//! The apps on this Mac, for opening by typing. Folders are looked at when the notch opens, and read only if one changed.

use crate::{app, home};
use objc2::rc::Retained;
use objc2_app_kit::{NSImage, NSWorkspace, NSWorkspaceOpenConfiguration};
use objc2_foundation::{NSFileManager, NSString, NSURL};
use std::{
    cell::RefCell,
    collections::{HashMap, HashSet},
    fs,
    path::{Path, PathBuf},
    rc::Rc,
    time::SystemTime,
};

#[derive(Clone)]
pub struct App {
    pub name: String,
    pub path: String,
}

type Seen = Vec<Option<SystemTime>>;
#[derive(Default)]
struct List {
    apps: Rc<Vec<App>>,
    seen: Seen,
    reading: bool,
    art: HashMap<String, Retained<NSImage>>,
    homes: HashMap<String, Option<String>>,
}
thread_local! {
    static LIST: RefCell<List> = RefCell::default();
}

fn folders() -> [PathBuf; 6] {
    let system = [
        "/Applications",
        "/Applications/Utilities",
        "/System/Applications",
        "/System/Applications/Utilities",
        "/System/Library/CoreServices/Applications",
    ];
    let mine = home().join("Applications");
    std::array::from_fn(|i| system.get(i).map_or_else(|| mine.clone(), PathBuf::from))
}

fn is_app(p: &Path) -> bool {
    p.extension().is_some_and(|e| e == "app")
}
fn inside(folder: &Path) -> Vec<PathBuf> {
    let all = fs::read_dir(folder).into_iter().flatten().flatten().map(|e| e.path());
    all.filter(|p| !p.file_name().is_some_and(|n| n.as_encoded_bytes().starts_with(b"."))).collect()
}

fn read(had: &Seen) -> (Seen, Option<Vec<App>>) {
    let folders = folders();
    let dates: Seen = folders.iter().map(|f| fs::metadata(f).and_then(|m| m.modified()).ok()).collect();
    if dates == *had {
        return (dates, None);
    }
    let files = NSFileManager::defaultManager();
    let mut known = HashSet::new();
    let mut out = Vec::new();
    let mut add = |p: &Path| {
        if is_app(p) && known.insert(fs::canonicalize(p).unwrap_or_else(|_| p.into())) {
            let path = p.to_string_lossy().into_owned();
            let name = files.displayNameAtPath(&NSString::from_str(&path)).to_string();
            out.push(App { name: name.strip_suffix(".app").unwrap_or(&name).into(), path });
        }
    };
    for f in &folders {
        for p in inside(f) {
            if is_app(&p) {
                add(&p);
            } else if p.is_dir() && p.file_name().is_none_or(|n| n != "Utilities") {
                // Suites keep theirs one folder down.
                inside(&p).iter().for_each(|p| add(p));
            }
        }
    }
    add(Path::new("/System/Library/CoreServices/Finder.app"));
    out.sort_by_cached_key(|a| a.name.to_lowercase());
    (dates, Some(out))
}

pub fn refresh() {
    let had = LIST.with_borrow_mut(|l| (!std::mem::replace(&mut l.reading, true)).then(|| l.seen.clone()));
    let Some(had) = had else { return };
    app::aside(
        move || read(&had),
        |(dates, found)| {
            let new = found.is_some();
            LIST.with_borrow_mut(|l| {
                (l.reading, l.seen) = (false, dates);
                if let Some(f) = found {
                    l.apps = Rc::new(f);
                }
            });
            if new {
                crate::notch::notch().refresh(false);
            }
        },
    );
}
pub fn all() -> Rc<Vec<App>> {
    LIST.with_borrow(|l| l.apps.clone())
}
pub fn icon(path: &str) -> Retained<NSImage> {
    if let Some(i) = LIST.with_borrow(|l| l.art.get(path).cloned()) {
        return i;
    }
    let i = NSWorkspace::sharedWorkspace().iconForFile(&NSString::from_str(path));
    LIST.with_borrow_mut(|l| l.art.insert(path.into(), i.clone()));
    i
}
/// Where the app with this bundle id is.
pub fn path_of(bundle: &str) -> Option<String> {
    if let Some(p) = LIST.with_borrow(|l| l.homes.get(bundle).cloned()) {
        return p;
    }
    let url = NSWorkspace::sharedWorkspace().URLForApplicationWithBundleIdentifier(&NSString::from_str(bundle));
    let path = url.and_then(|u| u.path()).map(|p| p.to_string());
    LIST.with_borrow_mut(|l| l.homes.insert(bundle.into(), path.clone()));
    path
}
pub fn rest() {
    LIST.with_borrow_mut(|l| (l.art, l.homes) = Default::default());
}

pub fn open(path: &str) {
    crate::notch::notch().hide(true);
    if cfg!(feature = "check") {
        return;
    }
    let url = NSURL::fileURLWithPath(&NSString::from_str(path));
    NSWorkspace::sharedWorkspace().openApplicationAtURL_configuration_completionHandler(
        &url,
        &NSWorkspaceOpenConfiguration::configuration(),
        None,
    );
}
