//! Your books: which there are, where you are in each, and the shelf of up to six. The window you read in is `reader`.

use super::notices;
use crate::{
    app,
    notch::notch,
    prefs, reader,
    reader::pdf::Document,
    ui::menu::{Line, line},
};
use nook_core::{
    Command, Date, Rect, Uuid,
    book::{BookRecord, BookState, Bytes},
    json::{Loaded, Store},
    tray::standard,
};
use objc2::runtime::Bool;
use objc2_app_kit::{NSAlert, NSAlertFirstButtonReturn, NSModalResponseOK, NSOpenPanel};
use objc2_foundation::{
    NSArray, NSData, NSString, NSURL, NSURLBookmarkCreationOptions, NSURLBookmarkResolutionOptions,
};
use std::{cell::RefCell, collections::HashSet, fs::File, path::Path, rc::Rc};

struct Books {
    state: BookState,
    store: Store<BookState>,
    /// Folders Nook has read from since it started, so macOS has settled whether it may.
    allowed: HashSet<String>,
    /// A command waits for a first read, and these came after it.
    waiting: bool,
    held: Vec<Command>,
    /// Which read is wanted. Asking for another, or closing the reader, makes this another number.
    wanted: u64,
    /// The book on the shelf that is on its way.
    coming: Option<Uuid>,
    /// Which way the last switch went: 1 on, -1 back.
    way: i64,
}
thread_local! {
    static B: RefCell<Books> = RefCell::new(Books {
        state: BookState::default(),
        store: Store::named(&crate::folder(), "book"),
        allowed: HashSet::new(),
        waiting: false,
        held: Vec::new(),
        wanted: 0,
        coming: None,
        way: 0,
    });
}
fn with<T>(f: impl FnOnce(&mut Books) -> T) -> T {
    B.with_borrow_mut(f)
}
pub fn look<T>(f: impl FnOnce(&BookState) -> T) -> T {
    B.with_borrow(|b| f(&b.state))
}

pub fn start() {
    let moved = with(|b| {
        let moved = match b.store.load() {
            Loaded::Value(s) => {
                b.state = s;
                None
            }
            Loaded::Corrupt(moved) => Some(moved),
            Loaded::Missing => None,
        };
        // Files from before the shelf: its order is settled now, so it doesn't shift as books are opened.
        if b.state.shelf.is_none() && !b.state.records.is_empty() {
            b.state.shelf = Some(b.state.shelf_ids());
        }
        moved
    });
    if let Some(m) = moved {
        let place = m.display();
        notices::say(&format!("Nook couldn't read its book file, so it started fresh. The old file is at {place}."));
    }
}
pub fn badge() -> Option<String> {
    look(|s| s.current().filter(|r| r.page_count > 0).map(percent))
}
pub fn percent(r: &BookRecord) -> String {
    format!("{}%", (r.progress() * 100.0).round())
}
pub fn shelf() -> Vec<BookRecord> {
    look(|s| s.shelf_ids().into_iter().filter_map(|id| s.record(id).cloned()).collect())
}
pub fn way() -> i64 {
    B.with_borrow(|b| b.way)
}

// Keeping it.

pub fn save() {
    app::never("book save");
    if let Err(e) = with(|b| b.store.save(&b.state)) {
        notices::say(&format!("Couldn't save your place: {e}"));
    }
}
fn save_soon() {
    app::soon("book save", 1.0, save);
}
/// `soon`: it is still changing, so it goes to the disk once it stops.
pub fn commit(r: BookRecord, soon: bool) {
    with(|b| b.state.upsert(r));
    if soon {
        save_soon()
    } else {
        save()
    }
    notch().refresh(true);
}
pub fn set_locked(on: bool) {
    with(|b| b.state.locked = on);
    save();
}
pub fn set_frame(r: Rect) {
    with(|b| b.state.frame = Some(vec![r.x, r.y, r.width, r.height]));
    save_soon();
}
pub fn opened_or_closed() {
    notch().refresh(true);
}

// Files. macOS keeps a bookmark for each, which follows one that is moved or renamed.

fn bookmark(path: &str) -> Option<Bytes> {
    let url = NSURL::fileURLWithPath(&NSString::from_str(path));
    let none = NSURLBookmarkCreationOptions::empty();
    let made = url.bookmarkDataWithOptions_includingResourceValuesForKeys_relativeToURL_error(none, None, None);
    made.ok().map(|d| Bytes(d.to_vec()))
}
/// Where a book is now, noted in its record if that has changed.
fn resolve(r: &mut BookRecord) -> Option<String> {
    if let Some(b) = &r.bookmark {
        let mut stale = Bool::NO;
        let how = NSURLBookmarkResolutionOptions::WithoutUI | NSURLBookmarkResolutionOptions::WithoutMounting;
        // SAFETY: there is room for the answer.
        let url = unsafe {
            NSURL::URLByResolvingBookmarkData_options_relativeToURL_bookmarkDataIsStale_error(
                &NSData::with_bytes(&b.0),
                how,
                None,
                &raw mut stale,
            )
        };
        let path = url.ok().and_then(|u| u.path()).map(|p| p.to_string());
        if let Some(p) = path.filter(|p| Path::new(p).exists()) {
            if stale.as_bool() || p != r.path {
                r.bookmark = bookmark(&p);
                r.path.clone_from(&p);
            }
            return Some(p);
        }
    }
    Path::new(&r.path).exists().then(|| r.path.clone())
}
fn made(path: &str, d: &Document) -> BookRecord {
    let file = Path::new(path).file_stem().unwrap_or_default().to_string_lossy();
    let title = BookRecord::title(d.title().as_deref(), &file);
    let mut r = BookRecord::new(&title, path, 0, d.count(), Date::now());
    r.bookmark = bookmark(path);
    r
}
fn unreadable(path: &str) {
    let name = nook_core::clip::last_part(path);
    notices::say(&format!("Couldn't open “{name}”. It may be damaged or not a PDF."));
}

// The first time an app reads from Documents, Desktop, Downloads, iCloud Drive or another disk, macOS asks you, and the
// read waits for the answer. On the main thread everything else would wait with it. So the first read from each folder
// happens elsewhere, and what needed it goes on afterwards.

fn folder(path: &str) -> String {
    Path::new(path).parent().map(|p| p.to_string_lossy().into_owned()).unwrap_or_default()
}
fn must_wait(path: &str) -> bool {
    let f = folder(path);
    with(|b| !b.allowed.contains(&f))
}
/// Goes on with whether Nook may read this: at once if its folder was read before. A file that is missing counts as one it
/// may read, and whoever asked finds that out. Nothing more happens once it is no longer `wanted`.
fn when_readable(path: &str, wanted: impl Fn() -> bool + 'static, then: impl FnOnce(bool) + 'static) {
    if !wanted() {
        return;
    }
    if !must_wait(path) {
        return then(true);
    }
    let (file, folder) = (path.to_owned(), folder(path));
    let read = move || File::open(file).err().is_some_and(|e| e.kind() == std::io::ErrorKind::PermissionDenied);
    app::aside(read, move |denied| {
        if !denied {
            with(|b| b.allowed.insert(folder.clone()));
        }
        if !wanted() {
            return;
        }
        if denied {
            // Not remembered: once it is turned on in System Settings, the next try works.
            let name = nook_core::clip::last_part(&folder);
            notices::say(&format!(
                "Nook isn't allowed to read the “{name}” folder. Turn it on in System Settings → Privacy & Security → Files & Folders."
            ));
        }
        then(!denied);
    });
}
fn begin_read(coming: Option<Uuid>) -> u64 {
    with(|b| {
        b.wanted += 1;
        b.coming = coming;
        b.wanted
    })
}
pub fn cancel_read() {
    begin_read(None);
}
fn wants(n: u64) -> bool {
    with(|b| b.wanted == n)
}

/// How a book is to be opened.
#[derive(Clone, Copy, Default)]
struct How {
    from: Option<Rect>,
    animated: bool,
    keyboard: bool,
    /// Along the shelf, `1` on or `-1` back.
    along: i64,
}

/// Puts a PDF in the library without opening it. One Nook has seen keeps its place, unless `page` (from 1) is given.
pub fn add(path: &str, page: Option<i64>) -> Option<Uuid> {
    let path = standard(path);
    let known = look(|s| s.records.iter().find(|r| r.path == path).cloned());
    let mut r = match known {
        Some(r) => r,
        None => match Document::open(&path) {
            Some(d) => made(&path, &d),
            None => {
                unreadable(&path);
                return None;
            }
        },
    };
    if let Some(p) = page {
        r.page_index = p.clamp(1, r.page_count.max(1)) - 1;
        (r.point_x, r.point_y) = (0.0, 0.0);
    }
    r.last_opened = Date::now();
    let (id, index) = (r.id, r.page_index);
    let now = with(|b| {
        b.state.upsert(r);
        b.state.shelve(id);
        // The first one added is the one Home offers.
        if b.state.current().is_none() {
            b.state.current_id = Some(id);
        }
        b.state.current_id == Some(id)
    });
    save();
    notch().refresh(true);
    if page.is_some() && now && reader::is_open() {
        reader::go_to(index);
    }
    Some(id)
}

/// Opens a PDF, at its place if Nook has seen it before.
pub fn open(path: &str, from: Option<Rect>) {
    let path = standard(path);
    let n = begin_read(None);
    when_readable(
        &path.clone(),
        move || wants(n),
        move |may| {
            cancel_read();
            if !may {
                return;
            }
            let Some(d) = Document::open(&path) else { return unreadable(&path) };
            let known = look(|s| s.records.iter().find(|r| r.path == path).cloned());
            let r = known.unwrap_or_else(|| made(&path, &d));
            activate(r, &d, How { from, animated: true, ..How::default() });
        },
    );
}
pub fn open_current(from: Option<Rect>, animated: bool, keyboard: bool) {
    if let Some(id) = look(|s| s.current().map(|r| r.id)) {
        prepare(id, How { from, animated, keyboard, along: 0 });
    }
}
pub fn read(id: Uuid) {
    prepare(id, How { animated: true, ..How::default() });
}
/// By what it is and not where, so a file that has moved since is still found.
fn prepare(id: Uuid, how: How) {
    let Some(path) = look(|s| s.record(id).map(|r| r.path.clone())) else { return };
    let along = how.along != 0;
    let n = begin_read(along.then_some(id));
    let there = move || look(|s| s.record(id).cloned().filter(|_| !along || s.shelf_ids().contains(&id)));
    when_readable(
        &path,
        move || wants(n),
        move |may| {
            let Some(mut r) = there().filter(|_| may) else { return cancel_read() };
            let found = resolve(&mut r);
            let moved = found.is_none();
            let Some(path) = found.or_else(|| locate(&r)) else {
                if wants(n) {
                    cancel_read();
                }
                return;
            };
            // Finding it yourself takes a while, and another may have been asked for meanwhile.
            when_readable(
                &path.clone(),
                move || wants(n),
                move |may| {
                    cancel_read();
                    let Some(mut now) = there().filter(|_| may) else { return };
                    now.path = standard(&path);
                    now.bookmark = if moved { bookmark(&path) } else { r.bookmark };
                    let Some(d) = reader::cached(id, &path).or_else(|| Document::open(&path)) else {
                        return notices::say(&format!("Couldn't open “{}”. The file may be damaged.", now.title));
                    };
                    activate(now, &d, how);
                },
            );
        },
    );
}
fn activate(r: BookRecord, d: &Document, how: How) {
    if reader::is_open() {
        reader::capture();
    }
    let mut now = look(|s| s.record(r.id).cloned()).unwrap_or_else(|| r.clone());
    (now.path, now.bookmark, now.last_opened) = (r.path, r.bookmark, Date::now());
    let id = now.id;
    // The reader notes where you are as it goes, so the record has to be there before it.
    with(|b| b.state.upsert(now.clone()));
    reader::present(d, &mut now, how.from, how.animated, how.keyboard);
    with(|b| {
        b.way = how.along;
        b.state.upsert(now);
        b.state.shelve(id);
        b.state.current_id = Some(id);
    });
    save();
    crate::pages::book::slid();
}

// The shelf.

/// Along the shelf. With the reader open, it shows that book instead.
pub fn step(by: i64, animated: bool) {
    let by = by.signum();
    let next = with(|b| {
        let mut from = b.state.clone();
        from.current_id = b.coming.or(from.current_id);
        from.stepped(by)
    });
    let Some(id) = next else { return };
    if reader::is_open() {
        prepare(id, How { along: by, animated, ..How::default() });
    } else {
        cancel_read();
        with(|b| {
            b.state.shelf = Some(b.state.shelf_ids());
            (b.way, b.state.current_id) = (by, Some(id));
        });
        save();
        crate::pages::book::slid();
    }
    app::tick(false);
}
pub fn move_on_shelf(id: Uuid, to: i64) {
    with(|b| b.state.move_to(id, to));
    save();
    notch().refresh(true);
}
pub fn set_shelved(id: Uuid, on: bool) {
    with(|b| if on { b.state.shelve(id) } else { b.state.unshelve(id) });
    save();
    crate::pages::book::slid();
}
/// Forgets a book and its place. The file isn't touched.
pub fn remove(id: Uuid) {
    if with(|b| b.coming == Some(id)) {
        cancel_read();
    }
    let was = look(Clone::clone);
    let Some(r) = was.record(id).cloned() else { return };
    if was.current_id == Some(id) && reader::is_open() {
        reader::close(true, false);
    }
    with(|b| {
        b.state.unshelve(id);
        b.state.records.retain(|r| r.id != id);
        if b.state.current_id == Some(id) {
            b.state.current_id = b.state.recent().first().map(|r| r.id);
        }
        b.way = 0;
    });
    save();
    crate::pages::book::slid();
    let back = move || {
        if look(|s| s.record(id).is_some()) {
            return;
        }
        with(|b| {
            b.state.records.push(r.clone());
            if was.shelf_ids().contains(&id) {
                b.state.shelf = Some(was.shelf_ids().into_iter().filter(|i| b.state.record(*i).is_some()).collect());
            }
            if was.current_id == Some(id) {
                b.state.current_id = Some(id);
            }
        });
        save();
        crate::pages::book::slid();
    };
    notch().removed("Removed", None, Rc::new(back));
}

// Choosing files.

fn panel(prompt: &str) -> objc2::rc::Retained<NSOpenPanel> {
    let p = NSOpenPanel::openPanel(app::mtm());
    // The one way that needs no other framework; macOS still honours it.
    #[allow(deprecated)]
    p.setAllowedFileTypes(Some(&NSArray::from_retained_slice(&[NSString::from_str("pdf")])));
    p.setPrompt(Some(&NSString::from_str(prompt)));
    app::come_forward();
    p
}
pub fn choose(from: Option<Rect>) {
    if cfg!(feature = "check") {
        return println!("would ask which PDF to read");
    }
    let p = panel("Read");
    p.setMessage(Some(&NSString::from_str("Choose a PDF to read in Nook")));
    let q = p.clone();
    let done = block2::RcBlock::new(move |answer| {
        let url = q.URL().filter(|_| answer == NSModalResponseOK);
        if let Some(path) = url.and_then(|u| u.path()) {
            open(&path.to_string(), from);
        }
    });
    p.beginWithCompletionHandler(&done);
}
/// It isn't where it was: you can say where it went, and your place is kept.
fn locate(r: &BookRecord) -> Option<String> {
    if cfg!(feature = "check") {
        println!("would ask where {} went", r.title);
        return None;
    }
    let a = NSAlert::new(app::mtm());
    a.setMessageText(&NSString::from_str(&format!("Can't find “{}”", r.title)));
    let more = format!("It was at {}. Point Nook to it and your place is kept.", r.path);
    a.setInformativeText(&NSString::from_str(&more));
    a.addButtonWithTitle(&NSString::from_str("Locate…"));
    a.addButtonWithTitle(&NSString::from_str("Cancel"));
    app::come_forward();
    if a.runModal() != NSAlertFirstButtonReturn {
        return None;
    }
    let p = panel("Open");
    let chosen = p.runModal() == NSModalResponseOK;
    p.URL().filter(|_| chosen).and_then(|u| u.path()).map(|p| p.to_string())
}

// From the notch, the keyboard and commands.

/// Its tile, and its place in the strip.
pub fn click(from: Option<Rect>) {
    if look(|s| s.current().is_none()) {
        return choose(from);
    }
    reader::toggle(from, true, false);
}
pub fn toggle_from_keyboard() {
    perform(&Command::new("book", "toggle", ["hotkey"]));
}

pub fn menu() -> Vec<Line> {
    let (recent, now, many, locked) = look(|s| {
        (s.recent().into_iter().cloned().collect::<Vec<_>>(), s.current_id, s.shelf_ids().len() > 1, s.locked)
    });
    let mut out: Vec<Line> = recent
        .iter()
        .take(8)
        .map(|r| {
            let id = r.id;
            Line::Tick(r.title.clone(), now == Some(id), Rc::new(move || read(id)))
        })
        .collect();
    if !out.is_empty() {
        out.push(Line::Rule);
    }
    if many {
        out.push(line("Previous Book", "chevron.left", || step(-1, true)));
        out.push(line("Next Book", "chevron.right", || step(1, true)));
    }
    out.push(line("Open PDF…", "doc.badge.plus", || choose(None)));
    out.push(line("Open the Shelf", "books.vertical", || notch().select("book", false)));
    if let Some(r) = recent.into_iter().find(|r| Some(r.id) == now) {
        let (id, path) = (r.id, r.path);
        out.push(Line::Tick("Lock reader open".into(), locked, Rc::new(move || reader::set_locked(!locked))));
        out.push(line("Show in Finder", "folder", move || app::show_in_finder(std::slice::from_ref(&path))));
        out.push(line(format!("Remove “{}” from list", r.title), "minus.circle", move || remove(id)));
    }
    out
}

pub fn perform(c: &Command) {
    // What arrives while a first read waits happens after it, in order: `add` and then `page`.
    if with(|b| b.waiting) {
        return with(|b| b.held.push(c.clone()));
    }
    let action = c.action.to_lowercase();
    let file = match action.as_str() {
        "open" | "add" => c.first().map(str::to_owned),
        "toggle" | "" | "show" | "page" => look(|s| s.current().map(|r| r.path.clone())),
        _ => None,
    };
    if let Some(f) = file.filter(|f| must_wait(f)) {
        with(|b| b.waiting = true);
        let c = c.clone();
        return when_readable(
            &f,
            || true,
            move |may| {
                with(|b| b.waiting = false);
                if may {
                    perform(&c);
                }
                // One that waits in its turn holds up the rest again.
                for c in with(|b| std::mem::take(&mut b.held)) {
                    perform(&c);
                }
            },
        );
    }
    let from = || notch().anchor();
    match action.as_str() {
        "toggle" => {
            let keyboard = c.first() == Some("hotkey");
            if look(|s| s.current().is_none()) {
                return choose(None);
            }
            reader::toggle(from(), !keyboard || prefs::bool("book.animateShortcut"), keyboard);
        }
        "" | "show" if !reader::is_open() => open_current(from(), true, false),
        "close" => reader::close(true, false),
        "next" => step(1, true),
        "prev" | "previous" => step(-1, true),
        "shelf" => {
            let Some(id) = c.args.get(1).and_then(|a| a.parse().ok()) else { return };
            match c.first() {
                Some("add") => set_shelved(id, true),
                Some("remove") => set_shelved(id, false),
                Some("move") => move_on_shelf(id, c.args.get(2).and_then(|p| p.parse().ok()).unwrap_or(1) - 1),
                _ => {}
            }
        }
        "open" => {
            if let Some(p) = c.first() {
                open(p, from());
            }
        }
        "add" => {
            if let Some(p) = c.first() {
                add(p, c.args.get(1).and_then(|p| p.parse().ok()));
            }
        }
        "page" => {
            if let Some(n) = c.first().and_then(|n| n.parse::<i64>().ok()) {
                if !reader::is_open() {
                    open_current(from(), false, false);
                }
                reader::go_to(n - 1);
                reader::capture();
                // Whoever asked may read the file straight after.
                save();
            }
        }
        _ => {}
    }
}
