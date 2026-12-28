//! Your books: on Home, the one you are in, with the rest of the shelf either side of it; and the shelf itself.

use super::parts::{Well, lettered, level_lines, well_light};
use crate::{
    app,
    notch::notch,
    reader,
    tools::book::{self, percent},
    ui::{
        Align, Grab, Node, QUIET, Weight, col, icon,
        menu::line,
        motion::{self, Playing, Spring},
        over, row, space, text, white,
    },
};
use nook_core::{
    Size, Uuid,
    book::{BookRecord, SHELF},
    fmt,
    gesture::{Phase, SectionSwipe},
    shelf::{ShelfStrip, passing},
};
use std::cell::RefCell;

/// The shelf under the fingers. Places on it keep counting past its ends, so it always travels the way you push it.
#[derive(Default)]
struct Strip {
    strip: ShelfStrip,
    /// How far along it is now.
    at: f64,
    swipe: Option<SectionSwipe>,
    /// The pointer has hold of it.
    held: bool,
    /// How far the fingers are from the book in view, in books, and how many they have gone past.
    drag: f64,
    passed: f64,
    /// How wide a book was when it was last drawn.
    wide: f64,
    going: Option<Playing>,
    /// The one the arrows are on, on the page.
    picked: Option<Uuid>,
}
thread_local! {
    static S: RefCell<Strip> = RefCell::default();
}
fn with<T>(f: impl FnOnce(&mut Strip) -> T) -> T {
    S.with_borrow_mut(f)
}
pub fn rest() {
    with(|s| *s = Strip::default());
}

fn many() -> bool {
    book::look(|s| s.shelf_ids().len() > 1)
}
fn landing(s: &Strip) -> ShelfStrip {
    let way = book::way();
    book::look(|b| s.strip.landing(b.current().map(|r| r.id), &b.shelf_ids(), way))
}

/// Another book is the one to read, or the shelf changed: it glides there from wherever it is.
pub fn slid() {
    let to = with(|s| {
        s.strip = landing(s);
        s.going = None;
        s.strip.position(s.drag)
    });
    let from = with(|s| s.at);
    if from == to || !motion::moves() || !notch().is_open() {
        with(|s| s.at = to);
        return notch().refresh(true);
    }
    let spring = Spring { duration: 0.5, bounce: 0.0 };
    let length = spring.settles().min(0.8);
    let playing = motion::play(length, move |t| {
        with(|s| s.at = if t >= length { to } else { from + spring.value(to - from, 0.0, t) });
        notch().refresh(false);
    });
    with(|s| s.going = Some(playing));
}

// Swiping it.

fn dragged(by: f64) {
    let opened = reader::is_open();
    let by = with(|s| {
        s.going = None;
        s.drag = by / s.wide.max(80.0) + s.passed;
        if opened {
            // The next book has to load first, so it is one at a time.
            s.drag = s.drag.clamp(-1.0, 1.0);
        }
        s.at = s.strip.position(s.drag);
        if opened { 0 } else { passing(s.drag) }
    });
    if by != 0 {
        let at = with(|s| {
            s.passed += by as f64;
            s.drag += by as f64;
            s.at
        });
        book::step(by, true);
        // The book under the fingers is another one now, but nothing has moved.
        with(|s| (s.going, s.at) = (None, at));
    }
    notch().refresh(false);
}
/// `push`: which way it was let go, right being more.
fn let_go(push: f64) {
    let went = with(|s| {
        (s.swipe, s.held, s.drag) = (None, false, 0.0);
        std::mem::take(&mut s.passed) != 0.0
    });
    // Having gone past a book, it rests on whichever is nearest.
    if !went && push != 0.0 && many() { book::step(if push < 0.0 { 1 } else { -1 }, true) } else { slid() }
}
pub fn scrolled(dx: f64, dy: f64, phase: Phase) {
    match phase {
        Phase::Began => {
            with(|s| s.swipe = Some(SectionSwipe::default()));
            scrolled(dx, dy, Phase::Changed);
        }
        Phase::Changed => {
            let far = with(|s| {
                let m = s.swipe.as_mut()?;
                m.go(dx, dy);
                m.horizontal.then_some(m.distance)
            });
            if let Some(d) = far {
                dragged(d);
            }
        }
        Phase::Other => match with(|s| s.swipe) {
            Some(m) if m.horizontal => let_go(if m.step() == 0 { 0.0 } else { m.distance }),
            Some(_) => with(|s| s.swipe = None),
            // A wheel that goes sideways a notch at a time.
            None if dx != 0.0 => book::step(if dx < 0.0 { 1 } else { -1 }, true),
            None => {}
        },
    }
}
/// Taken hold of with the pointer, if it was pulled sideways.
pub fn hold(x: f64, y: f64) -> bool {
    let on = x.abs() > y.abs() && many();
    with(|s| s.held = on);
    on
}
pub fn held() -> bool {
    with(|s| s.held)
}
pub fn pulled(by: f64) {
    dragged(by);
}
pub fn released(by: f64) {
    let_go(if by.abs() > 36.0 { by } else { 0.0 });
}

// On Home.

pub fn tile(size: Size) -> Node {
    let now = book::look(|b| b.current().cloned());
    let round = (size.height * 0.32).min(22.0);
    let label = now.as_ref().map_or_else(|| "Add a book".into(), |r| format!("Read {}", r.title));
    let edge = if size.height < 80.0 || size.width < 80.0 { 9.0 } else { 14.0 };
    let inner = Size::new(size.width - 2.0 * edge, size.height - 2.0 * edge);
    let face = |r: Option<&BookRecord>| words(r, "Reading", inner, size).pad(edge, edge).size(size.width, size.height);
    let (strip, at) = with(|s| {
        s.wide = size.width;
        // Before it has ever moved, it is wherever the book is.
        if s.strip.shown.is_none() {
            s.strip = landing(s);
            s.at = s.strip.position(0.0);
        }
        (s.strip, s.at)
    });
    let ids = book::look(|b| b.shelf_ids());
    let inside = if many() && motion::moves() && strip.shown.is_some_and(|id| ids.contains(&id)) {
        let slots = ShelfStrip::window(at).filter(|i| (*i as f64 - at).abs() < 1.0);
        let one = |i: i64| {
            let r = strip.id_at(i, &ids).and_then(|id| book::look(|b| b.record(id).cloned()));
            let n = face(r.as_ref()).at(Align::Start, Align::Start);
            n.shift((i as f64 - at) * size.width, 0.0).key(format!("book {i}"))
        };
        slots.map(one).collect()
    } else {
        vec![face(now.as_ref()).key(now.as_ref().map_or_else(String::new, |r| r.id.to_string()))]
    };
    let n = over(inside).size(size.width, size.height).well(round, false).clip().hot(white(well_light() + 0.07));
    let n = n.press(0.97, || notch().activate("book", false)).menu(book::menu).label(label);
    if many() { n.grab(Grab::Swipe("book")).help("Swipe sideways for another book") } else { n }
}

/// A book as its title and how far in you are, in `room`. `size` is that of the tile it is on.
fn words(r: Option<&BookRecord>, label: &str, room: Size, size: Size) -> Node {
    let part = r.map(percent).unwrap_or_default();
    let progress = r.map_or(0.0, BookRecord::progress);
    let title = r.map_or("Add a PDF", |r| r.title.as_str()).to_owned();
    if size.width < 80.0 {
        let mut all = vec![icon(if r.is_some() { "book.closed.fill" } else { "plus" }, 15.0, Weight::Medium)];
        if r.is_some() {
            all.push(text(part, 11.0, Weight::Semibold).digits());
        }
        return over(vec![col(1.0, all).align(Align::Middle)]);
    }
    if size.height < 130.0 {
        let short = size.height < 80.0;
        let mut head = vec![text(title, 13.0, Weight::Semibold).lines(if short { 1 } else { 2 }).grow()];
        if r.is_some() {
            head.push(text(part, 13.0, Weight::Semibold).digits().firm());
        }
        let mut all = vec![row(8.0, head).w(room.width)];
        if r.is_some() {
            all.push(level_lines(progress, 15, room.width, if short { 12.0 } else { 22.0 }));
        }
        return over(vec![col(3.0, all).at(Align::Start, Align::Middle)]);
    }
    let narrow = size.width < 130.0;
    let mut all = vec![
        text(if r.is_some() { label } else { "Book" }, 11.0, Weight::Semibold).ink(QUIET),
        text(title, if narrow { 14.0 } else { 17.0 }, Weight::Semibold).lines(3).w(room.width).key("title"),
        space(6.0),
    ];
    if let Some(r) = r {
        let mut far = vec![lettered(part, if narrow { 25.0 } else { 32.0 }, "notch.numbers").digits().firm()];
        if let Some(left) = r.time_left().filter(|_| !narrow) {
            far.push(text(format!("{} left", fmt::short(left)), 11.0, Weight::Medium).ink(QUIET));
        }
        all.push(row(6.0, far).align(Align::Base).w(room.width).key("far"));
        all.push(level_lines(progress, 15, room.width, 30.0));
    } else {
        all.push(icon("plus", 22.0, Weight::Medium));
    }
    col(4.0, all).size(room.width, room.height)
}

// The page: up to six, three in a row.

const WIDE: f64 = 158.0;
const TALL: f64 = 146.0;
const GAP: f64 = 10.0;

pub fn page() -> Node {
    let (books, now) = (book::shelf(), book::look(|b| b.current().map(|r| r.id)));
    let picked = with(|s| s.picked);
    let size = Size::new(WIDE, TALL);
    let inner = Size::new(WIDE - 28.0, TALL - 28.0);
    let one = |r: Option<&BookRecord>, label: &str, lit: bool| {
        words(r, label, inner, size).pad(14.0, 14.0).size(WIDE, TALL).well(20.0, lit).hot(white(well_light() + 0.07))
    };
    let mut all: Vec<Node> = books
        .iter()
        .map(|r| {
            let (id, here) = (r.id, now == Some(r.id));
            let n = one(Some(r), if here { "Reading now" } else { "Book" }, picked == Some(id));
            n.press(0.96, move || read(id))
                .menu(move || {
                    vec![
                        line("Read", "", move || read(id)),
                        line("Remove from this list", "", move || book::set_shelved(id, false)),
                    ]
                })
                .label(format!("Read {}, {} percent read", r.title, (r.progress() * 100.0).round()))
                .chosen(picked == Some(id))
                .key(id)
        })
        .collect();
    if books.len() < SHELF {
        let add = one(None, "", false).press(0.96, || {
            notch().hide(true);
            book::choose(None);
        });
        all.push(add.label("Add a PDF").key("add"));
    }
    let down = all.len().div_ceil(3) as f64;
    let place = |(i, n): (usize, Node)| {
        n.at(Align::Start, Align::Start).shift((i % 3) as f64 * (WIDE + GAP), (i / 3) as f64 * (TALL + GAP))
    };
    let all = all.into_iter().enumerate().map(place).collect();
    over(all).size(3.0 * WIDE + 2.0 * GAP, down * TALL + (down - 1.0) * GAP)
}
fn read(id: Uuid) {
    let from = notch().anchor();
    notch().hide(true);
    if book::look(|b| b.current().map(|r| r.id)) == Some(id) {
        book::open_current(from, true, false);
    } else {
        book::read(id);
    }
}
pub fn choose(by: i32) {
    let ids = book::look(|b| b.shelf_ids());
    if ids.is_empty() {
        return;
    }
    let before = with(|s| s.picked);
    let now = before.or(book::look(|b| b.current().map(|r| r.id)));
    let at = now.and_then(|id| ids.iter().position(|i| *i == id)).unwrap_or(0) as i32;
    // The first press shows where you are.
    let to = (at + if before.is_some() { by } else { 0 }).clamp(0, ids.len() as i32 - 1);
    with(|s| s.picked = Some(ids[to as usize]));
    app::tick(false);
    notch().refresh(true);
}
pub fn enter() -> bool {
    let id = with(|s| s.picked);
    id.inspect(|id| read(*id)).is_some()
}
