//! What is drawn over a book in the reader: the bar at the top, the pill with where you are, and what it asks or says in
//! the middle.

use crate::{
    prefs,
    reader::{self, Look},
    ui::{
        Align, Design, Grab, Node, Weight, col, field, icon,
        menu::{self, Line, line},
        node::accent,
        over, primary, row, text, white,
    },
};
use nook_core::fmt;
use objc2_app_kit::NSCursor;
use std::rc::Rc;

/// Which part of the reader's board each is.
pub const BAR: usize = 0;
pub const PILL: usize = 1;
pub const MIDDLE: usize = 2;

fn button(symbol: &'static str, help: &str, act: impl Fn() + 'static) -> Node {
    over(vec![icon(symbol, 12.0, Weight::Semibold).ink(primary(1.0))])
        .size(28.0, 28.0)
        .round(14.0)
        .hot(primary(0.1))
        .press(0.88, act)
        .label(help)
        .help(help)
        .firm()
        .key(symbol)
}
fn quiet(words: impl Into<String>, size: f64) -> Node {
    text(words, size, Weight::Medium).ink(primary(0.6))
}

pub fn bar(l: &Look, wide: f64) -> Node {
    let mut out = vec![button("xmark", "Close (Esc)", || reader::close(true, false))];
    if l.finding {
        out.push(field("reader find", "Find in book", l.find.clone(), 12.0).ink(primary(1.0)).key("find"));
        if l.miss {
            out.push(quiet("Not found", 10.0).firm());
        }
        out.push(button("chevron.up", "Previous (⇧⌘G)", || reader::find(true)));
        out.push(button("chevron.down", "Next (⌘G)", || reader::find(false)));
    } else {
        // The name is what you hold the window by.
        let name = vec![
            icon("circle.grid.2x2.fill", 8.0, Weight::Semibold).ink(primary(0.55)),
            text(l.title.clone(), 12.0, Weight::Semibold).ink(primary(1.0)).grow(),
        ];
        let hand = |on: bool| if on { NSCursor::openHandCursor().set() } else { NSCursor::arrowCursor().set() };
        let name = row(6.0, name).pad(6.0, 0.0).h(28.0).grow().grab(Grab::Window).over(hand);
        out.push(name.label(l.title.clone()).help("Drag to move the reader").key("name"));
        out.push(button("magnifyingglass", "Find (⌘F)", reader::start_finding));
    }
    let marked = l.bookmarks.contains(&l.page);
    let (symbol, help) =
        if marked { ("bookmark.fill", "Remove bookmark (⌘D)") } else { ("bookmark", "Bookmark this page (⌘D)") };
    out.push(button(symbol, help, reader::toggle_bookmark));
    let marks = l.bookmarks.clone();
    out.push(button("list.bullet", "Bookmarks", move || menu::pop(bookmarks(&marks))));
    out.push(button("textformat.size", "Page look and layout", || menu::pop(looks())));
    let (symbol, help) = if l.expanded {
        ("arrow.down.right.and.arrow.up.left", "Shrink (⌃⌘F)")
    } else {
        ("arrow.up.left.and.arrow.down.right", "Expand (⌃⌘F)")
    };
    out.push(button(symbol, help, reader::toggle_expanded));
    let (symbol, help, to) = if l.locked {
        ("lock.fill", "Unlock: close on outside click (⌘L)", false)
    } else {
        ("lock.open", "Lock open while you work (⌘L)", true)
    };
    out.push(button(symbol, help, move || reader::set_locked(to)));
    row(2.0, out).pad(4.0, 4.0).size(wide.max(0.0), 36.0)
}

fn bookmarks(marks: &[i64]) -> Vec<Line> {
    let mut out = Vec::new();
    if marks.is_empty() {
        out.push(Line::Off("No bookmarks yet. Press ⌘D on a page.".into(), ""));
    }
    out.extend(marks.iter().map(|p| {
        let p = *p;
        line(format!("Page {}", p + 1), "", move || reader::go_to(p))
    }));
    out.push(Line::Rule);
    out.push(line("Keep selected text in Quotes  ⌘K", "", reader::keep_words));
    out
}
fn looks() -> Vec<Line> {
    let choice = |key: &'static str, all: [(&'static str, &str); 3]| {
        let now = prefs::string(key);
        all.map(|(id, name)| {
            Line::Tick(
                name.into(),
                now == id,
                Rc::new(move || {
                    prefs::set_string(key, id);
                    reader::settings_changed();
                }),
            )
        })
    };
    let mut out = vec![Line::Off("Page".into(), "")];
    out.extend(choice("book.pageLook", [("original", "Original"), ("dark", "Dark"), ("sepia", "Sepia")]));
    out.extend([Line::Rule, Line::Off("Layout".into(), "")]);
    out.extend(choice(
        "book.layout",
        [("continuous", "Continuous"), ("single", "Single page"), ("twoUp", "Two pages")],
    ));
    out.push(Line::Rule);
    out.push(line("Fit to window  ⌘0", "", || reader::zoom(0)));
    out.push(line("Zoom in  ⌘+", "", || reader::zoom(1)));
    out.push(line("Zoom out  ⌘−", "", || reader::zoom(-1)));
    out.push(Line::Off("Pinch or ⌘-scroll to zoom".into(), ""));
    out
}

pub fn pill(l: &Look) -> Node {
    let rounded = |n: Node| n.digits().font(|f| f.design = Design::Rounded).firm();
    let words = |w: String| rounded(text(w, 12.0, Weight::Medium).ink(primary(1.0)));
    let soft = |w: String| rounded(quiet(w, 12.0));
    if l.going {
        let to = field("reader page", "", l.to.clone(), 12.0).ink(primary(1.0)).w(44.0);
        let all = vec![soft("Page".into()), to.key("to"), soft(format!("of {}", l.count))];
        return row(6.0, all).pad(12.0, 2.0).h(32.0);
    }
    let arrow = |symbol, help, by: i64, on: bool| {
        if on && !l.asks {
            return button(symbol, help, move || reader::turn(by));
        }
        over(vec![icon(symbol, 12.0, Weight::Semibold).ink(primary(0.3))]).size(28.0, 28.0).firm().key(symbol)
    };
    let mut out = vec![arrow("chevron.left", "Previous page (⌥←)", -1, l.page > 0)];
    let here = format!("{} of {}", l.page + 1, l.count);
    let place = over(vec![words(here.clone())]).pad(4.0, 0.0).h(28.0).round(8.0).hot(primary(0.1));
    out.push(place.press(0.93, reader::start_going).label(here).help("Go to page (⌥⌘G)").firm().key("page"));
    let dot = || quiet("·", 12.0).firm();
    let part = ((l.page + 1) as f64 / l.count.max(1) as f64 * 100.0).round();
    out.extend([dot().key("dot"), soft(format!("{part}%")).key("part")]);
    if let Some(left) = l.left.filter(|t| *t > 0.0 && prefs::bool("book.showTimeLeft")) {
        out.extend([dot().key("dot 2"), soft(format!("~{} left", fmt::minutes(left))).key("left")]);
    }
    out.push(arrow("chevron.right", "Next page (⌥→)", 1, l.page + 1 < l.count));
    row(6.0, out).pad(4.0, 2.0).h(32.0)
}

/// It needs a password, or some words were just kept.
pub fn middle(l: &Look) -> Option<Node> {
    if l.asks {
        let place = field("reader password", "Password", l.password.clone(), 13.0).secret().ink(primary(1.0));
        let place = row(0.0, vec![place]).pad(9.0, 0.0).size(200.0, 26.0).round(7.0).fill(primary(0.08));
        let title = if l.wrong { "That password doesn’t open it" } else { "This PDF is protected" };
        let unlock = row(0.0, vec![text("Unlock", 13.0, Weight::Semibold).ink(white(1.0))]);
        let unlock = unlock.pad(14.0, 0.0).h(28.0).round(14.0).fill(accent());
        let all = vec![
            icon("lock.doc", 28.0, Weight::Regular).ink(primary(0.6)),
            text(title, 13.0, Weight::Semibold).ink(primary(1.0)),
            place.key("password"),
            unlock.press(0.94, reader::unlock).label("Unlock").firm().key("unlock"),
        ];
        return Some(col(10.0, all).align(Align::Middle).pad(24.0, 24.0));
    }
    l.kept.then(|| {
        let all = vec![
            icon("quote.opening", 13.0, Weight::Semibold).ink(primary(1.0)),
            text("Kept in Quotes", 13.0, Weight::Semibold).ink(primary(1.0)),
        ];
        row(6.0, all).pad(14.0, 8.0)
    })
}
