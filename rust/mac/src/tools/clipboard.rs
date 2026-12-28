//! Clipboard history: everything you copy, newest first.
//!
//! macOS has no event for "something was copied", so one number is compared once a second, with plenty of leeway: half as
//! often in Low Power Mode, hardly at all while nobody is at the keyboard, and never while the screen sleeps. What was
//! copied is read only when that number moves. Or, by choice, only when you switch apps, with no timer at all.

use super::{plan, sync, tray, words};
use crate::{app, ax, clip, notch::notch, pages, prefs};
use nook_core::{
    Command, Date, Uuid,
    clip::{Clip, ClipHistory, LONGEST},
    json::Store,
    plan::Kind,
};
use objc2::{ClassType, rc::Retained, runtime::AnyClass};
use objc2_app_kit::{
    NSBitmapImageFileType, NSBitmapImageRep, NSImage, NSPasteboard, NSPasteboardTypeFileURL, NSPasteboardTypePNG,
    NSPasteboardTypeString, NSPasteboardTypeTIFF, NSPasteboardWriting,
};
use objc2_foundation::{NSArray, NSData, NSDictionary, NSProcessInfo, NSString, NSURL};
use std::{
    cell::RefCell,
    collections::VecDeque,
    fs,
    path::{Path, PathBuf},
    rc::Rc,
};

struct Clips {
    history: ClipHistory,
    store: Store<ClipHistory>,
    /// The pasteboard's number when it was last read.
    seen: isize,
    tick: Option<app::Alarm>,
    /// How often that looks, to know when it should change.
    every: f64,
    apps: Option<app::Forward>,
    asleep: bool,
    /// Nobody has touched anything for a while.
    resting: bool,
    back: Vec<Retained<objc2::runtime::AnyObject>>,
    /// Its page is open.
    watched: bool,
    reading: bool,
    unsaved: bool,
    /// A picture is still being saved. What is copied after it waits its turn here, or it would be listed and sent on as the
    /// older of the two.
    saving: bool,
    waiting: VecDeque<Box<dyn FnOnce()>>,
    /// Moves on when the history is cleared or turned off, so a picture still being saved then isn't kept after all.
    era: u64,
}
thread_local! {
    static C: RefCell<Clips> = RefCell::new(Clips {
        history: ClipHistory::default(),
        store: Store::named(&crate::folder(), "clipboard"),
        seen: 0,
        tick: None,
        every: 0.0,
        apps: None,
        asleep: false,
        resting: false,
        back: Vec::new(),
        watched: false,
        reading: false,
        unsaved: false,
        saving: false,
        waiting: VecDeque::new(),
        era: 0,
    });
}
fn with<R>(f: impl FnOnce(&mut Clips) -> R) -> R {
    C.with_borrow_mut(f)
}

pub fn on() -> bool {
    prefs::bool("clipboard.show")
}
/// Where pictures are kept, beside the history.
pub fn pictures() -> PathBuf {
    crate::folder().join("Clipboard")
}
/// Where one is. Only its own name counts, so a file from elsewhere can't lead out of the folder.
fn picture(name: &str) -> PathBuf {
    pictures().join(Path::new(name).file_name().unwrap_or_default())
}
pub fn keeps() -> usize {
    keep_named(&prefs::string("clipboard.keep"))
}
/// Small, medium and large are the names there were with three sizes.
pub const KEEPS: [(&str, usize); 7] =
    [("ten", 10), ("quarter", 25), ("small", 50), ("hundred", 100), ("medium", 200), ("half", 500), ("large", 1000)];
fn keep_named(id: &str) -> usize {
    KEEPS.iter().find(|k| k.0 == id).map_or(200, |k| k.1)
}

pub fn start() {
    with(|c| {
        c.history = c.store.load().value().unwrap_or_default();
        c.seen = clip::board().changeCount();
    });
    // SAFETY: constants that live as long as AppKit.
    let (sleeps, wakes) = unsafe {
        (objc2_app_kit::NSWorkspaceScreensDidSleepNotification, objc2_app_kit::NSWorkspaceScreensDidWakeNotification)
    };
    app::on_workspace(sleeps, || {
        with(|c| c.asleep = true);
        rearm();
    });
    app::on_workspace(wakes, || {
        with(|c| c.asleep = false);
        rest(false);
    });
    rearm();
}
pub fn save() {
    with(|c| {
        if std::mem::take(&mut c.unsaved) {
            // The copies themselves are still on the page; there is nobody to tell while quitting.
            let _ = c.store.save(&c.history);
        }
    });
}
fn save_soon() {
    with(|c| c.unsaved = true);
    app::soon("clipboard", 1.0, save);
}

/// Its page opened or closed.
pub fn watched(on: bool) {
    if with(|c| std::mem::replace(&mut c.watched, on)) == on {
        return;
    }
    if on {
        check();
        read_pictures();
    }
    rearm();
}

/// Looks as often as it now should, or stops.
pub fn rearm() {
    let on = on();
    let often = prefs::string("clipboard.watch") != "switching";
    let low = NSProcessInfo::processInfo().isLowPowerModeEnabled();
    let had = with(|c| {
        let wanted = on && !c.asleep;
        let every = match (wanted && (often || c.watched), c.watched, c.resting) {
            (false, ..) => 0.0,
            (_, true, _) => 0.35,
            (_, _, true) => 15.0,
            _ if low => 2.0,
            _ => 1.0,
        };
        // Switching apps is looked at either way.
        c.apps = if wanted { c.apps.take().or_else(|| Some(app::Forward::watch(|_| check()))) } else { None };
        if every != c.every {
            c.every = every;
            let leeway = if c.watched {
                0.08
            } else if c.resting {
                5.0
            } else {
                0.5
            };
            c.tick = (every > 0.0).then(|| app::Alarm::every(every, leeway, look));
        }
        every
    });
    if had == 0.0 && with(|c| c.resting) {
        rest(false);
    }
}
fn look() {
    check();
    // Nobody at the keyboard copies nothing.
    let idle = app::since_anything() > 30.0;
    if with(|c| !c.watched && c.resting != idle) {
        rest(idle);
    }
}
/// The first touch of the pointer ends the rest at once, and then nothing is listening.
fn rest(on: bool) {
    let back = with(|c| {
        c.resting = on;
        std::mem::take(&mut c.back)
    });
    app::unwatch(back);
    if on {
        use objc2_app_kit::NSEventMask as M;
        let what = M::MouseMoved | M::LeftMouseDown | M::RightMouseDown | M::ScrollWheel;
        let back = app::watch(what, |_, _| {
            if with(|c| c.resting) {
                app::after(0.0, || rest(false));
            }
        });
        with(|c| c.back = back);
    }
    rearm();
}

// Taking in what was copied.

pub fn check() {
    let board = clip::board();
    let count = board.changeCount();
    if !on() || with(|c| c.asleep || std::mem::replace(&mut c.seen, count) == count) {
        return;
    }
    let types: Vec<String> = board.types().map(|t| t.iter().map(|t| t.to_string()).collect()).unwrap_or_default();
    // Password managers mark what they copy. It is never kept.
    let secret =
        ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType"];
    if types.iter().any(|t| secret.contains(&t.as_str())) {
        return;
    }
    let mine = std::process::id() as i32;
    let front = app::front().filter(|a| a.processIdentifier() != mine);
    let from = |mut c: Clip| {
        c.app = front.as_ref().and_then(|a| a.localizedName()).map(|n| n.to_string());
        c.bundle = front.as_ref().and_then(|a| a.bundleIdentifier()).map(|n| n.to_string());
        c
    };
    let has = |t: &NSString| types.iter().any(|x| *x == t.to_string());
    // SAFETY: constants that live as long as AppKit.
    let (file, words, png, tiff) =
        unsafe { (NSPasteboardTypeFileURL, NSPasteboardTypeString, NSPasteboardTypePNG, NSPasteboardTypeTIFF) };
    let now = Date::now();
    if has(file) {
        let files = files_on(&board);
        if !files.is_empty() {
            let clip = from(Clip::files(files, now));
            return in_turn(move || keep(clip));
        }
    }
    if let Some(text) = board.stringForType(words).map(|s| s.to_string()) {
        if !text.is_empty() && text.len() <= LONGEST {
            let clip = from(Clip::text(&text, now));
            in_turn(move || {
                sync::share_text(&text);
                keep(clip);
            });
        }
        return;
    }
    let is_png = has(png);
    let Some(raw) = board.dataForType(if is_png { png } else { tiff }).map(|d| d.to_vec()) else { return };
    let name = format!("{}.png", Uuid::new());
    let (clip, to) = (from(Clip::image(&name, now)), pictures().join(&name));
    // A big screenshot takes a while to turn into a file, so that happens out of your way.
    in_turn(move || {
        let era = with(|c| {
            c.saving = true;
            c.era
        });
        let made = to.clone();
        app::aside(
            move || {
                let made = if is_png { Some(raw) } else { png_of(&raw) };
                let _ = fs::create_dir_all(pictures());
                made.filter(|m| fs::write(&to, m).is_ok())
            },
            move |kept| {
                if with(|c| c.era) != era {
                    let _ = fs::remove_file(&made);
                } else if let Some(png) = kept {
                    sync::share_picture(png);
                    keep(clip);
                    read_pictures();
                }
                with(|c| c.saving = false);
                take_turns();
            },
        );
    });
}
fn in_turn(work: impl FnOnce() + 'static) {
    with(|c| c.waiting.push_back(Box::new(work)));
    take_turns();
}
fn take_turns() {
    while let Some(work) = with(|c| if c.saving { None } else { c.waiting.pop_front() }) {
        work();
    }
}
fn forget_waiting() {
    with(|c| {
        c.era += 1;
        c.waiting.clear();
    });
}
/// Nook is quitting: what waits for a picture is kept without it.
pub fn quit() {
    while let Some(work) = with(|c| c.waiting.pop_front()) {
        work();
    }
    save();
}
/// A copy from another of your devices.
pub enum Sent {
    Text(String),
    Png(Vec<u8>),
}
pub fn from_away(what: Sent, from: &str) {
    if !on() {
        return;
    }
    let (b, now) = (clip::board(), Date::now());
    let clip = match what {
        Sent::Text(t) if !t.is_empty() && t.len() <= LONGEST => {
            clip::put(&t);
            Clip::text(&t, now)
        }
        Sent::Png(png) if real_picture(&png) => {
            b.clearContents();
            // SAFETY: a constant that lives as long as AppKit.
            b.setData_forType(Some(&NSData::with_bytes(&png)), unsafe { NSPasteboardTypePNG });
            let name = format!("{}.png", Uuid::new());
            let to = pictures().join(&name);
            if fs::create_dir_all(pictures()).and_then(|()| fs::write(to, png)).is_err() {
                with(|c| c.seen = b.changeCount());
                return;
            }
            Clip::image(&name, now)
        }
        _ => return,
    };
    with(|c| c.seen = b.changeCount());
    let clip = Clip { app: Some(device(from)), ..clip };
    in_turn(move || keep(clip));
}
fn device(from: &str) -> String {
    if from.is_empty() { "ClipSync".into() } else { from.into() }
}

/// Something copied on another device while this one was asleep or away.
pub struct Missed {
    pub what: Sent,
    pub from: String,
    pub at: Date,
    /// The newest, which belongs on the clipboard too.
    pub now: bool,
}
/// All of it goes in the list, in its place, and the newest on the clipboard too, unless something was copied here since.
pub fn catch_up(missed: Vec<Missed>) {
    if !on() {
        return;
    }
    check();
    for m in missed {
        if m.now && with(|c| c.history.clips.iter().all(|x| x.last < m.at)) {
            from_away(m.what, &m.from);
            continue;
        }
        let from = Some(device(&m.from));
        match m.what {
            Sent::Text(t) if !t.is_empty() && t.len() <= LONGEST => insert(Clip { app: from, ..Clip::text(&t, m.at) }),
            Sent::Png(png) if real_picture(&png) => {
                let name = format!("{}.png", Uuid::new());
                let clip = Clip { app: from, ..Clip::image(&name, m.at) };
                let near = |x: &&Clip| x.last.since(m.at).abs() < 86_400.0;
                let beside: Vec<PathBuf> = with(|c| {
                    let names = c.history.clips.iter().filter(near).filter_map(|x| x.image.as_ref());
                    names.map(|n| picture(n)).collect()
                });
                app::aside(
                    move || {
                        let here = |f: &PathBuf| {
                            fs::metadata(f).is_ok_and(|m| m.len() == png.len() as u64)
                                && fs::read(f).is_ok_and(|d| d == png)
                        };
                        let _ = fs::create_dir_all(pictures());
                        !beside.iter().any(here) && fs::write(pictures().join(&name), &png).is_ok()
                    },
                    move |new| {
                        if new {
                            insert(clip);
                        }
                    },
                );
            }
            _ => {}
        }
    }
}
fn insert(clip: Clip) {
    let gone = with(|c| c.history.insert(clip, keeps()));
    forget_pictures(&gone);
    changed();
}
/// A picture of a size a screen could have made, that can be read.
fn real_picture(png: &[u8]) -> bool {
    let side = |at: usize| png.get(at..at + 4).map_or(0, |b| b.iter().fold(0u64, |a, x| a << 8 | u64::from(*x)));
    let (w, h) = (side(16), side(20));
    png.starts_with(&[137, 80, 78, 71, 13, 10, 26, 10])
        && (1..=12_000).contains(&w)
        && (1..=12_000).contains(&h)
        && w * h <= 32_000_000
        && NSBitmapImageRep::imageRepWithData(&NSData::with_bytes(png)).is_some()
}
/// The files on a pasteboard, by path.
pub fn files_on(board: &NSPasteboard) -> Vec<String> {
    let only = NSString::from_str("NSPasteboardURLReadingFileURLsOnlyKey");
    let yes = objc2_foundation::NSNumber::new_bool(true);
    let options = NSDictionary::from_slices(&[&*only], &[yes.as_ref()]);
    let kinds: Retained<NSArray<AnyClass>> = NSArray::from_slice(&[NSURL::class()]);
    // SAFETY: the class and the option are ones the pasteboard documents, and what comes back is checked.
    let all = unsafe { board.readObjectsForClasses_options(&kinds, Some(&options)) };
    let urls = all.iter().flat_map(|a| a.iter()).filter_map(|o| o.downcast::<NSURL>().ok());
    urls.filter_map(|u| u.path()).map(|p| p.to_string()).collect()
}
fn png_of(raw: &[u8]) -> Option<Vec<u8>> {
    let rep = NSBitmapImageRep::imageRepWithData(&NSData::with_bytes(raw))?;
    // SAFETY: no properties are given.
    let made = unsafe { rep.representationUsingType_properties(NSBitmapImageFileType::PNG, &NSDictionary::new()) };
    made.map(|d| d.to_vec())
}

fn keep(clip: Clip) {
    crate::live::just_copied(clip.title());
    let gone = with(|c| c.history.add(clip, keeps()));
    forget_pictures(&gone);
    pages::clipboard::arrived();
    changed();
}
fn forget_pictures(gone: &[Clip]) {
    for name in gone.iter().filter_map(|c| c.image.as_ref()) {
        // Put in the tray, or what a reminder is about, it is wanted for longer than the history.
        let file = picture(name).to_string_lossy().into_owned();
        if tray::files().contains(&nook_core::tray::standard(&file)) || plan::is_about(name) {
            continue;
        }
        // Already gone is as good as gone.
        let _ = fs::remove_file(file);
    }
}
fn changed() {
    save_soon();
    notch().refresh(true);
}

/// Read on this Mac, one at a time and only while you're looking through what you copied, so a screenshot can be found by
/// what it says.
fn read_pictures() {
    let next = with(|c| {
        let unread = |x: &&&Clip| x.image.is_some() && x.words.is_none();
        let next = c.history.ordered().iter().find(unread).map(|x| (x.id, x.image.clone().unwrap_or_default()));
        let next = next.filter(|_| c.watched && !c.reading);
        c.reading |= next.is_some();
        next
    });
    let Some((id, image)) = next else { return };
    words::read(picture(&image), move |found| {
        with(|c| {
            c.reading = false;
            if let Some(x) = c.history.clips.iter_mut().find(|x| x.id == id) {
                x.words = Some(found.unwrap_or_default());
            }
        });
        changed();
        read_pictures();
    });
}

// What there is.

pub fn first() -> Option<Clip> {
    with(|c| c.history.clips.first().cloned())
}
pub fn count() -> usize {
    with(|c| c.history.clips.len())
}
pub fn history<R>(f: impl FnOnce(&ClipHistory) -> R) -> R {
    with(|c| f(&c.history))
}
pub fn is_link(c: &Clip) -> bool {
    c.text.as_deref().is_some_and(|t| nook_core::link::pasted(t).is_some())
}
pub fn symbol(c: &Clip) -> &'static str {
    if c.image.is_some() {
        "photo.fill"
    } else if c.files.is_some() {
        "doc.fill"
    } else if is_link(c) {
        "link"
    } else {
        "text.alignleft"
    }
}
/// The files it stands for: its own, or its picture.
pub fn paths(c: &Clip) -> Vec<String> {
    let picture = c.image.as_ref().map(|i| vec![picture(i).to_string_lossy().into_owned()]);
    c.files.clone().or(picture).unwrap_or_default()
}

// Putting it back.

/// Puts a clip on the clipboard and leaves the history in its order.
pub fn put(c: &Clip) {
    let b = clip::board();
    b.clearContents();
    if let Some(t) = &c.text {
        // SAFETY: a constant that lives as long as AppKit.
        b.setString_forType(&NSString::from_str(t), unsafe { NSPasteboardTypeString });
    } else if c.files.is_some() {
        clip::put_files(&b, &paths(c));
    } else if let Some(p) = paths(c).first() {
        use objc2::AnyThread;
        if let Some(i) = NSImage::initWithContentsOfFile(NSImage::alloc(), &NSString::from_str(p)) {
            let one: Retained<objc2::runtime::ProtocolObject<dyn NSPasteboardWriting>> =
                objc2::runtime::ProtocolObject::from_retained(i);
            b.writeObjects(&NSArray::from_retained_slice(&[one]));
        }
    }
    with(|c| c.seen = b.changeCount());
}
/// Plain words, on the clipboard and in the history like anything else you copy.
pub fn put_words(words: &str) {
    clip::put(words);
    check();
}
/// Puts it back (it moves to the top), then closes the notch or pastes, as chosen.
pub fn copy(c: &Clip) {
    if prefs::string("clipboard.after") == "paste" { paste(c) } else { copy_only(c) }
}
/// Without pasting it, whatever was chosen: a link in a web page can ask for this, and must not have it typed there.
fn copy_only(c: &Clip) {
    put(c);
    with(|x| {
        if let Some(i) = x.history.clips.iter().position(|y| y.id == c.id) {
            let mut moved = x.history.clips.remove(i);
            moved.last = Date::now();
            x.history.clips.insert(0, moved);
        }
    });
    changed();
    if prefs::string("clipboard.after") != "stay" {
        notch().hide(true);
    } else {
        notch().confirm("Copied", "checkmark");
    }
}
/// Types ⌘V for you, which macOS lets an app do only once you allow it under Accessibility.
pub fn paste(c: &Clip) {
    put(c);
    notch().hide(true);
    press_paste();
}
fn press_paste() {
    if !ax::allowed() {
        return ax::ask();
    }
    // The keyboard is back with the app in front by then.
    app::after(0.18, || ax::press_command(9));
}
/// ⌃⌘1–9: the last nine things you copied.
pub fn quick(n: usize) {
    check();
    if let Some(c) = with(|c| c.history.clips.get(n - 1).cloned()) {
        put(&c);
        press_paste();
    }
}

pub fn toggle_pin(id: Uuid) {
    with(|c| {
        if let Some(x) = c.history.clips.iter_mut().find(|x| x.id == id) {
            x.pinned = !x.pinned;
        }
    });
    changed();
}
pub fn delete(id: Uuid) {
    remove("Deleted", |c| c.id == id);
}
/// Keeps pinned clips.
pub fn clear() {
    forget_waiting();
    remove("Cleared", |c| !c.pinned);
}
fn remove(said: &str, which: impl Fn(&Clip) -> bool) {
    let gone: Vec<(usize, Clip)> = with(|c| {
        let gone = c.history.clips.iter().cloned().enumerate().filter(|(_, x)| which(x)).collect();
        c.history.clips.retain(|x| !which(x));
        gone
    });
    if gone.is_empty() {
        return;
    }
    changed();
    let pictures: Vec<Clip> = gone.iter().map(|g| g.1.clone()).collect();
    let back = move || {
        with(|c| {
            for (i, x) in &gone {
                if !c.history.clips.iter().any(|y| y.id == x.id) {
                    let at = (*i).min(c.history.clips.len());
                    c.history.clips.insert(at, x.clone());
                }
            }
        });
        changed();
    };
    notch().removed(said, Some(Rc::new(move || forget_pictures(&pictures))), Rc::new(back));
}
pub fn keep_as_note(words: &str) {
    if plan::make(words, Kind::Note, None).is_some() {
        notch().confirm("Note saved", "note.text");
    }
}

pub fn perform(c: &Command) {
    match c.action.to_lowercase().as_str() {
        a @ ("on" | "off") => {
            prefs::set_bool("clipboard.show", a == "on");
            if a == "off" {
                forget_waiting();
                // It is the history that notices what to share.
                if sync::wanted() {
                    sync::turn(false);
                }
            }
            rearm();
            notch().refresh(true);
        }
        "" | "open" | "show" => {
            prefs::set_bool("clipboard.show", true);
            rearm();
            notch().reveal("clipboard", true);
        }
        "copy" => {
            let n = c.first().and_then(|n| n.parse::<usize>().ok()).unwrap_or(0);
            let clip = with(|c| c.history.ordered().get(n.wrapping_sub(1)).map(|c| (*c).clone()));
            if let Some(c) = clip {
                copy_only(&c);
            }
        }
        "clear" => clear(),
        "text" => words::from_screen(),
        "colour" | "color" => words::colour(),
        _ => {}
    }
}
