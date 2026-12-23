//! What is on each page of the notch, and what typing, keys and fingers do there.

pub mod find;
pub mod home;
pub mod parts;

use crate::ui::{Grab, Node, over};
use nook_core::{Point, gesture::Phase};
use objc2::runtime::ProtocolObject;
use objc2_app_kit::{NSDragOperation, NSDraggingInfo, NSEvent, NSView};

pub fn page(id: &str) -> Node {
    match id {
        "home" => home::page(),
        "all" => find::page(),
        _ => over(vec![]).size(300.0, 100.0),
    }
}

/// The field that takes the keyboard when a page is opened to type in.
pub fn first_field(id: &str) -> Option<&'static str> {
    (id == "all").then_some("find")
}
pub fn typed(id: &str, words: String, enter: bool) {
    match id {
        "find" if !enter => find::typed(words),
        _ => {}
    }
}
/// ↑ and ↓. False: the page has nothing to choose from, so its list scrolls.
pub fn step(page: &str, by: i32) -> bool {
    if page == "all" {
        find::step(by);
    }
    page == "all"
}
pub fn enter(page: &str) -> bool {
    page == "all" && find::enter()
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
pub fn escaped() {}

// Fingers.

pub fn scrolled(_g: &Grab, _dx: f64, _dy: f64, _phase: Phase) {}
pub fn grabbed(_g: &Grab, _e: &NSEvent) -> bool {
    false
}
pub fn grab_moved(_g: &Grab, _by: Point, _at: Point) {}
pub fn grab_ended(_g: &Grab, _at: Point) {}
/// Pulling down from the island. True once something has come out of it.
pub fn pulled(_from: Point, _to: Point) -> bool {
    false
}
pub fn pull_ended(_at: Point) {}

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
pub fn closing() {}
pub fn shut() {}
/// The window has gone: what was only kept for it can go too.
pub fn rest() {
    crate::apps::rest();
}
