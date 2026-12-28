//! The reader growing out of what opened it, and going back, as Quick Look does.
//!
//! A window can't draw outside itself, so this happens in one of its own, which covers both places for as long as it
//! takes and lets clicks through. It holds a picture, and Core Animation moves that, so Nook does nothing for each frame.

use crate::{
    app,
    notch::rect,
    tools::alerts,
    ui::{canvas::cgr, canvas::still, motion},
};
use nook_core::Rect;
use objc2::rc::Retained;
use objc2_app_kit::{NSColor, NSPanel, NSView};
use objc2_core_foundation::CGSize;
use objc2_core_graphics::CGPath;
use objc2_foundation::{NSArray, NSNumber, NSString, NSValue};
use objc2_quartz_core::{
    CAKeyframeAnimation, CALayer, CAMediaTimingFunction, CATransaction, CATransform3D, NSValueCATransform3DAdditions,
    kCACornerCurveContinuous, kCAMediaTimingFunctionEaseOut,
};
use std::{cell::Cell, cell::RefCell, rc::Rc};

type Then = Box<dyn FnOnce()>;
struct Card {
    window: Retained<NSPanel>,
    layer: Retained<CALayer>,
    landed: RefCell<Option<Then>>,
    done: Cell<bool>,
}
#[derive(Clone)]
pub struct Flight(Rc<Card>);

/// Where it goes, on the screen, and how.
pub struct Way {
    /// The small end of it.
    pub small: Rect,
    /// The reader's own place.
    pub whole: Rect,
    /// Where one that was cut short had got to, to go on from there.
    pub from: Option<Rect>,
    /// How solid it is at the small end.
    pub faint: f64,
    pub opening: bool,
    /// By its shortcut, which is used too often to wait for.
    pub keyboard: bool,
}

pub const ROUND: f64 = 18.0;
/// Above the reader, and what opened it.
const LEVEL: isize = 25;

fn around(a: Rect, b: Rect) -> Rect {
    let (x, y) = (a.x.min(b.x), a.y.min(b.y));
    Rect::new(x, y, a.max_x().max(b.max_x()) - x, a.max_y().max(b.max_y()) - y)
}

impl Flight {
    pub fn new(picture: &CALayer, w: &Way, landed: impl FnOnce() + 'static) -> Self {
        let room = around(around(w.small, w.whole), w.from.unwrap_or(w.whole)).inset(-54.0, -58.0);
        let window = alerts::overlay(room, super::level(LEVEL));
        let view = NSView::new(app::mtm());
        view.setFrame(cgr(Rect::new(0.0, 0.0, room.width, room.height)));
        view.setWantsLayer(true);
        view.setLayerUsesCoreImageFilters(true);
        window.setContentView(Some(&view));

        // The shadow is on one layer and the round corners on the one in it, so both keep their shape.
        let layer = CALayer::new();
        let whole = Rect::new(0.0, 0.0, w.whole.width, w.whole.height);
        let to = |r: Rect| {
            let s = (r.width / w.whole.width).min(r.height / w.whole.height);
            let by = CATransform3D::new_translation(r.mid_x() - w.whole.mid_x(), r.mid_y() - w.whole.mid_y(), 0.0);
            CATransform3D::new_scale(s, s, 1.0).concat(by)
        };
        let flat = CATransform3D::new_scale(1.0, 1.0, 1.0);
        let start = w.from.map_or(if w.opening { to(w.small) } else { flat }, to);
        let end = if w.opening { flat } else { to(w.small) };
        still(|| {
            layer.setFrame(cgr(w.whole.moved(-room.x, -room.y)));
            layer.setShadowColor(Some(&NSColor::blackColor().CGColor()));
            layer.setShadowOpacity(0.28);
            layer.setShadowRadius(22.0);
            layer.setShadowOffset(CGSize::new(0.0, -8.0));
            // SAFETY: the corners are far smaller than the box, and no transform is given, which means none.
            let path = unsafe { CGPath::with_rounded_rect(cgr(whole), ROUND, ROUND, std::ptr::null()) };
            layer.setShadowPath(Some(&path));
            picture.setFrame(cgr(whole));
            picture.setCornerRadius(ROUND);
            // SAFETY: a constant that lives as long as the framework.
            picture.setCornerCurve(unsafe { kCACornerCurveContinuous });
            picture.setMasksToBounds(true);
            layer.addSublayer(picture);
            if let Some(l) = view.layer() {
                l.addSublayer(&layer);
            }
            layer.setTransform(end);
            layer.setOpacity(if w.opening { 1.0 } else { 0.0 });
        });
        window.orderFrontRegardless();

        let length = match (w.opening, w.keyboard) {
            (true, true) => 0.31,
            (true, false) => 0.4,
            (false, true) => 0.26,
            (false, false) => 0.34,
        };
        let bounce = if !w.opening {
            0.0
        } else if w.keyboard {
            0.08
        } else {
            0.12
        };
        // SAFETY: plain matrices in boxes.
        let (a, b) = unsafe { (NSValue::valueWithCATransform3D(start), NSValue::valueWithCATransform3D(end)) };
        motion::spring(&layer, "transform", Some(&a), Some(&b), motion::tuned(length, bounce), 0.0, "zoom");
        let (values, at) = if w.opening { ([w.faint, 1.0, 1.0], 0.35) } else { ([1.0, 1.0, w.faint], 0.45) };
        let fade = CAKeyframeAnimation::animationWithKeyPath(Some(&NSString::from_str("opacity")));
        let all = |v: [f64; 3]| NSArray::from_retained_slice(&v.map(NSNumber::new_f64));
        // SAFETY: how solid something is is a number, and the curve is a constant.
        unsafe {
            fade.setValues(Some(all(values).cast_unchecked()));
            fade.setKeyTimes(Some(&all([0.0, at, 1.0])));
            fade.setTimingFunction(Some(&CAMediaTimingFunction::functionWithName(kCAMediaTimingFunctionEaseOut)));
        }
        motion::set_length(&fade, length);
        motion::add(&layer, &fade, "fade");

        let landed: RefCell<Option<Then>> = RefCell::new(Some(Box::new(landed)));
        let this = Self(Rc::new(Card { window, layer, landed, done: Cell::new(false) }));
        // It hands over once it can be seen to have arrived, not when the last of the spring has died away. Fading the
        // picture off the reader hides any last dot of difference.
        let (card, opening) = (this.clone(), w.opening);
        app::after(if opening { length * 0.85 } else { length - 0.02 }, move || card.land(opening));
        this
    }

    fn arrived(&self) {
        let then = self.0.landed.take();
        if let Some(t) = then {
            t();
        }
    }
    fn land(&self, fades: bool) {
        if self.over() {
            return;
        }
        self.arrived();
        if !fades {
            return self.stop(false);
        }
        // The reader is whole under it by now, so only this fades. Both at once would let what is behind show through.
        let this = self.clone();
        drawn(move || {
            if this.over() {
                return;
            }
            CATransaction::begin();
            CATransaction::setAnimationDuration(0.12);
            this.0.layer.setOpacity(0.0);
            CATransaction::commit();
            app::after(0.14, move || this.stop(false));
        });
    }

    pub fn over(&self) -> bool {
        self.0.done.get()
    }
    /// Where it is on the screen this moment, and how solid, until it has landed.
    pub fn now(&self) -> Option<(Rect, f64)> {
        let l = motion::shown(&self.0.layer).filter(|_| !self.over())?;
        let w = rect(self.0.window.frame());
        Some((rect(l.frame()).moved(w.x, w.y), f64::from(l.opacity())))
    }
    /// Ends it. What takes over starts from exactly where this stood, so it holds still until that has been drawn, and no
    /// frame shows neither.
    pub fn stop(&self, short: bool) {
        if self.0.done.replace(true) {
            return;
        }
        self.arrived();
        if let Some(p) = motion::shown(&self.0.layer).filter(|_| short) {
            still(|| {
                self.0.layer.setTransform(p.transform());
                self.0.layer.setOpacity(p.opacity());
            });
            self.0.layer.removeAllAnimations();
        }
        let this = self.clone();
        drawn(move || {
            this.0.window.orderOut(None);
            this.0.window.close();
        });
    }
}

/// Once what has changed is on the screen: after this turn of the loop, and two frames for the window server.
pub fn drawn(then: impl FnOnce() + 'static) {
    app::after(0.0, move || app::after(2.0 / 60.0, then));
}
