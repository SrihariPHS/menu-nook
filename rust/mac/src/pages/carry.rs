//! Dragging something out of the notch, into any app that takes it.

use super::tray;
use crate::{app, notch::notch, tools::clipboard, ui::Grab, ui::text};
use nook_core::Size;
use objc2::{AnyThread, rc::Retained, runtime::ProtocolObject};
use objc2_app_kit::{NSDraggingItem, NSImage, NSPasteboardWriting};
use objc2_core_foundation::CGSize;
use objc2_foundation::{NSString, NSURL};

type Writer = Retained<ProtocolObject<dyn NSPasteboardWriting>>;

fn file(path: &str) -> (Writer, Retained<NSImage>, Size) {
    let url = NSURL::fileURLWithPath(&NSString::from_str(path));
    (ProtocolObject::from_retained(url), tray::held(path), Size::new(48.0, 48.0))
}
/// The words themselves, as they would look in a note.
fn words(all: &str) -> (Writer, Retained<NSImage>, Size) {
    let first: String = all.trim().chars().take(120).collect();
    let font = text::Font::new(12.0, text::Weight::Medium);
    let s = text::measure(&first, &font, 3, 220.0);
    let size = Size::new(s.width + 16.0, s.height + 10.0);
    let picture = text::picture(size, 2.0, |cx| {
        text::drawing(cx, || {
            use objc2_app_kit::{NSAttributedStringNSExtendedStringDrawing as _, NSBezierPath, NSStringDrawingOptions};
            use objc2_core_foundation::{CGPoint, CGRect};
            text::color(crate::ui::black(0.82)).setFill();
            let all = CGRect::new(CGPoint::ZERO, CGSize::new(size.width, size.height));
            NSBezierPath::bezierPathWithRoundedRect_xRadius_yRadius(all, 9.0, 9.0).fill();
            let inside = CGRect::new(CGPoint::new(8.0, 5.0), CGSize::new(s.width, s.height));
            text::attributed(&first, &font, crate::ui::white(1.0), false).drawWithRect_options_context(
                inside,
                NSStringDrawingOptions::UsesLineFragmentOrigin,
                None,
            );
        });
    });
    let image = picture.map_or_else(NSImage::new, |p| {
        NSImage::initWithCGImage_size(NSImage::alloc(), &p, CGSize::new(size.width, size.height))
    });
    (ProtocolObject::from_retained(NSString::from_str(all)), image, size)
}

/// Hands it to macOS, which carries it from here. False: there was nothing to carry.
pub fn begin(g: &Grab) -> bool {
    let held = match g {
        Grab::File(f) => vec![file(f)],
        Grab::Clip(id) => {
            let Some(c) = clipboard::history(|h| h.clips.iter().find(|c| c.id == *id).cloned()) else { return false };
            match &c.text {
                Some(t) => vec![words(t)],
                None => clipboard::paths(&c).iter().map(|f| file(f)).collect(),
            }
        }
        _ => return false,
    };
    if held.is_empty() {
        return false;
    }
    if cfg!(feature = "check") {
        println!("carrying {} out", held.len());
        return true;
    }
    app::tick(true);
    let items: Vec<_> = held
        .into_iter()
        .map(|(w, image, size)| (NSDraggingItem::initWithPasteboardWriter(NSDraggingItem::alloc(), &w), image, size))
        .collect();
    notch().carry(items);
    true
}
