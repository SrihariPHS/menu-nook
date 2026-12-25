//! The notch: when it opens and closes, what page it is on, and what keys, clicks and fingers do to it. How it looks while
//! it moves is `stage`; what is on a page is `pages`.

pub mod hotkeys;
pub mod island;
pub mod panel;
pub mod pill;
mod shape;
pub mod stage;
pub mod strip;

use crate::{
    app::{self, after},
    pages, prefs,
    ui::{
        Canvas,
        canvas::cgr,
        motion,
        node::{Act, Grab},
    },
};
use nook_core::{
    Point, Rect, Size,
    gesture::{self, Arrival, Direction, NotchSwipe, Phase, Scroll, SectionSwipe},
    layout,
};
use objc2::{
    MainThreadMarker,
    rc::Retained,
    runtime::{AnyObject, ProtocolObject},
};
use objc2_app_kit::{
    NSDragOperation, NSDraggingInfo, NSDraggingItem, NSEvent, NSEventMask, NSEventModifierFlags, NSEventPhase, NSImage,
    NSScreen, NSTextView, NSView, NSWindow,
};
use panel::{Panel, held};
use stage::{Form, Part, Stage};
use std::cell::{Cell, OnceCell, RefCell};

pub struct State {
    pub page: String,
    pub open: bool,
    pub size: Size,
    pub rest: Size,
    pub lean: f64,
    pub strip: f64,
    pub floating: bool,
    pub rest_sag: f64,
    pub scale: f64,
    /// Stays open whatever you do elsewhere.
    pub pinned: bool,
    /// You have clicked inside, so the pointer may go further before it closes.
    pub held: bool,
    pub numbers: bool,
    pub query: String,
    pub failed: Option<String>,
    /// The page a line was begun on, to go back to.
    pub origin: Option<String>,
    /// Which result the arrows are on.
    pub picked: Option<String>,
    pub notice: Option<(String, &'static str)>,
    pub restore: Option<Act>,
    lapsed: Option<Act>,
    pub sliding: Option<strip::Slide>,
}

/// What the button went down on.
struct Down {
    part: Part,
    path: Vec<String>,
    act: Option<Act>,
    grab: Option<Grab>,
    from: Point,
    inside: bool,
    /// The grab has begun, so letting go isn't a click.
    grabbed: bool,
}

#[derive(Default)]
struct Fingers {
    swipe: Option<SectionSwipe>,
    upward: NotchSwipe,
    momentum: bool,
    list: Option<&'static str>,
    grab: Option<Grab>,
}

pub struct Notch {
    mtm: MainThreadMarker,
    pub state: RefCell<State>,
    stage: RefCell<Option<Stage>>,
    panel: RefCell<Option<Retained<Panel>>>,
    home: RefCell<Option<Retained<NSScreen>>>,
    /// Where a question was asked from.
    asked: RefCell<Option<String>>,
    screens: RefCell<Vec<(Rect, f64, Option<Rect>)>>,
    pub islands: RefCell<Vec<island::Island>>,
    token: Cell<u64>,
    pending: Cell<u64>,
    retire: Cell<u64>,
    notice: Cell<u64>,
    drawing: Cell<bool>,
    animated: Cell<bool>,
    direction: Cell<f64>,
    dwell: Cell<Option<(f64, Option<Arrival>)>>,
    blocked: Cell<Option<Rect>>,
    lingering: Cell<Option<(Rect, f64)>>,
    turned: Cell<Option<Point>>,
    down: RefCell<Option<Down>>,
    fingers: RefCell<Fingers>,
    clicks: RefCell<Vec<Retained<AnyObject>>>,
    following: RefCell<Vec<Retained<AnyObject>>>,
    away: Cell<bool>,
    own_menu: Cell<bool>,
    last: RefCell<Option<String>>,
    /// Where the pointer lay at the last key press.
    lying: Cell<Option<Point>>,
}

thread_local! {
    static NOTCH: OnceCell<&'static Notch> = const { OnceCell::new() };
}

/// There is one, for as long as Nook runs. Only the main thread can reach it.
pub fn notch() -> &'static Notch {
    NOTCH.with(|n| *n.get_or_init(|| Box::leak(Box::new(Notch::new()))))
}

/// What fields tell: which one, its words, and whether Return was pressed.
fn typed(id: &'static str, words: String, enter: bool) {
    notch().lying.set(Some(app::pointer()));
    pages::typed(id, words, enter);
}

pub fn rect(r: objc2_core_foundation::CGRect) -> Rect {
    Rect::new(r.origin.x, r.origin.y, r.size.width, r.size.height)
}

/// These say one thing and go; they take no typing and no page beside them.
const QUIET: [&str; 3] = ["alert", "remind", "drop"];

pub fn cutout(s: &NSScreen) -> Option<Rect> {
    let (f, v) = (rect(s.frame()), rect(s.visibleFrame()));
    let side = |r: objc2_core_foundation::CGRect| Some(rect(r)).filter(|r| !r.is_empty());
    let top = layout::depth(s.safeAreaInsets().top, f.max_y() - v.max_y());
    layout::cutout(f, side(s.auxiliaryTopLeftArea()), side(s.auxiliaryTopRightArea()), top)
}

/// Whether another app has a menu down. Whoever is using the Mac during a check has nothing to do with it.
fn menu_is_open() -> bool {
    !cfg!(feature = "check") && app::windows_at(101)
}

impl Notch {
    fn new() -> Self {
        let mtm = app::mtm();
        Self {
            mtm,
            state: RefCell::new(State {
                page: "home".into(),
                open: false,
                size: Size::new(780.0, 232.0),
                rest: Size::new(180.0, 32.0),
                lean: 0.0,
                strip: 32.0,
                floating: false,
                rest_sag: 0.0,
                scale: 1.0,
                pinned: false,
                held: false,
                numbers: false,
                query: String::new(),
                failed: None,
                origin: None,
                picked: None,
                notice: None,
                restore: None,
                lapsed: None,
                sliding: None,
            }),
            stage: RefCell::default(),
            panel: RefCell::default(),
            home: RefCell::default(),
            asked: RefCell::default(),
            screens: RefCell::default(),
            islands: RefCell::default(),
            token: Cell::default(),
            pending: Cell::default(),
            retire: Cell::default(),
            notice: Cell::default(),
            drawing: Cell::default(),
            animated: Cell::default(),
            direction: Cell::new(1.0),
            dwell: Cell::default(),
            blocked: Cell::default(),
            lingering: Cell::default(),
            turned: Cell::default(),
            down: RefCell::default(),
            fingers: RefCell::default(),
            clicks: RefCell::default(),
            following: RefCell::default(),
            away: Cell::default(),
            own_menu: Cell::default(),
            last: RefCell::default(),
            lying: Cell::default(),
        }
    }
    /// For a list that Return picks from: the pointer chooses a row by moving to it. One that turns up under a pointer left
    /// lying there while you type is not a choice.
    pub fn pointer_chose(&self) -> bool {
        self.lying.get() != Some(app::pointer())
    }

    pub fn is_open(&self) -> bool {
        self.state.borrow().open
    }
    pub fn page(&self) -> String {
        self.state.borrow().page.clone()
    }
    fn on(&self, page: &str) -> bool {
        self.state.borrow().page == page
    }
    fn quiet(&self) -> bool {
        QUIET.contains(&self.state.borrow().page.as_str())
    }
    fn panel(&self) -> Option<Retained<Panel>> {
        self.panel.borrow().clone()
    }
    fn is_key(&self) -> bool {
        self.panel().is_some_and(|p| p.isKeyWindow())
    }
    /// The field with the caret in it.
    fn field(&self) -> Option<Retained<NSTextView>> {
        self.panel()?.firstResponder()?.downcast::<NSTextView>().ok()
    }

    // Drawing.

    /// Something changed. Drawn once for all of what changes in this turn of the loop.
    pub fn refresh(&self, animated: bool) {
        self.animated.set(self.animated.get() || animated);
        if !self.drawing.replace(true) {
            after(0.0, || notch().draw_waiting());
        }
    }
    fn draw_waiting(&self) {
        if self.drawing.replace(false) {
            let animated = self.animated.replace(false);
            if self.is_open() {
                self.draw(animated);
            }
        }
    }

    /// The page as it now is, in the hood sized to fit it.
    fn draw(&self, animated: bool) {
        self.drawing.set(false);
        self.animated.set(false);
        let Some(dots) = self.panel().map(|p| p.backingScaleFactor()) else { return };
        // What is on the page reads tools and settings, so it is made before anything here is held.
        let (id, scale, strip) = {
            let s = self.state.borrow();
            (s.page.clone(), s.scale, s.strip)
        };
        let page = pages::page(&id);
        let natural = page.measure(f64::INFINITY);
        let size = Size::new(natural.width * scale, natural.height * scale);
        let told = {
            let mut stage = self.stage.borrow_mut();
            let Some(st) = stage.as_mut() else { return };
            let turned = st.shown != id;
            st.turn(&id, self.direction.get(), animated && turned, dots);
            let room = st.host.bounds().size;
            let hood = Size::new(
                (size.width + 40.0).min(room.width - 60.0),
                (size.height + strip + 26.0).min(room.height - strip::dock_height() * scale - 70.0),
            );
            let resized = {
                let mut s = self.state.borrow_mut();
                std::mem::replace(&mut s.size, hood) != hood
            };
            let s = self.state.borrow();
            let at = |w: f64, y: f64| Point::new(((room.width - w) / 2.0).round(), y);
            let mut told = Vec::new();
            if let Some(c) = st.page() {
                c.show(page, at(size.width, strip + 6.0), scale, animated && !turned);
                told.extend(c.look_again());
            }
            st.lead.show(strip::lead(&s), Point::default(), 1.0, animated);
            st.tail.show(strip::tail(&s), Point::default(), 1.0, animated);
            let dock = strip::dock(&s);
            let wide = dock.measure(f64::INFINITY);
            // What is held follows the hand; the rest glide out of its way.
            st.dock.show(dock, at(wide.width * scale, 0.0), scale, animated);
            told.extend(st.dock.look_again());
            let (open, dock_shows) = (st.form.open, !QUIET.contains(&id.as_str()));
            let form = Form { open, dock: wide, dock_shows, ..form(&s) };
            if resized || form != st.form {
                let glides = animated && st.form.open && resized;
                st.flow(form, glides.then(|| motion::tuned(0.46, 0.06)));
            }
            told
        };
        for (act, on) in told {
            act(on);
        }
        self.listen_here();
        self.count_down();
    }
    /// What counts down on this page is drawn again when its next second comes, for as long as it can be seen.
    fn count_down(&self) {
        if let Some(wait) = pages::next_tick(&self.page()).filter(|_| self.is_open()) {
            app::soon("seconds", wait, || {
                if notch().is_open() {
                    notch().refresh(false);
                }
            });
        }
    }

    /// These lists start from their top the next time, whichever page they are on.
    pub fn rewind(&self, list: &'static str) {
        if let Some(s) = self.stage.borrow_mut().as_mut() {
            s.rewind(list);
        }
    }

    pub fn settled(&self, id: u64) {
        if let Some(s) = self.stage.borrow_mut().as_mut() {
            s.settled(id);
        }
    }
    pub fn showing(&self, v: &NSView) -> bool {
        self.stage.borrow().as_ref().and_then(Stage::page_ref).is_some_and(|c| std::ptr::eq::<NSView>(&**c.view, v))
    }
    /// With whichever part of the notch is asked for.
    pub fn with<T>(&self, part: Part, f: impl FnOnce(&mut Canvas) -> T) -> Option<T> {
        self.stage.borrow_mut().as_mut().and_then(|s| s.canvas(part)).map(f)
    }
    pub fn focus(&self, field: &str) {
        self.with(Part::Page, |c| c.focus(field));
    }

    // Where things are, on the screen.

    /// Where something that opens in a window of its own comes from: under the open notch, or the island.
    pub fn anchor(&self) -> Option<Rect> {
        if self.is_open() {
            let (r, strip) = (self.hood_rect()?, self.state.borrow().strip);
            return Some(Rect::new(r.mid_x() - 23.0, r.max_y() - strip - 40.0, 46.0, 40.0));
        }
        let main = NSScreen::mainScreen(self.mtm)?;
        let islands = self.islands.borrow();
        islands.iter().find(|i| i.is_on(&main)).or(islands.first()).map(|i| i.target())
    }

    fn hood_rect(&self) -> Option<Rect> {
        let f = rect(self.panel()?.frame());
        let s = self.state.borrow();
        let size = if s.open { s.size } else { s.rest };
        Some(Rect::new(f.mid_x() - size.width / 2.0, f.max_y() - size.height, size.width, size.height))
    }
    /// Where the pointer counts as being in the notch.
    fn hot_rect(&self) -> Option<Rect> {
        let r = self.hood_rect()?;
        let s = self.state.borrow();
        if !s.open {
            return Some(r);
        }
        let dock = stage::DOCK_GAP + strip::dock_height() * s.scale;
        let wide = self.stage.borrow().as_ref().map_or(0.0, |s| s.form.dock.width) * s.scale;
        let w = r.width.max(wide);
        Some(Rect::new(r.mid_x() - w / 2.0, r.y - dock, w, r.height + dock).inset(-10.0, -8.0))
    }
    fn listen_here(&self) {
        let hot = self.is_open().then(|| self.hot_rect()).flatten();
        let (Some(panel), stage) = (self.panel(), self.stage.borrow()) else { return };
        if let Some(s) = stage.as_ref() {
            let here = hot.map(|r| rect(s.host.convertRect_fromView(panel.convertRectFromScreen(cgr(r)), None)));
            s.host.listen(here);
        }
    }
    pub fn pointer_in(&self) -> bool {
        layout::hover_hit(app::pointer(), self.hot_rect())
    }

    // The pointer.

    pub fn cancel_hover(&self) {
        self.pending.set(self.pending.get() + 1);
        self.dwell.set(None);
    }
    /// One thing waits at a time: whatever asks next takes its place.
    fn later(&self, delay: f64, act: impl FnOnce() + 'static) {
        let id = self.pending.get() + 1;
        self.pending.set(id);
        after(delay, move || {
            if notch().pending.get() == id {
                act();
            }
        });
    }
    fn hover_blocked(&self, p: Point) -> bool {
        if layout::hover_hit(p, self.blocked.get()) {
            return true;
        }
        self.blocked.set(None);
        false
    }

    /// The pointer is on the island, or the camera.
    pub fn entered(&self, screen: &Retained<NSScreen>, target: Rect, motion: Option<(f64, f64)>) {
        if prefs::string("notch.open") != "hover" || app::buttons() != 0 {
            return;
        }
        if self.is_open() {
            if self.home.borrow().as_ref() == Some(screen) {
                self.cancel_hover();
            }
            return;
        }
        let p = app::pointer();
        if !layout::hover_hit(p, Some(target)) || self.hover_blocked(p) {
            return;
        }
        let now = motion::now();
        let arrival = motion.and_then(|(x, y)| gesture::arrival(x, y));
        let mut elapsed = 0.0;
        if let Some((start, was)) = self.dwell.get() {
            // Arriving says nothing of which way it came. The first move after can, counted from when it arrived.
            elapsed = now - start;
            if was.is_some() || arrival.is_none() || elapsed > 0.045 {
                return;
            }
            self.dwell.set(Some((start, arrival)));
        } else {
            self.warm(screen);
        }
        let start = now - elapsed;
        let screen = screen.clone();
        let wait = gesture::hover_delay(prefs::double("notch.hoverDelay"), arrival) - elapsed;
        self.later(wait.max(0.0), move || {
            let n = notch();
            n.dwell.set(None);
            let p = app::pointer();
            if layout::hover_hit(p, Some(target)) && !n.hover_blocked(p) && app::buttons() == 0 && !menu_is_open() {
                n.show(Some(screen), false, false, None);
            }
        });
        self.dwell.set(Some((start, arrival)));
    }

    pub fn left_island(&self) {
        self.hover_blocked(app::pointer());
        self.cancel_hover();
        if self.is_open() {
            self.left();
        }
    }
    /// The pointer left the open notch.
    pub fn left(&self) {
        self.cancel_hover();
        if !self.is_open() {
            return;
        }
        self.arm_arrows();
        if self.state.borrow().pinned {
            return;
        }
        // Not far enough yet: watch until it is, or it comes back.
        if self.strayed() { self.later(patience(), || notch().hide_if_outside(false)) } else { self.follow() }
    }
    pub fn inside(&self) {
        self.lingering.set(None);
        self.unfollow();
        self.cancel_hover();
        self.arm_arrows();
    }

    fn reach(&self) -> f64 {
        let set = prefs::double("notch.leaveDistance").clamp(0.0, 300.0);
        if self.state.borrow().held { set.max(60.0) } else { set }
    }
    fn strayed(&self) -> bool {
        let (p, r) = (app::pointer(), self.reach());
        !layout::hover_hit(p, self.hot_rect().map(|h| h.inset(-r, -r))) && !self.still_in(p)
    }
    /// The page got smaller under a pointer that was in it: where it was still counts, for a while.
    fn still_in(&self, p: Point) -> bool {
        let Some((r, since)) = self.lingering.get() else { return false };
        let reach = self.reach();
        if !(motion::now() - since > 0.8 && layout::hover_hit(p, self.hot_rect()))
            && layout::hover_hit(p, Some(r.inset(-reach, -reach)))
        {
            return true;
        }
        self.lingering.set(None);
        false
    }
    fn follow(&self) {
        if !self.following.borrow().is_empty() {
            return;
        }
        self.away.set(false);
        fn look() {
            let n = notch();
            if n.is_open() && n.strayed() != n.away.get() {
                n.away.set(!n.away.get());
                if n.away.get() { n.later(patience(), || notch().hide_if_outside(false)) } else { n.cancel_hover() }
            }
        }
        *self.following.borrow_mut() = app::watch(NSEventMask::MouseMoved, |_, _| look());
    }
    fn unfollow(&self) {
        let gone = self.following.take();
        app::unwatch(gone);
    }

    fn writing(&self) -> bool {
        self.field().is_some_and(|f| f.string().length() > 0)
    }
    pub fn hide_if_outside(&self, click: bool) {
        if !self.is_open()
            || self.on("alert")
            || pages::drop::going()
            || self.down.borrow().as_ref().is_some_and(|d| d.grabbed)
        {
            return;
        }
        let stays = {
            let s = self.state.borrow();
            if click { s.pinned && !QUIET.contains(&s.page.as_str()) } else { s.pinned || !s.query.is_empty() }
        };
        if stays || !click && self.writing() {
            return;
        }
        let p = app::pointer();
        if !click && self.still_in(p) {
            return self.follow();
        }
        let camera = self.home.borrow().as_ref().and_then(|s| cutout(s));
        if !layout::hover_hit(p, self.hot_rect()) && !layout::hover_hit(p, camera) {
            self.hide(true);
        }
    }

    /// Clicked where it lives: opens it, keeps it open, or puts it away.
    pub fn click_island(&self, screen: Option<Retained<NSScreen>>) {
        let same = screen.is_none() || *self.home.borrow() == screen;
        if self.is_open() && same {
            let kept = {
                let s = self.state.borrow();
                s.held || s.pinned
            };
            if kept { self.hide(true) } else { self.pin() }
        } else {
            self.show(screen, false, true, None);
        }
    }

    /// Keeps it while the pointer wanders a little, and gives it the keyboard.
    pub fn pin(&self) {
        self.cancel_hover();
        self.state.borrow_mut().held = true;
        if let Some(p) = self.panel() {
            p.take_keyboard();
        }
        self.arm_arrows();
    }
    pub fn toggle_pin(&self) {
        let on = {
            let mut s = self.state.borrow_mut();
            s.pinned = !s.pinned;
            s.pinned
        };
        self.confirm(if on { "Stays open" } else { "Closes by itself" }, if on { "pin.fill" } else { "pin.slash" });
        self.keyboard_moved();
    }

    // Pages.

    pub fn select(&self, id: &str, keyboard: bool) {
        // Flick comes out of the camera as its own pill instead of opening a page.
        if id == "flick" {
            return pill::open(false);
        }
        if strip::place(id).is_none() {
            return;
        }
        if !self.is_open() {
            self.show(None, keyboard, true, None);
        }
        self.pin();
        self.go(id, keyboard);
    }
    /// Opens a tool, ready to type.
    pub fn reveal(&self, id: &str, typing: bool) {
        self.select(id, typing);
        if typing && let Some(field) = pages::first_field(id) {
            self.draw(false);
            self.focus(field);
        }
    }
    pub fn flip(&self, id: &str) {
        if id == "flick" {
            return pill::open(true);
        }
        if self.is_open() && self.on(id) { self.hide(true) } else { self.reveal(id, true) }
    }
    pub fn activate(&self, id: &str, keyboard: bool) {
        if let "task" | "note" | "today" = id {
            if strip::is_on("plan") {
                pages::plan::turn(if id == "note" { nook_core::plan::Kind::Note } else { nook_core::plan::Kind::Todo });
                self.reveal("plan", id != "today");
            }
            return;
        }
        // A book opens at once. Its shelf is a page beside the others.
        if id == "book" && crate::tools::book::look(|s| s.current().is_some()) {
            let from = self.anchor();
            self.hide(true);
            return crate::tools::book::click(from);
        }
        self.select(id, keyboard);
        if id == "all" {
            self.draw(!keyboard);
            self.focus("find");
        }
    }
    pub fn back(&self) {
        self.go("home", false);
    }

    fn go(&self, id: &str, keyboard: bool) {
        if self.on(id) {
            return;
        }
        if let Some(hot) = self.hot_rect().filter(|h| self.is_open() && layout::hover_hit(app::pointer(), Some(*h))) {
            self.lingering.set(Some((hot, motion::now())));
        }
        if let Some(p) = self.panel() {
            p.makeFirstResponder(None);
        }
        {
            let mut s = self.state.borrow_mut();
            let ids: Vec<&str> = strip::places(&s.page).iter().map(|p| p.id).collect();
            let at = |x: &str| ids.iter().position(|i| *i == x);
            let ahead = at(id).unwrap_or(ids.len().saturating_sub(1)) >= at(&s.page).unwrap_or(0);
            self.direction.set(if ahead { 1.0 } else { -1.0 });
            if s.page == "all" {
                s.forget_line();
            }
            s.notice = None;
            s.page = id.into();
        }
        pages::turned(id);
        self.notice.set(self.notice.get() + 1);
        if let Some(st) = self.stage.borrow().as_ref() {
            st.pull(0.0, !keyboard);
        }
        self.draw(!keyboard);
        self.ready_to_type();
    }
    /// Some pages are for searching, so what you type there searches them.
    fn ready_to_type(&self) {
        if self.page() == "clipboard" {
            self.focus("clipboard");
        }
    }

    /// Something that can't wait: it takes the page, and stays until it is answered.
    pub fn interrupt(&self, page: &str) {
        if self.is_open() {
            self.go(page, false)
        } else {
            self.show(None, false, false, Some(page))
        }
        self.state.borrow_mut().pinned = true;
        self.cancel_hover();
        self.arm_escape();
    }
    /// Back to the page something interrupted.
    pub fn resume(&self, page: &str) {
        self.state.borrow_mut().pinned = false;
        self.go(page, false);
    }

    /// A page that asks one thing, over whatever is open.
    pub fn ask(&self, page: &str) {
        let before = (self.is_open() && !self.quiet()).then(|| self.page());
        *self.asked.borrow_mut() = before;
        if !self.is_open() {
            self.show(None, false, false, Some(page));
        }
        self.pin();
        self.go(page, false);
        if let Some(f) = pages::first_field(page) {
            self.draw(false);
            self.focus(f);
        }
    }
    /// It was answered: back to where you were, which says so.
    pub fn answered(&self, words: &str, symbol: &'static str) {
        if self.is_open() && self.quiet() {
            let before = self.asked.borrow_mut().take();
            if let Some(b) = before {
                self.go(&b, false);
            } else {
                self.go("home", false);
                let mut s = self.state.borrow_mut();
                (s.pinned, s.held) = (false, false);
                after(1.6, || notch().hide_if_outside(false));
            }
        }
        self.confirm(words, symbol);
    }

    /// Says something when the notch may be closed: it opens for as long as it takes to read.
    pub fn tell(&self, words: &str, symbol: &'static str) {
        if !self.is_open() {
            self.show(None, false, false, Some("home"));
            after(3.2, || {
                if !notch().state.borrow().held {
                    notch().hide_if_outside(false);
                }
            });
        }
        self.confirm(words, symbol);
    }

    /// Something arrived: its page, open for `seconds` unless you come to it.
    pub fn show_page(&self, page: &str, seconds: f64) {
        if self.is_open() {
            self.go(page, false);
        } else {
            self.show(None, false, false, Some(page));
        }
        self.later(seconds, || notch().hide_if_outside(false));
    }
    /// Files are being held over it.
    pub fn show_drop(&self, screen: Option<Retained<NSScreen>>) {
        if self.is_open() {
            self.go("drop", false);
        } else {
            self.show(screen, false, false, Some("drop"));
        }
        self.cancel_hover();
    }
    /// They went away again.
    pub fn back_to(&self, page: &str) {
        self.go(page, false);
        self.later(patience(), || notch().hide_if_outside(false));
    }
    /// How far right of the notch's middle a place on the screen is, in the page's own points.
    pub fn across(&self, w: &NSWindow, x: f64) -> Option<f64> {
        let mine = self.panel().is_some_and(|p| std::ptr::eq::<NSWindow>(&***p, w));
        let r = self.hood_rect().filter(|_| mine)?;
        Some((x - r.mid_x()) / self.state.borrow().scale)
    }
    /// Lets macOS carry something from here to another app.
    pub fn carry(&self, items: Vec<(Retained<NSDraggingItem>, Retained<NSImage>, Size)>) {
        let e = objc2_app_kit::NSApplication::sharedApplication(self.mtm).currentEvent();
        if let (Some(e), Some(s)) = (e, self.stage.borrow().as_ref()) {
            s.host.carry(items, &e);
        }
    }

    /// Says what just happened, beside the page's name.
    pub fn confirm(&self, words: impl Into<String>, symbol: &'static str) {
        self.say(words.into(), symbol, 1.9);
    }
    fn say(&self, words: String, symbol: &'static str, seconds: f64) {
        app::announce(&words);
        self.state.borrow_mut().notice = Some((words, symbol));
        let id = self.notice.get() + 1;
        self.notice.set(id);
        self.refresh(true);
        after(seconds, move || {
            let n = notch();
            if n.notice.get() == id {
                n.state.borrow_mut().notice = None;
                n.forget_removed();
                n.refresh(true);
            }
        });
    }
    /// Says that something was taken away, and can put it back until the words go. `gone` is for when it is too late.
    #[allow(dead_code)]
    pub fn removed(&self, words: &str, gone: Option<Act>, restore: Act) {
        self.forget_removed();
        if !self.is_open() {
            if let Some(g) = gone {
                g();
            }
            return;
        }
        {
            let mut s = self.state.borrow_mut();
            (s.restore, s.lapsed) = (Some(restore), gone);
        }
        self.say(words.into(), "trash", 6.0);
    }
    pub fn undo_removed(&self) {
        let back = {
            let mut s = self.state.borrow_mut();
            s.lapsed = None;
            s.restore.take()
        };
        if let Some(b) = back {
            b();
            self.confirm("Put back", "arrow.uturn.backward");
        }
    }
    fn forget_removed(&self) {
        let gone = {
            let mut s = self.state.borrow_mut();
            s.restore = None;
            s.lapsed.take()
        };
        if let Some(g) = gone {
            g();
        }
    }

    // The line.

    /// Typing anywhere writes a line.
    pub fn begin_line(&self, words: &str) {
        if !self.is_open() {
            return;
        }
        let from = {
            let s = self.state.borrow();
            if s.page == "all" { s.origin.clone() } else { Some(s.page.clone()) }
        };
        self.pin();
        self.go("all", true);
        {
            let mut s = self.state.borrow_mut();
            (s.query, s.failed, s.origin, s.picked) = (words.into(), None, from, None);
        }
        self.draw(false);
        self.focus("find");
    }
    pub fn end_line(&self) {
        let from = {
            let mut s = self.state.borrow_mut();
            let from = s.origin.take();
            s.forget_line();
            from.filter(|_| s.page == "all")
        };
        match from {
            Some(p) => self.go(&p, true),
            None => self.refresh(false),
        }
    }

    // Keys.

    /// The keyboard came to the notch, or left it.
    pub fn keyboard_moved(&self) {
        after(0.0, || {
            let n = notch();
            n.arm_escape();
            n.arm_arrows();
        });
    }
    fn arm_escape(&self) {
        let wanted = self.is_open() && !self.is_key() && (!self.state.borrow().pinned || self.quiet());
        hotkeys::escape(wanted.then_some(|| {
            pages::escaped();
            notch().hide(true);
        }));
    }
    fn arm_arrows(&self) {
        let wanted = self.is_open() && !self.is_key() && !self.quiet() && self.pointer_in();
        hotkeys::arrows(wanted.then_some(|code| {
            let n = notch();
            if n.is_open() {
                if let Some(p) = n.panel() {
                    p.take_keyboard();
                }
                n.arrow(code);
            }
        }));
    }

    pub fn key(&self, e: &NSEvent) -> bool {
        self.lying.set(Some(app::pointer()));
        let flags = held(e.modifierFlags());
        let field = self.field();
        if field.as_ref().is_some_and(|f| objc2_app_kit::NSTextInputClient::hasMarkedText(&**f)) {
            return false;
        }
        let empty = field.as_ref().is_none_or(|f| f.string().length() == 0);
        let (code, page) = (e.keyCode(), self.page());
        if code == 53 {
            let writing = {
                let s = self.state.borrow();
                page == "all" && (s.origin.is_some() || !s.query.is_empty())
            };
            if writing {
                self.end_line();
            } else if page == "remind" && self.asked.borrow().is_some() {
                let before = self.asked.borrow_mut().take();
                self.go(&before.unwrap_or_default(), false);
            } else if QUIET.contains(&page.as_str()) {
                pages::escaped();
                self.hide(true);
            } else if page != "home" {
                self.back();
            } else {
                self.hide(true);
            }
            return true;
        }
        let letters = e.charactersIgnoringModifiers().map(|c| c.to_string().to_lowercase()).unwrap_or_default();
        if flags == NSEventModifierFlags::Command {
            if letters == "f" {
                self.activate("all", true);
                return true;
            }
            if letters == "z" && empty && self.state.borrow().restore.is_none() && page == "tray" {
                return e.isARepeat() || pages::tray::undo();
            }
            if letters == "z" && empty && self.state.borrow().restore.is_some() {
                if !e.isARepeat() {
                    self.undo_removed();
                }
                return true;
            }
            if let Some(n) = letters.parse::<usize>().ok().filter(|n| *n > 0) {
                if let Some(p) = strip::places(&page).get(n - 1) {
                    self.activate(p.id, true);
                }
                return true;
            }
            return pages::command(&page, &letters, empty);
        }
        let enter = code == 36 || code == 76;
        // Joining another computer has fields of its own, and Return there is theirs.
        if self.with(Part::Page, |c| c.writes_in("sync ")) == Some(true) && (enter || code == 125 || code == 126) {
            return false;
        }
        if flags.is_empty() && empty {
            if (123..=126).contains(&code) {
                self.arrow(code);
                return true;
            }
            if enter && !e.isARepeat() && pages::enter(&page) {
                return true;
            }
        }
        // What you typed there has results to move through.
        if flags.is_empty() && matches!(page.as_str(), "all" | "clipboard") && (code == 125 || code == 126 || enter) {
            if !enter {
                self.arrow(code);
            } else if !e.isARepeat() {
                pages::enter(&page);
            }
            return true;
        }
        if field.is_some() {
            return false;
        }
        if flags == NSEventModifierFlags::Option && page == "home" && (code == 123 || code == 124) {
            crate::tools::book::step(if code == 123 { -1 } else { 1 }, true);
            return true;
        }
        if flags.is_empty() && pages::key(&page, code, e.isARepeat()) {
            return true;
        }
        let words = e.characters().map(|c| c.to_string()).unwrap_or_default();
        let writes = (flags - NSEventModifierFlags::Shift).is_empty()
            && !QUIET.contains(&page.as_str())
            && words.chars().next().is_some_and(char::is_alphanumeric);
        if writes {
            self.begin_line(&words);
        }
        writes
    }

    /// ⌘ held for a moment shows which number opens what.
    pub fn flags(&self, f: NSEventModifierFlags) {
        thread_local!(static COUNT: Cell<u64> = const { Cell::new(0) });
        let id = COUNT.with(|c| {
            c.set(c.get() + 1);
            c.get()
        });
        let on = held(f) == NSEventModifierFlags::Command;
        if on != self.state.borrow().numbers {
            after(if on { 0.25 } else { 0.0 }, move || {
                if COUNT.with(Cell::get) == id {
                    notch().state.borrow_mut().numbers = on;
                    notch().refresh(true);
                }
            });
        }
    }

    fn arrow(&self, code: u16) {
        match code {
            123 | 124 => self.step(if code == 123 { -1 } else { 1 }, true),
            _ => {
                let by = if code == 126 { -1 } else { 1 };
                if !pages::step(&self.page(), by) {
                    self.with(Part::Page, |c| c.first_list().map(|l| c.scroll(l, f64::from(by) * 72.0, true)));
                }
            }
        }
    }
    fn neighbour(&self, by: i32) -> Option<&'static str> {
        let page = self.page();
        let all: Vec<_> = strip::places(&page).into_iter().filter(|p| p.id != "flick").collect();
        let at = all.iter().position(|p| p.id == page).unwrap_or(0) as i32 + by;
        usize::try_from(at).ok().and_then(|i| all.get(i)).map(|p| p.id)
    }
    fn step(&self, by: i32, keyboard: bool) {
        let Some(id) = self.neighbour(by) else {
            // Nothing further: lean that way and settle back.
            if keyboard
                && motion::moves()
                && let Some(s) = self.stage.borrow().as_ref()
            {
                s.pull(f64::from(-by) * 14.0, false);
                s.pull(0.0, true);
            }
            return;
        };
        if !keyboard {
            app::tick(false);
        }
        self.turned.set(Some(app::pointer()));
        self.go(id, false);
    }

    // Clicks.

    fn place_of(&self, e: &NSEvent) -> Point {
        let p = e.locationInWindow();
        Point::new(p.x, p.y)
    }
    fn part_at(&self, p: Point) -> Option<(Part, Point)> {
        self.stage.borrow().as_ref()?.part(p)
    }

    pub fn mouse_down(&self, e: &NSEvent) {
        let from = self.place_of(e);
        // A click beside a field puts it down.
        if let Some(p) = self.panel().filter(|_| self.field().is_some() && !self.on("all")) {
            p.makeFirstResponder(None);
        }
        let Some((part, q)) = self.part_at(from) else { return };
        let Some(hit) = self.with(part, |c| c.hit(q)).flatten() else { return };
        if hit.press.is_some() {
            self.with(part, |c| c.squeeze(&hit.path, true));
        }
        *self.down.borrow_mut() =
            Some(Down { part, path: hit.path, act: hit.press, grab: hit.grab, from, inside: true, grabbed: false });
    }

    pub fn mouse_dragged(&self, e: &NSEvent) {
        let p = self.place_of(e);
        let by = {
            let d = self.down.borrow();
            let Some(d) = d.as_ref() else { return };
            Point::new(p.x - d.from.x, p.y - d.from.y)
        };
        let far = by.x.hypot(by.y) > 4.0;
        let start = {
            let mut d = self.down.borrow_mut();
            let Some(d) = d.as_mut() else { return };
            let start = far && !d.grabbed && d.grab.is_some();
            d.grabbed |= start;
            start.then(|| (d.part, d.path.clone(), d.grab.clone()))
        };
        if let Some((part, path, grab)) = start {
            self.with(part, |c| c.squeeze(&path, false));
            if !self.grab(grab.as_ref(), by) {
                *self.down.borrow_mut() = None;
                return;
            }
        }
        let (grab, change) = {
            let mut d = self.down.borrow_mut();
            let Some(d) = d.as_mut() else { return };
            let near = by.x.hypot(by.y) < 9.0 || self.over(d, p);
            let change = (!d.grabbed && d.act.is_some() && near != d.inside).then(|| (d.part, d.path.clone(), near));
            d.inside = near;
            (d.grab.clone().filter(|_| d.grabbed), change)
        };
        if let Some((part, path, near)) = change {
            self.with(part, |c| c.squeeze(&path, near));
        }
        match grab {
            Some(Grab::Strip(_)) if self.state.borrow().sliding.is_some() => {
                let moved = self.state.borrow_mut().sliding.as_mut().is_some_and(|s| s.moved(by.x));
                if moved {
                    app::tick(false);
                }
                self.refresh(moved);
            }
            Some(g) => pages::grab_moved(&g, by, p),
            None => {}
        }
    }
    /// Whether what was pressed is still under the pointer.
    fn over(&self, d: &Down, p: Point) -> bool {
        let Some((part, q)) = self.part_at(p) else { return false };
        part == d.part && self.with(part, |c| c.hit(q)).flatten().is_some_and(|h| h.path == d.path)
    }

    /// Takes hold of something. False when there is nothing to hold after all.
    fn grab(&self, g: Option<&Grab>, by: Point) -> bool {
        match g {
            // Pulled down out of the strip, a timer is on its way to being set.
            Some(g @ Grab::Strip(id)) if id == "timer" && -by.y > by.x.abs() => pages::grabbed(g, by),
            Some(Grab::Strip(id)) => {
                let slide = strip::Slide::hold(id, self.state.borrow().scale);
                let any = slide.is_some();
                self.state.borrow_mut().sliding = slide;
                if any {
                    app::tick(true);
                }
                any
            }
            Some(g) => pages::grabbed(g, by),
            None => false,
        }
    }

    pub fn mouse_up(&self, e: &NSEvent) {
        let Some(d) = self.down.borrow_mut().take() else { return };
        if d.grabbed {
            let slide = self.state.borrow_mut().sliding.take();
            if let Some(s) = slide {
                s.land();
                self.refresh(true);
            } else if let Some(g) = &d.grab {
                {
                    let p = self.place_of(e);
                    pages::grab_ended(g, Point::new(p.x - d.from.x, p.y - d.from.y))
                };
            }
            if !self.pointer_in() {
                self.left();
            }
            return;
        }
        if d.inside && d.act.is_some() {
            self.with(d.part, |c| c.squeeze(&d.path, false));
            if let Some(a) = d.act {
                a();
            }
        }
    }

    pub fn mouse_moved(&self, e: Option<&NSEvent>) {
        let at = e.map(|e| self.place_of(e)).and_then(|p| self.part_at(p));
        let told: Vec<_> = {
            let mut st = self.stage.borrow_mut();
            let Some(st) = st.as_mut() else { return };
            Part::ALL
                .into_iter()
                .filter_map(|part| {
                    let p = at.filter(|(a, _)| *a == part).map(|(_, q)| q);
                    st.canvas(part).map(|c| c.moved(p))
                })
                .flatten()
                .collect()
        };
        for (act, on) in told {
            act(on);
        }
    }

    pub fn menu_at(&self, e: &NSEvent) {
        let p = self.place_of(e);
        let Some((part, q)) = self.part_at(p) else { return };
        let Some(make) = self.with(part, |c| c.hit(q)).flatten().and_then(|h| h.menu) else { return };
        crate::ui::menu::pop(make());
    }
    /// While a menu of its own is down, the notch stays.
    #[cfg_attr(feature = "check", allow(dead_code))]
    pub fn with_menu(&self, show: impl FnOnce()) {
        self.own_menu.set(true);
        show();
        self.own_menu.set(false);
        if !self.pointer_in() {
            self.left();
        }
    }

    // Two fingers.

    fn can_swipe(&self) -> bool {
        app::buttons() == 0 && self.down.borrow().is_none()
    }
    pub fn can_swipe_open(&self) -> bool {
        !self.is_open() && self.can_swipe() && prefs::string("notch.open") == "hover"
    }
    pub fn scrolled(e: &NSEvent, eligible: bool) -> Scroll {
        let p = e.phase();
        Scroll {
            phase: if p == NSEventPhase::Began {
                Phase::Began
            } else if p == NSEventPhase::Changed {
                Phase::Changed
            } else {
                Phase::Other
            },
            precise: e.hasPreciseScrollingDeltas(),
            momentum: !e.momentumPhase().is_empty(),
            eligible,
            dx: e.scrollingDeltaX(),
            dy: e.scrollingDeltaY(),
            inverted: e.isDirectionInvertedFromDevice(),
        }
    }

    pub fn scroll(&self, e: &NSEvent) -> bool {
        if !self.is_open() {
            return false;
        }
        let (dx, dy) = (e.scrollingDeltaX(), e.scrollingDeltaY());
        let find = || {
            let (part, q) = self.part_at(self.place_of(e))?;
            self.with(part, |c| c.hit(q)).flatten().map(|h| (h.list, h.swipe))
        };
        // A wheel with notches in it scrolls what it is over, a few lines at a time.
        if !e.hasPreciseScrollingDeltas() {
            match find() {
                Some((_, Some(g @ Grab::Dial))) => pages::scrolled(&g, dx * 12.0, dy * 12.0, Phase::Changed),
                Some((_, Some(g @ Grab::Swipe(_)))) => pages::scrolled(&g, dx, dy, Phase::Other),
                Some((Some(l), _)) => self.move_list(l, -dy * 24.0),
                _ => {}
            }
            return true;
        }
        let phase = e.phase();
        if !e.momentumPhase().is_empty() {
            let f = self.fingers.borrow();
            let (list, grab, turning) = (f.list, f.grab.clone(), f.momentum);
            drop(f);
            if !turning {
                match (grab, list) {
                    (Some(g), _) => pages::scrolled(&g, dx, dy, Phase::Changed),
                    (None, Some(l)) => self.move_list(l, -dy),
                    _ => {}
                }
            }
            return true;
        }
        let free = self.state.borrow().query.is_empty();
        if phase == NSEventPhase::Began {
            self.end_swipe(true);
            let p = app::pointer();
            // It has only just turned a page: the next swipe turns another, whatever is now under it.
            let again = self.turned.get().is_some_and(|t| (t.x - p.x).hypot(t.y - p.y) < 5.0);
            if !again {
                self.turned.set(None);
            }
            let (list, grab) = if again { (None, None) } else { find().unwrap_or((None, None)) };
            let turns = grab.is_none() && free && self.can_swipe();
            let mut f = self.fingers.borrow_mut();
            (f.momentum, f.list, f.grab) = (false, list, grab);
            f.swipe = turns.then(SectionSwipe::default);
        }
        // Two fingers up put it away, except over something that goes up and down itself.
        let closes = {
            let mut f = self.fingers.borrow_mut();
            let eligible = prefs::bool("notch.swipeClose") && {
                // Books only go sideways, so up is still away.
                let across = f.grab.as_ref().is_none_or(|g| *g == Grab::Swipe("book"));
                free && self.can_swipe() && f.list.is_none() && across
            };
            f.upward.update(Self::scrolled(e, eligible), Direction::Up)
        };
        if closes {
            self.end_swipe(true);
            self.blocked.set(
                self.islands
                    .borrow()
                    .iter()
                    .find_map(|i| Some(i.target()).filter(|t| layout::hover_hit(app::pointer(), Some(*t)))),
            );
            self.hide(true);
            return true;
        }
        let ends = phase == NSEventPhase::Ended || phase == NSEventPhase::Cancelled;
        let (grab, list, moved) = {
            let mut f = self.fingers.borrow_mut();
            if let Some(m) = f.swipe.as_mut().filter(|_| !ends) {
                m.go(if e.isDirectionInvertedFromDevice() { dx } else { -dx }, dy);
            }
            (f.grab.clone(), f.list, f.swipe)
        };
        if let Some(g) = grab {
            let phase = if ends {
                Phase::Other
            } else if phase == NSEventPhase::Began {
                Phase::Began
            } else {
                Phase::Changed
            };
            // Books go with the fingers, whichever way scrolling is set.
            let turned = g == Grab::Swipe("book") && !e.isDirectionInvertedFromDevice();
            pages::scrolled(&g, if turned { -dx } else { dx }, dy, phase);
            return true;
        }
        if let Some(m) = moved.filter(|m| m.horizontal) {
            if ends {
                self.fingers.borrow_mut().momentum = true;
                self.end_swipe(phase == NSEventPhase::Cancelled);
            } else if motion::moves()
                && let Some(s) = self.stage.borrow().as_ref()
            {
                s.pull(90.0 * (m.distance / 260.0).tanh(), false);
            }
            return true;
        }
        if let Some(l) = list {
            self.move_list(l, -dy);
        }
        true
    }
    fn move_list(&self, id: &'static str, by: f64) {
        if self.with(Part::Page, |c| c.scroll(id, by, false)) == Some(true) {
            pages::list_moved(id);
        }
    }
    fn end_swipe(&self, cancelled: bool) {
        let Some(m) = self.fingers.borrow_mut().swipe.take().filter(|m| m.horizontal) else { return };
        let by = if cancelled { 0 } else { m.step() };
        if by != 0 && self.neighbour(by).is_some() {
            self.step(by, false);
        }
        if let Some(s) = self.stage.borrow().as_ref() {
            s.pull(0.0, true);
        }
    }

    // Files dragged in from other apps.

    pub fn drag_over(&self, s: &ProtocolObject<dyn NSDraggingInfo>) -> NSDragOperation {
        pages::drag_over(s)
    }
    pub fn drag_left(&self) {
        pages::drag_left();
    }
    pub fn dropped(&self, s: &ProtocolObject<dyn NSDraggingInfo>) -> bool {
        pages::dropped(s)
    }

    // Opening and closing.

    pub fn toggle(&self, screen: Option<Retained<NSScreen>>, keyboard: bool) {
        let same = screen.is_none() || *self.home.borrow() == screen;
        if self.is_open() && same { self.hide(!keyboard) } else { self.show(screen, keyboard, keyboard, None) }
    }

    pub fn show(&self, screen: Option<Retained<NSScreen>>, keyboard: bool, take: bool, page: Option<&str>) {
        let here = || app::screen_at(app::pointer()).or_else(|| NSScreen::mainScreen(self.mtm));
        let Some(s) = screen.or_else(|| self.home.borrow().clone().filter(|_| self.is_open())).or_else(here) else {
            return;
        };
        if self.panel().is_some() && self.home.borrow().as_ref() != Some(&s) {
            self.hide(false);
            self.unmount();
        }
        self.cancel_hover();
        self.token.set(self.token.get() + 1);
        self.retire.set(self.retire.get() + 1);
        let was = self.is_open();
        if !was {
            let start = page.map(str::to_owned).unwrap_or_else(|| self.start_page());
            let mut st = self.state.borrow_mut();
            (st.pinned, st.held, st.notice) = (false, false, None);
            st.forget_line();
            st.page = start;
            self.turned.set(None);
        }
        if self.panel().is_none() {
            self.mount(&s);
        } else if !was {
            self.measure_rest(&s);
        }
        self.state.borrow_mut().open = true;
        // Laid out while the hood is still shut, so the first thing drawn is the shape it grows from.
        self.draw(false);
        if let Some(p) = self.panel() {
            p.orderFrontRegardless();
        }
        self.cover();
        if !was {
            if !keyboard {
                app::flush();
            }
            if let Some(st) = self.stage.borrow_mut().as_mut() {
                // A shortcut is used too often to be made to wait.
                st.flow(Form { open: true, ..st.form }, (!keyboard).then(motion::pour));
            }
        }
        self.listen_here();
        if keyboard || take {
            self.pin();
        }
        self.watch_clicks();
        self.arm_arrows();
        self.arm_escape();
        let kept = {
            let s = self.state.borrow();
            s.pinned || s.held
        };
        if !kept {
            self.later(5.0, || notch().hide_if_outside(false));
        }
        if !was {
            pages::turned(&self.page());
        }
        pages::opened();
        self.ready_to_type();
        self.listen(0.3);
    }
    /// Typing goes to the notch once the pointer has rested in it, but never in the middle of a word somewhere else.
    fn listen(&self, delay: f64) {
        if !prefs::bool("notch.type") || self.is_key() {
            return;
        }
        let id = self.token.get();
        after(delay, move || {
            let n = notch();
            if n.token.get() != id || !n.is_open() || n.is_key() || n.quiet() || !n.pointer_in() {
                return;
            }
            if app::since_key() <= 1.0 {
                return n.listen(0.6);
            }
            if let Some(p) = n.panel() {
                p.take_keyboard();
            }
        });
    }

    fn start_page(&self) -> String {
        let last = self.last.borrow().clone();
        last.filter(|l| prefs::string("notch.start") == "last" && strip::place(l).is_some())
            .unwrap_or_else(|| "home".into())
    }

    /// The pointer has arrived: everything is made while it settles.
    fn warm(&self, s: &Retained<NSScreen>) {
        if self.panel().is_none() && !self.is_open() {
            self.state.borrow_mut().page = self.start_page();
            self.mount(s);
            self.draw(false);
            self.retire_later(6.0);
        }
    }
    fn retire_later(&self, delay: f64) {
        let id = self.retire.get() + 1;
        self.retire.set(id);
        after(delay, move || {
            if notch().retire.get() == id {
                notch().unmount();
            }
        });
    }

    fn measure_rest(&self, s: &NSScreen) {
        let (camera, frame) = (cutout(s), rect(s.frame()));
        let island = self.islands.borrow().iter().find(|i| i.is_on(s)).map(|i| (i.shape(), i.sag()));
        let mut st = self.state.borrow_mut();
        st.rest = island.map(|(r, _)| r.size()).or(camera.map(|c| c.size())).unwrap_or(layout::ISLAND);
        st.lean = island.map_or(0.0, |(r, _)| r.mid_x() - camera.map_or(frame.mid_x(), |c| c.mid_x()));
        st.rest_sag = if camera.is_none() { island.map_or(0.0, |i| i.1) } else { 0.0 };
    }

    fn mount(&self, s: &Retained<NSScreen>) {
        let (camera, frame, visible) = (cutout(s), rect(s.frame()), rect(s.visibleFrame()));
        let island = self.islands.borrow().iter().find(|i| i.is_on(s)).map(|i| (i.shape(), i.hangs()));
        let hangs = camera.is_some() || island.is_some_and(|i| i.1);
        let top = if hangs { frame.max_y() } else { island.map_or(visible.max_y() - 6.0, |i| i.0.max_y()) };
        let size = Size::new(stage::CANVAS.width.min(frame.width), stage::CANVAS.height.min(top - visible.y));
        {
            let mut st = self.state.borrow_mut();
            st.floating = !hangs;
            st.scale = prefs::double("notch.scale").clamp(0.85, 1.2);
            st.strip = camera.map_or(38.0, |c| c.height);
        }
        self.measure_rest(s);
        let mid = camera.map_or(frame.mid_x(), |c| c.mid_x());
        let r = Rect::new((mid - size.width / 2.0).round(), top - size.height, size.width, size.height);
        let w = Panel::new(self.mtm, r);
        let stage = Stage::new(self.mtm, size, s.backingScaleFactor(), form(&self.state.borrow()));
        pages::accept_drops(&stage.host);
        w.setContentView(Some(&stage.host));
        *self.stage.borrow_mut() = Some(stage);
        *self.panel.borrow_mut() = Some(w);
        *self.home.borrow_mut() = Some(s.clone());
    }

    fn watch_clicks(&self) {
        if !self.clicks.borrow().is_empty() {
            return;
        }
        let kinds = NSEventMask::LeftMouseDown | NSEventMask::RightMouseDown;
        *self.clicks.borrow_mut() = app::watch(kinds, |e, ours| {
            let n = notch();
            let here = ours && e.window(app::mtm()).zip(n.panel()).is_some_and(|(w, p)| std::ptr::eq(&*w, &***p));
            if here && n.pointer_in() {
                if !n.state.borrow().held {
                    n.pin();
                }
            } else {
                n.hide_if_outside(true);
            }
        });
    }
    /// A menu opening anywhere else means you have moved on.
    pub fn menu_opened(&self) {
        if self.is_open() && !self.on("alert") && !self.state.borrow().pinned && !self.own_menu.get() && menu_is_open()
        {
            self.hide(true);
        }
    }

    #[track_caller]
    pub fn hide(&self, animated: bool) {
        #[cfg(feature = "check")]
        if self.is_open() {
            println!("closing: {}", std::panic::Location::caller());
        }
        if !self.is_open() {
            self.cancel_hover();
            // On its way out already, and what ends that is waiting for its moment. Asked to go at once, it does.
            if !animated && self.panel().is_some_and(|p| p.isVisible()) {
                self.token.set(self.token.get() + 1);
                self.shut();
            }
            return;
        }
        self.token.set(self.token.get() + 1);
        self.cancel_hover();
        app::unwatch(self.clicks.take());
        self.lingering.set(None);
        hotkeys::escape(None);
        *self.fingers.borrow_mut() = Fingers::default();
        *self.down.borrow_mut() = None;
        self.notice.set(self.notice.get() + 1);
        {
            let mut s = self.state.borrow_mut();
            (s.open, s.pinned, s.held, s.numbers, s.sliding) = (false, false, false, false, None);
            if s.page == "home" || strip::made(&s.page).is_some() {
                *self.last.borrow_mut() = Some(s.page.clone());
            }
        }
        self.unfollow();
        hotkeys::arrows(None);
        pages::closing();
        pages::turned("");
        if let Some(p) = self.panel().filter(|p| p.isKeyWindow()) {
            p.makeFirstResponder(None);
            p.resignKeyWindow();
        }
        let home = self.home.borrow().clone();
        if let Some(h) = home {
            self.measure_rest(&h);
        }
        let id = self.token.get();
        let settles = {
            let s = self.state.borrow();
            let mut st = self.stage.borrow_mut();
            let Some(st) = st.as_mut() else { return };
            st.host.listen(None);
            let to = Form { open: false, dock: st.form.dock, dock_shows: st.form.dock_shows, ..form(&s) };
            st.flow(to, animated.then(motion::drain));
            st.settles
        };
        if !animated {
            return self.shut();
        }
        after(settles, move || {
            let n = notch();
            if n.token.get() == id && !n.is_open() {
                n.shut();
            }
        });
    }

    fn shut(&self) {
        self.forget_removed();
        if let Some(p) = self.panel() {
            p.orderOut(None);
        }
        if let Some(s) = self.stage.borrow_mut().as_mut() {
            s.rest();
        }
        {
            let mut s = self.state.borrow_mut();
            s.page = "home".into();
            s.notice = None;
            s.forget_line();
        }
        pages::shut();
        self.cover();
        self.retire_later(12.0);
        // Something may have begun or ended while it was open.
        self.show_live();
    }

    /// Lets go of the window and everything in it.
    fn unmount(&self) {
        if self.is_open() {
            return;
        }
        if let Some(p) = self.panel.take() {
            p.orderOut(None);
            p.setContentView(None);
            p.close();
        }
        drop(self.stage.take());
        pages::rest();
        crate::ui::text::rest();
        crate::ui::sky::rest();
        // Once the window's own memory has gone back too.
        after(0.0, app::give_back);
    }

    // The island.

    /// The island on the notch's own screen is out of the way while the notch is open.
    fn cover(&self) {
        pill::covered(self.is_open());
        let on = self.home.borrow().clone().filter(|_| self.panel().is_some_and(|p| p.isVisible()));
        for i in self.islands.borrow().iter() {
            i.cover(on.as_deref().is_some_and(|s| i.is_on(s)));
        }
    }
    /// Takes the caret out of whatever is being typed in.
    pub fn put_down(&self) {
        if let Some(p) = self.panel() {
            p.makeFirstResponder(None);
        }
    }
    /// What there is to show while closed has changed.
    pub fn show_live(&self) {
        // One may be needed, or no longer, on a screen where it only comes for something.
        let when = prefs::string("notch.island");
        if when != "always" {
            let has = self.islands.borrow().iter().any(|i| !i.on_camera());
            let bare = NSScreen::screens(self.mtm).iter().any(|s| cutout(&s).is_none());
            if bare && has != (when != "never" && crate::live::now().is_some()) && !self.is_open() {
                return self.place_islands();
            }
        }
        for i in self.islands.borrow().iter() {
            i.show(true);
        }
    }
    /// How things look was changed.
    pub fn restyle(&self) {
        if let Some(s) = self.stage.borrow_mut().as_mut() {
            s.restyle();
        }
        for i in self.islands.borrow().iter() {
            i.show(true);
        }
        self.refresh(true);
    }
    /// macOS says this for much that changes nothing here, such as the Dock growing as apps open.
    pub fn screens_changed(&self) {
        if *self.screens.borrow() != self.screens_now() {
            self.place_islands();
        }
    }
    fn screens_now(&self) -> Vec<(Rect, f64, Option<Rect>)> {
        NSScreen::screens(self.mtm)
            .iter()
            .map(|s| (rect(s.frame()), rect(s.visibleFrame()).max_y(), cutout(&s)))
            .collect()
    }
    /// The screens, or what the island looks like, changed.
    #[track_caller]
    pub fn place_islands(&self) {
        *self.screens.borrow_mut() = self.screens_now();
        self.hide(false);
        self.unmount();
        for i in self.islands.take() {
            i.close();
        }
        if prefs::string("notch.open") == "off" {
            return;
        }
        let new = NSScreen::screens(self.mtm).iter().filter_map(|s| island::Island::new(self.mtm, &s)).collect();
        *self.islands.borrow_mut() = new;
        self.cover();
    }

    #[cfg(feature = "check")]
    pub fn window(&self) -> Option<Retained<Panel>> {
        self.panel()
    }
}

fn patience() -> f64 {
    prefs::double("notch.leaveDelay").clamp(0.0, 2.0)
}

impl State {
    fn forget_line(&mut self) {
        self.query.clear();
        (self.failed, self.origin, self.picked) = (None, None, None);
    }
}

/// What the state says of the hood. The strip under it is filled in once that has been laid out.
fn form(s: &State) -> Form {
    Form {
        open: false,
        size: s.size,
        rest: s.rest,
        lean: s.lean,
        strip: s.strip,
        floating: s.floating,
        rest_sag: s.rest_sag,
        scale: s.scale,
        dock: Size::default(),
        dock_shows: true,
    }
}
