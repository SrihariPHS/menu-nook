//! Letters and symbols: how big they are, and as pictures.

use super::node::Ink;
use nook_core::Size;
use objc2::{AnyThread, rc::Retained, runtime::AnyObject};
use objc2_app_kit::{
    NSAttributedStringNSExtendedStringDrawing, NSAttributedStringNSStringDrawing, NSColor, NSFont, NSFontAttributeName,
    NSFontDescriptorSymbolicTraits, NSFontDescriptorSystemDesign, NSFontDescriptorSystemDesignRounded,
    NSFontDescriptorSystemDesignSerif, NSFontWeight, NSFontWeightBold, NSFontWeightLight, NSFontWeightMedium,
    NSFontWeightRegular, NSFontWeightSemibold, NSForegroundColorAttributeName, NSGraphicsContext, NSImage,
    NSImageSymbolConfiguration, NSKernAttributeName, NSLineBreakMode, NSMutableParagraphStyle,
    NSParagraphStyleAttributeName, NSStringDrawingOptions, NSTextAlignment,
};
use objc2_core_foundation::{CFRetained, CGPoint, CGRect, CGSize};
use objc2_core_graphics::{
    CGBitmapContextCreate, CGBitmapContextCreateImage, CGBlendMode, CGColorSpace, CGContext, CGImage, CGImageAlphaInfo,
    CGImageByteOrderInfo,
};
use objc2_foundation::{NSAttributedString, NSDictionary, NSMutableAttributedString, NSNumber, NSString};
use std::{cell::RefCell, collections::HashMap};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
pub enum Weight {
    Light,
    #[default]
    Regular,
    Medium,
    Semibold,
    Bold,
}
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
pub enum Design {
    #[default]
    Plain,
    Rounded,
    Wide,
    Serif,
    Mono,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Font {
    pub size: f64,
    pub weight: Weight,
    pub design: Design,
    /// Every figure as wide as the next, for numbers that change.
    pub digits: bool,
    /// Space added between letters.
    pub track: f64,
    /// Added between lines.
    pub gap: f64,
    /// Reads **bold**, *italic*, `code` and links.
    pub marks: bool,
}

impl Font {
    pub fn new(size: f64, weight: Weight) -> Self {
        Self { size, weight, ..Self::default() }
    }
    fn key(&self) -> u64 {
        let k = (self.size * 100.0) as u64;
        k << 16 | (self.weight as u64) << 8 | (self.design as u64) << 4 | u64::from(self.digits)
    }
}

impl Weight {
    fn value(self) -> NSFontWeight {
        // SAFETY: constants that live as long as AppKit.
        unsafe {
            match self {
                Self::Light => NSFontWeightLight,
                Self::Regular => NSFontWeightRegular,
                Self::Medium => NSFontWeightMedium,
                Self::Semibold => NSFontWeightSemibold,
                Self::Bold => NSFontWeightBold,
            }
        }
    }
}

type Icon = (CFRetained<CGImage>, Size);
#[derive(Default)]
struct Kept {
    fonts: HashMap<u64, Retained<NSFont>>,
    sizes: HashMap<(u64, String), f64>,
    icons: HashMap<(String, u64, [u8; 4]), Icon>,
}
thread_local! {
    static KEPT: RefCell<Kept> = RefCell::default();
}

/// Lets go of what was only worth having while the notch was open.
pub fn rest() {
    KEPT.with(|k| *k.borrow_mut() = Kept::default());
}

pub fn font(f: &Font) -> Retained<NSFont> {
    if let Some(hit) = KEPT.with(|k| k.borrow().fonts.get(&f.key()).cloned()) {
        return hit;
    }
    let made = if f.design == Design::Wide {
        // SAFETY: a constant that lives as long as AppKit.
        let width = unsafe { objc2_app_kit::NSFontWidthExpanded };
        NSFont::systemFontOfSize_weight_width(f.size, f.weight.value(), width)
    } else if f.design == Design::Mono {
        NSFont::monospacedSystemFontOfSize_weight(f.size, f.weight.value())
    } else if f.digits {
        NSFont::monospacedDigitSystemFontOfSize_weight(f.size, f.weight.value())
    } else {
        NSFont::systemFontOfSize_weight(f.size, f.weight.value())
    };
    // SAFETY: constants that live as long as AppKit.
    let design: Option<&NSFontDescriptorSystemDesign> = unsafe {
        match f.design {
            Design::Rounded => Some(NSFontDescriptorSystemDesignRounded),
            Design::Serif => Some(NSFontDescriptorSystemDesignSerif),
            _ => None,
        }
    };
    let made = design
        .and_then(|d| made.fontDescriptor().fontDescriptorWithDesign(d))
        .and_then(|d| NSFont::fontWithDescriptor_size(&d, f.size))
        .unwrap_or(made);
    KEPT.with(|k| k.borrow_mut().fonts.insert(f.key(), made.clone()));
    made
}

pub fn color(i: Ink) -> Retained<NSColor> {
    NSColor::colorWithSRGBRed_green_blue_alpha(i.0, i.1, i.2, i.3)
}

pub fn ascent(f: &Font) -> f64 {
    font(f).ascender().ceil()
}
fn line(f: &Font) -> f64 {
    let n = font(f);
    n.ascender().ceil() + (-n.descender()).ceil()
}

pub fn attributed(words: &str, f: &Font, ink: Ink, middle: bool) -> Retained<NSAttributedString> {
    let style = NSMutableParagraphStyle::new();
    if middle {
        style.setAlignment(NSTextAlignment::Center);
    }
    style.setLineBreakMode(NSLineBreakMode::ByWordWrapping);
    style.setLineSpacing(f.gap);
    if f.marks {
        return marked(words, f, ink, &style);
    }
    let (font, ink, kern) = (font(f), color(ink), NSNumber::new_f64(f.track));
    // SAFETY: each key is AppKit's own, with a value of the kind it documents.
    unsafe {
        let keys =
            [NSFontAttributeName, NSForegroundColorAttributeName, NSParagraphStyleAttributeName, NSKernAttributeName];
        let values: [&AnyObject; 4] = [&font, &ink, &style, &kern];
        let all = NSDictionary::from_slices(&keys, &values);
        NSAttributedString::initWithString_attributes(
            NSAttributedString::alloc(),
            &NSString::from_str(words),
            Some(&all),
        )
    }
}

fn marked(words: &str, f: &Font, ink: Ink, style: &NSMutableParagraphStyle) -> Retained<NSAttributedString> {
    let out = NSMutableAttributedString::new();
    for (words, m) in nook_core::marks::read(words) {
        let weight = if m.bold { Weight::Bold } else { f.weight };
        let (design, size) = if m.code { (Design::Mono, f.size - 1.0) } else { (f.design, f.size) };
        let mut face = font(&Font { size, weight, design, ..f.clone() });
        if m.italic {
            let tall = face.fontDescriptor().symbolicTraits() | NSFontDescriptorSymbolicTraits::TraitItalic;
            let slanted = face.fontDescriptor().fontDescriptorWithSymbolicTraits(tall);
            face = NSFont::fontWithDescriptor_size(&slanted, size).unwrap_or(face);
        }
        let ink = color(if m.link { super::accent() } else { ink });
        // SAFETY: as in `attributed`.
        unsafe {
            let keys = [NSFontAttributeName, NSForegroundColorAttributeName, NSParagraphStyleAttributeName];
            let values: [&AnyObject; 3] = [&face, &ink, style];
            let all = NSDictionary::from_slices(&keys, &values);
            let new = NSAttributedString::initWithString_attributes(
                NSAttributedString::alloc(),
                &NSString::from_str(&words),
                Some(&all),
            );
            out.appendAttributedString(&new);
        }
    }
    Retained::into_super(out)
}

/// `lines` 0 is as many as it takes.
pub fn measure(words: &str, f: &Font, lines: usize, room: f64) -> Size {
    if words.is_empty() {
        return Size::new(0.0, line(f));
    }
    let key = (f.key() ^ (f.track.to_bits()).rotate_left(17) ^ u64::from(f.marks) << 3, words.to_owned());
    let known = KEPT.with(|k| k.borrow().sizes.get(&key).copied());
    let wide = known.unwrap_or_else(|| {
        let w = attributed(words, f, super::white(1.0), false).size().width.ceil();
        KEPT.with(|k| {
            let sizes = &mut k.borrow_mut().sizes;
            if sizes.len() > 600 {
                sizes.clear();
            }
            sizes.insert(key, w);
        });
        w
    });
    if lines == 1 || wide <= room {
        return Size::new(wide.min(room), line(f));
    }
    let most = if lines == 0 { 10_000.0 } else { (line(f) + f.gap) * lines as f64 + 1.0 };
    let r = attributed(words, f, super::white(1.0), false).boundingRectWithSize_options_context(
        CGSize::new(room, most),
        NSStringDrawingOptions::UsesLineFragmentOrigin,
        None,
    );
    Size::new(r.size.width.ceil().min(room), r.size.height.ceil().min(most))
}

/// As many of the words as fit, with “…” where they were cut. (A text layer can do this itself, but often draws nothing.)
pub fn fit(words: &str, f: &Font, lines: usize, room: Size) -> String {
    let tall = room.height + 1.0;
    let fits = |w: &str| match lines {
        1 => measure(w, f, 1, f64::INFINITY).width <= room.width + 0.5,
        _ => {
            let a = attributed(w, f, super::white(1.0), false);
            let size = CGSize::new(room.width, 100_000.0);
            a.boundingRectWithSize_options_context(size, NSStringDrawingOptions::UsesLineFragmentOrigin, None)
                .size
                .height
                <= tall
        }
    };
    if lines == 0 || fits(words) {
        return words.into();
    }
    let ends: Vec<usize> = words.char_indices().map(|c| c.0).take(1200).collect();
    let cut = |n: usize| format!("{}…", words[..ends.get(n).copied().unwrap_or(0)].trim_end());
    let (mut low, mut high) = (0, ends.len());
    while low + 1 < high {
        let mid = usize::midpoint(low, high);
        if fits(&cut(mid)) { low = mid } else { high = mid }
    }
    cut(low)
}

/// Words as a picture, for what a text layer takes no notice of, such as space between lines.
pub fn drawn(words: &str, f: &Font, ink: Ink, middle: bool, size: Size, scale: f64) -> Option<CFRetained<CGImage>> {
    let a = attributed(words, f, ink, middle);
    picture(size, scale, |cx| {
        drawing(cx, || {
            let r = CGRect::new(CGPoint::ZERO, CGSize::new(size.width, size.height));
            a.drawWithRect_options_context(r, NSStringDrawingOptions::UsesLineFragmentOrigin, None);
        });
    })
}

/// Cut in the middle, so both what a file is called and what kind it is can still be read.
pub fn middle(words: &str, size: f64, weight: Weight, room: f64) -> String {
    let f = Font::new(size, weight);
    let fits = |w: &str| measure(w, &f, 1, f64::INFINITY).width <= room;
    let all: Vec<char> = words.chars().collect();
    let cut = |keep: usize| {
        let (head, tail) = (keep.div_ceil(2), keep / 2);
        all[..head].iter().chain(['…'].iter()).chain(&all[all.len() - tail..]).collect::<String>()
    };
    if fits(words) {
        return words.into();
    }
    let (mut low, mut high) = (1, all.len());
    while high - low > 1 {
        let mid = (low + high) / 2;
        if fits(&cut(mid)) { low = mid } else { high = mid }
    }
    cut(low)
}

/// A picture of this many points, drawn by `draw` with the usual upward y.
pub fn picture(size: Size, scale: f64, draw: impl FnOnce(&CGContext)) -> Option<CFRetained<CGImage>> {
    let (w, h) = ((size.width * scale).ceil().max(1.0) as usize, (size.height * scale).ceil().max(1.0) as usize);
    let space = CGColorSpace::new_device_rgb()?;
    let info = CGImageAlphaInfo::PremultipliedFirst.0 | CGImageByteOrderInfo::Order32Little.0;
    // SAFETY: no memory is handed over (it makes its own), and the row length is worked out by it.
    let cx = unsafe { CGBitmapContextCreate(std::ptr::null_mut(), w, h, 8, 0, Some(&space), info) }?;
    CGContext::scale_ctm(Some(&cx), scale, scale);
    draw(&cx);
    CGBitmapContextCreateImage(Some(&cx))
}

/// Draws with AppKit into a picture's context.
pub fn drawing(cx: &CGContext, draw: impl FnOnce()) {
    let old = NSGraphicsContext::currentContext();
    NSGraphicsContext::setCurrentContext(Some(&NSGraphicsContext::graphicsContextWithCGContext_flipped(cx, false)));
    draw();
    NSGraphicsContext::setCurrentContext(old.as_deref());
}

pub fn image(from: &NSImage, size: Size, scale: f64) -> Option<CFRetained<CGImage>> {
    picture(size, scale, |cx| {
        drawing(cx, || from.drawInRect(CGRect::new(CGPoint::ZERO, CGSize::new(size.width, size.height))));
    })
}

/// A picture from a file, made to fit in `room` and never bigger than it is.
pub fn picture_file(path: &str, room: Size) -> Option<(CFRetained<CGImage>, Size)> {
    let i = NSImage::initWithContentsOfFile(NSImage::alloc(), &NSString::from_str(path))?;
    let s = i.size();
    let by = (room.width / s.width.max(1.0)).min(room.height / s.height.max(1.0)).min(1.0);
    let size = Size::new((s.width * by).round().max(1.0), (s.height * by).round().max(1.0));
    Some((image(&i, size, 2.0)?, size))
}

/// A symbol in one colour, and how big it is.
pub fn icon(name: &str, size: f64, weight: Weight, ink: Ink) -> Icon {
    let c = [ink.0, ink.1, ink.2, ink.3].map(|v| (v * 255.0).round() as u8);
    let key = (name.to_owned(), (size * 100.0) as u64 * 8 + weight as u64, c);
    if let Some(hit) = KEPT.with(|k| k.borrow().icons.get(&key).cloned()) {
        return hit;
    }
    let found =
        NSImage::imageWithSystemSymbolName_accessibilityDescription(&NSString::from_str(name), None).or_else(|| {
            debug_assert!(false, "no symbol called {name}");
            NSImage::imageWithSystemSymbolName_accessibilityDescription(&NSString::from_str("circle"), None)
        });
    let look = NSImageSymbolConfiguration::configurationWithPointSize_weight(size, weight.value());
    let made = found.and_then(|i| i.imageWithSymbolConfiguration(&look));
    let points = made.as_ref().map_or(Size::new(size, size), |i| {
        let s = i.size();
        Size::new(s.width.ceil(), s.height.ceil())
    });
    // Drawn in black, then every dot of it coloured, so a tick inside a filled circle stays cut out.
    let drawn = made.and_then(|i| {
        picture(points, 2.0, |cx| {
            let all = CGRect::new(CGPoint::ZERO, CGSize::new(points.width, points.height));
            drawing(cx, || i.drawInRect(all));
            CGContext::set_blend_mode(Some(cx), CGBlendMode::SourceIn);
            CGContext::set_rgb_fill_color(Some(cx), ink.0, ink.1, ink.2, ink.3);
            CGContext::fill_rect(Some(cx), all);
        })
    });
    let drawn = drawn.or_else(|| picture(points, 1.0, |_| {})).expect("a small bitmap");
    KEPT.with(|k| k.borrow_mut().icons.insert(key, (drawn.clone(), points)));
    (drawn, points)
}
