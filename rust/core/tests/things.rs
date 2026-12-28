//! Ported from SupportTests (books), ShelfTests, ClipboardTests, ClipTextTests, FileTrayTests, TrayShareTests, FlickTests,
//! TypedSearchTests, SpeakTests, WisdomTests and the sky's half of HoodTests.
use nook_core::{
    Calendar, Date, Point, Rect, Uuid,
    book::{BookRecord, BookState, Style},
    clip::{Clip, ClipHistory, TextStyle},
    flick::{self, FlickState, Lines},
    search::{self, Habits},
    share::{ShelfFile, TrayShare},
    sky::{self, Outlook, Report, Scene},
    speak::{self, SpeakState, Topic},
    sum,
    tray::{self, FileTray},
    wisdom::{self, Line, Origin, WisdomState},
};
use serde_json::{Value, json};
use std::{
    collections::{BTreeMap, BTreeSet, HashSet},
    fs,
};

const NOW: Date = Date(1_796_306_400.0);

// Books

#[test]
fn a_book() {
    let title = |m: Option<&str>, f: &str| BookRecord::title(m, f);
    assert_eq!(title(Some("Elon Musk"), "x"), "Elon Musk");
    for junk in [Some("Jane-Doe_The-Handbook.indd"), Some("Microsoft Word - notes"), Some("  "), None] {
        assert_eq!(title(junk, "File"), "File");
    }
    let mut r = BookRecord::new("Dune", "/tmp/dune.pdf", 9, 20, NOW);
    r.record_page(2.0);
    r.record_page(1000.0);
    r.record_page(60.0);
    r.record_page(60.0);
    assert_eq!((r.pages_timed, r.time_left()), (2, None));
    r.record_page(60.0);
    assert_eq!(r.time_left(), Some(600.0));
    for p in [30, 4, 12, 12] {
        r.toggle_bookmark(p);
    }
    assert_eq!(r.bookmarks, [4, 30]);
}

#[test]
fn where_the_reader_opens() {
    let screen = Rect::new(0.0, 0.0, 1000.0, 800.0);
    let at = |s: Style, aspect: f64, saved: Option<&[f64]>| s.frame(aspect, screen, saved, &[screen]);
    let middle = Rect::new(500.0 - 252.0, 80.0, 504.0, 640.0);
    assert_eq!(at(Style::QuickLook, 0.75, None), middle);
    // Back where it was, unless that screen has gone.
    assert_eq!(at(Style::QuickLook, 0.75, Some(&[10.0, 20.0, 300.0, 400.0])), Rect::new(10.0, 20.0, 300.0, 400.0));
    for gone in [&[950.0, 20.0, 300.0, 400.0][..], &[10.0, 900.0, 300.0, 400.0], &[1.0, 2.0]] {
        assert_eq!(at(Style::QuickLook, 0.75, Some(gone)), middle);
    }
    // Two pages side by side are never wider than the screen.
    assert_eq!(at(Style::QuickLook, 1.5, None).width, 900.0);
    assert_eq!(at(Style::Drawer, 0.75, None), Rect::new(570.0, 10.0, 420.0, 780.0));
    assert_eq!(at(Style::Focus, 0.75, None), Rect::new(203.0, 20.0, 594.0, 760.0));
    assert_eq!(
        [Style::named("drawer"), Style::named("focus"), Style::named("")],
        [Style::Drawer, Style::Focus, Style::QuickLook]
    );
}

fn library(n: i32) -> BookState {
    let book = |i: i32| BookRecord::new(&format!("Book {i}"), "/b.pdf", 0, 10, Date(1000.0 + f64::from(i)));
    let records: Vec<BookRecord> = (0..n).map(book).collect();
    BookState { current_id: records.first().map(|r| r.id), records, ..BookState::default() }
}

#[test]
fn the_shelf() {
    let s = library(8);
    assert_eq!((s.shelf_ids().len(), s.shelf_ids()[0]), (6, s.records[7].id));
    let mut s = library(3);
    let ids: Vec<Uuid> = s.records.iter().map(|r| r.id).collect();
    s.shelf = Some(ids.clone());
    assert_eq!((s.stepped(1), s.stepped(-1)), (Some(ids[1]), Some(ids[2])));
    s.current_id = Some(ids[2]);
    assert_eq!(s.stepped(1), Some(ids[0]));
    s.current_id = None;
    assert_eq!((s.stepped(1), s.stepped(-1)), (Some(ids[0]), Some(ids[2])));
    assert_eq!(library(1).stepped(1), None);
    s.move_to(ids[2], 0);
    assert_eq!(s.shelf_ids(), [ids[2], ids[0], ids[1]]);
    s.unshelve(ids[0]);
    s.move_to(Uuid::new(), 1);
    assert_eq!(s.shelf_ids(), [ids[2], ids[1]]);
    s.records.retain(|r| r.id != ids[1]);
    assert_eq!(s.shelf_ids(), [ids[2]]);
    // Full: the one unopened longest goes, but never the one being read.
    let mut s = library(7);
    let ids: Vec<Uuid> = s.records.iter().map(|r| r.id).collect();
    s.shelf = Some(ids[..6].to_vec());
    s.shelve(ids[6]);
    assert_eq!(s.shelf_ids(), [ids[0], ids[6], ids[2], ids[3], ids[4], ids[5]]);
    assert_eq!(serde_json::from_str::<BookState>(r#"{"records":[],"locked":false}"#).unwrap().shelf, None);
}

// Copies

#[test]
fn copies() {
    let mut h = ClipHistory::default();
    h.add(Clip { app: Some("Safari".into()), ..Clip::text("a", NOW) }, 10);
    h.add(Clip::text("b", NOW), 10);
    h.add(Clip { app: Some("Notes".into()), ..Clip::text("a", NOW + 5.0) }, 10);
    let top = &h.clips[0];
    assert_eq!((top.count, top.app.as_deref(), top.last), (2, Some("Safari"), NOW + 5.0));
    assert_eq!(h.clips.len(), 2);

    let texts = |v: &[&Clip]| v.iter().map(|c| c.title()).collect::<Vec<_>>();
    let mut h = ClipHistory::default();
    h.add(Clip::text("old", NOW), 2);
    h.clips[0].pinned = true;
    h.add(Clip::text("x", NOW), 2);
    let dropped = h.add(Clip::text("y", NOW), 2);
    assert_eq!((dropped.len(), dropped[0].title()), (1, "x".into()));
    assert_eq!((texts(&h.ordered()), texts(&h.matching("Y"))), (vec!["old".into(), "y".into()], vec!["y".into()]));
    assert_eq!(Clip::text("one\ntwo", NOW).title(), "one ⏎ two");
    assert_eq!(Clip::files(vec!["/a/b.pdf".into(), "/c/".into()], NOW).title(), "b.pdf, c");

    let mut h = ClipHistory::default();
    for i in 0..30 {
        h.add(Clip::text(&format!("clip {i}"), NOW), 50);
    }
    h.clips[29].pinned = true;
    assert_eq!(h.add(Clip::text("new", NOW), 10).len(), 21);
    assert!(h.clips.len() == 10 && h.clips[9].title() == "clip 0" && h.clips[0].title() == "new");
}

#[test]
fn copies_from_apps_and_pictures() {
    let from = |c: Clip, b: &str| Clip { bundle: Some(b.into()), app: Some(b.to_uppercase()), ..c };
    let picture = from(Clip { words: Some("Invoice 42".into()), ..Clip::image("a.png", NOW + 2.0) }, "p");
    let clips = vec![picture.clone(), from(Clip::text("second", NOW + 1.0), "n"), from(Clip::text("first", NOW), "n")];
    let h = ClipHistory { clips };
    assert_eq!(h.matching("invoice")[0].id, picture.id);
    assert_eq!(h.apps(), [("n".into(), "N".into()), ("p".into(), "P".into())]);
    let all: Vec<Uuid> = h.clips.iter().map(|c| c.id).collect();
    assert_eq!((h.joined(&all).unwrap(), h.joined(&[])), ("first\nsecond\nInvoice 42".into(), None));
    assert_eq!(TextStyle::Title.apply("don’t ask  NASA"), "Don’t Ask  NASA");
    assert_eq!(TextStyle::Line.apply("one\n  two\tthree "), "one two three");
}

// The tray

fn tray_of(files: &[&str]) -> FileTray {
    let mut t = FileTray::default();
    t.add(files.iter().map(ToString::to_string));
    t
}

#[test]
fn the_tray_keeps_where_files_are() {
    let mut t = tray_of(&["/tmp/N/a", "/tmp/N/b", "/tmp/N/x/../a"]);
    assert_eq!(t.files(), ["/tmp/N/a", "/tmp/N/b"]);
    t.move_selection(-1);
    assert_eq!(t.selected(), Some("/tmp/N/b"));
    t.add(["/tmp/N/c".into(), "/tmp/N/b".into()]);
    assert_eq!(
        (t.files(), t.selected()),
        (&["/tmp/N/c", "/tmp/N/b", "/tmp/N/a"].map(String::from)[..], Some("/tmp/N/b"))
    );
    t.remove("/tmp/N/b");
    assert_eq!(t.selected(), Some("/tmp/N/a"));
    t.remove("/tmp/N/a");
    assert_eq!(t.selected(), Some("/tmp/N/c"));
    t.undo();
    assert_eq!((t.files().len(), t.selected(), t.can_undo()), (2, Some("/tmp/N/a"), false));

    // Back in its place after something new was dropped in.
    let mut t = tray_of(&["/a", "/b", "/c"]);
    t.select("/b");
    t.remove("/b");
    t.add(["/d".into()]);
    t.undo();
    assert_eq!((t.files().join(","), t.selected()), ("/d,/a,/b,/c".into(), Some("/b")));

    // Undoing an emptied tray keeps what came since, and never adds twice.
    let mut t = tray_of(&["/a", "/b"]);
    t.select("/b");
    t.clear();
    t.clear();
    t.add(["/c".into(), "/a".into()]);
    t.undo();
    assert_eq!((t.files().join(","), t.selected()), ("/c,/a,/b".into(), Some("/b")));
    t.remove("/b");
    t.add(["/b".into()]);
    assert!(!t.can_undo());

    let mut t = tray_of(&["/tmp/a b", "/tmp/né"]);
    t.select("/tmp/né");
    let text = nook_core::json::text(&t);
    assert!(text.contains(r"file:\/\/\/tmp\/a%20b"));
    let back: FileTray = serde_json::from_str(&text).unwrap();
    assert_eq!((back.files(), back.selected()), (t.files(), t.selected()));
    assert!(!back.can_undo());
}

#[test]
fn sharing_never_replaces_a_file() {
    let root = std::env::temp_dir().join(format!("nook-core-{}", Uuid::new()));
    let folder = root.join("Shared");
    fs::create_dir_all(&folder).unwrap();
    let file = root.join("Paper.pdf");
    fs::write(&file, [1]).unwrap();
    tray::copy_into(&file, &folder).unwrap();
    fs::write(&file, [2]).unwrap();
    assert!(tray::copy_into(&file, &folder).is_err());
    assert_eq!((fs::read(&file).unwrap(), fs::read(folder.join("Paper.pdf")).unwrap()), (vec![2], vec![1]));
    assert_eq!(fs::read_dir(&folder).unwrap().count(), 1);
    let link = root.join("Link");
    std::os::unix::fs::symlink(&file, &link).unwrap();
    assert!(tray::copy_into(&link, &folder).is_err() && tray::copy_into(&file, &root.join("offline")).is_err());
    fs::remove_dir_all(root).unwrap();
}

/// The shelf on the other end: what ClipSync does with what it is told.
#[derive(Default)]
struct Shelf {
    /// name, from, source
    items: BTreeMap<String, (String, String, String)>,
    gone: BTreeMap<String, (String, String, String)>,
    made: usize,
}
struct Desk {
    tray: FileTray,
    share: TrayShare,
    me: String,
    folder: String,
}

impl Shelf {
    fn add(&mut self, name: &str, from: &str, source: &str) {
        self.made += 1;
        self.items.insert(format!("id{}", self.made), (name.into(), from.into(), source.into()));
    }
    fn seen(&self, d: &Desk) -> Vec<ShelfFile> {
        self.items
            .iter()
            .map(|(id, (name, from, source))| ShelfFile {
                id: id.clone(),
                name: name.clone(),
                size: 5,
                got: 5,
                here: true,
                path: format!("{}/{id}/{name}", d.folder),
                source: if *from == d.me { source.clone() } else { String::new() },
                ..ShelfFile::default()
            })
            .collect()
    }
}
impl Desk {
    fn new(name: &str, files: &[&str]) -> Desk {
        let files: Vec<String> = files.iter().map(|f| format!("/Users/me/{f}")).collect();
        let tray = tray_of(&files.iter().map(String::as_str).collect::<Vec<_>>());
        Desk { tray, share: TrayShare::default(), me: name.into(), folder: format!("/sync/{name}/shelf") }
    }
    /// Until there is nothing left to do.
    fn settle(&mut self, shelf: &mut Shelf) -> usize {
        for turn in 0..6 {
            let s = self.share.sync(self.tray.files(), &shelf.seen(self), &self.me, &self.folder);
            if s == Default::default() {
                return turn;
            }
            s.drop.iter().for_each(|f| self.tray.remove(f));
            self.tray.add(s.show);
            for p in s.put {
                if p.ends_with(".folder") {
                    self.share.refuse(&p, "Only files");
                } else {
                    shelf.add(p.rsplit('/').next().unwrap(), &self.me, &p);
                }
            }
            for id in s.take_off {
                if let Some(one) = shelf.items.remove(&id) {
                    shelf.gone.insert(id, one);
                }
            }
            for id in s.bring_back {
                if let Some((name, from, source)) = shelf.gone.get(&id).cloned() {
                    shelf.add(&name, &from, &source);
                }
            }
        }
        99
    }
    fn names(&self) -> String {
        let mut n: Vec<&str> = self.tray.files().iter().map(|f| f.rsplit('/').next().unwrap()).collect();
        n.sort_unstable();
        n.join(",")
    }
    fn remove(&mut self, name: &str) {
        let f = self.tray.files().iter().find(|f| f.ends_with(&format!("/{name}"))).unwrap().clone();
        self.tray.remove(&f);
    }
}

#[test]
fn a_file_reaches_the_other_and_goes_from_both() {
    let mut shelf = Shelf::default();
    let (mut a, mut b) = (Desk::new("a", &["plan.pdf"]), Desk::new("b", &[]));
    assert_eq!((a.settle(&mut shelf), b.settle(&mut shelf)), (1, 1));
    // The original is shown, not the copy.
    assert_eq!((a.tray.files(), b.names().as_str()), (&["/Users/me/plan.pdf".to_owned()][..], "plan.pdf"));
    assert_eq!((a.settle(&mut shelf), b.settle(&mut shelf), shelf.items.len()), (0, 0, 1));
    b.tray.clear();
    b.settle(&mut shelf);
    a.settle(&mut shelf);
    assert!(a.tray.files().is_empty() && shelf.items.is_empty());
}

#[test]
fn undoing_brings_it_back_everywhere() {
    let mut shelf = Shelf::default();
    let (mut a, mut b) = (Desk::new("a", &["one", "two"]), Desk::new("b", &[]));
    a.settle(&mut shelf);
    b.settle(&mut shelf);
    // Its own copy went with it, so this has to come back from ClipSync.
    b.remove("one");
    b.settle(&mut shelf);
    a.settle(&mut shelf);
    assert_eq!(a.names(), "two");
    b.tray.undo();
    assert!(b.settle(&mut shelf) < 5 && a.settle(&mut shelf) < 5);
    assert_eq!((a.names(), b.names()), ("one,two".into(), "one,two".into()));
    // The original is still where it was, so this just goes on again.
    a.remove("two");
    a.settle(&mut shelf);
    b.settle(&mut shelf);
    a.tray.undo();
    a.settle(&mut shelf);
    b.settle(&mut shelf);
    assert_eq!((a.names(), b.names()), ("one,two".into(), "one,two".into()));
}

#[test]
fn what_happened_while_away_is_caught_up() {
    let mut shelf = Shelf::default();
    let (mut a, mut b) = (Desk::new("a", &["old", "kept"]), Desk::new("b", &[]));
    a.settle(&mut shelf);
    b.settle(&mut shelf);
    b.share = serde_json::from_str(&nook_core::json::text(&b.share)).unwrap();
    b.remove("old");
    b.tray.add(["/Users/me/new".into()]);
    b.settle(&mut shelf);
    a.settle(&mut shelf);
    assert_eq!((a.names(), b.names()), ("kept,new".into(), "kept,new".into()));
}

#[test]
fn joining_others_does_not_empty_the_tray() {
    let mut shelf = Shelf::default();
    let (mut a, mut b) = (Desk::new("a", &["mine"]), Desk::new("b", &["theirs"]));
    a.settle(&mut shelf);
    b.settle(&mut shelf);
    a.settle(&mut shelf);
    assert_eq!(a.names(), "mine,theirs");
    // Joined to another computer: a new name here, and an empty shelf.
    let s = a.share.sync(a.tray.files(), &[], "a2", &a.folder);
    assert_eq!(s.put, ["/Users/me/mine"]);
    assert!(s.drop.len() == 1 && s.drop[0].ends_with("/theirs"));
}

#[test]
fn what_cannot_be_shared_stays_here() {
    let mut shelf = Shelf::default();
    let mut a = Desk::new("a", &["photos.folder", "ok"]);
    a.settle(&mut shelf);
    assert_eq!((a.names().as_str(), shelf.items.len()), ("ok,photos.folder", 1));
    assert_eq!(a.share.refused()["/Users/me/photos.folder"], "Only files");
    assert_eq!(a.settle(&mut shelf), 0);
    a.share.rest();
    let seen = shelf.seen(&a);
    assert_eq!(a.share.sync(a.tray.files(), &seen, "a", &a.folder).put, ["/Users/me/photos.folder"]);
    // Still on its way: not here yet.
    let coming = ShelfFile::from_json(&json!({"id": "1", "name": "film.mov", "size": 200, "got": 50})).unwrap();
    assert_eq!(coming.part(), 0.25);
    assert_eq!(TrayShare::default().sync(&[], &[coming], "a", "/s"), Default::default());
}

#[test]
fn a_removal_is_asked_for_until_it_is_done() {
    let item =
        ShelfFile::from_json(&json!({"id": "1", "name": "x", "source": "/Users/me/x", "here": true, "path": "/s/1/x"}));
    let shelf = [item.unwrap()];
    let mut s = TrayShare::default();
    assert_eq!(s.sync(&["/Users/me/x".into()], &shelf, "a", "/s"), Default::default());
    for _ in 0..3 {
        assert_eq!(s.sync(&[], &shelf, "a", "/s").take_off, ["1"]);
    }
    assert_eq!(s.sync(&[], &[], "a", "/s"), Default::default());
}

// Flick

fn said(v: Value) -> FlickState {
    FlickState::from_json(&v)
}

#[test]
fn what_flick_says() {
    let s = said(
        json!({"phase": "Opening Mail", "busy": true, "started": 1000.5, "queue": 2, "models": [{"id": "a", "name": "A"}, {"id": "b"}], "new": "later"}),
    );
    assert!(s.phase == "Opening Mail" && s.working() && s.active() && s.queue == 2);
    assert_eq!((s.started, s.call_started, s.models.len()), (Some(Date(1000.5)), None, 1));
    assert!(s.voice_unmute && s.tuck && !said(json!({})).active());

    let s = said(json!({"title": "Working…", "note": "Added · up next", "words": "", "row": [
        {"id": "a", "hue": 2, "working": true, "alert": true}, {"id": "b", "open": true}, {"id": "c", "hue": 9, "call": true}, {"title": "no id"}]}));
    assert_eq!((s.before()[0].id.as_str(), s.after()[0].id.as_str(), s.hue()), ("a", "c", 0));
    assert!(s.before()[0].asks && s.after()[0].hue == 4 && s.note == "Added · up next");
    assert!(!s.underway() && s.active());

    // One from before it sent its own words.
    let busy = said(json!({"phase": "Opening Mail", "busy": true, "question": "open mail", "ready": true}));
    assert!(!busy.knows_row() && busy.title == "Working…" && busy.words.is_empty() && !busy.takes());
    let done = said(json!({"answer": "Opened Mail.", "question": "open mail", "ready": true, "canSubmit": true}));
    assert!(done.title == "Done" && done.words == "Opened Mail." && done.note == "open mail" && done.takes());
    assert_eq!(said(json!({"access": "Use Mail?", "accessKey": "1"})).title, "Needs approval");
    let two = json!({"access": "Move 2 copies?", "accessKey": "7", "accessLines": ["a.jpg", "b.jpg"]});
    assert_eq!(said(two).access_lines, ["a.jpg", "b.jpg"]);
    assert!(said(json!({"accessLines": ["a.jpg"]})).access_lines.is_empty());
    assert!(said(json!({"title": "Working…", "busy": true, "row": [{"id": "a", "open": true}]})).takes());
    // A permission needs its key.
    assert!(
        said(json!({"access": "Allow?"})).access.is_empty()
            && said(json!({"access": "Allow?", "accessKey": "7"})).active()
    );

    let sent = said(json!({"draft": "", "draftNumber": 4}));
    assert_eq!(
        (sent.box_text("open mail", 4), sent.box_text("open mail and", 5), sent.box_text("", 4)),
        (Some(""), None, None)
    );
}

#[test]
fn lines_arrive_in_pieces() {
    let mut r = Lines::new(8);
    let mut add =
        |s: &str| r.add(s.as_bytes()).map(|l| l.into_iter().map(|b| String::from_utf8(b).unwrap()).collect::<Vec<_>>());
    assert_eq!(add("ab"), Some(vec![]));
    assert_eq!(add("c\n\nde\nf"), Some(vec!["abc".into(), "de".into()]));
    assert_eq!(add("g\n"), Some(vec!["fg".into()]));
    assert_eq!(add("123456789"), None);
}

#[test]
fn flick_is_taken_in_only_when_pushed_into_the_notch() {
    let (visible, camera) = (Rect::new(0.0, 0.0, 1512.0, 945.0), Rect::new(663.0, 945.0, 185.0, 37.0));
    let home = Rect::new(513.0, 869.0, 486.0, 76.0);
    let from = Rect::new(500.0, 600.0, 486.0, 76.0);
    let push = |before, after, x, y| flick::pushed_in(before, after, Point::new(x, y), visible, camera);
    assert!(push(from, home, 760.0, 960.0) && push(from, Rect::new(520.0, 900.0, 486.0, 76.0), 760.0, 940.0));
    assert!(!push(home, home, 760.0, 960.0));
    assert!(!push(from, Rect::new(513.0, 700.0, 486.0, 76.0), 760.0, 740.0));
    assert!(!push(from, Rect::new(1020.0, 869.0, 486.0, 76.0), 1260.0, 960.0));
    assert!(!push(from, Rect::new(700.0, 900.0, 120.0, 76.0), 760.0, 960.0));
    assert!(flick::pulled_out(90.0) && !flick::pulled_out(30.0) && !flick::pulled_out(-80.0));
}

// Finding by name

#[test]
fn names_come_before_words() {
    let s = |t: &str, n: &str, also: &[&str]| search::score(t, n, also);
    assert_eq!((s("whatsapp", "WhatsApp", &[]), s("whats app", "WhatsApp", &[])), (Some(100), Some(100)));
    assert!(s("wh", "WhatsApp", &[]) > s("wh", "Find a whale", &[]));
    assert!(
        s("vsc", "Visual Studio Code", &[]).is_some() && s("code", "Visual Studio Code", &[]) > s("code", "Xcode", &[])
    );
    assert_eq!((s("caffeine", "Awake", &["caffeine"]), s("cafe", "Café", &[])), (Some(95), Some(100)));
    for (t, n) in [
        ("timre", "Timer"),
        ("timers", "Timer"),
        ("clipbaord", "Clipboard"),
        ("clpbrd", "Clipboard"),
        ("spotfy", "Spotify"),
        ("whatsap", "WhatsApp"),
        ("calender", "Calendar"),
    ] {
        assert!(s(t, n, &[]).is_some(), "{t}");
    }
    assert!(s("time", "Timer", &[]) > s("timre", "Timer", &[]) && s("timre", "Timer", &[]).unwrap() < search::SURE);
    assert_eq!(s("photographers", "Go", &["a", "TV"]), None);
    for (t, n) in [
        ("zzz", "WhatsApp"),
        ("", "WhatsApp"),
        ("!!", "WhatsApp"),
        ("cat", "Calendar"),
        ("music", "Messages"),
        ("mail", "Maps"),
        ("call mum", "Calendar"),
        ("note", "Books"),
        ("tea", "Terminal"),
        ("plan", "Photos"),
        ("abcdefghijk", "abc"),
    ] {
        assert_eq!(s(t, n, &[]), None, "{t} found {n}");
    }
}

#[test]
fn what_you_picked_comes_first() {
    let mut h = Habits::default();
    h.chose("app:WhatsApp", "wh");
    assert_eq!((h.choice("WH"), h.choice("whats"), h.choice("w")), (Some("app:WhatsApp"), Some("app:WhatsApp"), None));
    h.chose("site:whatsapp", "whats");
    assert_eq!(h.choice("whatsa"), Some("site:whatsapp"));
    h.chose("app:Notes", "no");
    h.chose("app:WhatsApp", "wha");
    let recent: Vec<String> = h.recent(9).into_iter().map(|r| r.0).collect();
    assert_eq!(recent, ["app:WhatsApp", "app:Notes", "site:whatsapp"]);
    for i in 0..400 {
        h.chose("x", &format!("k{i}"));
    }
    assert_eq!(h.choice("wh"), None);
}

#[test]
fn sums() {
    for (t, v) in
        [("12*4.5", 54.0), ("20% of 80", 16.0), ("(3+4)/2 =", 3.5), ("-2^2", -4.0), ("3 x 4", 12.0), ("2^10", 1024.0)]
    {
        assert_eq!(sum::answer(t), Some(v));
    }
    for no in ["12", "25m tea", "1/0", "3 eggs", "(2+", "2+", "-", "call 5-6", "2026-12-19 x"] {
        assert_eq!(sum::answer(no), None, "{no}");
    }
    assert_eq!(sum::answer(&("(".repeat(5000) + "1+1")), None);
    assert_eq!((sum::text(0.1 + 0.2), sum::text(1.0 / 3.0)), ("0.3".into(), "0.333333333333".into()));
}

// Speak and Quotes

#[test]
fn questions_take_turns() {
    let mut asked = BTreeMap::new();
    let count = speak::prompts().filter(|p| p.topic == Topic::Composure).count();
    let mut seen = HashSet::new();
    for i in 0..count {
        let p = speak::next(&[Topic::Composure], &asked, |n| i % n).unwrap();
        assert_eq!(p.topic, Topic::Composure);
        seen.insert(p.id);
        asked.insert(p.id.to_owned(), Date(i as f64));
    }
    assert_eq!(seen.len(), count);
    let first = asked.iter().min_by(|a, b| a.1.0.total_cmp(&b.1.0)).unwrap().0.clone();
    assert_eq!(speak::next(&[Topic::Composure], &asked, |_| 0).unwrap().id, first);
    assert!(speak::next(&[], &asked, |_| 0).is_some());
    let ids: HashSet<_> = speak::prompts().map(|p| p.id).collect();
    assert_eq!(ids.len(), speak::prompts().count());
    assert!(Topic::ALL.iter().all(|t| speak::prompts().any(|p| p.topic == *t)));

    let cal = Calendar::utc();
    let within = |h, m, a, b| speak::within(cal.date(2026, 12, 4, h, m).unwrap(), a, b, &cal);
    assert!(within(9, 0, 540, 1260) && !within(21, 0, 540, 1260) && !within(8, 59, 540, 1260));
    assert!(within(23, 0, 1320, 120) && within(1, 0, 1320, 120) && !within(12, 0, 1320, 120));

    let mut s = SpeakState::default();
    for i in 0..205 {
        s.record(speak::Answer::new(speak::prompt("wis-why").unwrap(), &i.to_string(), NOW));
    }
    assert_eq!((s.history.len(), s.history[0].answer.as_str()), (200, "204"));
}

#[test]
fn lines_worth_keeping() {
    let page = "ON PATIENCE · 41\nSmall habits, kept for years, outgrow great talent. [12]\nClear thinking comes from cal-\nmer days.\n42";
    assert_eq!(
        wisdom::body(page),
        "Small habits, kept for years, outgrow great talent. Clear thinking comes from calmer days."
    );
    let ok = |s: &str| wisdom::is_aphorism(s, |_| false);
    for yes in [
        "Patience is a quiet form of strength.",
        "Trust is lost in seconds and earned back in years.",
        "“Calm is a decision you make before the storm.”",
        "Reading is the quiet habit that compounds over a lifetime.",
    ] {
        assert!(ok(yes), "{yes}");
    }
    for no in [
        "I remember the day my first company failed.",
        "And that changed everything for me.",
        "What would you do with more time?",
        "In 1999 the market fell by half.",
        "Steve Jobs and Tim Cook met Bill Gates in Seattle once.",
        "Too short.",
        "This is why it works so well every time.",
        "The freedom taught them to be self-reliant.",
        "The young engineer went home and rebuilt the engine.",
        "Physics could teach everything, and he was sure of it.",
        "First, a free version of this book is being offered to the world.",
    ] {
        assert!(!ok(no), "{no}");
    }
    assert!(!wisdom::is_aphorism("Patience is a quiet form of strength.", |_| true));
}

#[test]
fn lines_take_turns() {
    let all = wisdom::classics();
    assert!(
        all.len() >= 300 && all[0].text.starts_with("Very little is needed") && all[26].source == "Friedrich Nietzsche"
    );
    let keys: HashSet<String> = all.iter().map(|l| wisdom::key(&l.text)).collect();
    assert_eq!(keys.len(), all.len());
    let mut s = WisdomState { hidden: BTreeSet::from([all[2].id.clone()]), ..WisdomState::default() };
    for i in 0..2 {
        let l = wisdom::next(&all[..3], &s, |_| 0).unwrap();
        assert_eq!(l.id, all[i].id);
        s.shown.insert(l.id.clone(), Date(i as f64));
    }
    assert_eq!(wisdom::next(&all[2..3], &s, |_| 0), None);
    let cal = Calendar::utc();
    let on = |d, h| wisdom::of_the_day(&all, &BTreeSet::new(), cal.date(2026, 12, d, h, 0).unwrap(), &cal);
    assert!(on(4, 8) == on(4, 23) && on(4, 8) != on(5, 8));

    let line = |t: &str| Line::new(t, "Book", None, Origin::Book);
    let mut s = WisdomState::default();
    assert_eq!(s.add_found(vec![line("Patience is strength."), line("patience is  strength")]).len(), 1);
    assert!(s.add_found(vec![line("Patience is strength.")]).is_empty());
    s.add_found((0..310).map(|i| line(&format!("Line {i} word"))).collect());
    assert_eq!(s.found.len(), 300);
}

// Weather

#[test]
fn the_sun_follows_the_day() {
    let utc = Calendar::utc();
    let at = |h: f64| utc.start_of_day(Date(1_797_000_000.0)) + h * 3600.0;
    let sun = |h| sky::light(at(h), None, None, &utc).0;
    assert!(sun(12.5) > 0.95 && sun(0.5) < -0.95 && sun(6.25).abs() < 0.01);
    assert!(Scene::new(Some(95), at(12.0), None, None, &utc).storm);
}

/// Midnight on 13 December in a place ten hours ahead.
const START: f64 = 1_797_084_000.0;
fn time(h: f64) -> Date {
    Date(START + h * 3600.0)
}
/// Three days, wet only where `rain` says.
fn report(code: i64, now: f64, rain: impl Fn(i64) -> i64, highs: [f64; 3]) -> Report {
    let n: Vec<i64> = (0..72).collect();
    let v = json!({
        "utc_offset_seconds": 36000,
        "current": {"temperature_2m": 18, "weather_code": code, "apparent_temperature": 17.2, "relative_humidity_2m": 80, "wind_speed_10m": 9.5},
        "hourly": {"time": n.iter().map(|h| START + *h as f64 * 3600.0).collect::<Vec<_>>(), "temperature_2m": vec![18; 72], "weather_code": vec![2; 72],
            "precipitation_probability": n.iter().map(|h| rain(*h)).collect::<Vec<_>>()},
        "daily": {"time": [START, START + 86400.0, START + 172800.0], "weather_code": [2, 3, 61], "sunrise": [START, START, START], "sunset": [START, START, START],
            "temperature_2m_max": highs, "temperature_2m_min": [10, 11, 12], "precipitation_probability_max": [10, null, 80]}
    });
    Report::parse(v.to_string().as_bytes(), time(now)).unwrap()
}

#[test]
fn days_are_the_places_own() {
    let highs = [20.0, 25.0, 19.0];
    let r = report(2, 23.5, |_| 0, highs);
    assert_eq!((r.calendar().parts(time(0.0)).hour, r.feels, r.humidity), (0, Some(17.2), Some(80)));
    assert_eq!((r.week(time(23.5)).len(), r.week(time(24.5)).len()), (3, 2));
    let days = r.days.clone().unwrap();
    assert_eq!((days[1].rain, days[2].rain), (None, Some(80)));
    let tomorrow = r.hours_on(Some(&days[1]), time(23.5), 10);
    assert_eq!((tomorrow.len(), tomorrow[0].at, tomorrow[9].at), (10, time(30.0), time(48.0)));
    assert_eq!(r.hours_on(None, time(23.5), 10)[0].at, time(23.0));
    assert!(
        !r.is_stale(r.fetched)
            && r.is_stale(r.fetched + 3600.0)
            && Report { days: None, ..r.clone() }.is_stale(r.fetched)
    );

    let look = |r: &Report, d: Option<usize>| r.outlook(d.map(|d| &r.days.as_ref().unwrap()[d]), time(8.0));
    assert_eq!(look(&report(2, 8.0, |_| 0, highs), None), Outlook::Dry);
    assert_eq!(look(&report(2, 8.0, |h| if h == 11 { 70 } else { 0 }, highs), None), Outlook::RainFrom(time(11.0)));
    assert_eq!(look(&report(61, 8.0, |h| if h < 12 { 70 } else { 0 }, highs), None), Outlook::RainUntil(time(12.0)));
    let r = report(
        2,
        8.0,
        |h| {
            if h == 63 {
                90
            } else if h == 60 {
                60
            } else {
                0
            }
        },
        highs,
    );
    assert_eq!((look(&r, Some(1)), look(&r, Some(2))), (Outlook::Warmer(5.0), Outlook::RainAround(time(63.0))));
    let r = report(2, 8.0, |_| 0, [20.0, 21.0, 15.0]);
    assert_eq!((look(&r, Some(1)), look(&r, Some(2))), (Outlook::Same, Outlook::Cooler(5.0)));

    // It rained this morning; by the evening that is over.
    let r = report(2, 20.0, |h| if h < 10 { 90 } else { 5 }, highs);
    let days = r.days.clone().unwrap();
    assert_eq!((r.ahead(&days[0], time(20.0)).0, r.ahead(&days[2], time(20.0))), (5, (80, 61)));
    let unlikely = sky::Day { rain: Some(20), ..days[2] };
    assert_eq!(r.ahead(&unlikely, time(20.0)), (20, 2));
    assert_eq!(Report::parse(b"{}", NOW), None);
    let places = sky::Place::parse(br#"{"results":[{"name":"Sydney","latitude":-33.86785,"longitude":151.20732,"country":"Australia","admin1":"New South Wales"}]}"#);
    assert_eq!((places[0].latitude, places[0].region.as_str()), (-33.87, "New South Wales, Australia"));
}

#[test]
fn missed_copies_go_in_at_their_own_time() {
    let mut h = ClipHistory::default();
    h.add(Clip::text("old", NOW), 10);
    h.add(Clip::text("new", NOW + 100.0), 10);
    assert!(h.insert(Clip::text("between", NOW + 50.0), 10).is_empty());
    let texts = |h: &ClipHistory| h.clips.iter().map(|c| c.text.clone().unwrap()).collect::<Vec<_>>();
    assert_eq!(texts(&h), ["new", "between", "old"]);
    // Here already: neither moved nor counted again.
    let before = h.clone();
    h.insert(Clip::text("old", NOW + 60.0), 10);
    assert_eq!(h, before);
    // Full: the oldest goes, which can be the one that came late.
    assert_eq!(h.insert(Clip::text("oldest", NOW + -50.0), 3)[0].text.as_deref(), Some("oldest"));
    assert_eq!(h.clips.len(), 3);
}

#[test]
fn letters_written_two_ways_are_the_same() {
    let mut h = ClipHistory::default();
    h.add(Clip::text("Caf\u{e9}", NOW), 10);
    h.add(Clip::text("Cafe\u{301}", NOW + 1.0), 10);
    assert_eq!((h.clips.len(), h.clips[0].count), (1, 2));
    h.add(Clip::text("Cafe", NOW + 2.0), 10);
    h.add(Clip::text("Stra\u{df}e", NOW + 3.0), 10);
    assert_eq!(h.matching("CAFE\u{301}").len(), 1);
    assert_eq!(h.matching("STRASSE").len(), 1);
}

#[test]
fn a_picture_in_small_pieces_arrives_whole() {
    let mut line: Vec<u8> = (0..2_700_000u32).map(|i| b'a' + (i * 31 % 26) as u8).collect();
    let whole = line.clone();
    line.extend(b"\n{}\n");
    for size in [1, 7, 1000, 65_536] {
        let mut r = Lines::new(14_000_000);
        let got: Vec<Vec<u8>> = line.chunks(size).flat_map(|c| r.add(c).unwrap()).collect();
        assert!(got.len() == 2 && got[0] == whole && got[1] == b"{}");
    }
    let mut r = Lines::new(4);
    assert_eq!(r.add(b"123456789\n1234"), Some(vec![b"123456789".to_vec()]));
    assert_eq!(r.add(b"5"), None);
}

#[test]
fn null_is_the_same_as_nothing() {
    let w: nook_core::wisdom::WisdomState = serde_json::from_str(r#"{"saved":null,"hidden":null}"#).unwrap();
    assert!(w.hidden.is_empty());
    let id = nook_core::Uuid::new();
    let p: nook_core::people::Person =
        serde_json::from_str(&format!(r#"{{"id":"{id}","draft":null,"kept":null}}"#)).unwrap();
    assert!(p.kept && p.draft.is_empty());
    assert!(serde_json::from_str::<nook_core::speak::SpeakState>(r#"{"asked":null}"#).is_ok());
}
