//! The sky on Home: painted once off the main thread, then moved about by Core Animation.

use super::{
    canvas::{cgr, still},
    motion,
};
use nook_core::{
    Rect, Size,
    sky::Scene,
    sky_paint::{self, DRIFT, FALLEN, LEAN, Picture, Pictures},
};
use objc2::rc::Retained;
use objc2_core_foundation::{CFData, CFRetained, CGPoint};
use objc2_core_graphics::{
    CGBitmapInfo, CGColorRenderingIntent, CGColorSpace, CGDataProvider, CGImage, CGImageAlphaInfo, CGImageByteOrderInfo,
};
use objc2_quartz_core::{CALayer, CATransform3D};
use std::cell::RefCell;

type Image = CFRetained<CGImage>;
#[derive(Clone)]
pub struct Made {
    scene: Scene,
    size: Size,
    sky: Image,
    clouds: Option<Image>,
    fall: Option<Image>,
}
#[derive(Default)]
struct Kept {
    made: Vec<Made>,
    painting: Vec<(Scene, Size)>,
}
thread_local! {
    static KEPT: RefCell<Kept> = RefCell::default();
}
pub fn rest() {
    KEPT.with_borrow_mut(|k| k.made = Vec::new());
}
/// Whether one is still being painted, for the checks.
#[cfg(feature = "check")]
pub fn painting() -> bool {
    KEPT.with_borrow(|k| !k.painting.is_empty())
}

fn image(p: &Picture) -> Option<Image> {
    let data = CFData::from_bytes(&p.pixels);
    let provider = CGDataProvider::with_cf_data(Some(&data))?;
    let space = CGColorSpace::new_device_rgb()?;
    let alpha = if p.opaque { CGImageAlphaInfo::NoneSkipFirst } else { CGImageAlphaInfo::PremultipliedFirst };
    let info = CGBitmapInfo(alpha.0 | CGImageByteOrderInfo::Order32Little.0);
    // SAFETY: there are `width * height * 4` bytes, laid out as said, and no decoding table is given.
    unsafe {
        CGImage::new(
            p.width,
            p.height,
            8,
            32,
            p.width * 4,
            Some(&space),
            info,
            Some(&provider),
            std::ptr::null(),
            true,
            CGColorRenderingIntent::RenderingIntentDefault,
        )
    }
}

/// The pictures for this sky at this size, once there are any. Asks for them if nobody has.
pub fn made(scene: Scene, size: Size, dots: f64, then: fn()) -> Option<Made> {
    let hit = KEPT.with_borrow(|k| k.made.iter().find(|m| m.scene == scene && m.size == size).cloned());
    if hit.is_some() {
        return hit;
    }
    let asked = KEPT.with_borrow_mut(|k| {
        let asked = k.painting.contains(&(scene, size));
        if !asked {
            k.painting.push((scene, size));
        }
        asked
    });
    if !asked {
        // Somewhere new in the clouds each time Nook starts.
        let seed = f32::from(std::process::id() as u8) * 0.78;
        crate::app::aside(
            move || sky_paint::paint(&scene, size.width, size.height, dots, seed),
            move |p: Option<Pictures>| {
                let made = p.and_then(|p| {
                    let some = |p: &Option<Picture>| p.as_ref().and_then(image);
                    Some(Made { scene, size, sky: image(&p.sky)?, clouds: some(&p.clouds), fall: some(&p.fall) })
                });
                KEPT.with_borrow_mut(|k| {
                    k.painting.retain(|x| *x != (scene, size));
                    k.made.truncate(2);
                    k.made.splice(0..0, made);
                });
                then();
            },
        );
    }
    None
}

/// Puts a sky into `layer`, and sets its clouds and rain going.
pub fn show(layer: &CALayer, m: &Made) {
    for old in motion::inside(layer) {
        old.removeFromSuperlayer();
    }
    let (w, h) = (m.size.width, m.size.height);
    let tall = h * FALLEN;
    let add = |i: &Image, r: Rect| -> Retained<CALayer> {
        let l = CALayer::new();
        l.setFrame(cgr(r));
        // SAFETY: an image is one of the kinds of contents a layer documents.
        unsafe { l.setContents(Some(i.as_ref())) };
        layer.addSublayer(&l);
        l
    };
    still(|| {
        add(&m.sky, Rect::new(0.0, 0.0, w, h));
        let slide = |l: &CALayer, from: CGPoint, to: CGPoint, length: f64| {
            if motion::moves() {
                l.setTransform(CATransform3D::new_translation(to.x, to.y, 0.0));
                motion::glide(l, from, to, length);
            }
        };
        if let Some(c) = &m.clouds {
            let l = add(c, Rect::new(0.0, 0.0, w + DRIFT, h));
            slide(&l, CGPoint::ZERO, CGPoint::new(-DRIFT, 0.0), 7.0);
        }
        if let Some(f) = &m.fall {
            let l = add(f, Rect::new(0.0, 0.0, w + tall * LEAN, tall));
            let by = h * (FALLEN - 1.0);
            slide(
                &l,
                CGPoint::new(0.0, -by),
                CGPoint::new(-by * LEAN, 0.0),
                if m.scene.snow > 0.01 { 7.0 } else { 2.6 },
            );
        }
    });
    motion::arrive(layer, "opacity", 0.0, 1.0, super::motion::Spring { duration: 0.3, bounce: 0.0 }, 0.0, "came");
}
