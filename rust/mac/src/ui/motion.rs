//! Springs as numbers (SwiftUI's `Spring(duration:bounce:)`), and the few animations everything uses.

use crate::prefs;
use objc2::{AnyThread, rc::Retained, runtime::AnyObject};
use objc2_app_kit::NSWorkspace;
use objc2_core_foundation::CGPoint;
use objc2_foundation::{NSNumber, NSString};
use objc2_quartz_core::{
    CAAnimation, CABasicAnimation, CACurrentMediaTime, CALayer, CAMediaTiming, CAMediaTimingFunction,
    CASpringAnimation, kCAFillModeBackwards, kCAFillModeForwards,
};
use std::f64::consts::TAU;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Spring {
    pub duration: f64,
    pub bounce: f64,
}

impl Spring {
    fn parts(self) -> (f64, f64) {
        (TAU / self.duration.max(0.01), 1.0 - self.bounce.clamp(0.0, 0.95))
    }
    /// Where it is on its way from 0 to `target`, having set off at `speed`.
    pub fn value(self, target: f64, speed: f64, t: f64) -> f64 {
        let (w, z) = self.parts();
        if z >= 0.9999 {
            return target + (-target + (speed - w * target) * t) * (-w * t).exp();
        }
        let wd = w * (1.0 - z * z).sqrt();
        let b = (speed - z * w * target) / wd;
        target + (-z * w * t).exp() * (-target * (wd * t).cos() + b * (wd * t).sin())
    }
    pub fn velocity(self, target: f64, speed: f64, t: f64) -> f64 {
        let h = 1e-4;
        (self.value(target, speed, t + h) - self.value(target, speed, t - h)) / (2.0 * h)
    }
    /// How long until nothing more can be seen of it.
    pub fn settles(self) -> f64 {
        let (w, z) = self.parts();
        7.6 / (z * w)
    }
}

/// One number on a spring, readable at any moment. Asked to go elsewhere on the way, it keeps its place and its speed.
#[derive(Clone, Copy)]
pub struct Flow {
    from: f64,
    pub to: f64,
    push: f64,
    spring: Spring,
    began: f64,
}

impl Flow {
    pub fn new(v: f64) -> Self {
        Self { from: v, to: v, push: 0.0, spring: Spring { duration: 0.1, bounce: 0.0 }, began: 0.0 }
    }
    fn still(&self) -> bool {
        self.from == self.to && self.push == 0.0
    }
    pub fn value(&self, now: f64) -> f64 {
        let t = (now - self.began).max(0.0);
        if self.still() { self.to } else { self.from + self.spring.value(self.to - self.from, self.push, t) }
    }
    pub fn go(&mut self, to: f64, spring: Spring, now: f64) {
        let t = (now - self.began).max(0.0);
        let push = if self.still() { 0.0 } else { self.spring.velocity(self.to - self.from, self.push, t) };
        *self = Self { from: self.value(now), to, push, spring, began: now };
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Mode {
    Bouncy,
    Calm,
    Reduced,
}

fn mode() -> Mode {
    if NSWorkspace::sharedWorkspace().accessibilityDisplayShouldReduceMotion() {
        return Mode::Reduced;
    }
    match prefs::string("appearance.motion").as_str() {
        "calm" => Mode::Calm,
        "reduced" => Mode::Reduced,
        _ => Mode::Bouncy,
    }
}

/// Whether anything may move. With Reduced Motion, things only fade.
pub fn moves() -> bool {
    mode() != Mode::Reduced
}

pub fn tuned(duration: f64, bounce: f64) -> Spring {
    match mode() {
        Mode::Bouncy => Spring { duration, bounce: bounce.min(0.45) },
        Mode::Calm => Spring { duration, bounce: bounce.min(0.08) },
        Mode::Reduced => Spring { duration: 0.14, bounce: 0.0 },
    }
}
fn speed(key: &str) -> f64 {
    prefs::double(key).clamp(0.5, 2.0)
}
pub fn blooms() -> bool {
    prefs::string("notch.opening") == "bloom"
}
/// The notch opening, and closing, at the speeds set for it.
pub fn pour() -> Spring {
    let (d, b) = if blooms() { (0.4, 0.22) } else { (0.48, 0.04) };
    tuned(d / speed("notch.openSpeed"), b)
}
pub fn drain() -> Spring {
    tuned(0.28 / speed("notch.closeSpeed"), 0.0)
}
/// One page becoming another.
pub fn page() -> Spring {
    tuned(0.46, 0.06)
}

pub fn now() -> f64 {
    CACurrentMediaTime()
}

pub fn number(v: f64) -> Retained<AnyObject> {
    Retained::into_super(Retained::into_super(NSNumber::new_f64(v))).into()
}

/// One number of a layer's, from here to there, on a spring.
pub fn arrive(layer: &CALayer, path: &str, from: f64, to: f64, s: Spring, delay: f64, key: &str) {
    spring(layer, path, Some(&number(from)), Some(&number(to)), s, delay, key);
}

pub fn spring(
    layer: &CALayer,
    path: &str,
    from: Option<&AnyObject>,
    to: Option<&AnyObject>,
    s: Spring,
    delay: f64,
    key: &str,
) {
    let a = CASpringAnimation::initWithPerceptualDuration_bounce(CASpringAnimation::alloc(), s.duration, s.bounce);
    a.setKeyPath(Some(&NSString::from_str(path)));
    // SAFETY: the values are of the kind the key path holds, as every caller passes them.
    unsafe {
        a.setFromValue(from);
        a.setToValue(to);
    }
    a.setDuration(a.settlingDuration());
    if delay > 0.0 {
        a.setBeginTime(layer.convertTime_fromLayer(now(), None) + delay);
        // SAFETY: a constant string that lives as long as the framework.
        a.setFillMode(unsafe { kCAFillModeBackwards });
    }
    add(layer, &a, key);
}

/// Moves something slowly across, once, as clouds go.
pub fn glide(layer: &CALayer, from: CGPoint, to: CGPoint, length: f64) {
    let group = objc2_quartz_core::CAAnimationGroup::new();
    let one = |path: &str, from: f64, to: f64| -> Retained<CAAnimation> {
        let a = CABasicAnimation::animationWithKeyPath(Some(&NSString::from_str(path)));
        // SAFETY: both are numbers, which is what a translation is.
        unsafe {
            a.setFromValue(Some(&number(from)));
            a.setToValue(Some(&number(to)));
        }
        Retained::into_super(Retained::into_super(a))
    };
    let parts = [one("transform.translation.x", from.x, to.x), one("transform.translation.y", from.y, to.y)];
    group.setAnimations(Some(&objc2_foundation::NSArray::from_retained_slice(&parts)));
    group.setDuration(length);
    group.setTimingFunction(Some(&CAMediaTimingFunction::functionWithControlPoints(0.2, 0.5, 0.35, 1.0)));
    add(layer, &group, "move");
}

/// How solid something is, through these values at these moments.
pub fn pulse(layer: &CALayer, values: &[f64], at: &[f64]) {
    let length = at.last().copied().unwrap_or(1.0);
    let a = objc2_quartz_core::CAKeyframeAnimation::animationWithKeyPath(Some(&NSString::from_str("opacity")));
    let values: Vec<_> = values.iter().map(|v| number(*v)).collect();
    let at: Vec<_> = at.iter().map(|t| NSNumber::new_f64(t / length)).collect();
    // SAFETY: opacity is a number, as each of these is.
    unsafe { a.setValues(Some(&objc2_foundation::NSArray::from_retained_slice(&values))) };
    a.setKeyTimes(Some(&objc2_foundation::NSArray::from_retained_slice(&at)));
    a.setDuration(length);
    add(layer, &a, "pulse");
}

/// From this solid to that, after a wait.
pub fn fade(layer: &CALayer, from: f64, to: f64, wait: f64, length: f64) {
    let a = CABasicAnimation::animationWithKeyPath(Some(&NSString::from_str("opacity")));
    // SAFETY: opacity is a number, and the mode and curve are constants.
    unsafe {
        a.setFromValue(Some(&number(from)));
        a.setToValue(Some(&number(to)));
        a.setFillMode(kCAFillModeBackwards);
        let ease = objc2_quartz_core::kCAMediaTimingFunctionEaseOut;
        a.setTimingFunction(Some(&CAMediaTimingFunction::functionWithName(ease)));
    }
    a.setBeginTime(layer.convertTime_fromLayer(now(), None) + wait);
    a.setDuration(length);
    add(layer, &a, "fade");
}

/// Brighter and a little up, then back, for as long as it is on screen.
pub fn beat(layer: &CALayer, after: f64) {
    let one = |path: &str, values: [f64; 4]| -> Retained<CAAnimation> {
        let a = objc2_quartz_core::CAKeyframeAnimation::animationWithKeyPath(Some(&NSString::from_str(path)));
        let values: Vec<_> = values.iter().map(|v| number(*v)).collect();
        let at: Vec<_> = [0.0, 0.28, 0.62, 1.0].map(NSNumber::new_f64).into();
        // SAFETY: both key paths hold numbers.
        unsafe { a.setValues(Some(&objc2_foundation::NSArray::from_retained_slice(&values))) };
        a.setKeyTimes(Some(&objc2_foundation::NSArray::from_retained_slice(&at)));
        let ease = CAMediaTimingFunction::functionWithControlPoints(0.42, 0.0, 0.58, 1.0);
        a.setTimingFunctions(Some(&objc2_foundation::NSArray::from_retained_slice(&[
            ease.clone(),
            ease.clone(),
            ease,
        ])));
        Retained::into_super(Retained::into_super(a))
    };
    let group = objc2_quartz_core::CAAnimationGroup::new();
    let parts = [one("opacity", [0.3, 1.0, 0.3, 0.3]), one("transform.translation.y", [0.0, -2.5, 0.0, 0.0])];
    group.setAnimations(Some(&objc2_foundation::NSArray::from_retained_slice(&parts)));
    group.setDuration(1.35);
    group.setRepeatCount(f32::INFINITY);
    group.setBeginTime(now() - 1.35 + after);
    add(layer, &group, "beat");
}

/// A small no, from side to side.
pub fn shake(layer: &CALayer) {
    if !moves() {
        return;
    }
    let path = NSString::from_str("transform.translation.x");
    let a = objc2_quartz_core::CAKeyframeAnimation::animationWithKeyPath(Some(&path));
    let values: Vec<_> = [0.0, -7.0, 7.0, -5.0, 5.0, -2.0, 0.0].map(number).into();
    // SAFETY: a translation is a number, as each of these is.
    unsafe { a.setValues(Some(&objc2_foundation::NSArray::from_retained_slice(&values))) };
    a.setDuration(0.32);
    add(layer, &a, "shake");
}

/// Draws something by hand for a moment, with the display: `draw` is told how long it has been. It is for what Core
/// Animation can't move by itself, only ever right after something was let go of, and it always ends. `Playing` ends it.
pub fn play(length: f64, draw: impl Fn(f64) + 'static) -> Playing {
    let on = std::rc::Rc::new(std::cell::Cell::new(true));
    let (began, going) = (now(), on.clone());
    fn frame(began: f64, length: f64, on: std::rc::Rc<std::cell::Cell<bool>>, draw: impl Fn(f64) + 'static) {
        crate::app::after(1.0 / 60.0, move || {
            if on.get() {
                let t = (now() - began).min(length);
                draw(t);
                if t < length {
                    frame(began, length, on, draw);
                }
            }
        });
    }
    frame(began, length, going, draw);
    Playing(on)
}
pub struct Playing(std::rc::Rc<std::cell::Cell<bool>>);
impl Drop for Playing {
    fn drop(&mut self) {
        self.0.set(false);
    }
}

/// Leaves from wherever it is now, and stays gone until it is taken away.
pub fn leave(layer: &CALayer, path: &str, to: f64, length: f64) {
    let name = NSString::from_str(path);
    let a = CABasicAnimation::animationWithKeyPath(Some(&name));
    let from = shown(layer).and_then(|p| value(&p, &name)).or_else(|| value(layer, &name));
    // SAFETY: both are numbers, which is what the key paths used here hold.
    unsafe {
        a.setFromValue(from.as_deref());
        a.setToValue(Some(&number(to)));
        a.setFillMode(kCAFillModeForwards);
        a.setTimingFunction(Some(&CAMediaTimingFunction::functionWithName(
            objc2_quartz_core::kCAMediaTimingFunctionEaseOut,
        )));
    }
    a.setDuration(length);
    a.setRemovedOnCompletion(false);
    add(layer, &a, path);
}

/// The layer as it is on screen this instant, while something is moving it.
pub fn shown(layer: &CALayer) -> Option<Retained<CALayer>> {
    // SAFETY: a copy made for reading, which is all it is used for.
    unsafe { layer.presentationLayer() }
}
/// The layers put in this one.
pub fn inside(layer: &CALayer) -> Vec<Retained<CALayer>> {
    // SAFETY: only this app's main thread adds to or takes from its layers.
    unsafe { layer.sublayers() }.map(|s| s.to_vec()).unwrap_or_default()
}

fn value(layer: &CALayer, path: &NSString) -> Option<Retained<AnyObject>> {
    use objc2_foundation::NSObjectNSKeyValueCoding;
    layer.valueForKeyPath(path)
}

pub fn set_length(a: &CAAnimation, length: f64) {
    a.setDuration(length);
}

pub fn add(layer: &CALayer, a: &CAAnimation, key: &str) {
    layer.addAnimation_forKey(a, Some(&NSString::from_str(key)));
}

#[cfg(test)]
mod tests {
    use super::Spring;

    #[test]
    fn springs_start_and_end_where_they_should() {
        for bounce in [0.0, 0.04, 0.22, 0.45] {
            let s = Spring { duration: 0.48, bounce };
            assert!(s.value(100.0, 0.0, 0.0).abs() < 1e-9);
            assert!((s.value(100.0, 0.0, s.settles()) - 100.0).abs() < 0.6, "{bounce}");
            assert!((s.velocity(100.0, 250.0, 0.0) - 250.0).abs() < 1.0);
        }
    }
}
