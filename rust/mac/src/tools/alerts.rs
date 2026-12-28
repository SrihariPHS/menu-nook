//! Getting your attention: a sound, a glow at the screen's edges, and a card in the notch with something to press.

use crate::{
    app,
    notch::{notch, panel, rect},
    prefs,
    ui::{
        Ink,
        canvas::{cg, cgr},
        motion,
    },
};
use nook_core::Rect;
use objc2::{MainThreadOnly, msg_send, rc::Retained};
use objc2_app_kit::{NSBackingStoreType, NSPanel, NSScreen, NSSound, NSView, NSWindowStyleMask};
use objc2_core_graphics::CGPath;
use std::{cell::RefCell, rc::Rc};

pub type Answer = Rc<dyn Fn(&str)>;
#[derive(Clone)]
pub struct Card {
    pub symbol: String,
    pub title: String,
    pub detail: String,
    /// The last is what Return does.
    pub actions: Vec<(&'static str, String)>,
    /// Which kind of thing it is about: green for to-dos, orange for time.
    pub ink: Ink,
    pub act: Answer,
    /// When it arrived, so a Return meant for something else doesn't answer it.
    pub at: f64,
    /// What to call it by to take it back, for one that goes by itself.
    pub tag: &'static str,
}

thread_local! {
    static WAITING: RefCell<Vec<Card>> = RefCell::default();
    static BEFORE: RefCell<Option<String>> = RefCell::default();
}

pub fn waiting() -> Vec<Card> {
    WAITING.with_borrow(Clone::clone)
}

pub const GREEN: Ink = Ink(0.19, 0.82, 0.35, 1.0);

pub fn card(
    symbol: &str,
    title: &str,
    detail: &str,
    actions: Vec<(&'static str, String)>,
    act: impl Fn(&str) + 'static,
) {
    show(Card {
        symbol: symbol.into(),
        title: title.into(),
        detail: detail.into(),
        actions,
        ink: crate::ui::ORANGE,
        act: Rc::new(act),
        at: motion::now(),
        tag: "",
    });
}
pub fn show(c: Card) {
    app::announce(&format!("{}, {}", c.title, c.detail));
    WAITING.with_borrow_mut(|w| w.push(c));
    let n = notch();
    if n.is_open() && n.page() == "alert" {
        return n.refresh(true);
    }
    let before = n.is_open().then(|| n.page());
    BEFORE.with_borrow_mut(|b| *b = before);
    n.interrupt("alert");
}
/// Answered before it acts: what it does may open a page of its own.
pub fn answer(id: &str) {
    let first = WAITING.with_borrow_mut(|w| (!w.is_empty()).then(|| w.remove(0)));
    let Some(c) = first else { return };
    if WAITING.with_borrow(|w| !w.is_empty()) {
        notch().refresh(true);
    } else if let Some(b) = BEFORE.take() {
        notch().resume(&b);
    } else {
        notch().hide(true);
    }
    (c.act)(id);
}
/// Takes back the ones called this, answered or not.
pub fn clear(tag: &str) {
    let shows = WAITING.with_borrow(|w| w.first().is_some_and(|c| c.tag == tag));
    WAITING.with_borrow_mut(|w| w.retain(|c| c.tag != tag));
    if !shows {
        return;
    }
    if WAITING.with_borrow(|w| !w.is_empty()) {
        notch().refresh(true);
    } else if let Some(b) = BEFORE.take() {
        notch().resume(&b);
    } else {
        notch().hide(true);
    }
}
/// Put away without an answer.
pub fn forget() {
    WAITING.with_borrow_mut(Vec::clear);
    BEFORE.take();
}

pub fn sound() {
    if cfg!(feature = "check") {
        return;
    }
    let name = objc2_foundation::NSString::from_str(&prefs::string("timer.soundName"));
    if let Some(s) = NSSound::soundNamed(&name) {
        s.play();
    }
}

pub fn accent(key: &str) -> Ink {
    match prefs::string(key).as_str() {
        "purple" => Ink(0.75, 0.35, 0.95, 1.0),
        "pink" => Ink(1.0, 0.22, 0.37, 1.0),
        "red" => Ink(1.0, 0.27, 0.23, 1.0),
        "orange" => Ink(1.0, 0.62, 0.04, 1.0),
        "yellow" => Ink(1.0, 0.84, 0.04, 1.0),
        "green" => GREEN,
        "graphite" => Ink(0.6, 0.6, 0.62, 1.0),
        _ => Ink(0.04, 0.52, 1.0, 1.0),
    }
}

/// Three soft pulses round the edge of every screen, all of it played by Core Animation.
pub fn glow(ink: Ink) {
    const LENGTH: f64 = 2.6;
    let mtm = app::mtm();
    let windows: Vec<Retained<NSPanel>> = NSScreen::screens(mtm)
        .iter()
        .map(|s| {
            let f = rect(s.frame());
            let w = overlay(f, 1000);
            let v = NSView::new(mtm);
            v.setWantsLayer(true);
            v.setFrame(cgr(Rect::new(0.0, 0.0, f.width, f.height)));
            let edge = objc2_quartz_core::CAShapeLayer::new();
            // SAFETY: no transform is given, which means none.
            let path = unsafe {
                CGPath::with_rounded_rect(cgr(Rect::new(0.0, 0.0, f.width, f.height)), 14.0, 14.0, std::ptr::null())
            };
            edge.setPath(Some(&path));
            edge.setFillColor(None);
            edge.setStrokeColor(Some(&cg(ink)));
            edge.setLineWidth(5.0);
            edge.setShadowColor(Some(&cg(ink)));
            edge.setShadowOpacity(1.0);
            edge.setShadowRadius(14.0);
            edge.setShadowOffset(objc2_core_foundation::CGSize::ZERO);
            edge.setOpacity(0.0);
            motion::pulse(&edge, &[0.0, 0.95, 0.25, 0.95, 0.25, 0.95, 0.0], &[0.0, 0.3, 0.7, 1.05, 1.45, 1.8, LENGTH]);
            if let Some(l) = v.layer() {
                l.addSublayer(&edge);
            }
            w.setContentView(Some(&v));
            w.orderFrontRegardless();
            w
        })
        .collect();
    app::after(LENGTH + 0.1, move || windows.iter().for_each(|w| w.orderOut(None)));
}

/// A clear window over everything that clicks go straight through.
pub fn overlay(r: Rect, level: isize) -> Retained<NSPanel> {
    let mask = NSWindowStyleMask::Borderless | NSWindowStyleMask::NonactivatingPanel;
    // SAFETY: NSPanel's own designated initialiser.
    let w: Retained<NSPanel> = unsafe {
        msg_send![NSPanel::alloc(app::mtm()), initWithContentRect: cgr(r), styleMask: mask, backing: NSBackingStoreType::Buffered, defer: false]
    };
    panel::bare(&w);
    w.setLevel(level);
    w.setIgnoresMouseEvents(true);
    w
}
