//! Everything in the notch's window. Core Animation does all the moving: the hood's outline, the page riding in it and the
//! strip below are worked out once, handed over as keyframes, and play in the system's compositor. Nothing here runs per
//! frame, so being busy can't make the motion stutter.

use super::{notch, shape};
use crate::ui::{
    Canvas,
    canvas::{cg, cgr, still},
    motion::{self, Spring},
    node::black,
};
use nook_core::{
    Point, Rect, Size,
    hood::{Hood, Opening},
};
use objc2::{DefinedClass, MainThreadMarker, MainThreadOnly, define_class, msg_send, rc::Retained, runtime::AnyObject};
use objc2_app_kit::{
    NSAppearance, NSAppearanceCustomization, NSAppearanceNameDarkAqua, NSDragOperation, NSDraggingContext,
    NSDraggingDestination, NSDraggingInfo, NSDraggingItem, NSDraggingSession, NSDraggingSource, NSEvent,
    NSGlassEffectView, NSGlassEffectViewStyle, NSImage, NSTrackingArea, NSTrackingAreaOptions, NSView,
    NSVisualEffectBlendingMode, NSVisualEffectMaterial, NSVisualEffectState, NSVisualEffectView, NSWorkspace,
};
use objc2_core_foundation::{CFRetained, CGPoint, CGRect, CGSize};
use objc2_core_graphics::{CGMutablePath, CGPath};
use objc2_foundation::{NSArray, NSNumber, NSObjectProtocol, NSString, NSValue};
use objc2_quartz_core::{
    CAAnimation, CAAnimationGroup, CAGradientLayer, CAKeyframeAnimation, CALayer, CAMediaTiming, CAShapeLayer,
    CATransform3D, NSValueCATransform3DAdditions, kCAFillModeBoth,
};
use std::cell::Cell;

pub const CANVAS: Size = Size::new(1200.0, 800.0);
/// The strip floats this far below the hood.
pub const DOCK_GAP: f64 = 9.0;
pub const LEAD: f64 = 340.0;
pub const TAIL: f64 = 80.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Part {
    Lead,
    Tail,
    Dock,
    Page,
}
impl Part {
    pub const ALL: [Part; 4] = [Self::Lead, Self::Tail, Self::Dock, Self::Page];
}

/// One number on a spring, readable at any moment. Asked to go elsewhere on the way, it keeps its place and its speed.
#[derive(Clone, Copy)]
struct Flow {
    from: f64,
    to: f64,
    push: f64,
    spring: Spring,
    began: f64,
}

impl Flow {
    fn new(v: f64) -> Self {
        Self { from: v, to: v, push: 0.0, spring: Spring { duration: 0.1, bounce: 0.0 }, began: 0.0 }
    }
    fn still(&self) -> bool {
        self.from == self.to && self.push == 0.0
    }
    fn value(&self, now: f64) -> f64 {
        let t = (now - self.began).max(0.0);
        if self.still() { self.to } else { self.from + self.spring.value(self.to - self.from, self.push, t) }
    }
    fn go(&mut self, to: f64, spring: Spring, now: f64) {
        let t = (now - self.began).max(0.0);
        let push = if self.still() { 0.0 } else { self.spring.velocity(self.to - self.from, self.push, t) };
        *self = Self { from: self.value(now), to, push, spring, began: now };
    }
}

/// What the notch grows out of, and what it grows to.
#[derive(Clone, Copy, PartialEq)]
pub struct Form {
    pub open: bool,
    /// The whole hood, the camera's strip included.
    pub size: Size,
    pub rest: Size,
    /// How far what it grows out of is off the camera's middle.
    pub lean: f64,
    pub strip: f64,
    pub floating: bool,
    pub rest_sag: f64,
    pub scale: f64,
    pub dock: Size,
    pub dock_shows: bool,
}

pub struct Stage {
    pub host: Retained<Host>,
    hood: Retained<NSView>,
    glass: Retained<NSVisualEffectView>,
    shade: Retained<CAGradientLayer>,
    cover: Retained<CALayer>,
    pages: Retained<NSView>,
    dock_view: Retained<NSView>,
    dock_glass: Retained<NSView>,
    mask: Retained<CAShapeLayer>,
    rim: Retained<CAShapeLayer>,
    /// The window server lets clicks through wherever a window looks empty, and it looks when the app draws, not while
    /// Core Animation plays. So everything that can be pressed stands on this: the finished shape, never moving, and too
    /// faint to see.
    floor: Retained<CAShapeLayer>,
    pub lead: Canvas,
    pub tail: Canvas,
    pub dock: Canvas,
    /// Home and the page before this one stay made, so going back is instant.
    made: Vec<(String, Canvas)>,
    pub shown: String,
    progress: Flow,
    width: Flow,
    height: Flow,
    gather: Flow,
    spread: f64,
    pub form: Form,
    leaving: u64,
    pub settles: f64,
}

struct Look {
    path: CFRetained<CGPath>,
    presence: f64,
    content: f64,
    dock_shown: f64,
    shade: f64,
    stops: Retained<NSArray<NSNumber>>,
    edge: f64,
    page: CATransform3D,
    dock: CATransform3D,
}

fn layered(mtm: MainThreadMarker) -> Retained<NSView> {
    let v = NSView::new(mtm);
    v.setWantsLayer(true);
    v
}
fn layer(v: &NSView) -> Retained<CALayer> {
    // Every view here asked for one when it was made.
    v.layer().unwrap_or_default()
}

/// The same dark blur whether or not the notch has the keyboard.
pub fn backdrop(mtm: MainThreadMarker) -> Retained<NSVisualEffectView> {
    let v = NSVisualEffectView::new(mtm);
    v.setBlendingMode(NSVisualEffectBlendingMode::BehindWindow);
    v.setMaterial(NSVisualEffectMaterial::HUDWindow);
    // SAFETY: a constant that lives as long as AppKit.
    v.setAppearance(NSAppearance::appearanceNamed(unsafe { NSAppearanceNameDarkAqua }).as_deref());
    v.setState(NSVisualEffectState::Active);
    v
}

/// How dark the glass stays at its foot, however clear it is set to be, so small words can be read on it.
pub fn foot() -> f64 {
    0.78 - 0.34 * crate::prefs::double("notch.glass").clamp(0.0, 1.0)
}
/// Whether glass should be plain black instead.
pub fn solid() -> bool {
    let w = NSWorkspace::sharedWorkspace();
    w.accessibilityDisplayShouldIncreaseContrast() || w.accessibilityDisplayShouldReduceTransparency()
}

impl Stage {
    pub fn new(mtm: MainThreadMarker, size: Size, dots: f64, form: Form) -> Self {
        let bounds = Rect::new(0.0, 0.0, size.width, size.height);
        let host = Host::new(mtm, bounds);
        let (hood, pages, shades, dock_view) = (layered(mtm), layered(mtm), layered(mtm), layered(mtm));
        let glass = backdrop(mtm);
        let (mask, rim, floor) = (CAShapeLayer::new(), CAShapeLayer::new(), CAShapeLayer::new());
        let (shade, cover) = (CAGradientLayer::new(), CALayer::new());
        let typed = super::typed;
        let canvas = |r: Rect| Canvas::new(mtm, r, dots, typed);
        let lead = canvas(Rect::default());
        let tail = canvas(Rect::default());
        let dock = canvas(Rect::default());

        let dock_glass: Retained<NSView> = {
            let g = NSGlassEffectView::new(mtm);
            g.setStyle(NSGlassEffectViewStyle::Clear);
            g.setCornerRadius(18.0);
            Retained::into_super(g)
        };
        host.setWantsLayer(true);
        let root = layer(&host);
        root.setMasksToBounds(false);
        floor.setFillColor(Some(&cg(black(0.01))));
        root.addSublayer(&floor);
        // SAFETY: the mask belongs to this layer alone.
        unsafe { layer(&hood).setMask(Some(&mask)) };
        rim.setFillColor(None);
        rim.setLineWidth(3.0);

        shade.setAnchorPoint(CGPoint::new(0.5, 1.0));
        shade.setStartPoint(CGPoint::new(0.5, 1.0));
        shade.setEndPoint(CGPoint::new(0.5, 0.0));
        cover.setBackgroundColor(Some(&cg(black(1.0))));
        layer(&shades).addSublayer(&shade);
        layer(&shades).addSublayer(&cover);

        let under: [&NSView; 3] = [&glass, &shades, &pages];
        under.iter().for_each(|v| hood.addSubview(v));
        hood.addSubview(&lead.view);
        hood.addSubview(&tail.view);
        layer(&hood).addSublayer(&rim);
        dock_view.addSubview(&dock_glass);
        dock_view.addSubview(&dock.view);
        host.addSubview(&hood);
        host.addSubview(&dock_view);
        for v in [&hood, &pages, &shades] {
            v.setFrame(cgr(bounds));
        }
        let mut s = Self {
            host,
            hood,
            glass,
            shade,
            cover,
            pages,
            dock_view,
            dock_glass,
            mask,
            rim,
            floor,
            lead,
            tail,
            dock,
            made: Vec::new(),
            shown: String::new(),
            progress: Flow::new(0.0),
            width: Flow::new(form.size.width),
            height: Flow::new(form.size.height),
            gather: Flow::new(0.0),
            spread: 0.0,
            form,
            leaving: 0,
            settles: 0.0,
        };
        s.restyle();
        s
    }

    fn bounds(&self) -> Size {
        let b = self.host.bounds().size;
        Size::new(b.width, b.height)
    }

    /// Glass as clear as Settings says, or none.
    pub fn restyle(&mut self) {
        let solid = solid();
        self.glass.setHidden(solid);
        self.dock_glass.setHidden(solid);
        let contrast = NSWorkspace::sharedWorkspace().accessibilityDisplayShouldIncreaseContrast();
        self.rim.setHidden(!contrast);
        self.rim.setStrokeColor(Some(&cg(crate::ui::white(0.7))));
        let clear = if solid { 0.0 } else { 1.0 - foot() };
        let colors: Vec<_> = [0.0, 0.0, 0.10, 0.45, 0.85, 1.0].iter().map(|k| cg(black(1.0 - clear * k))).collect();
        let colors: Vec<&AnyObject> = colors.iter().map(|c| c.as_ref()).collect();
        // SAFETY: a gradient's colours are CGColors, which these are.
        still(|| unsafe { self.shade.setColors(Some(&NSArray::from_slice(&colors))) });
    }

    // Pages.

    pub fn page(&mut self) -> Option<&mut Canvas> {
        let id = &self.shown;
        self.made.iter_mut().find(|(i, _)| i == id).map(|(_, c)| c)
    }
    pub fn page_ref(&self) -> Option<&Canvas> {
        self.made.iter().find(|(i, _)| *i == self.shown).map(|(_, c)| c)
    }

    /// Swaps the page for `id`. The old one slips away as the new one comes in beside it. `back`: which way it goes, 1 to
    /// come from the right.
    pub fn turn(&mut self, id: &str, direction: f64, animated: bool, dots: f64) {
        if id == self.shown {
            return;
        }
        let mtm = self.host.mtm();
        let b = self.bounds();
        let bounds = Rect::new(0.0, 0.0, b.width, b.height);
        let old = std::mem::replace(&mut self.shown, id.to_owned());
        if !self.made.iter().any(|(i, _)| i == id) {
            // The pages before the last one go back to being nothing.
            let old_id = old.clone();
            self.made.retain(|(i, c)| {
                let stays = i == "home" || *i == old_id;
                if !stays {
                    c.view.removeFromSuperview();
                }
                stays
            });
            self.made.push((id.to_owned(), Canvas::new(mtm, bounds, dots, super::typed)));
        }
        let view = |id: &str| self.made.iter().find(|(i, _)| i == id).map(|(_, c)| c.view.clone());
        let Some(new) = view(id) else { return };
        new.setFrame(cgr(bounds));
        layer(&new).removeAllAnimations();
        self.pages.addSubview(&new);
        let Some(old) = view(&old) else { return };
        if !animated {
            return old.removeFromSuperview();
        }
        let moves = motion::moves();
        let l = layer(&old);
        motion::leave(&l, "opacity", 0.0, 0.13);
        if moves {
            motion::leave(&l, "transform.translation.x", -18.0 * direction, 0.15);
        }
        crate::app::after(0.15, move || {
            if !notch().showing(&old) {
                old.removeFromSuperview();
                layer(&old).removeAllAnimations();
            }
        });
        let l = layer(&new);
        motion::arrive(&l, "opacity", 0.0, 1.0, motion::tuned(0.30, 0.0), 0.04, "opacity");
        if moves {
            motion::arrive(&l, "transform.translation.x", 26.0 * direction, 0.0, motion::page(), 0.04, "slide");
        }
    }

    /// The notch has shut: nothing may tick while it waits to be opened again.
    pub fn rest(&mut self) {
        if let Some(c) = self.page_ref() {
            c.view.removeFromSuperview();
        }
        self.shown.clear();
    }

    /// Follows the fingers sideways, or comes back from there.
    pub fn pull(&self, x: f64, animated: bool) {
        let mut f = self.pages.frame();
        let from = f.origin.x;
        f.origin.x = x;
        self.pages.setFrame(f);
        let l = layer(&self.pages);
        l.removeAnimationForKey(&NSString::from_str("pull"));
        if animated && from != x {
            motion::arrive(&l, "transform.translation.x", from - x, 0.0, motion::page(), 0.0, "pull");
        }
    }

    // The hood.

    /// Takes on a new form. Without a spring it is there at once.
    pub fn flow(&mut self, form: Form, spring: Option<Spring>) {
        let opening = form.open != self.form.open;
        self.form = form;
        let now = motion::now();
        let on = if form.open { 1.0 } else { 0.0 };
        self.spread = if spring.is_none() { form.size.width } else { self.spread.max(form.size.width) };
        if opening {
            match spring {
                // Quick, and done while the hood is still wide, where it makes no difference to the shape.
                Some(s) => self.gather.go(1.0 - on, if form.open { s } else { motion::tuned(0.12, 0.0) }, now),
                None => self.gather = Flow::new(1.0 - on),
            }
        }
        for (f, to) in
            [(&mut self.progress, on), (&mut self.width, form.size.width), (&mut self.height, form.size.height)]
        {
            if f.to != to {
                match spring {
                    Some(s) => f.go(to, s, now),
                    None => *f = Flow::new(to),
                }
            }
        }
        self.place();
        self.leaving += 1;
        let Some(spring) = spring else {
            self.stop();
            self.settles = 0.0;
            return;
        };
        self.settles = spring.settles().clamp(0.1, 1.4);
        let count = (self.settles * 60.0).ceil() as usize;
        let frames: Vec<Look> = (0..=count)
            .map(|i| {
                let t = now + i as f64 / 60.0;
                let v = |f: &Flow| if i == count { f.to } else { f.value(t) };
                self.look(v(&self.progress), Size::new(v(&self.width), v(&self.height)), v(&self.gather))
            })
            .collect();
        let length = count as f64 / 60.0;
        self.play(&frames, now, length);
        // Glass is never resized while it moves; the hood uncovers it. It shrinks once nothing would show.
        let (want, had) = (self.glass_frame(), self.glass.frame());
        let (a, b) = (super::rect(want), super::rect(had));
        let (x, y) = (a.x.min(b.x), a.y.min(b.y));
        let over = cgr(Rect::new(x, y, a.max_x().max(b.max_x()) - x, a.max_y().max(b.max_y()) - y));
        if over != had {
            self.glass.setFrame(over);
        }
        let id = self.leaving;
        crate::app::after(length + 0.1, move || notch().settled(id));
    }

    /// The motion is over; whatever was only there for it goes.
    pub fn settled(&mut self, id: u64) {
        if self.leaving == id {
            self.stop();
            self.spread = self.form.size.width;
            self.place();
        }
    }

    fn moving(&self) -> [Retained<CALayer>; 8] {
        [
            Retained::into_super(self.mask.clone()),
            Retained::into_super(self.rim.clone()),
            Retained::into_super(self.shade.clone()),
            self.cover.clone(),
            layer(&self.pages),
            layer(&self.lead.view),
            layer(&self.tail.view),
            layer(&self.dock_view),
        ]
    }
    fn stop(&self) {
        self.moving().iter().for_each(|l| l.removeAnimationForKey(&NSString::from_str("hood")));
        self.glass.setFrame(self.glass_frame());
    }

    fn play(&self, frames: &[Look], now: f64, length: f64) {
        type Values = Vec<Retained<AnyObject>>;
        let numbers = |f: &dyn Fn(&Look) -> f64| -> Values { frames.iter().map(|l| motion::number(f(l))).collect() };
        let turns = |f: &dyn Fn(&Look) -> CATransform3D| -> Values {
            // SAFETY: plain numbers in a box.
            frames.iter().map(|l| unsafe { NSValue::valueWithCATransform3D(f(l)) }.into()).collect()
        };
        let paths = || -> Values {
            let one = |l: &Look| {
                let o: &AnyObject = (*l.path).as_ref();
                // SAFETY: a Core Foundation object can be kept like any other.
                unsafe { Retained::retain(std::ptr::from_ref(o).cast_mut()) }
            };
            frames.iter().filter_map(one).collect()
        };
        let give = |to: &CALayer, parts: Vec<(&str, Values)>| {
            let one = |(path, values): (&str, Values)| -> Retained<CAAnimation> {
                let a = CAKeyframeAnimation::animationWithKeyPath(Some(&NSString::from_str(path)));
                // SAFETY: each list holds the kind of value its key path takes.
                unsafe { a.setValues(Some(&NSArray::from_retained_slice(&values))) };
                a.setDuration(length);
                Retained::into_super(Retained::into_super(a))
            };
            let g = CAAnimationGroup::new();
            g.setAnimations(Some(&NSArray::from_retained_slice(&parts.into_iter().map(one).collect::<Vec<_>>())));
            g.setDuration(length);
            g.setBeginTime(to.convertTime_fromLayer(now, None));
            // SAFETY: a constant that lives as long as the framework.
            g.setFillMode(unsafe { kCAFillModeBoth });
            motion::add(to, &g, "hood");
        };
        let [mask, rim, shade, cover, pages, lead, tail, dock] = self.moving();
        let content = || numbers(&|l| l.content);
        give(&mask, vec![("path", paths())]);
        if !self.rim.isHidden() {
            give(&rim, vec![("path", paths()), ("opacity", numbers(&|l| l.presence))]);
        }
        let stops: Values =
            frames.iter().map(|l| Retained::into_super(Retained::into_super(l.stops.clone()))).collect();
        give(&shade, vec![("bounds.size.height", numbers(&|l| l.shade)), ("locations", stops)]);
        give(&cover, vec![("opacity", numbers(&|l| 1.0 - l.presence))]);
        give(&pages, vec![("transform", turns(&|l| l.page)), ("opacity", content())]);
        give(&lead, vec![("transform.translation.x", numbers(&|l| -l.edge)), ("opacity", content())]);
        give(&tail, vec![("transform.translation.x", numbers(&|l| l.edge)), ("opacity", content())]);
        give(&dock, vec![("transform", turns(&|l| l.dock)), ("opacity", numbers(&|l| l.dock_shown))]);
    }

    fn look(&self, p: f64, size: Size, gather: f64) -> Look {
        let f = &self.form;
        let blooms = motion::blooms();
        let way = if blooms { Opening::Bloom } else { Opening::Pour };
        let h = Hood::at(p, f.rest, size, way, gather, f.rest_sag);
        let moves = motion::moves();
        let b = self.bounds();
        let (mid, top) = (b.width / 2.0, b.height);
        // What is beside the camera isn't always as wide on both sides, so it sets off from, and comes home to, where
        // that is.
        let off = f.lean * (1.0 - ((h.width - f.rest.width) / (size.width - f.rest.width).max(1.0)).clamp(0.0, 1.0));
        let start = (f.strip / h.height.max(1.0)).min(0.9);
        let scale = |s: f64, y: f64, drop: f64| {
            CATransform3D::new_translation(mid * (1.0 - s), y * (1.0 - s) - drop, 0.0).scale(s, s, 1.0)
        };
        let ride = if moves && !blooms { (h.height - size.height).min(0.0) } else { 0.0 };
        let grown = if moves && blooms { (h.width / size.width.max(1.0)).max(0.1) } else { 1.0 };
        let dock_shown = if f.dock_shows { Hood::content_opacity(p - 0.07, 0, Opening::Pour) } else { 0.0 };
        let (small, low) = if moves { (0.86 + 0.14 * dock_shown, 26.0 * (1.0 - dock_shown)) } else { (1.0, 0.0) };
        let stops = [0.0, start, 0.12, 0.34, 0.62, 1.0];
        let stops: Vec<_> = stops
            .iter()
            .enumerate()
            .map(|(i, s)| NSNumber::new_f64(if i < 2 { *s } else { start + (1.0 - start) * s }))
            .collect();
        Look {
            path: shape::hood(&h, mid + off, top, f.floating),
            presence: (p * 1.5).clamp(0.0, 1.0),
            content: Hood::content_opacity(p, 0, way),
            dock_shown,
            shade: h.height + h.sag,
            stops: NSArray::from_retained_slice(&stops),
            edge: (h.width - f.size.width) / 2.0,
            page: scale(grown, top, ride),
            dock: scale(small, self.dock_view.bounds().size.height, h.height - f.size.height - low),
        }
    }

    fn glass_frame(&self) -> CGRect {
        let (b, s) = (self.bounds(), self.form.size);
        // Runs on above the screen, so the glass has no upper rim.
        let above = if self.form.floating { 0.0 } else { 60.0 };
        CGRect::new(
            CGPoint::new(b.width / 2.0 - s.width / 2.0, b.height - s.height),
            CGSize::new(s.width, s.height + above),
        )
    }

    /// The finished layout; keyframes only ever describe the way there.
    pub fn place(&mut self) {
        let b = self.bounds();
        if b.width < 2.0 {
            return;
        }
        let f = self.form;
        let (s, mid, top) = (f.size, b.width / 2.0, b.height);
        still(|| {
            if self.glass.frame().size.width < 1.0 {
                self.glass.setFrame(self.glass_frame());
            }
            let at = |x, y, w, h| cgr(Rect::new(x, y, w, h));
            self.lead.view.setFrame(at(mid - s.width / 2.0 + 12.0, top - f.strip, LEAD, f.strip));
            self.tail.view.setFrame(at(mid + s.width / 2.0 - 12.0 - TAIL, top - f.strip, TAIL, f.strip));
            // Room under it for the names that appear with the pointer on them.
            let shelf = (f.dock.height + 44.0) * f.scale;
            self.dock_view.setFrame(at(0.0, top - s.height - DOCK_GAP - shelf, b.width, shelf));
            self.dock.view.setFrame(at(0.0, 0.0, b.width, shelf));
            let (w, h) = (f.dock.width * f.scale, f.dock.height * f.scale);
            self.dock_glass.setFrame(at(mid - w / 2.0, shelf - h, w, h));
            let now = self.look(self.progress.to, s, self.gather.to);
            let ground = CGMutablePath::new();
            if f.open {
                let add = |r: Rect| {
                    // SAFETY: no transform is given, which means none.
                    unsafe { CGMutablePath::add_rect(Some(&ground), std::ptr::null(), cgr(r)) };
                };
                add(Rect::new(mid - s.width / 2.0, top - s.height, s.width, s.height));
                if f.dock_shows {
                    // Reaches up to the hood, so crossing the gap never leaves the notch.
                    add(Rect::new(mid - w / 2.0, top - s.height - h - DOCK_GAP, w, h + DOCK_GAP));
                }
            }
            self.floor.setPath(Some(&ground));
            self.mask.setPath(Some(&now.path));
            self.rim.setPath(Some(&now.path));
            self.rim.setOpacity(now.presence as f32);
            self.shade.setBounds(at(0.0, 0.0, self.spread, now.shade));
            self.shade.setPosition(CGPoint::new(mid, top));
            self.shade.setLocations(Some(&now.stops));
            self.cover.setFrame(at(mid - self.spread / 2.0, 0.0, self.spread, top));
            self.cover.setOpacity((1.0 - now.presence) as f32);
            self.pages.setAlphaValue(now.content);
            self.lead.view.setAlphaValue(now.content);
            self.tail.view.setAlphaValue(now.content);
            self.dock_view.setAlphaValue(now.dock_shown);
        });
    }

    /// Which part of the notch is at a place in its window, and where that is in the part's own points.
    pub fn part(&self, p: Point) -> Option<(Part, Point)> {
        let at = |v: &NSView, part: Part| {
            let q = v.convertPoint_fromView(CGPoint::new(p.x, p.y), None);
            let s = v.bounds().size;
            Rect::new(0.0, 0.0, s.width, s.height)
                .contains(Point::new(q.x, q.y))
                .then_some((part, Point::new(q.x, q.y)))
        };
        if p.y < self.bounds().height - self.form.size.height {
            return at(&self.dock.view, Part::Dock).filter(|_| self.form.dock_shows);
        }
        at(&self.tail.view, Part::Tail)
            .or_else(|| at(&self.lead.view, Part::Lead))
            .or_else(|| self.page_ref().and_then(|c| at(&c.view, Part::Page)))
    }
    pub fn canvas(&mut self, part: Part) -> Option<&mut Canvas> {
        match part {
            Part::Lead => Some(&mut self.lead),
            Part::Tail => Some(&mut self.tail),
            Part::Dock => Some(&mut self.dock),
            Part::Page => self.page(),
        }
    }
}

/// The view everything is in. It hears the pointer for all of it.
#[derive(Default)]
pub struct HostIvars {
    hot: Cell<Option<Retained<NSTrackingArea>>>,
}
define_class!(
    // SAFETY: a view that passes what it hears on to the notch, and holds nothing that needs care when it goes.
    #[unsafe(super(NSView))]
    #[thread_kind = MainThreadOnly]
    #[name = "NookHost"]
    #[ivars = HostIvars]
    pub struct Host;

    // SAFETY: NSObjectProtocol has no requirements of its own.
    unsafe impl NSObjectProtocol for Host {}

    impl Host {
        #[unsafe(method(acceptsFirstMouse:))]
        fn first_mouse(&self, _e: Option<&NSEvent>) -> bool {
            true
        }
        #[unsafe(method_id(hitTest:))]
        fn hit(&self, p: CGPoint) -> Option<Retained<NSView>> {
            // SAFETY: the superclass's own answer to the same question.
            let hit: Option<Retained<NSView>> = unsafe { msg_send![super(self), hitTest: p] };
            // Fields answer for themselves; everything else is drawn, so it is all this view.
            hit.map(|v| {
                let field = v.downcast_ref::<objc2_app_kit::NSTextField>().is_some()
                    || v.downcast_ref::<objc2_app_kit::NSTextView>().is_some();
                if field { v } else { Retained::from(<Self as AsRef<NSView>>::as_ref(self)) }
            })
        }
        #[unsafe(method(mouseDown:))]
        fn down(&self, e: &NSEvent) {
            notch().mouse_down(e);
        }
        #[unsafe(method(mouseDragged:))]
        fn dragged(&self, e: &NSEvent) {
            notch().mouse_dragged(e);
        }
        #[unsafe(method(mouseUp:))]
        fn up(&self, e: &NSEvent) {
            notch().mouse_up(e);
        }
        #[unsafe(method(rightMouseDown:))]
        fn right(&self, e: &NSEvent) {
            notch().menu_at(e);
        }
        #[unsafe(method(mouseMoved:))]
        fn moved(&self, e: &NSEvent) {
            notch().mouse_moved(Some(e));
        }
        #[unsafe(method(mouseEntered:))]
        fn entered(&self, _e: &NSEvent) {
            notch().inside();
        }
        #[unsafe(method(mouseExited:))]
        fn exited(&self, _e: &NSEvent) {
            notch().mouse_moved(None);
            notch().left();
        }
    }

    // SAFETY: the signatures are the protocol's.
    unsafe impl NSDraggingSource for Host {
        #[unsafe(method(draggingSession:sourceOperationMaskForDraggingContext:))]
        fn may(&self, _s: &NSDraggingSession, _c: NSDraggingContext) -> NSDragOperation {
            // Never moved: what is dragged out of Nook stays where it is.
            NSDragOperation::Copy | NSDragOperation::Link | NSDragOperation::Generic
        }
        #[unsafe(method(draggingSession:endedAtPoint:operation:))]
        fn ended(&self, _s: &NSDraggingSession, _p: CGPoint, _o: NSDragOperation) {
            if !notch().pointer_in() {
                notch().left();
            }
        }
    }

    // SAFETY: the signatures are the protocol's.
    unsafe impl NSDraggingDestination for Host {
        #[unsafe(method(wantsPeriodicDraggingUpdates))]
        fn periodic(&self) -> bool {
            false
        }
        #[unsafe(method(draggingEntered:))]
        fn drag_in(&self, s: &objc2::runtime::ProtocolObject<dyn NSDraggingInfo>) -> NSDragOperation {
            notch().drag_over(s)
        }
        #[unsafe(method(draggingUpdated:))]
        fn drag_on(&self, s: &objc2::runtime::ProtocolObject<dyn NSDraggingInfo>) -> NSDragOperation {
            notch().drag_over(s)
        }
        #[unsafe(method(draggingExited:))]
        fn drag_out(&self, _s: Option<&objc2::runtime::ProtocolObject<dyn NSDraggingInfo>>) {
            notch().drag_left();
        }
        #[unsafe(method(performDragOperation:))]
        fn dropped(&self, s: &objc2::runtime::ProtocolObject<dyn NSDraggingInfo>) -> bool {
            notch().dropped(s)
        }
    }
);

impl Host {
    /// Each under the pointer, fanned a little.
    pub fn carry(&self, items: Vec<(Retained<NSDraggingItem>, Retained<NSImage>, Size)>, e: &NSEvent) {
        let p = self.convertPoint_fromView(e.locationInWindow(), None);
        let items: Vec<_> = items
            .into_iter()
            .enumerate()
            .map(|(i, (item, image, s))| {
                let by = 4.0 * i.min(4) as f64;
                let r = Rect::new(p.x - s.width / 2.0 + by, p.y - s.height / 2.0 - by, s.width, s.height);
                // SAFETY: a picture is one of the things it is documented to show.
                unsafe { item.setDraggingFrame_contents(cgr(r), Some(&image)) };
                item
            })
            .collect();
        self.beginDraggingSessionWithItems_event_source(
            &NSArray::from_retained_slice(&items),
            e,
            objc2::runtime::ProtocolObject::from_ref(self),
        );
    }
    fn new(mtm: MainThreadMarker, r: Rect) -> Retained<Self> {
        let this = Self::alloc(mtm).set_ivars(HostIvars::default());
        // SAFETY: NSView's own initialiser, with the frame it takes.
        unsafe { msg_send![super(this), initWithFrame: cgr(r)] }
    }

    /// Where the pointer counts as being in the notch, in the view's points.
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
                <NSTrackingArea as objc2::AnyThread>::alloc(),
                cgr(r),
                options,
                Some(self),
                None,
            )
        };
        self.addTrackingArea(&area);
        self.ivars().hot.set(Some(area));
    }
}
