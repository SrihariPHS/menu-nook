//! Pulling a timer down: how far says how long, and letting go starts it. It follows the pointer one to one.

use crate::{
    app,
    notch::rect,
    prefs,
    tools::{alerts, timer},
    ui::{
        Canvas, Design, Weight, black,
        canvas::{cg, cgr, still},
        motion, row, text, white,
    },
};
use nook_core::{
    Point, Rect,
    drag::{DragScale, DragScaleMode, DragValue},
    fmt,
};
use objc2::rc::Retained;
use objc2_app_kit::{NSPanel, NSView};
use objc2_core_foundation::CGPoint;
use objc2_core_graphics::CGMutablePath;
use objc2_foundation::NSNumber;
use objc2_quartz_core::{CAShapeLayer, kCALineCapRound};
use std::cell::RefCell;

struct Pull {
    window: Retained<NSPanel>,
    line: Retained<CAShapeLayer>,
    dots: Retained<CAShapeLayer>,
    pill: Canvas,
    scale: DragScale,
    value: Option<DragValue>,
    from: Point,
    screen: Rect,
}
thread_local! {
    static PULL: RefCell<Option<Pull>> = RefCell::default();
}

fn mode() -> DragScaleMode {
    match prefs::string("timer.scale").as_str() {
        "sideways" => DragScaleMode::Sideways,
        "linear" => DragScaleMode::Linear,
        _ => DragScaleMode::Progressive,
    }
}

/// `from`: where on the screen it was taken hold of.
pub fn begin(from: Point) -> bool {
    let Some(s) = app::screen_at(from) else { return false };
    let screen = rect(s.frame());
    let window = alerts::overlay(screen, 101);
    let mtm = app::mtm();
    let view = NSView::new(mtm);
    view.setWantsLayer(true);
    let (line, dots) = (CAShapeLayer::new(), CAShapeLayer::new());
    line.setFillColor(None);
    line.setLineWidth(3.0);
    // SAFETY: a constant that lives as long as the framework.
    line.setLineCap(unsafe { kCALineCapRound });
    if let Some(l) = view.layer() {
        l.addSublayer(&line);
        l.addSublayer(&dots);
    }
    let pill = Canvas::new(mtm, Rect::default(), s.backingScaleFactor(), std::rc::Rc::new(|_, _, _| {}));
    view.addSubview(&pill.view);
    window.setContentView(Some(&view));
    window.orderFrontRegardless();
    let scale = DragScale::new(mode(), prefs::double("timer.sensitivity"), prefs::double("timer.linearMax") * 60.0);
    PULL.set(Some(Pull { window, line, dots, pill, scale, value: None, from, screen }));
    app::tick(true);
    moved(from);
    true
}
pub fn going() -> bool {
    PULL.with_borrow(Option::is_some)
}

pub fn moved(p: Point) {
    PULL.with_borrow_mut(|x| {
        let Some(x) = x else { return };
        let new = x.scale.value(x.from.y - p.y, p.x - x.from.x);
        if new.map(|v| v.step) != x.value.map(|v| v.step) {
            app::tick(new.is_some_and(|v| v.major));
        }
        x.value = new;
        let here = |p: Point| CGPoint::new(p.x - x.screen.x, p.y - x.screen.y);
        let (a, b) = (here(x.from), here(p));
        let ink = if new.is_some() { crate::ui::ORANGE } else { white(0.6) };
        let (line, dots) = (CGMutablePath::new(), CGMutablePath::new());
        // SAFETY: no transform is given, which means none, and the paths are these alone.
        unsafe {
            CGMutablePath::move_to_point(Some(&line), std::ptr::null(), a.x, a.y);
            CGMutablePath::add_line_to_point(Some(&line), std::ptr::null(), b.x, b.y);
            for (p, d) in [(a, 10.0), (b, 7.0)] {
                let r = cgr(Rect::new(p.x - d / 2.0, p.y - d / 2.0, d, d));
                CGMutablePath::add_ellipse_in_rect(Some(&dots), std::ptr::null(), r);
            }
        }
        // Dashed: letting go here does nothing.
        let dashes = [NSNumber::new_f64(3.0), NSNumber::new_f64(7.0)];
        let dashes = new.is_none().then(|| objc2_foundation::NSArray::from_retained_slice(&dashes));
        still(|| {
            x.line.setPath(Some(&line));
            x.line.setStrokeColor(Some(&cg(ink)));
            x.line.setLineDashPattern(dashes.as_deref());
            x.dots.setPath(Some(&dots));
            x.dots.setFillColor(Some(&cg(ink)));
        });
        let words = new.map_or_else(|| "Cancel".into(), |v| fmt::short(v.seconds));
        let words = text(words, 22.0, Weight::Semibold).font(|f| f.design = Design::Rounded).digits();
        let page = row(0.0, vec![words.ink(white(if new.is_some() { 1.0 } else { 0.7 }))])
            .pad(16.0, 9.0)
            .round(22.0)
            .fill(black(0.86));
        let size = page.measure(f64::INFINITY);
        // On the side with room for it.
        let side = if x.from.x > x.screen.mid_x() { -1.0 } else { 1.0 };
        let at = Rect::new(
            b.x + side * (size.width / 2.0 + 24.0) - size.width / 2.0,
            b.y - size.height / 2.0,
            size.width,
            size.height,
        );
        x.pill.view.setFrame(cgr(at));
        x.pill.show(page, Point::default(), 1.0, false);
    });
}

/// Let go: it starts, unless it was brought back.
pub fn end() {
    let Some(x) = PULL.take() else { return };
    if let Some(l) = x.window.contentView().and_then(|v| v.layer()) {
        motion::leave(&l, "opacity", 0.0, 0.18);
    }
    let window = x.window.clone();
    app::after(0.25, move || window.orderOut(None));
    if let Some(v) = x.value {
        timer::add(v.seconds, "", None, None);
    }
}
pub fn cancel() {
    if let Some(x) = PULL.take() {
        x.window.orderOut(None);
    }
}
