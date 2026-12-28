//! What is there while the notch is closed: the camera, with something either side of it when there is something to show;
//! or on a screen without one, the top edge bends down a little in the middle.
//! It is the way in, and it shows the one thing that matters now, such as a timer.

use super::{Notch, cutout, notch, panel, rect, shape, stage};
use crate::{
    app, prefs,
    ui::{
        Canvas, Node,
        canvas::{cg, cgr, still},
        motion::{self, Spring},
        node::black,
    },
};
use nook_core::{
    Point, Rect, Size,
    gesture::{Direction, NotchSwipe},
    layout::{self, IslandForm, IslandLook},
};
use objc2::{
    DefinedClass, MainThreadMarker, MainThreadOnly, define_class, msg_send,
    rc::Retained,
    runtime::{AnyObject, ProtocolObject},
};
use objc2_app_kit::{
    NSAutoresizingMaskOptions, NSBackingStoreType, NSDragOperation, NSDraggingDestination, NSDraggingInfo, NSEvent,
    NSEventModifierFlags, NSPanel, NSScreen, NSTrackingArea, NSTrackingAreaOptions, NSView, NSWindowStyleMask,
};
use objc2_core_foundation::CGPoint;
use objc2_foundation::{NSArray, NSNumber, NSObjectProtocol, ns_string};
use objc2_quartz_core::{CAGradientLayer, CAShapeLayer};
use std::cell::{Cell, RefCell};

pub struct Island {
    panel: Retained<NSPanel>,
    view: Retained<IslandView>,
    screen: Retained<NSScreen>,
}

/// The most there is room for on each side of a camera.
const WING: f64 = 120.0;

pub fn form() -> IslandForm {
    let id = prefs::string("notch.islandShape");
    IslandForm::ALL.into_iter().find(|f| f.id() == id).unwrap_or_default()
}

impl Island {
    pub fn new(mtm: MainThreadMarker, screen: &Retained<NSScreen>) -> Option<Self> {
        // A camera is always the way in. Around it is room for what shows either side.
        let camera = cutout(screen);
        let r = match camera {
            Some(c) => Rect { x: c.x - WING, width: c.width + 2.0 * WING, ..c },
            None if prefs::string("notch.island") == "never" => return None,
            None if prefs::string("notch.island") != "always" && crate::live::now().is_none() => return None,
            None => {
                let at = prefs::double("notch.islandPosition");
                layout::island(rect(screen.frame()), rect(screen.visibleFrame()), form(), false, at)?
            }
        };
        let mask = NSWindowStyleMask::Borderless | NSWindowStyleMask::NonactivatingPanel;
        // SAFETY: NSPanel's own designated initialiser.
        let panel: Retained<NSPanel> = unsafe {
            msg_send![NSPanel::alloc(mtm), initWithContentRect: cgr(r), styleMask: mask, backing: NSBackingStoreType::Buffered, defer: false]
        };
        panel::bare(&panel);
        panel.setTitle(ns_string!("Nook Island"));
        let view = IslandView::new(mtm, r.size(), screen, camera.map(|c| c.width));
        crate::pages::accept_drops(&view);
        panel.setContentView(Some(&view));
        let me = Self { panel, view, screen: screen.clone() };
        me.show(false);
        Some(me)
    }
    /// It is there for as long as its screen is, whatever there is to show.
    pub fn on_camera(&self) -> bool {
        self.view.ivars().camera.is_some()
    }
    pub fn is_on(&self, s: &NSScreen) -> bool {
        *self.screen == *s
    }
    pub fn close(self) {
        self.panel.orderOut(None);
        self.panel.setContentView(None);
        self.panel.close();
    }
    pub fn cover(&self, on: bool) {
        if on {
            self.panel.orderOut(None);
        } else if !self.panel.isVisible() {
            self.show(false);
            self.panel.orderFrontRegardless();
        }
    }
    /// Takes up what there is to show now.
    pub fn show(&self, animated: bool) {
        self.view.show(animated);
    }

    fn look(&self) -> IslandLook {
        self.view.ivars().look.get().unwrap_or_else(|| IslandLook::new(form(), Size::default(), None))
    }
    /// What it looks like, on the screen.
    pub fn shape(&self) -> Rect {
        let f = rect(self.panel.frame());
        self.look().rect.moved(f.x, f.y)
    }
    pub fn sag(&self) -> f64 {
        self.look().sag
    }
    /// It hangs from the top edge of the screen, so the notch does too.
    pub fn hangs(&self) -> bool {
        self.on_camera() || form().attached()
    }
    /// Where the pointer opens it, on the screen.
    pub fn target(&self) -> Rect {
        self.view.target()
    }
    #[cfg(feature = "check")]
    /// What it says now, for checks.
    #[cfg(feature = "check")]
    pub fn words(&self) -> Option<Vec<String>> {
        self.view.ivars().words.borrow().as_ref().map(Canvas::words)
    }
    pub fn view(&self) -> &IslandView {
        &self.view
    }
}

pub struct IslandIvars {
    screen: Retained<NSScreen>,
    /// How wide the camera is that it sits around.
    camera: Option<f64>,
    look: Cell<Option<IslandLook>>,
    over: Cell<bool>,
    surface: RefCell<Option<Surface>>,
    words: RefCell<Option<Canvas>>,
    swipe: Cell<NotchSwipe>,
    /// Where the pointer and the window were when ⌥ was held to move it along.
    moving: Cell<Option<(f64, f64)>>,
    pressed: Cell<Option<Point>>,
}
struct Surface {
    shade: Retained<CAGradientLayer>,
    mask: Retained<CAShapeLayer>,
}

define_class!(
    // SAFETY: a view that passes what it hears on to the notch, and holds nothing that needs care when it goes.
    #[unsafe(super(NSView))]
    #[thread_kind = MainThreadOnly]
    #[name = "NookIslandView"]
    #[ivars = IslandIvars]
    pub struct IslandView;

    // SAFETY: NSObjectProtocol has no requirements of its own.
    unsafe impl NSObjectProtocol for IslandView {}

    impl IslandView {
        #[unsafe(method(acceptsFirstMouse:))]
        fn first_mouse(&self, _e: Option<&NSEvent>) -> bool {
            true
        }
        #[unsafe(method_id(hitTest:))]
        fn hit(&self, p: CGPoint) -> Option<Retained<NSView>> {
            // SAFETY: the superclass's own answer to the same question.
            let hit: Option<Retained<NSView>> = unsafe { msg_send![super(self), hitTest: p] };
            hit.map(|_| Retained::from(<Self as AsRef<NSView>>::as_ref(self)))
        }
        #[unsafe(method(mouseEntered:))]
        fn entered(&self, _e: &NSEvent) {
            self.hover(None);
        }
        #[unsafe(method(mouseMoved:))]
        fn moved(&self, e: &NSEvent) {
            self.hover(Some((e.deltaX(), e.deltaY())));
        }
        #[unsafe(method(mouseExited:))]
        fn exited(&self, _e: &NSEvent) {
            self.ivars().swipe.set(NotchSwipe::default());
            self.swell(false);
            notch().left_island();
        }
        #[unsafe(method(scrollWheel:))]
        fn scrolled(&self, e: &NSEvent) {
            let v = self.ivars();
            let on = notch().can_swipe_open() && layout::hover_hit(app::pointer(), Some(self.target()));
            let mut s = v.swipe.get();
            let opens = s.update(Notch::scrolled(e, on), Direction::Down);
            v.swipe.set(s);
            if opens {
                notch().show(Some(v.screen.clone()), false, false, None);
            }
        }
        #[unsafe(method(mouseDown:))]
        fn down(&self, e: &NSEvent) {
            let v = self.ivars();
            let p = app::pointer();
            let moves = v.camera.is_none() && !prefs::bool("notch.islandLocked");
            if moves && e.modifierFlags().contains(NSEventModifierFlags::Option) {
                notch().cancel_hover();
                v.moving.set(self.window().map(|w| (p.x, w.frame().origin.x)));
            } else {
                v.pressed.set(Some(p));
            }
        }
        #[unsafe(method(mouseDragged:))]
        fn dragged(&self, _e: &NSEvent) {
            let v = self.ivars();
            let p = app::pointer();
            if let Some(((x, from), w)) = v.moving.get().zip(self.window()) {
                let (area, f) = (rect(v.screen.visibleFrame()), rect(w.frame()));
                let to = (from + p.x - x).clamp(area.x, area.max_x() - f.width).round();
                w.setFrameOrigin(CGPoint::new(to, f.y));
            } else if crate::pages::pull::going() {
                crate::pages::pull::moved(p);
            } else if let Some(from) = v.pressed.get()
                && crate::pages::pulled(from, p)
            {
                v.pressed.set(None);
            }
        }
        #[unsafe(method(mouseUp:))]
        fn up(&self, _e: &NSEvent) {
            let v = self.ivars();
            if let Some((_, w)) = v.moving.take().zip(self.window()) {
                let (area, f) = (rect(v.screen.visibleFrame()), rect(w.frame()));
                let part = (f.mid_x() - area.mid_x()) / ((area.width - f.width) / 2.0).max(1.0);
                prefs::set_double("notch.islandPosition", part.clamp(-1.0, 1.0));
                return;
            }
            let p = app::pointer();
            if v.pressed.take().is_some_and(|f| (f.x - p.x).hypot(f.y - p.y) < 6.0) {
                notch().click_island(Some(v.screen.clone()));
            } else {
                crate::pages::pull_ended(p);
            }
        }
        #[unsafe(method(isAccessibilityElement))]
        fn is_element(&self) -> bool {
            true
        }
        #[unsafe(method_id(accessibilityRole))]
        fn role(&self) -> Retained<objc2_foundation::NSString> {
            ns_string!("AXButton").into()
        }
        #[unsafe(method_id(accessibilityLabel))]
        fn label(&self) -> Retained<objc2_foundation::NSString> {
            let name = crate::live::now().map_or_else(|| "Nook".into(), |l| l.label);
            objc2_foundation::NSString::from_str(&name)
        }
        #[unsafe(method_id(accessibilityHelp))]
        fn help(&self) -> Retained<objc2_foundation::NSString> {
            ns_string!("Opens Nook").into()
        }
        #[unsafe(method(accessibilityPerformPress))]
        fn press(&self) -> bool {
            notch().click_island(Some(self.ivars().screen.clone()));
            true
        }
    }

    // SAFETY: the signatures are the protocol's.
    unsafe impl NSDraggingDestination for IslandView {
        #[unsafe(method(wantsPeriodicDraggingUpdates))]
        fn periodic(&self) -> bool {
            false
        }
        #[unsafe(method(draggingEntered:))]
        fn drag_in(&self, s: &ProtocolObject<dyn NSDraggingInfo>) -> NSDragOperation {
            notch().drag_over(s)
        }
        #[unsafe(method(draggingExited:))]
        fn drag_out(&self, _s: Option<&ProtocolObject<dyn NSDraggingInfo>>) {
            notch().drag_left();
        }
        #[unsafe(method(performDragOperation:))]
        fn dropped(&self, s: &ProtocolObject<dyn NSDraggingInfo>) -> bool {
            notch().dropped(s)
        }
    }
);

impl IslandView {
    fn new(mtm: MainThreadMarker, size: Size, screen: &Retained<NSScreen>, camera: Option<f64>) -> Retained<Self> {
        let ivars = IslandIvars {
            screen: screen.clone(),
            camera,
            look: Cell::default(),
            over: Cell::default(),
            surface: RefCell::default(),
            words: RefCell::default(),
            swipe: Cell::default(),
            moving: Cell::default(),
            pressed: Cell::default(),
        };
        let all = Rect::new(0.0, 0.0, size.width, size.height);
        let this = Self::alloc(mtm).set_ivars(ivars);
        // SAFETY: NSView's own initialiser, with the frame it takes.
        let this: Retained<Self> = unsafe { msg_send![super(this), initWithFrame: cgr(all)] };
        this.setWantsLayer(true);
        let view = NSView::initWithFrame(NSView::alloc(mtm), cgr(all));
        view.setWantsLayer(true);
        let glass = stage::backdrop(mtm);
        glass.setFrame(cgr(all));
        glass.setAutoresizingMask(
            NSAutoresizingMaskOptions::ViewWidthSizable | NSAutoresizingMaskOptions::ViewHeightSizable,
        );
        view.addSubview(&glass);
        let above = NSView::initWithFrame(NSView::alloc(mtm), cgr(all));
        above.setWantsLayer(true);
        view.addSubview(&above);
        let (shade, mask) = (CAGradientLayer::new(), CAShapeLayer::new());
        shade.setFrame(cgr(all));
        shade.setStartPoint(CGPoint::new(0.5, 1.0));
        shade.setEndPoint(CGPoint::new(0.5, 0.0));
        if let (Some(v), Some(a)) = (view.layer(), above.layer()) {
            // SAFETY: the mask belongs to this layer alone.
            unsafe { v.setMask(Some(&mask)) };
            a.addSublayer(&shade);
        }
        this.addSubview(&view);
        let options = NSTrackingAreaOptions::MouseEnteredAndExited
            | NSTrackingAreaOptions::MouseMoved
            | NSTrackingAreaOptions::InVisibleRect
            | NSTrackingAreaOptions::ActiveAlways;
        // SAFETY: the owner is the view itself, which keeps the area, so it is never told anything after it has gone.
        let area = unsafe {
            NSTrackingArea::initWithRect_options_owner_userInfo(
                <NSTrackingArea as objc2::AnyThread>::alloc(),
                cgr(all),
                options,
                Some(&this),
                None,
            )
        };
        this.addTrackingArea(&area);
        *this.ivars().surface.borrow_mut() = Some(Surface { shade, mask });
        this
    }

    fn target(&self) -> Rect {
        let Some(w) = self.window() else { return Rect::default() };
        let f = rect(w.frame());
        let look = self.ivars().look.get();
        look.map_or(f, |l| l.target(f.size()).moved(f.x, f.y))
    }
    fn hover(&self, motion: Option<(f64, f64)>) {
        let target = self.target();
        let inside = layout::hover_hit(app::pointer(), Some(target));
        let was = self.ivars().over.get();
        self.swell(inside);
        if was && !inside {
            notch().left_island();
        }
        if inside && self.ivars().moving.get().is_none() && !app::option_held() {
            notch().entered(&self.ivars().screen, target, motion);
        }
    }
    fn swell(&self, over: bool) {
        if self.ivars().over.replace(over) != over {
            self.reshape(true);
        }
    }

    fn show(&self, animated: bool) {
        let s = self.bounds().size;
        let size = Size::new(s.width, s.height);
        let live = crate::live::now();
        let camera = self.ivars().camera;
        let look = match camera {
            Some(c) => IslandLook::camera(size, c, live.as_ref().map(|l| l.wings(size.height))),
            None => IslandLook::new(form(), size, live.as_ref().map(|l| l.width(size.height))),
        };
        let same = self.ivars().look.replace(Some(look)) == Some(look);
        self.reshape(animated && !same);
        let mut words = self.ivars().words.borrow_mut();
        let Some(l) = live else {
            if let Some(w) = words.take() {
                w.view.removeFromSuperview();
            }
            return;
        };
        let canvas = words.get_or_insert_with(|| {
            let dots = self.ivars().screen.backingScaleFactor();
            let c = Canvas::new(
                self.mtm(),
                Rect::new(0.0, 0.0, size.width, size.height),
                dots,
                std::rc::Rc::new(|_, _, _| {}),
            );
            self.addSubview(&c.view);
            c
        });
        let page: Node = camera.map_or_else(|| l.node(size.height), |c| l.around(size.height, c)).h(size.height);
        canvas.show(page, Point::new(look.rect.x, 0.0), 1.0, animated);
    }

    fn reshape(&self, animated: bool) {
        let v = self.ivars();
        let (surface, Some(look)) = (v.surface.borrow(), v.look.get()) else { return };
        let Some(s) = surface.as_ref() else { return };
        let b = self.bounds().size;
        let still_life = prefs::string("notch.islandMotion") == "still" || !motion::moves();
        let path = shape::island(&look, v.over.get() && !still_life, Size::new(b.width, b.height));
        // Beside a camera it is as black as the camera.
        let foot = if stage::solid() || v.camera.is_some() { 1.0 } else { stage::foot() };
        let colors: Vec<_> = [0.0, 0.18, 0.55, 1.0].iter().map(|k| cg(black(1.0 - (1.0 - foot) * k))).collect();
        let colors: Vec<&AnyObject> = colors.iter().map(|c| c.as_ref()).collect();
        let stops = [0.0, 0.3, 0.7, 1.0].map(NSNumber::new_f64);
        if animated && !still_life {
            let quick = if prefs::string("notch.islandMotion") == "quick" { 1.6 } else { 1.0 };
            let spring: Spring = motion::tuned(0.34 / quick, if look.live { 0.12 } else { 0.04 });
            let had = motion::shown(&s.mask).and_then(|l| l.downcast::<CAShapeLayer>().ok()).and_then(|l| l.path());
            if let Some(from) = had.or_else(|| s.mask.path()) {
                motion::spring(&s.mask, "path", Some((*from).as_ref()), Some((*path).as_ref()), spring, 0.0, "path");
            }
        }
        still(|| {
            // SAFETY: a gradient's colours are CGColors, which these are.
            unsafe { s.shade.setColors(Some(&NSArray::from_slice(&colors))) };
            s.shade.setLocations(Some(&NSArray::from_retained_slice(&stops)));
            s.mask.setPath(Some(&path));
        });
    }
}
