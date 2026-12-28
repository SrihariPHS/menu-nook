//! The reader: a window with the book you are in, exactly where you left it. It has the keyboard without taking it from
//! the app you were in. Closed, it costs nothing, and soon lets go of the file. What is drawn over the page is
//! `pages::reader`; which book it is, and everything kept about it, is `tools::book`.

mod flight;
pub mod pdf;

use crate::{
    app,
    notch::{
        notch,
        panel::held,
        pill::{fade_to, surface},
        rect,
    },
    pages::reader as page,
    prefs,
    tools::{alerts, book, wisdom},
    ui::{
        Canvas,
        board::{Board, Ears, Slip},
        canvas::{Flipped, cg, cgr, still},
        motion,
    },
};
use block2::RcBlock;
use flight::{Flight, ROUND, Way, drawn};
use nook_core::{Date, Point, Rect, Size, Uuid, book::BookRecord, book::Style, gesture::SectionSwipe};
use objc2::{rc::Retained, runtime::AnyObject};
use objc2_app_kit::{
    NSAnimatablePropertyContainer, NSAnimationContext, NSColor, NSEvent, NSEventMask, NSEventModifierFlags,
    NSEventPhase, NSEventType, NSGlassEffectView, NSGlassEffectViewStyle, NSPanel, NSScreen, NSWindow,
    NSWindowDidEndLiveResizeNotification, NSWindowDidMoveNotification, NSWindowDidResizeNotification,
    NSWindowOrderingMode,
};
use objc2_quartz_core::{CAMediaTimingFunction, kCACornerCurveContinuous};
use pdf::{Document, Pages, Place};
use std::{cell::RefCell, ptr::NonNull, rc::Rc};

/// What the page over the page needs to know.
#[derive(Clone, Default)]
pub struct Look {
    pub title: String,
    /// From 0.
    pub page: i64,
    pub count: i64,
    pub left: Option<f64>,
    pub bookmarks: Vec<i64>,
    pub hovering: bool,
    pub locked: bool,
    pub expanded: bool,
    pub finding: bool,
    pub find: String,
    /// It isn't in there.
    pub miss: bool,
    pub going: bool,
    pub to: String,
    pub asks: bool,
    pub password: String,
    /// The password was wrong.
    pub wrong: bool,
    /// Some words were just kept.
    pub kept: bool,
}
impl Look {
    fn shows(&self) -> bool {
        self.hovering || self.finding || self.going || self.asks
    }
}

struct Win {
    window: Retained<Slip>,
    root: Retained<Flipped>,
    glass: Retained<NSGlassEffectView>,
    /// The page, cut to the window's round corners.
    desk: Retained<Flipped>,
    pages: Pages,
    board: Retained<Board>,
    /// Glass under what is drawn over the page: the bar and the pill, and what asks or tells in the middle.
    behind: Retained<Flipped>,
    panes: [Retained<NSGlassEffectView>; 3],
    _told: Vec<app::Told>,
}
#[derive(Default)]
struct Reader {
    open: bool,
    look: Look,
    /// Whose file it has.
    loaded: Option<Uuid>,
    /// It needs a password first. PDFKit isn't given it before that: it would ask too, and take the keyboard.
    shut: Option<Document>,
    /// Goes up each time it opens or closes, so what was put off by one doesn't happen to the next.
    turn: u64,
    /// When this page came up, and the time spent on it before the reader was last closed: that isn't turning it.
    since: f64,
    carry: f64,
    /// PDFKit is on its way somewhere, and what it says of where it is means nothing.
    restoring: bool,
    placing: bool,
    swipe: Option<SectionSwipe>,
    /// The fingers have gone, but the page they turned is still gliding.
    gliding: bool,
    dressed: Vec<String>,
    flight: Option<Flight>,
    /// Shared, so it can be asked for things without holding on to the rest of this.
    win: Option<Rc<Win>>,
    listening: Vec<app::Told>,
    clicks: Vec<Retained<AnyObject>>,
    dim: Option<Retained<NSPanel>>,
}
thread_local! {
    static R: RefCell<Reader> = RefCell::default();
}
/// Never while PDFKit or AppKit is being asked for something: they answer by calling back into here.
fn with<T>(f: impl FnOnce(&mut Reader) -> T) -> T {
    R.with_borrow_mut(f)
}
pub fn is_open() -> bool {
    with(|r| r.open)
}
fn win() -> Option<Rc<Win>> {
    with(|r| r.win.clone())
}
fn pages() -> Option<Pages> {
    win().map(|w| w.pages.clone())
}
fn window() -> Option<Retained<Slip>> {
    win().map(|w| w.window.clone())
}
fn board() -> Option<Retained<Board>> {
    win().map(|w| w.board.clone())
}
fn record() -> Option<BookRecord> {
    let id = with(|r| r.loaded)?;
    book::look(|s| s.record(id).cloned())
}
fn style() -> Style {
    Style::named(&prefs::string("book.style"))
}
/// Checks happen behind everything, out of the way of whoever is using the Mac.
fn level(usual: isize) -> isize {
    if cfg!(feature = "check") { -1 } else { usual }
}

struct Hears;
impl Ears for Hears {
    fn key(&self, e: &NSEvent) -> bool {
        key(e)
    }
    /// Out of whatever is being typed, or away, as Quick Look goes.
    fn escape(&self) {
        let typing = with(|r| (r.look.finding, r.look.going) != (false, false));
        if typing { put_down() } else { close(true, false) }
    }
    fn close(&self) {
        close(true, false);
    }
    fn over(&self, on: bool) {
        with(|r| r.look.hovering = on);
        chrome(true);
        if is_open() && with(|r| r.flight.as_ref().is_none_or(Flight::over)) {
            fade(solid(), if on { 0.12 } else { 0.3 });
        }
    }
    fn fingers(&self, e: &NSEvent) -> bool {
        fingers(e)
    }
    fn clear(&self) -> bool {
        true
    }
    fn relit(&self) {
        dress_window();
        draw(false);
    }
}

// Opening and closing.

/// The file that is still open from last time, if it is this one.
pub fn cached(id: Uuid, path: &str) -> Option<Document> {
    let p = pages().filter(|_| with(|r| r.loaded == Some(id)))?;
    p.document().filter(|d| d.path().is_some_and(|p| nook_core::tray::standard(&p) == nook_core::tray::standard(path)))
}

/// Shows a file that has been opened already. A reader that is open keeps its window where it is.
pub fn present(d: &Document, r: &mut BookRecord, from: Option<Rect>, animated: bool, keyboard: bool) {
    app::never("reader rest");
    let same = with(|x| x.loaded == Some(r.id)) && pages().and_then(|p| p.document()).as_ref() == Some(d);
    if is_open() {
        if same {
            return;
        }
        load(d, r);
        go(r);
        focus_page();
        // Switched while it was still on its way: the new book shows as the picture of the old one comes off.
        if let Some(f) = with(|x| x.flight.clone()).filter(|f| !f.over()) {
            fade(solid(), 0.0);
            f.stop(true);
        }
        return draw(false);
    }

    let was = with(|x| {
        x.turn += 1;
        x.flight.as_ref().and_then(Flight::now)
    });
    if with(|x| x.win.is_none()) {
        let w = Rc::new(Win::new());
        with(|x| x.win = Some(w));
    }
    if !same {
        load(d, r);
    }
    stop_flight();
    if notch().is_open() {
        notch().hide(true);
    }
    let Some((window, pages)) = window().zip(pages()) else { return };
    let frame = target();
    with(|x| x.placing = true);
    window.setFrame_display(cgr(frame), false);
    with(|x| {
        x.placing = false;
        x.open = true;
        x.look.hovering = frame.contains(app::pointer());
        x.look.locked = book::look(|s| s.locked);
        x.since = Date::now().0;
    });
    window.setAlphaValue(0.0);
    window.orderFrontRegardless();
    draw(false);
    chrome(false);
    if let Some(root) = window.contentView() {
        root.layoutSubtreeIfNeeded();
    }
    go(r);
    window.take_keyboard();
    focus_page();
    watch();
    if style() == Style::Focus {
        dim(animated);
    }
    #[cfg(feature = "check")]
    if let Some(b) = board() {
        crate::ui::board::shown::put("reader", &window, &b);
    }

    if animated && motion::moves() {
        let way = Way {
            small: small_end(from, frame),
            whole: frame,
            from: was.map(|w| w.0),
            faint: was
                .map_or_else(|| if style() == Style::Drawer { 1.0 } else { f64::from(from.is_some()) * 0.5 }, |w| w.1),
            opening: true,
            keyboard,
        };
        // At once, under the picture, which then fades off it.
        let landed = || {
            if is_open() {
                fade(solid(), 0.0);
            }
        };
        let f = Flight::new(&pages.picture(window.backingScaleFactor()), &way, landed);
        with(|x| x.flight = Some(f));
    } else {
        fade(solid(), if animated { 0.15 } else { 0.0 });
    }
}

pub fn close(animated: bool, keyboard: bool) {
    book::cancel_read();
    let Some((window, pages)) = window().zip(pages()).filter(|_| is_open()) else { return };
    capture();
    book::save();
    app::never("reader place");
    let (turn, was) = with(|r| {
        r.turn += 1;
        r.open = false;
        (r.look.finding, r.look.going, r.swipe, r.gliding) = (false, false, None, false);
        (r.turn, r.flight.as_ref().and_then(Flight::now))
    });
    unwatch();
    stop_flight();
    undim(animated);
    book::opened_or_closed();
    #[cfg(feature = "check")]
    crate::ui::board::shown::gone("reader");
    // Peeking back soon after is instant, if you would rather have that than the memory.
    let keep = if prefs::string("advanced.readerMemory") == "keep" { 120.0 } else { 1.0 };
    app::soon("reader rest", keep, rest);

    let gone = move |w: &Slip| {
        if with(|r| r.turn == turn) {
            w.orderOut(None);
        }
    };
    if animated && motion::moves() && (window.alphaValue() > 0.0 || was.is_some()) {
        let frame = rect(window.frame());
        let way = Way {
            small: small_end(notch().anchor(), frame),
            whole: frame,
            from: was.map(|w| w.0),
            faint: if style() == Style::Drawer { 1.0 } else { 0.0 },
            opening: false,
            keyboard,
        };
        let f = Flight::new(&pages.picture(window.backingScaleFactor()), &way, || {});
        with(|r| r.flight = Some(f));
        // Hidden only once the picture has been drawn over it, so no frame shows neither.
        drawn(move || gone(&window));
    } else if animated {
        fade(0.0, 0.12);
        app::after(0.13, move || gone(&window));
    } else {
        gone(&window);
    }
}
pub fn toggle(from: Option<Rect>, animated: bool, keyboard: bool) {
    if is_open() { close(animated, keyboard) } else { book::open_current(from, animated, keyboard) }
}

fn stop_flight() {
    let f = with(|r| r.flight.take());
    if let Some(f) = f {
        f.stop(true);
    }
}
/// Lets go of a closed book. PDFKit keeps the whole file for as long as its view is there, so that goes, and the window
/// with it, which is as large as the screen is sharp.
fn rest() {
    if is_open() {
        return;
    }
    stop_flight();
    let (win, told) = with(|r| {
        (r.loaded, r.shut) = (None, None);
        r.dressed.clear();
        (r.win.take(), std::mem::take(&mut r.listening))
    });
    drop(told);
    if let Some(w) = win {
        w.window.makeFirstResponder(None);
        w.pages.show(None);
        w.pages.0.removeFromSuperview();
        w.window.orderOut(None);
        w.window.setContentView(None);
        w.window.close();
    }
    app::after(0.0, app::give_back);
}
/// Before quitting.
pub fn save() {
    if is_open() {
        capture();
    }
}

// The file, and where you are in it.

fn load(d: &Document, r: &mut BookRecord) {
    let Some(p) = pages() else { return };
    app::never("reader place");
    // While it changes files, PDFKit tells of places on the way, which are nobody's.
    let told = with(|x| {
        x.restoring = true;
        x.loaded = Some(r.id);
        x.shut = d.locked().then(|| d.clone());
        std::mem::take(&mut x.listening)
    });
    drop(told);
    p.show((!d.locked()).then_some(d));
    if !d.locked() {
        r.page_count = d.count();
        let page = r.page_index.clamp(0, (r.page_count - 1).max(0));
        if page != r.page_index {
            (r.page_index, r.point_x, r.point_y) = (page, 0.0, 0.0);
        }
    }
    with(|x| {
        (x.since, x.carry, x.swipe, x.gliding) = (Date::now().0, 0.0, None, false);
        x.look = Look {
            title: r.title.clone(),
            asks: d.locked(),
            hovering: x.look.hovering,
            locked: x.look.locked,
            expanded: x.look.expanded,
            ..Look::default()
        };
        x.dressed.clear();
    });
    sync(r);
    dress();
    let told = p.listen(turned, moved);
    with(|x| (x.listening, x.restoring) = (told, false));
}
fn go(r: &BookRecord) {
    let Some(p) = pages() else { return };
    with(|x| x.restoring = true);
    p.go(Place { page: r.page_index, at: Point::new(r.point_x, r.point_y), scale: r.scale });
    with(|x| x.restoring = false);
}
fn sync(r: &BookRecord) {
    with(|x| {
        let l = &mut x.look;
        (l.page, l.count, l.left) = (r.page_index, r.page_count, r.time_left());
        l.bookmarks.clone_from(&r.bookmarks);
    });
}

/// Reads the exact place from the view and keeps it.
pub fn capture() {
    if with(|r| r.restoring) {
        return;
    }
    let (Some(mut r), Some(at)) = (record(), pages().and_then(|p| p.place())) else { return };
    with(|x| {
        if !x.open {
            return;
        }
        let now = Date::now().0;
        let spent = x.carry + now - std::mem::replace(&mut x.since, now);
        x.carry = if at.page == r.page_index {
            spent
        } else {
            r.record_page(spent);
            0.0
        };
    });
    (r.page_index, r.point_x, r.point_y, r.scale) = (at.page, at.at.x, at.at.y, at.scale);
    sync(&r);
    book::commit(r, true);
    draw(false);
}
fn turned() {
    if is_open() {
        capture();
    }
}
/// At most once a second, however long it scrolls.
fn moved() {
    thread_local!(static WAITS: std::cell::Cell<bool> = const { std::cell::Cell::new(false) });
    if with(|r| !r.open || r.restoring) || WAITS.replace(true) {
        return;
    }
    let turn = with(|r| r.turn);
    app::after(1.0, move || {
        WAITS.set(false);
        if with(|r| r.open && r.turn == turn) {
            capture();
        }
    });
}

// What you can do.

pub fn look<T>(f: impl FnOnce(&Look) -> T) -> T {
    with(|r| f(&r.look))
}
fn change(f: impl FnOnce(&mut Look)) {
    with(|r| f(&mut r.look));
    draw(true);
    chrome(true);
}
/// To the page, or to what it asks for first.
fn focus_page() {
    if look(|l| l.asks) {
        return focus(page::MIDDLE, "reader password");
    }
    if let Some((w, p)) = window().zip(pages()) {
        w.makeFirstResponder(Some(&p.0));
    }
}
fn focus(part: usize, field: &str) {
    if let Some(b) = board() {
        b.with(part, |c| c.focus(field));
    }
}
/// Back from a field to the page.
pub fn put_down() {
    change(|l| (l.finding, l.going) = (false, false));
    focus_page();
}
pub fn go_to(page: i64) {
    if let Some(p) = pages() {
        p.go_to(page);
    }
    put_down();
}
pub fn turn(by: i64) {
    if let Some(p) = pages().filter(|_| !look(|l| l.asks)) {
        p.turn(by);
    }
}
pub fn zoom(by: i32) {
    if let Some(p) = pages() {
        p.zoom(by);
    }
}
pub fn start_finding() {
    change(|l| l.finding = true);
    focus(page::BAR, "reader find");
}
pub fn start_going() {
    change(|l| (l.going, l.to) = (true, (l.page + 1).to_string()));
    focus(page::PILL, "reader page");
}
pub fn typed(id: &str, words: String, enter: bool) {
    match id {
        "reader find" => {
            change(|l| (l.find, l.miss) = (words, false));
            if enter {
                find(app::shift_held());
            }
        }
        "reader page" => {
            let to = words.trim().parse::<i64>().ok();
            change(|l| l.to = words);
            if let Some(n) = to.filter(|_| enter) {
                go_to(n - 1);
            }
        }
        "reader password" => {
            change(|l| (l.password, l.wrong) = (words, false));
            if enter {
                unlock();
            }
        }
        _ => {}
    }
}
pub fn find(back: bool) {
    let what = look(|l| l.find.clone());
    if let Some(p) = pages().filter(|_| !what.is_empty()) {
        let miss = !p.find(&what, back, motion::moves());
        change(|l| l.miss = miss);
    }
}
pub fn unlock() {
    let password = with(|r| std::mem::take(&mut r.look.password));
    let Some(d) = with(|r| r.shut.clone()) else { return };
    let opened = d.unlock(&password);
    if !opened {
        change(|l| l.wrong = true);
        app::announce("That password doesn’t open it");
        if let Some(l) = board().and_then(|b| b.with(page::MIDDLE, |c| c.view.layer())).flatten() {
            motion::shake(&l);
        }
        return focus(page::MIDDLE, "reader password");
    }
    if let Some(mut r) = record() {
        load(&d, &mut r);
        go(&r);
        book::commit(r, false);
    }
    draw(false);
    chrome(true);
    focus_page();
}
pub fn toggle_bookmark() {
    if let Some(mut r) = record().filter(|_| !look(|l| l.asks)) {
        r.toggle_bookmark(look(|l| l.page));
        sync(&r);
        book::commit(r, false);
        draw(true);
    }
}
/// The words chosen on the page become a line in Quotes, with the book and the page they came from.
pub fn keep_words() {
    let Some((words, page)) = pages().and_then(|p| p.selected()) else { return objc2_app_kit::NSBeep() };
    if !wisdom::add(&words, &look(|l| l.title.clone()), page.map(|p| p + 1)) {
        return objc2_app_kit::NSBeep();
    }
    app::tick(true);
    app::announce("Kept in Quotes");
    change(|l| l.kept = true);
    app::soon("reader kept", 1.6, || change(|l| l.kept = false));
}
pub fn set_locked(on: bool) {
    book::set_locked(on);
    with(|r| r.look.locked = on);
    if is_open() {
        watch();
        fade(solid(), 0.15);
        draw(true);
    }
}
pub fn toggle_expanded() {
    let Some(w) = window() else { return };
    with(|r| {
        r.look.expanded = !r.look.expanded;
        r.placing = true;
    });
    draw(true);
    let to = target();
    let length = if motion::moves() { 0.32 } else { 0.0 };
    let curve = CAMediaTimingFunction::functionWithControlPoints(0.32, 0.72, 0.0, 1.0);
    smoothly(length, Some(&curve), || w.window_animator().setFrame_display(cgr(to), true));
    app::soon("reader placed", length + 0.05, || with(|r| r.placing = false));
}

// Fingers and keys.

fn fingers(e: &NSEvent) -> bool {
    let Some(p) = pages() else { return false };
    let kind = e.r#type();
    if kind == NSEventType::Magnify || kind == NSEventType::SmartMagnify {
        with(|r| r.swipe = None);
        return p.pinch(e);
    }
    // For mice, and for when macOS keeps pinches from an app that isn't in front.
    if e.modifierFlags().contains(NSEventModifierFlags::Command) {
        with(|r| r.swipe = None);
        let step = if e.hasPreciseScrollingDeltas() { 0.01 } else { 0.1 };
        p.scale_by((e.scrollingDeltaY() * step).exp());
        return true;
    }
    swipe(e, &p)
}
/// Two fingers sideways turn the page, unless the page is wider than the window and has somewhere to go.
fn swipe(e: &NSEvent, p: &Pages) -> bool {
    if !e.hasPreciseScrollingDeltas() {
        return false;
    }
    let (phase, momentum) = (e.phase(), e.momentumPhase());
    if !momentum.is_empty() {
        return with(|r| if momentum == NSEventPhase::Ended { std::mem::take(&mut r.gliding) } else { r.gliding });
    }
    if phase == NSEventPhase::Began {
        with(|r| (r.gliding, r.swipe) = (false, Some(SectionSwipe::default())));
    }
    let Some(mut m) = with(|r| r.swipe) else { return false };
    let other = NSEventModifierFlags::Shift | NSEventModifierFlags::Control | NSEventModifierFlags::Option;
    let at = p.0.convertPoint_fromView(e.locationInWindow(), None);
    let turns = with(|r| r.open && !r.look.asks && r.look.count > 1 && !r.look.finding && !r.look.going)
        && app::buttons() == 0
        && !e.modifierFlags().intersects(other)
        && p.selected().is_none()
        && rect(p.0.bounds()).contains(Point::new(at.x, at.y))
        && p.fits_across();
    if !turns {
        with(|r| r.swipe = None);
        return false;
    }
    if phase == NSEventPhase::Ended || phase == NSEventPhase::Cancelled {
        with(|r| (r.swipe, r.gliding) = (None, m.horizontal));
        if phase == NSEventPhase::Ended && m.step() != 0 {
            turn(m.step().into());
        }
    } else if phase == NSEventPhase::Began || phase == NSEventPhase::Changed {
        let dx = e.scrollingDeltaX();
        m.go(if e.isDirectionInvertedFromDevice() { dx } else { -dx }, e.scrollingDeltaY());
        with(|r| r.swipe = Some(m));
    } else {
        return false;
    }
    m.horizontal
}

fn key(e: &NSEvent) -> bool {
    let (command, option) = (NSEventModifierFlags::Command, NSEventModifierFlags::Option);
    let (shift, control) = (NSEventModifierFlags::Shift, NSEventModifierFlags::Control);
    let mods = held(e.modifierFlags());
    let (typing, asks, locked) = look(|l| (l.finding || l.going, l.asks, l.locked));
    if [123, 124].contains(&e.keyCode()) && !typing {
        let by = if e.keyCode() == 123 { -1 } else { 1 };
        if mods == option && !asks {
            turn(by);
            return true;
        }
        if mods == command | option && book::look(|s| s.shelf_ids().len() > 1) {
            book::step(by, false);
            return true;
        }
    }
    if !mods.contains(command) {
        return false;
    }
    let Some(k) = e.charactersIgnoringModifiers().map(|c| c.to_string().to_lowercase()) else { return false };
    let also = mods - command;
    let plain = also.is_empty();
    match k.as_str() {
        "f" if plain => start_finding(),
        "f" if also == control => toggle_expanded(),
        "g" if plain => find(false),
        "g" if also == shift => find(true),
        "g" if also == option => start_going(),
        "d" if plain => toggle_bookmark(),
        "k" if plain => keep_words(),
        "l" if plain => set_locked(!locked),
        "0" if plain => zoom(0),
        "=" if plain => zoom(1),
        "+" if plain || also == shift => zoom(1),
        "-" if plain => zoom(-1),
        _ => return false,
    }
    true
}

/// Open, a click anywhere else puts the book away, as Quick Look does. Locked, it stays. Nothing is watched when closed.
fn watch() {
    unwatch();
    if !is_open() || look(|l| l.locked) {
        return;
    }
    let all = app::watch(NSEventMask::LeftMouseDown | NSEventMask::RightMouseDown, |e, ours| {
        let dim = with(|r| r.dim.clone());
        let on_dim = || e.window(app::mtm()).zip(dim).is_some_and(|(w, d)| w.windowNumber() == d.windowNumber());
        if !ours || on_dim() {
            close(true, false);
        }
    });
    with(|r| r.clicks = all);
}
fn unwatch() {
    let gone = with(|r| std::mem::take(&mut r.clicks));
    app::unwatch(gone);
}

// How it looks.

/// Locked open and left alone, it fades back so you can see what is behind.
fn solid() -> f64 {
    let faded = look(|l| l.locked && !l.hovering) && prefs::bool("book.ghost");
    if faded { prefs::double("book.ghostOpacity").max(0.12) } else { 1.0 }
}
fn fade(to: f64, length: f64) {
    let Some(w) = window() else { return };
    if length == 0.0 {
        w.setAlphaValue(to);
    } else if w.alphaValue() != to {
        smoothly(length, None, || w.window_animator().setAlphaValue(to));
    }
}
fn smoothly(length: f64, curve: Option<&CAMediaTimingFunction>, change: impl Fn()) {
    let work = RcBlock::new(|c: NonNull<NSAnimationContext>| {
        // SAFETY: it is alive for as long as this runs.
        let c = unsafe { c.as_ref() };
        c.setDuration(length);
        if let Some(t) = curve {
            c.setTimingFunction(Some(t));
        }
        change();
    });
    NSAnimationContext::runAnimationGroup(&work);
}

/// The settings that change how a page looks, live.
pub fn settings_changed() {
    if with(|r| r.win.is_none() || r.loaded.is_none()) {
        return;
    }
    dress();
    if is_open() {
        fade(solid(), 0.15);
        draw(false);
    }
}
/// Setting the filters draws every page again, so only when one of these is different.
fn dress() {
    let now: Vec<String> = ["book.layout", "book.pageLook"].map(prefs::string).into();
    if with(|r| std::mem::replace(&mut r.dressed, now.clone()) == now) {
        return;
    }
    if let Some(p) = pages() {
        p.dress(&now[0], &now[1]);
    }
}

fn target() -> Rect {
    let main = NSScreen::mainScreen(app::mtm());
    let here = main.map_or(Rect::new(0.0, 0.0, 1200.0, 800.0), |s| rect(s.visibleFrame()));
    if look(|l| l.expanded) {
        return here.inset(32.0, 20.0);
    }
    let one = pages().map_or(0.75, |p| p.aspect());
    let aspect = if prefs::string("book.layout") == "twoUp" { one * 2.0 } else { one };
    let screens: Vec<Rect> = NSScreen::screens(app::mtm()).iter().map(|s| rect(s.visibleFrame())).collect();
    let saved = book::look(|s| s.frame.clone());
    style().frame(aspect, here, saved.as_deref(), &screens)
}
/// Where it grows from, or shrinks to.
fn small_end(origin: Option<Rect>, whole: Rect) -> Rect {
    let meets = |a: &Rect, b: Rect| a.x < b.max_x() && b.x < a.max_x() && a.y < b.max_y() && b.y < a.max_y();
    match style() {
        Style::Drawer => return whole.moved(whole.width + 30.0, 0.0),
        Style::QuickLook => {
            let near = |o: &Rect| {
                let all = NSScreen::screens(app::mtm());
                all.iter().map(|s| rect(s.frame())).any(|s| meets(&s, *o) && meets(&s, whole))
            };
            if let Some(o) = origin.filter(|o| !o.is_empty() && near(o)) {
                return o;
            }
        }
        Style::Focus => {}
    }
    // From nowhere in particular: out of its own middle.
    whole.inset(whole.width * 0.055, whole.height * 0.055)
}
fn placed() {
    let kept = with(|r| r.open && !r.placing && !r.look.expanded);
    if let Some(w) = window().filter(|_| kept && style() == Style::QuickLook) {
        book::set_frame(rect(w.frame()));
    }
}

fn dim(animated: bool) {
    let Some((w, s)) = window().zip(NSScreen::mainScreen(app::mtm())) else { return };
    let d = with(|r| r.dim.clone()).unwrap_or_else(|| {
        let d = alerts::overlay(rect(s.frame()), level(3));
        d.setBackgroundColor(Some(&NSColor::blackColor().colorWithAlphaComponent(0.45)));
        d
    });
    d.setIgnoresMouseEvents(cfg!(feature = "check"));
    d.setFrame_display(s.frame(), false);
    d.setAlphaValue(0.0);
    d.orderWindow_relativeTo(NSWindowOrderingMode::Below, w.windowNumber());
    smoothly(if animated { 0.25 } else { 0.0 }, None, || d.window_animator().setAlphaValue(1.0));
    with(|r| r.dim = Some(d));
}
fn undim(animated: bool) {
    let Some(d) = with(|r| r.dim.take()) else { return };
    let length = if animated { 0.18 } else { 0.0 };
    smoothly(length, None, || d.window_animator().setAlphaValue(0.0));
    app::after(length, move || {
        d.orderOut(None);
        d.close();
    });
}

trait Animated {
    fn window_animator(&self) -> Retained<NSWindow>;
}
impl<T: AsRef<NSWindow>> Animated for T {
    fn window_animator(&self) -> Retained<NSWindow> {
        self.as_ref().animator()
    }
}

/// What is over the page, and everything where the window's size puts it.
fn draw(animated: bool) {
    let Some(w) = win() else { return };
    let (b, l) = (&w.board, look(Clone::clone));
    let room = rect(w.root.bounds()).size();
    // Made before anything here is held, as it reads the settings.
    let parts = [
        (page::BAR, Some(page::bar(&l, room.width - 16.0))),
        (page::PILL, (l.count > 0).then(|| page::pill(&l))),
        (page::MIDDLE, page::middle(&l)),
    ];
    w.arrange(room);
    for (i, n) in parts {
        let s = n.as_ref().map(|n| n.measure(f64::INFINITY)).unwrap_or_default();
        let y = match i {
            page::BAR => 8.0,
            page::PILL => room.height - s.height - 8.0,
            _ => (room.height - s.height) / 2.0,
        };
        let r = Rect::new(((room.width - s.width) / 2.0).round(), y.round(), s.width, s.height);
        let p = &w.panes[i];
        p.setHidden(n.is_none());
        p.setFrame(cgr(r));
        p.setCornerRadius(if i == page::MIDDLE && l.asks { 20.0 } else { r.height / 2.0 });
        b.with(i, |c| {
            c.view.setHidden(n.is_none() || i != page::MIDDLE && !l.shows());
            c.view.setFrame(cgr(r));
            if let Some(n) = n {
                c.show(n, Point::default(), 1.0, animated);
            }
        });
    }
    b.look_again();
}
/// The bar and the pill come and go with the pointer.
fn chrome(animated: bool) {
    let Some(b) = board() else { return };
    let on = look(Look::shows);
    let length = if animated { 0.15 } else { 0.0 };
    let to = if on { 1.0 } else { 0.0 };
    let behind = win().map(|w| w.behind.clone());
    let layers = [page::BAR, page::PILL].map(|i| b.with(i, |c| c.view.clone())).into_iter().flatten().chain(behind);
    for v in layers {
        if on {
            v.setHidden(false);
        }
        if let Some(l) = v.layer().filter(|l| f64::from(l.opacity()) != to) {
            fade_to(&l, to, 0.0, length);
        }
        if !on {
            // Out of the way of clicks and VoiceOver too.
            app::after(length, move || v.setHidden(!look(Look::shows)));
        }
    }
}
/// The window's own glass, light or dark.
fn dress_window() {
    let (fill, edge) = surface();
    let Some(w) = win() else { return };
    w.glass.setHidden(crate::notch::stage::solid());
    if let Some(l) = w.desk.layer() {
        still(|| {
            l.setBackgroundColor(Some(&cg(fill)));
            l.setBorderColor(Some(&cg(edge)));
            l.setBorderWidth(0.75);
        });
    }
}

impl Win {
    fn new() -> Self {
        let mtm = app::mtm();
        let ears: Rc<dyn Ears> = Rc::new(Hears);
        let all = Rect::new(0.0, 0.0, 600.0, 800.0);
        let window = Slip::resizable(all, "Nook Book", ears.clone());
        window.setLevel(level(3));
        window.setHasShadow(true);
        window.setMinSize(objc2_core_foundation::CGSize::new(280.0, 260.0));
        window.setCollectionBehavior(
            objc2_app_kit::NSWindowCollectionBehavior::CanJoinAllSpaces
                | objc2_app_kit::NSWindowCollectionBehavior::FullScreenAuxiliary,
        );
        let pane = |round: f64| {
            let g = NSGlassEffectView::new(mtm);
            g.setStyle(NSGlassEffectViewStyle::Regular);
            g.setCornerRadius(round);
            g
        };
        let (root, desk, behind) = (Flipped::new(mtm, all), Flipped::new(mtm, all), Flipped::new(mtm, all));
        let (glass, pages, board) = (pane(ROUND), Pages::new(all), Board::new(all, ears));
        if let Some(l) = desk.layer() {
            l.setCornerRadius(ROUND);
            // SAFETY: a constant that lives as long as the framework.
            l.setCornerCurve(unsafe { kCACornerCurveContinuous });
            l.setMasksToBounds(true);
        }
        desk.setLayerUsesCoreImageFilters(true);
        desk.addSubview(&pages.0);
        root.addSubview(&glass);
        root.addSubview(&desk);
        root.addSubview(&board);
        let panes = [pane(18.0), pane(16.0), pane(16.0)];
        behind.addSubview(&panes[page::BAR]);
        behind.addSubview(&panes[page::PILL]);
        board.addSubview(&behind);
        board.addSubview(&panes[page::MIDDLE]);
        let dots = NSScreen::mainScreen(mtm).map_or(2.0, |s| s.backingScaleFactor());
        for _ in 0..3 {
            board.add(Canvas::new(mtm, all, dots, Rc::new(typed_in)));
        }
        window.setContentView(Some(&root));
        // SAFETY: constants that live as long as AppKit.
        let (went, sized, resized) = unsafe {
            (NSWindowDidMoveNotification, NSWindowDidEndLiveResizeNotification, NSWindowDidResizeNotification)
        };
        let told = vec![
            app::Told::of(went, &window, placed),
            app::Told::of(sized, &window, placed),
            app::Told::of(resized, &window, || draw(false)),
        ];
        board.listen(Some(all));
        app::after(0.0, dress_window);
        Self { window, root, glass, desk, pages, board, behind, panes, _told: told }
    }
    fn arrange(&self, room: Size) {
        let all = Rect::new(0.0, 0.0, room.width, room.height);
        self.glass.setFrame(cgr(all));
        for v in [&self.desk, &self.behind] {
            v.setFrame(cgr(all));
        }
        if rect(self.pages.0.frame()) != all {
            self.pages.0.setFrame(cgr(all));
        }
        if rect(self.board.frame()) != all {
            self.board.setFrame(cgr(all));
            self.board.listen(Some(all));
        }
    }
}
fn typed_in(id: &'static str, words: String, enter: bool) {
    typed(id, words, enter);
}
