//! What is on each page of the notch, and what typing, keys and fingers do there.

pub mod alert;
pub mod book;
pub mod carry;
pub mod clipboard;
pub mod drop;
pub mod find;
pub mod flick;
pub mod home;
pub mod line;
pub mod parts;
pub mod plan;
pub mod pull;
pub mod reader;
pub mod remind;
pub mod sync;
pub mod timer;
pub mod tray;

use crate::ui::{Grab, Node, over};
use nook_core::{Point, gesture::Phase};
use objc2::runtime::ProtocolObject;
use objc2_app_kit::{NSDragOperation, NSDraggingInfo, NSView};

pub fn page(id: &str) -> Node {
    match id {
        "home" => home::page(),
        "all" => find::page(),
        "alert" => alert::page(),
        "timer" => timer::page(),
        "plan" => plan::page(),
        "book" => book::page(),
        "clipboard" => clipboard::page(),
        "tray" => tray::page(),
        "drop" => drop::page(),
        "remind" => remind::page(),
        _ => over(vec![]).size(300.0, 100.0),
    }
}

/// The field that takes the keyboard when a page is opened to type in.
pub fn first_field(id: &str) -> Option<&'static str> {
    match id {
        "all" => Some("find"),
        "timer" => Some("timer"),
        "plan" => Some(plan::first_field()),
        "clipboard" => Some("clipboard"),
        "remind" => Some("remind when"),
        _ => None,
    }
}
pub fn typed(id: &str, words: String, enter: bool) {
    match id {
        "find" if !enter => find::typed(words),
        "timer" => timer::typed(words, enter),
        "clipboard" => clipboard::typed(words, enter),
        _ if id.starts_with("sync ") => sync::typed(id, words, enter),
        _ if id.starts_with("plan ") => plan::typed(id, words, enter),
        _ if id.starts_with("remind ") => remind::typed(id, words, enter),
        _ => {
            if let Some(id) = id.strip_prefix("name ").and_then(|i| i.parse().ok()) {
                crate::tools::timer::rename(id, words);
                if enter {
                    crate::notch::notch().put_down();
                }
            }
        }
    }
}
/// ↑ and ↓. False: the page has nothing to choose from, so its list scrolls.
pub fn step(page: &str, by: i32) -> bool {
    match page {
        "all" => find::step(by),
        "timer" => timer::step(true, by),
        "plan" => plan::step(by),
        "book" => book::choose(by),
        "clipboard" => clipboard::step(by),
        "home" if clipboard::under() => clipboard::roll_by(by),
        "home" if home::has("timer") => timer::step(false, by),
        "tray" => tray::step(by),
        "alert" | "remind" => {}
        _ => return false,
    }
    true
}
pub fn enter(page: &str) -> bool {
    match page {
        "all" => find::enter(),
        "timer" => timer::enter(true),
        "plan" => plan::enter(),
        "book" => book::enter(),
        "clipboard" => clipboard::enter(),
        "home" if clipboard::under() => clipboard::wheel_copy(),
        "home" if home::has("timer") => timer::enter(false),
        "tray" => tray::enter(),
        "alert" => alert::enter(),
        _ => false,
    }
}
/// Seconds until something on the page reads differently by itself.
pub fn next_tick(page: &str) -> Option<f64> {
    let counts = page == "timer" || page == "home" && home::has("timer") || page == "plan" && plan::counts();
    counts.then(timer::next_tick).flatten()
}
/// ⌘ and a letter.
pub fn command(page: &str, letter: &str, empty: bool) -> bool {
    let n = crate::notch::notch();
    match letter {
        "t" if empty || page == "all" => n.activate("task", true),
        "n" if empty || page == "all" => n.activate("note", true),
        _ => return false,
    }
    true
}
/// Any other key, with nothing being typed.
pub fn key(page: &str, code: u16, again: bool) -> bool {
    page == "tray" && tray::key(code, again)
}
/// Esc, on something that asks or tells.
pub fn escaped() {
    crate::tools::alerts::forget();
}

// Fingers.

pub fn scrolled(g: &Grab, dx: f64, dy: f64, phase: Phase) {
    match g {
        Grab::Dial => timer::scrolled(dx, dy, phase),
        Grab::Swipe("tray") => tray::scrolled(if dx == 0.0 { dy } else { dx }, phase),
        Grab::Swipe("book") => book::scrolled(dx, dy, phase),
        Grab::Swipe("clip wheel") => clipboard::scrolled(dy, phase),
        _ => {}
    }
}
/// `by`: how far it has already gone, up being more.
pub fn grabbed(g: &Grab, by: Point) -> bool {
    match g {
        Grab::Dial if !timer::comes_off(by) => timer::hold(),
        Grab::Dial | Grab::Strip(_) => {
            let p = crate::app::pointer();
            return pull::begin(Point::new(p.x - by.x, p.y - by.y));
        }
        // From here on it is macOS that carries it.
        Grab::File(_) | Grab::Clip(_) => {
            carry::begin(g);
            return false;
        }
        Grab::Swipe("book") => return book::hold(by.x, by.y),
        Grab::Swipe(_) | Grab::Window => return false,
    }
    true
}
pub fn grab_moved(_g: &Grab, by: Point, _at: Point) {
    if book::held() {
        return book::pulled(by.x);
    }
    if pull::going() { pull::moved(crate::app::pointer()) } else { timer::drag(by.x) }
}
pub fn grab_ended(_g: &Grab, by: Point) {
    if book::held() {
        return book::released(by.x);
    }
    if pull::going() { pull::end() } else { timer::let_go() }
}
/// Pulling down from the island. True once something has come out of it.
pub fn pulled(from: Point, to: Point) -> bool {
    if from.y - to.y > 6.0 && from.y - to.y > (to.x - from.x).abs() {
        crate::notch::notch().cancel_hover();
        return pull::begin(from);
    }
    false
}
pub fn pull_ended(at: Point) {
    if pull::going() {
        pull::moved(at);
        pull::end();
    }
}

/// A list was scrolled.
pub fn list_moved(id: &str) {
    if id == "clips" {
        clipboard::scrolled_list();
    }
}
/// Another page is showing.
pub fn turned(page: &str) {
    crate::tools::clipboard::watched(page == "clipboard");
    // Resting, it is woken by looking.
    if page == "clipboard" || page == "tray" && crate::prefs::bool("tray.share") {
        crate::tools::sync::resume();
    }
}

// Files from other apps.

pub fn accept_drops(v: &NSView) {
    drop::accept(v);
}
pub fn drag_over(s: &ProtocolObject<dyn NSDraggingInfo>) -> NSDragOperation {
    drop::over_nook(s)
}
pub fn drag_left() {
    drop::left();
}
pub fn dropped(s: &ProtocolObject<dyn NSDraggingInfo>) -> bool {
    drop::dropped(s)
}

// The notch around them.

pub fn opened() {
    crate::apps::refresh();
    clipboard::opened();
}
pub fn closing() {
    timer::rest();
    plan::rest();
    book::rest();
    clipboard::rest();
    tray::rest();
    sync::rest();
    drop::rest();
    pull::cancel();
}
pub fn shut() {
    crate::tools::alerts::forget();
}
/// The window has gone: what was only kept for it can go too.
pub fn rest() {
    crate::apps::rest();
}
