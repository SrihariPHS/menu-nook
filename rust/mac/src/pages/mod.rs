//! What is on each page of the notch, and what typing, keys and fingers do there.

pub mod alert;
pub mod find;
pub mod home;
pub mod line;
pub mod parts;
pub mod pull;
pub mod timer;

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
        _ => over(vec![]).size(300.0, 100.0),
    }
}

/// The field that takes the keyboard when a page is opened to type in.
pub fn first_field(id: &str) -> Option<&'static str> {
    match id {
        "all" => Some("find"),
        "timer" => Some("timer"),
        _ => None,
    }
}
pub fn typed(id: &str, words: String, enter: bool) {
    match id {
        "find" if !enter => find::typed(words),
        "timer" => timer::typed(words, enter),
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
        "home" if home::has("timer") => timer::step(false, by),
        "alert" => {}
        _ => return false,
    }
    true
}
pub fn enter(page: &str) -> bool {
    match page {
        "all" => find::enter(),
        "timer" => timer::enter(true),
        "home" if home::has("timer") => timer::enter(false),
        "alert" => alert::enter(),
        _ => false,
    }
}
/// Seconds until something on the page reads differently by itself.
pub fn next_tick(page: &str) -> Option<f64> {
    (page == "timer" || page == "home" && home::has("timer")).then(timer::next_tick).flatten()
}
/// ⌘ and a letter.
pub fn command(_page: &str, _letter: &str, _empty: bool) -> bool {
    false
}
/// Any other key, with nothing being typed.
pub fn key(_page: &str, _code: u16, _again: bool) -> bool {
    false
}
/// Esc, on something that asks or tells.
pub fn escaped() {
    crate::tools::alerts::forget();
}

// Fingers.

pub fn scrolled(g: &Grab, dx: f64, dy: f64, phase: Phase) {
    if *g == Grab::Dial {
        timer::scrolled(dx, dy, phase);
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
        _ => return false,
    }
    true
}
pub fn grab_moved(_g: &Grab, by: Point, _at: Point) {
    if pull::going() { pull::moved(crate::app::pointer()) } else { timer::drag(by.x) }
}
pub fn grab_ended(_g: &Grab, _at: Point) {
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

// Files from other apps.

pub fn accept_drops(_v: &NSView) {}
pub fn drag_over(_s: &ProtocolObject<dyn NSDraggingInfo>) -> NSDragOperation {
    NSDragOperation::empty()
}
pub fn drag_left() {}
pub fn dropped(_s: &ProtocolObject<dyn NSDraggingInfo>) -> bool {
    false
}

// The notch around them.

pub fn opened() {
    crate::apps::refresh();
}
pub fn closing() {
    timer::rest();
    pull::cancel();
}
pub fn shut() {
    crate::tools::alerts::forget();
}
/// The window has gone: what was only kept for it can go too.
pub fn rest() {
    crate::apps::rest();
}
