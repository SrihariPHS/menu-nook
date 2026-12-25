//! A window of Nook's own, for what isn't in the notch: Flick's pill, floating pages, Settings. It shows canvases and
//! passes the pointer, the keyboard and dropped files to them; what they mean is its `Ears`.

use super::{
    canvas::{Canvas, cgr},
    node::{Act, Grab},
};
use crate::{
    app,
    notch::{
        panel::{self, bare},
        rect,
    },
};
use nook_core::{Point, Rect};
use objc2::{
    AnyThread, DefinedClass, MainThreadOnly, define_class, msg_send, rc::Retained, runtime::AnyObject,
    runtime::ProtocolObject,
};
use objc2_app_kit::{
    NSBackingStoreType, NSDragOperation, NSDraggingDestination, NSDraggingInfo, NSEvent, NSEventType, NSPanel,
    NSResponder, NSTextField, NSTextView, NSTrackingArea, NSTrackingAreaOptions, NSView, NSWindow, NSWindowStyleMask,
};
use objc2_core_foundation::CGPoint;
use objc2_foundation::NSObjectProtocol;
use std::{
    cell::{Cell, RefCell},
    rc::Rc,
};

/// How far something has been dragged, down and to the right being more.
#[derive(Clone, Copy, Debug)]
pub enum Drag {
    By(Point),
    /// Let go of, and how fast it was going, in points a second.
    End(Point, Point),
}

/// What a window's owner is told. Each is asked for by overriding it.
pub trait Ears {
    /// A key no field has seen yet. True: it has been dealt with.
    fn key(&self, _e: &NSEvent) -> bool {
        false
    }
    fn escape(&self) {}
    /// ⌘W
    fn close(&self) {}
    /// It got the keyboard, or lost it.
    fn keyed(&self) {}
    /// Dragging anywhere in it moves something.
    fn drags(&self) -> bool {
        false
    }
    fn drag(&self, _d: Drag) {}
    /// The pointer came into the window, or left it.
    fn over(&self, _on: bool) {}
    /// Fingers on the trackpad, or a wheel. True: it has been dealt with.
    fn fingers(&self, _e: &NSEvent) -> bool {
        false
    }
    /// There is something else under the board, which gets whatever isn't meant for what is drawn on it.
    fn clear(&self) -> bool {
        false
    }
    fn takes_files(&self) -> bool {
        false
    }
    /// Files are held over it, or have gone.
    fn held(&self, _on: bool) {}
    fn dropped(&self, _files: Vec<String>) -> bool {
        false
    }
    /// The Mac went dark, or light.
    fn relit(&self) {}
}

struct Down {
    part: usize,
    path: Vec<String>,
    act: Option<Act>,
    inside: bool,
}
pub struct Ivars {
    ears: Rc<dyn Ears>,
    /// The last is on top.
    parts: RefCell<Vec<Canvas>>,
    down: RefCell<Option<Down>>,
    /// Where the button went down, whether it is being dragged, and the last two places and times.
    from: Cell<Option<Point>>,
    dragging: Cell<bool>,
    last: Cell<(Point, f64)>,
    speed: Cell<Point>,
    hot: Cell<Option<Retained<NSTrackingArea>>>,
    /// The list two fingers began on, which keeps them.
    list: Cell<Option<(usize, &'static str)>>,
}
define_class!(
    // SAFETY: a view that passes what it hears on, and holds nothing that needs care when it goes.
    #[unsafe(super(NSView))]
    #[thread_kind = MainThreadOnly]
    #[name = "NookBoard"]
    #[ivars = Ivars]
    pub struct Board;

    // SAFETY: NSObjectProtocol has no requirements of its own.
    unsafe impl NSObjectProtocol for Board {}

    impl Board {
        #[unsafe(method(isFlipped))]
        fn is_flipped(&self) -> bool {
            true
        }
        #[unsafe(method(acceptsFirstMouse:))]
        fn first_mouse(&self, _e: Option<&NSEvent>) -> bool {
            true
        }
        #[unsafe(method_id(hitTest:))]
        fn hit(&self, p: CGPoint) -> Option<Retained<NSView>> {
            // SAFETY: the view it is in, which is alive, and is asked for on its own thread.
            let q = self.convertPoint_fromView(p, unsafe { self.superview() }.as_deref());
            let through = self.ivars().ears.clear() && self.find(Point::new(q.x, q.y), |_, _| Some(())).is_none();
            // SAFETY: the superclass's own answer to the same question.
            let hit: Option<Retained<NSView>> = unsafe { msg_send![super(self), hitTest: p] };
            // Fields answer for themselves; everything else is drawn, so it is all this view.
            hit.filter(|_| !through).map(|v| {
                let field = v.downcast_ref::<NSTextField>().is_some() || v.downcast_ref::<NSTextView>().is_some();
                if field { v } else { Retained::from(<Self as AsRef<NSView>>::as_ref(self)) }
            })
        }
        #[unsafe(method(mouseDown:))]
        fn down(&self, e: &NSEvent) {
            let p = self.at(e);
            let v = self.ivars();
            v.from.set(Some(p));
            v.dragging.set(false);
            v.last.set((p, e.timestamp()));
            v.speed.set(Point::default());
            let found = self.find(p, |c, q| c.hit(q));
            if let Some((part, hit)) = found {
                if hit.press.is_none() && hit.grab == Some(Grab::Window) {
                    if !cfg!(feature = "check")
                        && let Some(w) = self.window()
                    {
                        w.performWindowDragWithEvent(e);
                    }
                    return;
                }
                if hit.press.is_some() {
                    self.squeeze(part, &hit.path, true);
                }
                *v.down.borrow_mut() = Some(Down { part, path: hit.path, act: hit.press, inside: true });
            }
        }
        #[unsafe(method(mouseDragged:))]
        fn dragged(&self, e: &NSEvent) {
            let v = self.ivars();
            let (p, Some(from)) = (self.at(e), v.from.get()) else { return };
            let by = Point::new(p.x - from.x, p.y - from.y);
            let (was, then) = v.last.replace((p, e.timestamp()));
            let dt = (e.timestamp() - then).max(1.0 / 240.0);
            v.speed.set(Point::new((p.x - was.x) / dt, (p.y - was.y) / dt));
            if !v.dragging.get() && v.ears.drags() && by.x.hypot(by.y) > 8.0 {
                v.dragging.set(true);
                if let Some(d) = v.down.take() {
                    self.squeeze(d.part, &d.path, false);
                }
            }
            if v.dragging.get() {
                return v.ears.drag(Drag::By(by));
            }
            let change = {
                let mut d = v.down.borrow_mut();
                let Some(d) = d.as_mut().filter(|d| d.act.is_some()) else { return };
                let near = by.x.hypot(by.y) < 9.0
                    || self.find(p, |c, q| c.hit(q)).is_some_and(|(part, h)| part == d.part && h.path == d.path);
                (std::mem::replace(&mut d.inside, near) != near).then(|| (d.part, d.path.clone(), near))
            };
            if let Some((part, path, near)) = change {
                self.squeeze(part, &path, near);
            }
        }
        #[unsafe(method(mouseUp:))]
        fn up(&self, e: &NSEvent) {
            let v = self.ivars();
            let p = self.at(e);
            let from = v.from.take().unwrap_or(p);
            if v.dragging.replace(false) {
                return v.ears.drag(Drag::End(Point::new(p.x - from.x, p.y - from.y), v.speed.get()));
            }
            if let Some(Down { part, path, act: Some(act), inside: true }) = v.down.take() {
                self.squeeze(part, &path, false);
                act();
            }
        }
        #[unsafe(method(rightMouseDown:))]
        fn right(&self, e: &NSEvent) {
            let menu = self.find(self.at(e), |c, q| c.hit(q).filter(|h| h.menu.is_some()));
            if let Some(make) = menu.and_then(|(_, h)| h.menu) {
                super::menu::pop(make());
            }
        }
        #[unsafe(method(mouseMoved:))]
        fn moved(&self, e: &NSEvent) {
            self.pointer(Some(self.at(e)));
        }
        #[unsafe(method(mouseEntered:))]
        fn entered(&self, e: &NSEvent) {
            self.ivars().ears.over(true);
            self.pointer(Some(self.at(e)));
        }
        #[unsafe(method(mouseExited:))]
        fn exited(&self, _e: &NSEvent) {
            self.ivars().ears.over(false);
            self.pointer(None);
        }
        #[unsafe(method(scrollWheel:))]
        fn scrolled(&self, e: &NSEvent) {
            use objc2_app_kit::NSEventPhase;
            let v = self.ivars();
            let fine = e.hasPreciseScrollingDeltas();
            // What two fingers begin on, they stay with, however far it glides.
            if !fine || e.phase() == NSEventPhase::Began {
                v.list.set(self.find(self.at(e), |c, q| c.hit(q).and_then(|h| h.list)));
            }
            if let Some((part, list)) = v.list.get() {
                let by = if fine { -e.scrollingDeltaY() } else { -e.scrollingDeltaY() * 24.0 };
                self.with(part, |c| c.scroll(list, by, false));
            }
        }
        #[unsafe(method(viewDidChangeEffectiveAppearance))]
        fn relit(&self) {
            let ears = self.ivars().ears.clone();
            app::after(0.0, move || ears.relit());
        }
    }

    // SAFETY: the signatures are the protocol's.
    unsafe impl NSDraggingDestination for Board {
        #[unsafe(method(wantsPeriodicDraggingUpdates))]
        fn periodic(&self) -> bool {
            false
        }
        #[unsafe(method(draggingEntered:))]
        fn drag_in(&self, s: &ProtocolObject<dyn NSDraggingInfo>) -> NSDragOperation {
            let mask = s.draggingSourceOperationMask();
            let op = [NSDragOperation::Copy, NSDragOperation::Link].into_iter().find(|o| mask.contains(*o));
            let op = op.filter(|_| self.ivars().ears.takes_files() && !files(s).is_empty());
            self.ivars().ears.held(op.is_some());
            op.unwrap_or(NSDragOperation::empty())
        }
        #[unsafe(method(draggingExited:))]
        fn drag_out(&self, _s: Option<&ProtocolObject<dyn NSDraggingInfo>>) {
            self.ivars().ears.held(false);
        }
        #[unsafe(method(performDragOperation:))]
        fn dropped(&self, s: &ProtocolObject<dyn NSDraggingInfo>) -> bool {
            self.ivars().ears.held(false);
            self.ivars().ears.dropped(files(s))
        }
    }
);

fn files(s: &ProtocolObject<dyn NSDraggingInfo>) -> Vec<String> {
    crate::tools::clipboard::files_on(&s.draggingPasteboard())
}

impl Board {
    pub fn new(r: Rect, ears: Rc<dyn Ears>) -> Retained<Self> {
        let takes = ears.takes_files();
        let this = Self::alloc(app::mtm()).set_ivars(Ivars {
            ears,
            parts: RefCell::default(),
            down: RefCell::default(),
            from: Cell::default(),
            dragging: Cell::default(),
            last: Cell::default(),
            speed: Cell::default(),
            hot: Cell::default(),
            list: Cell::default(),
        });
        // SAFETY: NSView's own initialiser, with the frame it takes.
        let this: Retained<Self> = unsafe { msg_send![super(this), initWithFrame: cgr(r)] };
        this.setWantsLayer(true);
        if takes {
            crate::pages::drop::accept(&this);
        }
        this
    }
    /// Another canvas, above those there are. Which one it is comes back.
    pub fn add(&self, c: Canvas) -> usize {
        self.addSubview(&c.view);
        let mut parts = self.ivars().parts.borrow_mut();
        parts.push(c);
        parts.len() - 1
    }
    /// Never from inside another of these.
    pub fn with<T>(&self, part: usize, f: impl FnOnce(&mut Canvas) -> T) -> Option<T> {
        self.ivars().parts.borrow_mut().get_mut(part).map(f)
    }
    fn squeeze(&self, part: usize, path: &[String], down: bool) {
        self.with(part, |c| c.squeeze(path, down));
    }

    /// In this view's points.
    fn at(&self, e: &NSEvent) -> Point {
        let p = self.convertPoint_fromView(e.locationInWindow(), None);
        Point::new(p.x, p.y)
    }
    /// Asks each part that is under `p`, from the top, until one has an answer.
    fn find<T>(&self, p: Point, ask: impl Fn(&Canvas, Point) -> Option<T>) -> Option<(usize, T)> {
        let parts = self.ivars().parts.borrow();
        parts.iter().enumerate().rev().filter(|(_, c)| !c.view.isHidden()).find_map(|(i, c)| {
            let f = rect(c.view.frame());
            f.contains(p).then(|| ask(c, Point::new(p.x - f.x, p.y - f.y))).flatten().map(|t| (i, t))
        })
    }
    /// Tells everything where the pointer is.
    pub fn pointer(&self, p: Option<Point>) {
        let told: Vec<_> = {
            let mut parts = self.ivars().parts.borrow_mut();
            parts
                .iter_mut()
                .flat_map(|c| {
                    let f = rect(c.view.frame());
                    c.moved(p.filter(|p| f.contains(*p)).map(|p| Point::new(p.x - f.x, p.y - f.y)))
                })
                .collect()
        };
        for (act, on) in told {
            act(on);
        }
    }
    /// What is under the pointer may have changed though it stayed still.
    pub fn look_again(&self) {
        let told: Vec<_> = self.ivars().parts.borrow_mut().iter_mut().flat_map(Canvas::look_again).collect();
        for (act, on) in told {
            act(on);
        }
    }

    /// Where the pointer is followed. Elsewhere, moving it wakes nothing.
    pub fn listen(&self, r: Option<Rect>) {
        if let Some(old) = self.ivars().hot.take() {
            self.removeTrackingArea(&old);
        }
        let Some(r) = r else { return };
        let options = NSTrackingAreaOptions::MouseEnteredAndExited
            | NSTrackingAreaOptions::MouseMoved
            | NSTrackingAreaOptions::ActiveAlways;
        // SAFETY: the owner is the view itself, which keeps the area, so it is never told anything after it has gone.
        let area = unsafe {
            NSTrackingArea::initWithRect_options_owner_userInfo(
                NSTrackingArea::alloc(),
                cgr(r),
                options,
                Some(self),
                None,
            )
        };
        self.addTrackingArea(&area);
        self.ivars().hot.set(Some(area));
    }

    #[cfg(feature = "check")]
    pub fn words(&self) -> Vec<String> {
        self.ivars().parts.borrow().iter().flat_map(Canvas::words).collect()
    }
    /// Every button by name, and where it is in the window.
    #[cfg(feature = "check")]
    pub fn buttons(&self) -> Vec<(String, Point)> {
        let parts = self.ivars().parts.borrow();
        let all = parts.iter().rev().flat_map(|c| c.buttons().into_iter().map(|(l, p)| (l, p, c.view.clone())));
        all.map(|(l, p, v)| {
            let q = v.convertPoint_toView(CGPoint::new(p.x, p.y), None);
            (l, Point::new(q.x, q.y))
        })
        .collect()
    }
}

// The window.

pub struct SlipIvars {
    ears: Rc<dyn Ears>,
    asked: Cell<bool>,
}
define_class!(
    // SAFETY: a panel whose own methods only pass things on; nothing needs dropping specially.
    #[unsafe(super(NSPanel, NSWindow, NSResponder))]
    #[thread_kind = MainThreadOnly]
    #[name = "NookSlip"]
    #[ivars = SlipIvars]
    /// Floats over other apps, and has the keyboard only once it is asked to take it.
    pub struct Slip;

    // SAFETY: NSObjectProtocol has no requirements of its own.
    unsafe impl NSObjectProtocol for Slip {}

    impl Slip {
        #[unsafe(method(canBecomeKeyWindow))]
        fn can_key(&self) -> bool {
            // A check never takes the keyboard from whoever is using this Mac. It only says it has it.
            !cfg!(feature = "check") && self.ivars().asked.get()
        }
        #[unsafe(method(isKeyWindow))]
        fn is_key(&self) -> bool {
            if cfg!(feature = "check") {
                self.ivars().asked.get()
            } else {
                // SAFETY: the superclass's own answer to the same question.
                unsafe { msg_send![super(self), isKeyWindow] }
            }
        }
        #[unsafe(method(canBecomeMainWindow))]
        fn can_main(&self) -> bool {
            false
        }
        #[unsafe(method(becomeKeyWindow))]
        fn became(&self) {
            // SAFETY: the superclass's own method, with nothing passed.
            let _: () = unsafe { msg_send![super(self), becomeKeyWindow] };
            self.tell();
        }
        #[unsafe(method(resignKeyWindow))]
        fn resign(&self) {
            // SAFETY: as above.
            let _: () = unsafe { msg_send![super(self), resignKeyWindow] };
            self.ivars().asked.set(false);
            self.tell();
        }
        #[unsafe(method(cancelOperation:))]
        fn cancel(&self, _sender: Option<&AnyObject>) {
            self.ivars().ears.escape();
        }
        #[unsafe(method(performKeyEquivalent:))]
        fn equivalent(&self, e: &NSEvent) -> bool {
            e.r#type() == NSEventType::KeyDown && self.pressed(e) || {
                // SAFETY: the superclass's own answer to the same question.
                unsafe { msg_send![super(self), performKeyEquivalent: e] }
            }
        }
        #[unsafe(method(sendEvent:))]
        fn send(&self, e: &NSEvent) {
            let taken = match e.r#type() {
                NSEventType::KeyDown => self.pressed(e),
                NSEventType::Magnify | NSEventType::SmartMagnify | NSEventType::ScrollWheel => {
                    self.ivars().ears.fingers(e)
                }
                NSEventType::LeftMouseDown | NSEventType::RightMouseDown if self.isResizable() => {
                    self.ivars().asked.set(true);
                    false
                }
                _ => false,
            };
            if !taken {
                // SAFETY: the superclass's own method, given the event it was sent.
                let _: () = unsafe { msg_send![super(self), sendEvent: e] };
            }
        }
    }
);

impl Slip {
    pub fn new(r: Rect, title: &str, ears: Rc<dyn Ears>) -> Retained<Self> {
        Self::made(r, title, ears, NSWindowStyleMask::empty())
    }
    /// One whose edges can be dragged.
    pub fn resizable(r: Rect, title: &str, ears: Rc<dyn Ears>) -> Retained<Self> {
        Self::made(r, title, ears, NSWindowStyleMask::Resizable)
    }
    fn made(r: Rect, title: &str, ears: Rc<dyn Ears>, also: NSWindowStyleMask) -> Retained<Self> {
        let this = Self::alloc(app::mtm()).set_ivars(SlipIvars { ears, asked: Cell::default() });
        let mask = NSWindowStyleMask::Borderless | NSWindowStyleMask::NonactivatingPanel | also;
        // SAFETY: NSPanel's own designated initialiser.
        let w: Retained<Self> = unsafe {
            msg_send![super(this), initWithContentRect: cgr(r), styleMask: mask, backing: NSBackingStoreType::Buffered, defer: true]
        };
        w.setFloatingPanel(true);
        bare(&w);
        w.setTitle(&objc2_foundation::NSString::from_str(title));
        w
    }
    pub fn take_keyboard(&self) {
        self.ivars().asked.set(true);
        self.makeKeyWindow();
        if cfg!(feature = "check") {
            self.tell();
        }
    }
    pub fn give_keyboard(&self) {
        if self.isKeyWindow() {
            self.makeFirstResponder(None);
            self.resignKeyWindow();
        }
    }
    /// Once whatever is going on is over, so the ears may do anything.
    fn tell(&self) {
        let ears = self.ivars().ears.clone();
        app::after(0.0, move || ears.keyed());
    }
    fn pressed(&self, e: &NSEvent) -> bool {
        let ears = &self.ivars().ears;
        let composing = self
            .firstResponder()
            .and_then(|r| r.downcast::<NSTextView>().ok())
            .is_some_and(|f| objc2_app_kit::NSTextInputClient::hasMarkedText(&*f));
        if composing {
            return false;
        }
        if e.keyCode() == 53 {
            ears.escape();
        } else if panel::is_close(e) {
            ears.close();
        } else {
            return ears.key(e) || panel::edits(e, self);
        }
        true
    }
}

/// The windows a check can look at and press in, by name.
#[cfg(feature = "check")]
pub mod shown {
    use super::*;
    type Named = (String, Retained<NSWindow>, Retained<Board>);
    thread_local!(static ALL: RefCell<Vec<Named>> = const { RefCell::new(Vec::new()) });
    pub fn put(name: &str, w: &NSWindow, b: &Board) {
        gone(name);
        ALL.with_borrow_mut(|a| a.push((name.into(), Retained::from(w), Retained::from(b))));
    }
    pub fn gone(name: &str) {
        ALL.with_borrow_mut(|a| a.retain(|x| x.0 != name));
    }
    pub fn all() -> Vec<Named> {
        ALL.with_borrow(Clone::clone)
    }
}
