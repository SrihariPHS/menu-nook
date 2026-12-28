//! Flick's own pill coming out of the camera: what it is doing, what it heard, its answer, and a line to type on. It is
//! only as big as what it has to say, and goes back into the camera when there is nothing more. What is on it is
//! `pages::flick`; this is its window and how it moves.

use super::{notch, rect};
use crate::{
    app,
    pages::flick::{self as page, GAP, PLUS, WAITING, WIDE},
    prefs,
    tools::flick::{self, Stage},
    ui::{
        Align, Canvas, Ink, Node,
        board::{Board, Drag, Ears, Slip},
        canvas::{Flipped, cg, cgr, still},
        dark,
        motion::{self, Flow},
        over,
    },
};
use nook_core::{
    Point, Rect, Size,
    flick::{FlickState, pulled_out},
};
use objc2::{MainThreadOnly, rc::Retained, runtime::AnyObject};
use objc2_app_kit::{NSGlassEffectView, NSGlassEffectViewStyle, NSScreen};
use objc2_core_foundation::CFRetained;
use objc2_core_graphics::{CGMutablePath, CGPath};
use objc2_foundation::{NSArray, NSString, NSValue};
use objc2_quartz_core::{CAKeyframeAnimation, CALayer, CAShapeLayer, CATransform3D};
use std::{cell::RefCell, collections::HashMap, rc::Rc};

/// Room for five in a row and the longest answer. Only what is drawn in it takes clicks.
const ROOM: Size = Size::new(WIDE + 2.0 * (4.0 * (WAITING + GAP) + PLUS + 24.0), 600.0);
const ROUND: f64 = 24.0;

#[derive(Default)]
struct Pill {
    /// A line to type on, or what Flick is doing.
    typing: bool,
    out: bool,
    /// The answer stays until you close it.
    kept: bool,
    /// The answer is put away, and only what Flick is doing shows.
    folded: bool,
    /// The pointer is on it, or was a moment ago: long enough to cross the gap to the +.
    over: bool,
    near: bool,
    /// Files are held over it.
    dropping: bool,
    /// Put away by hand: it stays in the camera until there is something new.
    dismissed: bool,
    was: FlickState,
    /// Where Flick's own pill was let go, on the screen, before this one comes from there.
    arriving: Option<Rect>,
    win: Option<Win>,
}
struct Win {
    window: Retained<Slip>,
    board: Retained<Board>,
    /// Everything of glass, which can't follow a shape that is still moving.
    behind: Retained<Flipped>,
    panes: HashMap<String, (Retained<Flipped>, Retained<NSGlassEffectView>, Rect)>,
    /// The pill while it moves, in one plain colour.
    shape: Retained<CAShapeLayer>,
    mask: Retained<CAShapeLayer>,
    /// The window server lets clicks through where a window looked empty when the app last drew, so what can be pressed
    /// stands on this: the finished shapes, too faint to see.
    floor: Retained<CAShapeLayer>,
    camera: Size,
    left: bool,
    progress: Flow,
    /// Where it comes from, when that isn't the camera.
    landing: Option<Rect>,
    size: Size,
    pull: f64,
}
thread_local! {
    static P: RefCell<Pill> = RefCell::default();
}
fn with<R>(f: impl FnOnce(&mut Pill) -> R) -> R {
    P.with_borrow_mut(f)
}

/// What the page needs to know of it.
#[derive(Clone, Copy)]
pub struct Look {
    pub typing: bool,
    pub kept: bool,
    pub folded: bool,
    pub dropping: bool,
    /// How tall one line of it is. Left of the camera it keeps to the menu bar's height.
    pub row: f64,
}

struct Hears;
impl Ears for Hears {
    fn escape(&self) {
        stop_typing(false);
    }
    fn close(&self) {
        close();
    }
    fn keyed(&self) {
        flick::front();
    }
    fn drags(&self) -> bool {
        true
    }
    fn drag(&self, d: Drag) {
        pulled(d);
    }
    fn takes_files(&self) -> bool {
        true
    }
    fn held(&self, on: bool) {
        with(|p| p.dropping = on && flick::stage() == Stage::On);
        refresh(true);
    }
    fn dropped(&self, files: Vec<String>) -> bool {
        let first = files.first().filter(|_| flick::stage() == Stage::On && !flick::state().pending);
        first.inspect(|f| page::attach(f)).is_some()
    }
    fn relit(&self) {
        refresh(false);
    }
}

pub fn is_out() -> bool {
    with(|p| p.out)
}
fn is_key() -> bool {
    with(|p| p.win.as_ref().map(|w| w.window.clone())).is_some_and(|w| w.isKeyWindow())
}
/// Whether what you press or type now is meant for Flick.
pub fn front() -> bool {
    let (out, over) = with(|p| (p.out, p.over));
    out && (over || is_key())
}

// What brings it out.

/// Something changed in Flick.
pub fn changed() {
    let s = flick::state();
    let was = with(|p| std::mem::replace(&mut p.was, s.clone()));
    if flick::stage() != Stage::On {
        if with(|p| p.typing) {
            refresh(true)
        } else {
            hide()
        }
        return;
    }
    if s.words != was.words || s.working() && !was.working() {
        with(|p| p.folded = false);
    }
    // Another in the row needs you.
    let asked = |id: &str| was.row.iter().any(|o| o.id == id && o.asks);
    let new = s.access != was.access && !s.access.is_empty()
        || s.working() != was.working()
        || s.call != was.call
        || s.unread && !was.unread
        || s.row.iter().any(|o| o.asks && !asked(&o.id));
    let shows = with(|p| {
        p.dismissed &= !new;
        s.active() && !p.dismissed
    });
    if shows {
        show();
    }
    refresh(true);
    settle();
}

/// Its shortcut, its place in the strip, or the dot by the camera.
pub fn open(toggling: bool) {
    if toggling && with(|p| p.typing) && is_key() {
        return close();
    }
    if notch().is_open() {
        notch().hide(true);
    }
    let was = with(|p| {
        p.dismissed = false;
        std::mem::replace(&mut p.typing, true)
    });
    if flick::stage() == Stage::On {
        // Flick notes which app you're in before this takes the keyboard.
        if !was {
            flick::act("opened");
        }
        flick::seen();
    } else {
        flick::find();
    }
    show();
    draw(true);
    focus();
    flick::front();
}
fn focus() {
    let Some((w, b)) = with(|p| p.win.as_ref().map(|w| (w.window.clone(), w.board.clone()))) else { return };
    w.take_keyboard();
    b.with(0, |c| c.focus("flick"));
}
/// Flick's own pill was pushed into the notch: this one grows out of where it was let go.
pub fn arrive(from: Rect) {
    with(|p| p.arriving = Some(from));
    open(false);
}
/// Pulled down out of the notch: it fades where it is, and Flick shows its own again.
pub fn hand_back() {
    if let Some(l) = with(|p| p.win.as_ref().and_then(|w| w.board.layer())) {
        motion::leave(&l, "opacity", 0.0, 0.16);
    }
    with(|p| p.typing = false);
    give_keyboard();
    hide();
}
fn give_keyboard() {
    if let Some(w) = with(|p| p.win.as_ref().map(|w| w.window.clone())) {
        w.give_keyboard();
    }
}

/// Sent, or Esc: back to what it is doing, or away. `sent`: Flick is about to start on it, so it stays out rather than
/// going in and coming straight back.
pub fn stop_typing(sent: bool) {
    with(|p| p.typing = false);
    give_keyboard();
    flick::front();
    if !flick::state().active() && !sent {
        hide();
    } else {
        refresh(true);
        settle();
    }
}
pub fn close() {
    with(|p| (p.dismissed, p.typing) = (true, false));
    flick::seen();
    give_keyboard();
    hide();
}
pub fn kept() -> bool {
    with(|p| p.kept)
}
pub fn keep(on: bool) {
    with(|p| p.kept = on);
    settle();
}
pub fn fold(on: bool) {
    with(|p| p.folded = on);
    refresh(true);
}
/// Another Flick came to the front. If you were typing, you still are.
pub fn turned() {
    if with(|p| p.typing) { focus() } else { flick::seen() }
}

pub fn hovered(on: bool) {
    with(|p| p.over = on);
    if on {
        app::never("flick far");
        app::never("flick away");
        with(|p| p.near = true);
        flick::seen();
    } else {
        app::soon("flick far", 0.7, || {
            with(|p| p.near = false);
            refresh(true);
        });
        settle();
    }
    flick::front();
    refresh(true);
}

/// Goes by itself once it has finished and you have had time to read it.
fn settle() {
    app::never("flick away");
    let s = flick::state();
    let stays = with(|p| !p.out || p.typing || p.over || p.kept);
    if stays || flick::busy() || s.underway() {
        return;
    }
    let time = if s.words.is_empty() { 2.5 } else { (6.0 + s.words.chars().count() as f64 / 22.0).min(25.0) };
    app::soon("flick away", time, || {
        with(|p| p.dismissed = true);
        hide();
    });
}
/// The notch opened over it, or closed again.
pub fn covered(on: bool) {
    if on {
        with(|p| p.typing = false);
        retreat();
    } else if flick::stage() == Stage::On && flick::state().active() && with(|p| !p.dismissed) {
        show();
    }
}

// On the screen.

fn screen() -> Option<Retained<NSScreen>> {
    let all = NSScreen::screens(app::mtm());
    all.iter().find(|s| super::cutout(s).is_some()).or_else(|| NSScreen::mainScreen(app::mtm()))
}

fn show() {
    if notch().is_open() || with(|p| p.out) {
        return;
    }
    app::never("flick gone");
    let Some(s) = screen() else { return };
    let (f, cut) = (rect(s.frame()), super::cutout(&s));
    let mid = cut.map_or(f.mid_x(), |c| c.mid_x());
    let top = if cut.is_some() { f.max_y() } else { rect(s.visibleFrame()).max_y() };
    let camera = cut.map_or(Size::new(120.0, 2.0), |c| c.size());
    let left = cut.is_some() && prefs::string("flick.place") == "left";
    let (wide, x) = if left {
        let wide = ROOM.width.min(mid - camera.width / 2.0 - f.x) + camera.width;
        (wide, mid + camera.width / 2.0 - wide)
    } else {
        let wide = ROOM.width.min(f.width);
        (wide, mid - wide / 2.0)
    };
    let r = Rect::new(x.round(), top - ROOM.height, wide.round(), ROOM.height);
    let from = with(|p| p.arriving.take()).map(|a| {
        // In the window's own terms, from its top left, kept inside it.
        let (w, h) = (a.width.min(r.width), a.height.min(r.height));
        let (x, y) = ((a.x - r.x).clamp(0.0, r.width - w), (r.max_y() - a.max_y()).clamp(0.0, r.height - h));
        Rect::new(x, y, w, h)
    });
    let had = with(|p| {
        let old = p.win.as_mut().filter(|w| rect(w.window.frame()) == r && w.left == left);
        let had = old.map(|w| w.landing = from).is_some();
        if !had && let Some(old) = p.win.take() {
            old.close();
        }
        had
    });
    if !had {
        let win = Win::new(r, camera, left, from, s.backingScaleFactor());
        with(|p| p.win = Some(win));
    }
    with(|p| p.out = true);
    draw(false);
    with(|p| {
        if let Some(w) = &mut p.win {
            w.window.orderFrontRegardless();
            w.go(true);
        }
    });
    crate::live::changed();
    flick::front();
}
fn hide() {
    with(|p| p.kept = false);
    retreat();
}
fn retreat() {
    app::never("flick away");
    if !with(|p| std::mem::take(&mut p.out)) {
        return;
    }
    with(|p| {
        (p.over, p.near) = (false, false);
        if let Some(w) = &mut p.win {
            w.board.listen(None);
            w.go(false);
        }
    });
    flick::watch_level(false);
    flick::front();
    crate::live::changed();
    app::soon("flick gone", 0.6, || {
        let gone = with(|p| if p.out { None } else { p.win.take() });
        if let Some(w) = gone {
            w.close();
            crate::ui::text::rest();
            app::after(0.0, app::give_back);
        }
    });
}

/// Something changed. Drawn once for all of what changes in this turn of the loop.
pub fn refresh(animated: bool) {
    thread_local!(static WAITS: std::cell::Cell<Option<bool>> = const { std::cell::Cell::new(None) });
    if with(|p| !p.out) {
        return;
    }
    let before = WAITS.replace(Some(animated || WAITS.get() == Some(true)));
    if before.is_none() {
        app::after(0.0, || {
            if let Some(animated) = WAITS.take().filter(|_| with(|p| p.out)) {
                draw(animated);
            }
        });
    }
}

fn draw(animated: bool) {
    let Some((board, look)) = with(|p| {
        let w = p.win.as_ref()?;
        let row = if w.left { (w.camera.height - 4.0).max(30.0) } else { 48.0 };
        let look = Look { typing: p.typing, kept: p.kept, folded: p.folded, dropping: p.dropping, row };
        Some((w.board.clone(), look))
    }) else {
        return;
    };
    // The page reads Flick and the settings, so it is made before anything here is held.
    let page = page::page(&look);
    let size = page.measure(f64::INFINITY);
    let near = with(|p| p.near);
    let row = with(|p| {
        let w = p.win.as_mut()?;
        w.size = size;
        Some((w.rest(size), w.left))
    });
    let Some((rest, left)) = row else { return };
    let beside = page::beside(&look, rest, left, near);
    let mut panes = vec![("pill".to_owned(), rest, ROUND)];
    panes.extend(beside.iter().map(|(id, r, _)| (id.clone(), *r, ROUND.min(r.height / 2.0))));
    let all = rect(board.bounds());
    let row = beside.into_iter().map(|(id, r, n)| n.key(id).at(Align::Start, Align::Start).shift(r.x, r.y));
    let row: Node = over(row.collect()).size(all.width, all.height);
    board.with(0, |c| c.show(page, Point::new(rest.x, rest.y), 1.0, animated));
    board.with(1, |c| c.show(row, Point::default(), 1.0, animated));
    with(|p| {
        if let Some(w) = &mut p.win {
            w.settle_panes(&panes, animated);
        }
    });
    board.look_again();
    let s = flick::state();
    flick::watch_level(s.call && !s.working() && !s.muted);
    // What counts up is drawn again when its next second comes, for as long as it can be seen.
    if let Some(since) = s.call_started.filter(|_| s.call) {
        let gone = nook_core::Date::now().since(since);
        app::soon("flick seconds", 1.02 - gone.rem_euclid(1.0), || refresh(false));
    }
}

/// Pulled down out of the notch, it goes back to being Flick's own. Up, it only gives a little.
fn pulled(d: Drag) {
    let (by, gone) = match d {
        Drag::By(p) => (p.y, false),
        Drag::End(p, speed) => (p.y.max(p.y + speed.y * 0.1), true),
    };
    let back = with(|p| {
        let w = p.win.as_mut()?;
        let l = w.board.layer()?;
        if gone {
            if !pulled_out(by) {
                let from = std::mem::take(&mut w.pull);
                still(|| l.setSublayerTransform(CATransform3D::new_translation(0.0, 0.0, 0.0)));
                if motion::moves() {
                    let s = motion::tuned(0.4, 0.2);
                    motion::arrive(&l, "sublayerTransform.translation.y", from, 0.0, s, 0.0, "pull");
                }
            }
            return Some(pulled_out(by));
        }
        let next = if by > 0.0 { by } else { -12.0 * (-by / 60.0).tanh() };
        let ticks = pulled_out(next) != pulled_out(w.pull);
        w.pull = next;
        still(|| l.setSublayerTransform(CATransform3D::new_translation(0.0, next, 0.0)));
        if ticks {
            app::tick(true);
        }
        Some(false)
    });
    if back == Some(true) {
        flick::dock::give_back();
    }
}

/// The colours of what floats by itself: glass with this over it, or plain where glass isn't wanted.
pub fn surface() -> (Ink, Ink) {
    let (dark, solid) = (dark(), super::stage::solid());
    let base = |a| if dark { Ink(0.022, 0.022, 0.022, a) } else { Ink(0.985, 0.985, 0.985, a) };
    match (solid, dark) {
        (true, true) => (plain(), Ink(1.0, 1.0, 1.0, 0.5)),
        (true, false) => (plain(), Ink(0.0, 0.0, 0.0, 0.5)),
        (false, true) => (base(0.62), Ink(1.0, 1.0, 1.0, 0.14)),
        (false, false) => (base(0.62), Ink(1.0, 1.0, 1.0, 0.45)),
    }
}
fn plain() -> Ink {
    if dark() { Ink(0.118, 0.118, 0.118, 1.0) } else { Ink(0.925, 0.925, 0.925, 1.0) }
}

impl Win {
    fn new(r: Rect, camera: Size, left: bool, landing: Option<Rect>, dots: f64) -> Self {
        let mtm = app::mtm();
        let ears: Rc<dyn Ears> = Rc::new(Hears);
        let all = Rect::new(0.0, 0.0, r.width, r.height);
        let window = Slip::new(r, "Flick in Nook", ears.clone());
        let board = Board::new(all, ears);
        let (behind, front) = (Flipped::new(mtm, all), Flipped::new(mtm, all));
        let (shape, mask, floor) = (CAShapeLayer::new(), CAShapeLayer::new(), CAShapeLayer::new());
        floor.setFillColor(Some(&cg(Ink(0.0, 0.0, 0.0, 0.01))));
        if let Some(l) = front.layer() {
            l.addSublayer(&floor);
            l.addSublayer(&shape);
        }
        board.addSubview(&behind);
        board.addSubview(&front);
        for _ in 0..2 {
            let mut c = Canvas::new(mtm, all, dots, Rc::new(page::typed));
            c.spring = Some(motion::tuned(0.34, 0.1));
            hidden(&c.view);
            board.add(c);
        }
        hidden(&behind);
        window.setContentView(Some(&board));
        #[cfg(feature = "check")]
        {
            crate::ui::board::shown::put("flick", &window, &board);
            // Slowed down, so a picture can be taken on the way.
            if let (Ok(s), Some(l)) = (std::env::var("NOOK_SPEED"), board.layer()) {
                objc2_quartz_core::CAMediaTiming::setSpeed(&*l, s.parse().unwrap_or(1.0));
            }
        }
        let progress = Flow::new(0.0);
        let (panes, size) = (HashMap::new(), Size::new(WIDE, 48.0));
        Self { window, board, behind, panes, shape, mask, floor, camera, left, progress, landing, size, pull: 0.0 }
    }
    fn close(self) {
        #[cfg(feature = "check")]
        crate::ui::board::shown::gone("flick");
        self.window.orderOut(None);
        self.window.setContentView(None);
        self.window.close();
    }

    fn wide(&self) -> f64 {
        self.board.bounds().size.width
    }
    /// Its place under the camera, or beside it.
    fn rest(&self, s: Size) -> Rect {
        if self.left {
            Rect::new(self.wide() - self.camera.width - GAP - s.width, 2.0, s.width, s.height)
        } else {
            Rect::new((self.wide() - s.width) / 2.0, self.camera.height + GAP, s.width, s.height)
        }
    }

    /// Glass under each thing that has it. It grows at once behind a clip that takes its time, and shrinks after it.
    fn settle_panes(&mut self, want: &[(String, Rect, f64)], animated: bool) {
        self.panes.retain(|id, (clip, ..)| {
            let stays = want.iter().any(|w| w.0 == *id);
            if !stays {
                clip.removeFromSuperview();
            }
            stays
        });
        let solid = super::stage::solid();
        self.behind.setHidden(solid);
        let spring = motion::tuned(0.34, 0.1);
        let floor = CGMutablePath::new();
        for (id, r, round) in want {
            // SAFETY: the corners are no more than half as big as the box, and no transform is given.
            unsafe { CGMutablePath::add_rounded_rect(Some(&floor), std::ptr::null(), cgr(*r), *round, *round) };
            let (clip, glass, had) = self.panes.entry(id.clone()).or_insert_with(|| {
                let clip = Flipped::new(self.window.mtm(), *r);
                let glass = NSGlassEffectView::new(self.window.mtm());
                glass.setStyle(NSGlassEffectViewStyle::Regular);
                glass.setCornerRadius(*round);
                clip.addSubview(&glass);
                clip.setClipsToBounds(true);
                self.behind.addSubview(&clip);
                (clip, glass, Rect::default())
            });
            if had == r {
                continue;
            }
            let was = std::mem::replace(had, *r);
            let moves = animated && !was.is_empty() && motion::moves();
            let most = Size::new(r.width.max(was.width), r.height.max(was.height));
            let full = |s: Size| cgr(Rect::new(0.0, 0.0, s.width, s.height));
            let glides = moves.then(|| clip.layer()).flatten().map(|l| {
                let now = motion::shown(&l).unwrap_or_else(|| l.clone());
                (l, now.position(), now.bounds())
            });
            glass.setFrame(full(if moves { most } else { r.size() }));
            clip.setFrame(cgr(*r));
            let Some(l) = clip.layer() else { continue };
            still(|| {
                l.setCornerRadius(*round);
                l.setMasksToBounds(true);
            });
            let Some((l, p, b)) = glides else { continue };
            // SAFETY: plain numbers in boxes.
            let (p, to, b, size) = unsafe {
                let (p, to) = (NSValue::valueWithPoint(p), NSValue::valueWithPoint(l.position()));
                (p, to, NSValue::valueWithRect(b), NSValue::valueWithRect(l.bounds()))
            };
            motion::spring(&l, "position", Some(&p), Some(&to), spring, 0.0, "went");
            motion::spring(&l, "bounds", Some(&b), Some(&size), spring, 0.0, "grew");
            if most != r.size() {
                let glass = glass.clone();
                let to = full(r.size());
                app::soon("flick glass", 0.4, move || glass.setFrame(to));
            }
        }
        still(|| self.floor.setPath(Some(&floor)));
        let around = want.iter().map(|w| w.1).reduce(|a, b| {
            let (x, y) = (a.x.min(b.x), a.y.min(b.y));
            Rect::new(x, y, a.max_x().max(b.max_x()) - x, a.max_y().max(b.max_y()) - y)
        });
        self.board.listen(around);
    }

    /// Out of the camera, or back into it.
    fn go(&mut self, out: bool) {
        let moves = motion::moves();
        let arrives = self.landing.is_some() && out;
        let spring = match (out, arrives) {
            (true, true) => motion::tuned(0.46, 0.14),
            (true, false) => motion::tuned(0.5, 0.2),
            _ => motion::tuned(0.34, 0.0),
        };
        if let Some(l) = self.board.layer().filter(|_| out) {
            l.removeAnimationForKey(&NSString::from_str("opacity"));
            still(|| l.setSublayerTransform(CATransform3D::new_translation(0.0, 0.0, 0.0)));
            self.pull = 0.0;
        }
        let now = motion::now();
        if arrives {
            self.progress = Flow::new(0.0);
        }
        self.progress.go(if out { 1.0 } else { 0.0 }, spring, now);
        let length = spring.settles().clamp(0.1, 1.2);
        let count = (length * 60.0).ceil() as usize;
        let paths: Vec<_> = (0..=count).map(|i| self.outline(self.progress.value(now + i as f64 / 60.0))).collect();
        let last = self.outline(self.progress.to);
        still(|| {
            self.shape.setFillColor(Some(&cg(plain())));
            for l in [&self.shape, &self.mask] {
                l.setPath(Some(&last));
                play(l, &paths, count as f64 / 60.0);
            }
        });
        let (Some(content), Some(row), Some(behind)) = (self.layer(0), self.layer(1), self.behind.layer()) else {
            return;
        };
        let to = if out { 1.0 } else { 0.0 };
        // Glass once it is in place; the plain shape until then.
        let (wait, fade) = if out { (if moves { 0.3 } else { 0.0 }, 0.2) } else { (0.0, 0.06) };
        fade_to(&behind, to, wait, fade);
        fade_to(&self.shape, 1.0 - to, wait, fade);
        let wait = match (out && moves, arrives) {
            (true, true) => 0.26,
            (true, false) => 0.13,
            _ => 0.0,
        };
        for l in [&content, &row] {
            fade_to(l, to, wait, if out { 0.2 } else { 0.1 });
            if out && moves {
                motion::arrive(l, "transform.translation.y", -14.0, 0.0, motion::tuned(0.36, 0.1), wait, "came");
            }
        }
        // Never past the edge of the pill while it is still growing.
        // SAFETY: the mask belongs to this layer alone.
        unsafe { content.setMask(if out && moves { Some(&self.mask) } else { None }) };
        if out {
            let settled = move || {
                with(|p| {
                    if let Some(w) = p.win.as_mut().filter(|_| p.out) {
                        w.landing = None;
                        // SAFETY: as above.
                        w.layer(0).inspect(|l| unsafe { l.setMask(None) });
                    }
                });
            };
            app::soon("flick settled", length, settled);
        } else {
            app::never("flick settled");
            self.landing = None;
        }
    }
    fn layer(&self, part: usize) -> Option<Retained<CALayer>> {
        self.board.with(part, |c| c.view.layer()).flatten()
    }

    /// The pill on its way: `t` 0 inside the camera, 1 in its place. A neck holds on to the camera until it is nearly
    /// clear.
    fn outline(&self, t: f64) -> CFRetained<CGPath> {
        let end = self.rest(self.size);
        let mix = |a: f64, b: f64, k: f64| a + (b - a) * k;
        if let Some(f) = self.landing {
            let r = Rect::new(
                mix(f.x, end.x, t),
                mix(f.y, end.y, t),
                mix(f.width, end.width, t).max(20.0),
                mix(f.height, end.height, t).max(8.0),
            );
            return join(r, None);
        }
        let (wide, cam) = (self.wide(), self.camera);
        // From the camera's own shape: it stretches out of it rather than growing from nothing.
        let home = if self.left {
            Rect::new(wide - cam.width, 0.0, cam.width - 6.0, (cam.height - 2.0).max(1.0))
        } else {
            Rect::new((wide - cam.width) / 2.0 + 4.0, 0.0, cam.width - 8.0, (cam.height - 2.0).max(1.0))
        };
        let step = t.clamp(0.0, 1.0);
        let grown = step * step * (3.0 - 2.0 * step) + (t - step);
        let (w, h) = (mix(home.width, end.width, grown).max(20.0), mix(home.height, end.height, t).max(8.0));
        let x = if self.left { mix(home.max_x(), end.max_x(), t) - w } else { (wide - w) / 2.0 };
        let r = Rect::new(x, mix(home.y, end.y, t), w, h);
        let hold = 1.0 - ((t - 0.35) / 0.5).clamp(0.0, 1.0);
        let neck = (hold > 0.01 && t > 0.02).then(|| {
            if self.left {
                let (x0, x1, y) = (wide - cam.width + 4.0, r.max_x() - 12.0, cam.height / 2.0);
                let a = (cam.height / 2.0 - 3.0).max(0.0);
                let b = a.min(h / 2.0 - 4.0).max(0.0) * hold;
                let m = (x0 + x1) / 2.0;
                [(x0, y - a), (m, y - b * 0.7), (x1, y - b), (x1, y + b), (m, y + b * 0.7), (x0, y + a)]
            } else {
                let (y0, y1, x) = ((cam.height - 4.0).max(0.0), r.y + 12.0, wide / 2.0);
                let a = cam.width / 2.0 - 8.0;
                let b = a.min(w / 2.0 - 14.0).max(0.0) * (0.35 + 0.65 * hold) * hold;
                [(x - a, y0), (x - b, y0 + 3.0), (x - b, y1), (x + b, y1), (x + b, y0 + 3.0), (x + a, y0)]
            }
        });
        join(r, neck)
    }
}

/// A rounded box, with a neck of two curves joined on to it.
fn join(r: Rect, neck: Option<[(f64, f64); 6]>) -> CFRetained<CGPath> {
    let round = ROUND.min(r.height / 2.0).min(r.width / 2.0);
    // SAFETY, for each: the corners are no more than half as big as the box, no transform is given, which means none, and
    // the path is made here.
    let body = unsafe { CGPath::with_rounded_rect(cgr(r), round, round, std::ptr::null()) };
    let Some([a, c1, b, d, c2, e]) = neck else { return body };
    let q = CGMutablePath::new();
    let p = Some(&*q);
    unsafe {
        CGMutablePath::move_to_point(p, std::ptr::null(), a.0, a.1);
        CGMutablePath::add_quad_curve_to_point(p, std::ptr::null(), c1.0, c1.1, b.0, b.1);
        CGMutablePath::add_line_to_point(p, std::ptr::null(), d.0, d.1);
        CGMutablePath::add_quad_curve_to_point(p, std::ptr::null(), c2.0, c2.1, e.0, e.1);
    }
    CGMutablePath::close_subpath(p);
    CGPath::new_copy_by_unioning_path(Some(&body), Some(&q), false).unwrap_or(body)
}

/// Until it fades in.
fn hidden(v: &Flipped) {
    if let Some(l) = v.layer() {
        still(|| l.setOpacity(0.0));
    }
}
fn play(l: &CALayer, paths: &[CFRetained<CGPath>], length: f64) {
    let a = CAKeyframeAnimation::animationWithKeyPath(Some(&NSString::from_str("path")));
    let one = |p: &CFRetained<CGPath>| {
        let o: &AnyObject = (**p).as_ref();
        // SAFETY: a Core Foundation object can be kept like any other.
        unsafe { Retained::retain(std::ptr::from_ref(o).cast_mut()) }
    };
    let all: Vec<_> = paths.iter().filter_map(one).collect();
    // The neck comes and goes, so one outline isn't blended into the next.
    // SAFETY: paths are what the key path holds, and the mode is a constant.
    unsafe {
        a.setValues(Some(&NSArray::from_retained_slice(&all)));
        a.setCalculationMode(objc2_quartz_core::kCAAnimationDiscrete);
    }
    motion::set_length(&a, length);
    motion::add(l, &a, "path");
}
/// From however solid it is now.
pub fn fade_to(l: &CALayer, to: f64, wait: f64, length: f64) {
    let from = motion::shown(l).map_or(l.opacity(), |p| p.opacity());
    still(|| l.setOpacity(to as f32));
    motion::fade(l, f64::from(from), to, wait, length);
}
