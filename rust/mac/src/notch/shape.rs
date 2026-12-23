//! The notch's outline, in a view's own upward points.

use nook_core::{Rect, Size, hood::Hood, layout::IslandLook};
use objc2_core_foundation::CFRetained;
use objc2_core_graphics::{CGMutablePath, CGPath};

struct Pen {
    path: CFRetained<CGMutablePath>,
    /// Where the top is; what is given counts down from it.
    top: f64,
}

impl Pen {
    fn new(top: f64) -> Self {
        Self { path: CGMutablePath::new(), top }
    }
    // SAFETY, for all four: no transform is given, which means none, and the path is this pen's own.
    fn go(&self, x: f64, y: f64) {
        unsafe { CGMutablePath::move_to_point(Some(&self.path), std::ptr::null(), x, self.top - y) };
    }
    fn line(&self, x: f64, y: f64) {
        unsafe { CGMutablePath::add_line_to_point(Some(&self.path), std::ptr::null(), x, self.top - y) };
    }
    fn curve(&self, a: (f64, f64), b: (f64, f64), to: (f64, f64)) {
        let t = self.top;
        unsafe {
            CGMutablePath::add_curve_to_point(
                Some(&self.path),
                std::ptr::null(),
                a.0,
                t - a.1,
                b.0,
                t - b.1,
                to.0,
                t - to.1,
            );
        };
    }
    fn done(self) -> CFRetained<CGPath> {
        CGMutablePath::close_subpath(Some(&self.path));
        // SAFETY: a path that can change is a path.
        unsafe { CFRetained::cast_unchecked(self.path) }
    }
}

/// Attached to a camera it flares into the screen's edge like the housing does; `floating`, it is a rounded slab. Always
/// the same run of segments, so Core Animation can blend one into the next.
pub fn hood(h: &Hood, mid: f64, top: f64, floating: bool) -> CFRetained<CGPath> {
    let (w, tall) = (h.width, h.height);
    let (left, right) = (mid - w / 2.0, mid + w / 2.0);
    if floating {
        return slab(Rect::new(left, 0.0, w, tall), h.radius.min(tall / 2.0), top, 0.64);
    }
    let f = h.flare.min(tall * 0.45);
    let r = h.radius.min(tall - f).min(w / 2.0);
    // Handles past a circle's 0.552 give the softer corner the hardware has.
    let k = 0.64;
    let l = 1.0 - k;
    let p = Pen::new(top);
    p.go(left - f, 0.0);
    p.line(right + f, 0.0);
    p.curve((right + f * l, 0.0), (right, f * l), (right, f));
    p.line(right, tall - r);
    p.curve((right, tall - r * l), (right - r * l, tall), (right - r, tall));
    // Two curves even when it is flat.
    let (reach, low) = ((w - 2.0 * r) * 0.22, tall + h.sag);
    p.curve((right - r - reach, tall), (mid + reach, low), (mid, low));
    p.curve((mid - reach, low), (left + r + reach, tall), (left + r, tall));
    p.curve((left + r * l, tall), (left, tall - r * l), (left, tall - r));
    p.line(left, f);
    p.curve((left, f * l), (left - f * l, 0.0), (left - f, 0.0));
    p.done()
}

fn slab(r: Rect, c: f64, top: f64, k: f64) -> CFRetained<CGPath> {
    let l = c * (1.0 - k);
    let (x, y, xx, yy) = (r.x, r.y, r.max_x(), r.max_y());
    let p = Pen::new(top);
    p.go(x + c, y);
    p.line(xx - c, y);
    p.curve((xx - l, y), (xx, y + l), (xx, y + c));
    p.line(xx, yy - c);
    p.curve((xx, yy - l), (xx - l, yy), (xx - c, yy));
    p.line(x + c, yy);
    p.curve((x + l, yy), (x, yy - l), (x, yy - c));
    p.line(x, y + c);
    p.curve((x, y + l), (x + l, y), (x + c, y));
    p.done()
}

/// The island at rest. `over`: the pointer is on it, and it swells a little to say so.
pub fn island(look: &IslandLook, over: bool, window: Size) -> CFRetained<CGPath> {
    let swell = if over { 1.0 } else { 0.0 };
    if look.form.attached() && (!look.live || look.rect.max_y() >= window.height) {
        let rest = Size::new(look.rect.width + 8.0 * swell, look.rect.height);
        let h = Hood::at(0.0, rest, rest, Default::default(), 0.0, look.sag + 2.0 * swell);
        return hood(&h, window.width / 2.0, window.height, false);
    }
    let dot = look.form == nook_core::layout::IslandForm::Dot && !look.live;
    let r = look.rect.inset(if dot { -1.5 } else { -3.0 } * swell, if dot { -1.5 * swell } else { 0.0 });
    // Counted down from the top like everything else here.
    let r = Rect::new(r.x, window.height - r.max_y(), r.width, r.height);
    slab(r, r.width.min(r.height) / 2.0, window.height, 0.552)
}
