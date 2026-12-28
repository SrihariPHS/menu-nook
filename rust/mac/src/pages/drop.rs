//! Files dragged onto the notch or the island: where they can go, and what happens when they are let go of.

use super::parts::Well;
use crate::{
    app,
    notch::notch,
    prefs,
    tools::tray,
    ui::{Align, Kind, Node, QUIET, Weight, col, icon, over, row, text, white},
};
use objc2::{rc::Retained, runtime::ProtocolObject};
use objc2_app_kit::{NSDragOperation, NSDraggingInfo, NSPasteboardTypeFileURL, NSScreen, NSView};
use objc2_foundation::{NSArray, NSString};
use std::cell::RefCell;

const WIDE: f64 = 572.0;
const TALL: f64 = 136.0;
const GAP: f64 = 10.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Spot {
    Tray,
    AirDrop,
}
impl Spot {
    /// The likeliest is the largest, under your hand.
    const EACH: [(Spot, f64, &str, &str, &str); 2] = [
        (Spot::Tray, WIDE - GAP - 180.0, "tray.and.arrow.down.fill", "Keep it", "Save it in the tray"),
        (Spot::AirDrop, 180.0, "dot.radiowaves.left.and.right", "AirDrop", "Send to a nearby device"),
    ];
}

#[derive(Default)]
struct Drag {
    /// The page it came over, and whether the notch was open.
    before: Option<(String, bool)>,
    /// Which drag this is, so what it holds is read once.
    number: isize,
    files: Vec<String>,
    spot: Option<Spot>,
}
thread_local! {
    static D: RefCell<Drag> = RefCell::default();
}

/// Something is being held over the notch, so it stays.
pub fn going() -> bool {
    D.with_borrow(|d| d.before.is_some())
}
pub fn rest() {
    D.take();
}

pub fn page() -> Node {
    let on = D.with_borrow(|d| d.spot);
    let each = Spot::EACH.map(|(spot, wide, symbol, title, detail)| {
        let here = on == Some(spot);
        let mark = over(vec![icon(symbol, if wide > 200.0 { 34.0 } else { 24.0 }, Weight::Medium)]);
        let mark = mark.h(40.0).opacity(if here { 1.0 } else { 0.8 });
        let inside = vec![mark, text(title, 14.0, Weight::Semibold), text(detail, 11.0, Weight::Medium).ink(QUIET)];
        let edge = white(if here { 0.8 } else { 0.0 });
        let line = Node::new(Kind::Dashes(16.0, edge)).size(wide - 8.0, TALL - 8.0);
        let words = col(9.0, inside).align(Align::Middle);
        over(vec![words, line]).size(wide, TALL).well(20.0, here).label(title).key(title)
    });
    row(GAP, each.into()).size(WIDE, TALL)
}

fn spot(across: Option<f64>) -> Spot {
    let Some(x) = across else { return Spot::Tray };
    if x + WIDE / 2.0 < Spot::EACH[0].1 + GAP { Spot::Tray } else { Spot::AirDrop }
}

/// Files are over the notch or the island. `across`: how far right of its middle, once it is open under them.
pub fn moved(across: Option<f64>, screen: Option<Retained<NSScreen>>) {
    app::soon("drag left", 0.0, || {});
    let n = notch();
    if !going() {
        let open = n.is_open();
        D.with_borrow_mut(|d| d.before = Some((if open { n.page() } else { "home".into() }, open)));
        n.show_drop(screen);
    }
    let now = spot(across);
    let was = D.with_borrow_mut(|d| d.spot.replace(now));
    if was != Some(now) {
        if was.is_some() {
            app::tick(false);
        }
        n.refresh(true);
    }
}
/// Going from the camera into the notch leaves one window for another, so it waits a moment.
pub fn left() {
    app::soon("drag left", 0.22, || {
        let Some((page, open)) = D.take().before else { return };
        if open { notch().back_to(&page) } else { notch().hide(true) }
    });
}
pub fn landed(files: Vec<String>) -> bool {
    app::soon("drag left", 0.0, || {});
    let at = D.take().spot;
    let Some(spot) = at.filter(|_| !files.is_empty()) else {
        notch().hide(true);
        return false;
    };
    app::tick(true);
    match spot {
        Spot::Tray => tray::receive(files),
        Spot::AirDrop => {
            notch().hide(true);
            tray::airdrop(files);
        }
    }
    true
}

// What AppKit says of it.

pub fn accept(v: &NSView) {
    // SAFETY: a constant that lives as long as AppKit.
    v.registerForDraggedTypes(&NSArray::from_slice(&[unsafe { NSPasteboardTypeFileURL }]));
}
fn held(s: &ProtocolObject<dyn NSDraggingInfo>) -> Vec<String> {
    let number = s.draggingSequenceNumber();
    if let Some(f) = D.with_borrow(|d| (d.number == number && !d.files.is_empty()).then(|| d.files.clone())) {
        return f;
    }
    let board = s.draggingPasteboard();
    let secret = NSString::from_str("org.nspasteboard.ConcealedType");
    let files = match board.types() {
        Some(t) if !t.containsObject(&secret) => crate::tools::clipboard::files_on(&board),
        _ => Vec::new(),
    };
    D.with_borrow_mut(|d| (d.number, d.files) = (number, files.clone()));
    files
}
/// Nook only keeps where a file is, so a copy or a link will do. Never take one from something that would move it.
fn operation(s: &ProtocolObject<dyn NSDraggingInfo>) -> NSDragOperation {
    let mask = s.draggingSourceOperationMask();
    [NSDragOperation::Copy, NSDragOperation::Link]
        .into_iter()
        .find(|o| mask.contains(*o))
        .unwrap_or(NSDragOperation::empty())
}
pub fn over_nook(s: &ProtocolObject<dyn NSDraggingInfo>) -> NSDragOperation {
    let op = operation(s);
    if !prefs::bool("float.edgeDrop") || op.is_empty() || held(s).is_empty() {
        return NSDragOperation::empty();
    }
    let window = s.draggingDestinationWindow();
    let p = s.draggingLocation();
    let across = window.as_ref().and_then(|w| notch().across(w, w.convertPointToScreen(p).x));
    moved(across, window.and_then(|w| w.screen()));
    op
}
pub fn dropped(s: &ProtocolObject<dyn NSDraggingInfo>) -> bool {
    let files = held(s);
    landed(files)
}
