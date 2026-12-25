//! Apple's PDF view, and the few things the reader asks of it.

use crate::{
    app,
    notch::rect,
    ui::canvas::{cgr, still},
};
use nook_core::{Point, Rect, Size};
use objc2::{AnyThread, MainThreadOnly, rc::Retained};
use objc2_app_kit::{NSAutoresizingMaskOptions, NSColor, NSEvent, NSEventType, NSScrollView, NSView};
use objc2_core_foundation::{CGPoint, CGSize};
use objc2_core_image::CIFilter;
use objc2_foundation::{NSArray, NSDictionary, NSEdgeInsets, NSNumber, NSString, NSStringCompareOptions, NSURL};
use objc2_pdf_kit::{
    PDFDestination, PDFDisplayMode, PDFDocument, PDFDocumentTitleAttribute, PDFPage, PDFView,
    PDFViewPageChangedNotification, PDFViewScaleChangedNotification,
};
use objc2_quartz_core::{CALayer, kCAGravityResize};

fn words(s: &str) -> Retained<NSString> {
    NSString::from_str(s)
}

/// An open file. Every call into PDFKit here is on the main thread, with objects that are alive and pages counted first,
/// which is all its methods ask.
#[derive(Clone, PartialEq)]
pub struct Document(Retained<PDFDocument>);
impl Document {
    /// Nothing, for what is damaged, empty or not a PDF. One that needs a password still opens.
    pub fn open(path: &str) -> Option<Self> {
        let url = NSURL::fileURLWithPath(&words(path));
        // SAFETY: as above.
        let d = unsafe { PDFDocument::initWithURL(PDFDocument::alloc(), &url) }?;
        let d = Self(d);
        (d.locked() || d.count() > 0 && d.page(0).is_some()).then_some(d)
    }
    pub fn locked(&self) -> bool {
        // SAFETY: as above.
        unsafe { self.0.isLocked() }
    }
    pub fn unlock(&self, password: &str) -> bool {
        // SAFETY: as above.
        unsafe { self.0.unlockWithPassword(&words(password)) }
    }
    pub fn count(&self) -> i64 {
        // SAFETY: as above.
        unsafe { self.0.pageCount() as i64 }
    }
    pub fn path(&self) -> Option<String> {
        // SAFETY: as above.
        unsafe { self.0.documentURL() }.and_then(|u| u.path()).map(|p| p.to_string())
    }
    /// The title it gives itself.
    pub fn title(&self) -> Option<String> {
        // SAFETY: as above, and a constant that lives as long as PDFKit.
        let title = unsafe { self.0.documentAttributes()?.objectForKey(PDFDocumentTitleAttribute.as_ref()) };
        title?.downcast::<NSString>().ok().map(|t| t.to_string())
    }
    fn page(&self, i: i64) -> Option<Retained<PDFPage>> {
        // SAFETY: as above.
        (0..self.count()).contains(&i).then(|| unsafe { self.0.pageAtIndex(i as usize) }).flatten()
    }
    fn index(&self, p: &PDFPage) -> Option<i64> {
        // SAFETY: as above. A page of another file has no place here.
        let i = unsafe { self.0.indexForPage(p) };
        i64::try_from(i).ok().filter(|i| *i < self.count())
    }
}

/// Where you are in a book: the page from 0, the point at the top left, and how large if it doesn't just fit.
#[derive(Clone, Copy, Debug)]
pub struct Place {
    pub page: i64,
    pub at: Point,
    pub scale: Option<f64>,
}

/// The view itself. PDFKit keeps the last page and the way there, and each keeps the whole file, so this goes with it.
#[derive(Clone)]
pub struct Pages(pub Retained<PDFView>);
impl Pages {
    pub fn new(r: Rect) -> Self {
        // SAFETY: a new view, on the main thread.
        let v = unsafe {
            let v = PDFView::initWithFrame(PDFView::alloc(app::mtm()), cgr(r));
            v.setAutoScales(true);
            v.setBackgroundColor(&NSColor::clearColor());
            v.setDisplaysPageBreaks(true);
            // A little glass around every page, so it reads as a page in a viewer and not a wall of text.
            v.setPageBreakMargins(NSEdgeInsets { top: 6.0, left: 10.0, bottom: 6.0, right: 10.0 });
            v
        };
        v.setWantsLayer(true);
        v.setLayerUsesCoreImageFilters(true);
        v.setAutoresizingMask(
            NSAutoresizingMaskOptions::ViewWidthSizable | NSAutoresizingMaskOptions::ViewHeightSizable,
        );
        Self(v)
    }

    pub fn document(&self) -> Option<Document> {
        // SAFETY: a plain question, on the main thread, as are all of those below.
        unsafe { self.0.document() }.map(Document)
    }
    pub fn show(&self, d: Option<&Document>) {
        // SAFETY: as above.
        unsafe {
            self.0.setDocument(d.map(|d| &*d.0));
            self.0.setCurrentSelection_animate(None, false);
        }
    }

    /// Tells of the page or the size changing, and of scrolling within a page, so the exact spot is kept.
    pub fn listen(&self, page: fn(), moved: fn()) -> Vec<app::Told> {
        // SAFETY: constants that live as long as the frameworks.
        let (turned, sized, slid) = unsafe {
            (
                PDFViewPageChangedNotification,
                PDFViewScaleChangedNotification,
                objc2_app_kit::NSViewBoundsDidChangeNotification,
            )
        };
        let mut out = vec![app::Told::of(turned, &self.0, page), app::Told::of(sized, &self.0, moved)];
        if let Some(clip) = self.scroller().map(|s| s.contentView()) {
            clip.setPostsBoundsChangedNotifications(true);
            out.push(app::Told::of(slid, &clip, moved));
        }
        out
    }
    fn inside(&self) -> Option<Retained<NSView>> {
        // SAFETY: as above.
        unsafe { self.0.documentView() }
    }
    fn scroller(&self) -> Option<Retained<NSScrollView>> {
        self.inside()?.enclosingScrollView()
    }

    // Where you are.

    pub fn go(&self, p: Place) {
        let Some(page) = self.document().filter(|d| !d.locked()).and_then(|d| d.page(p.page)) else { return };
        // SAFETY: as above, with a page of the file that is showing.
        unsafe {
            match p.scale {
                Some(s) => {
                    self.0.setAutoScales(false);
                    self.0.setScaleFactor(s);
                }
                None => self.0.setAutoScales(true),
            }
            self.0.layoutDocumentView();
            // One never scrolled has no point yet: it starts at the top of its page, not the bottom.
            if p.at == Point::default() {
                self.0.goToPage(&page);
            } else {
                let at = CGPoint::new(p.at.x, p.at.y);
                self.0.goToDestination(&PDFDestination::initWithPage_atPoint(PDFDestination::alloc(), &page, at));
            }
        }
    }
    pub fn place(&self) -> Option<Place> {
        let d = self.document().filter(|d| !d.locked())?;
        // SAFETY: as above.
        let (page, at, fits, scale) = unsafe {
            let to = self.0.currentDestination()?;
            (to.page()?, to.point(), self.0.autoScales(), self.0.scaleFactor())
        };
        let there = at.x.is_finite() && at.y.is_finite();
        let page = d.index(&page).filter(|_| there)?;
        Some(Place { page, at: Point::new(at.x, at.y), scale: (!fits).then_some(scale) })
    }
    pub fn go_to(&self, page: i64) {
        let Some(d) = self.document().filter(|d| d.count() > 0) else { return };
        if let Some(p) = d.page(page.clamp(0, d.count() - 1)) {
            // SAFETY: as above.
            unsafe { self.0.goToPage(&p) };
        }
    }
    pub fn turn(&self, by: i64) {
        // SAFETY: as above.
        unsafe { if by < 0 { self.0.goToPreviousPage(None) } else { self.0.goToNextPage(None) } }
    }

    // How it looks.

    /// 0 fits it to the window; otherwise a step closer or further.
    pub fn zoom(&self, by: i32) {
        // SAFETY: as above.
        unsafe {
            match by {
                0 => self.0.setAutoScales(true),
                1.. => self.0.zoomIn(None),
                _ => self.0.zoomOut(None),
            }
        }
    }
    /// A pinch goes straight to the scroll view inside, which zooms around the pointer.
    pub fn pinch(&self, e: &NSEvent) -> bool {
        let Some(s) = self.scroller() else { return false };
        if e.r#type() == NSEventType::Magnify {
            s.magnifyWithEvent(e)
        } else {
            s.smartMagnifyWithEvent(e)
        }
        true
    }
    pub fn scale_by(&self, by: f64) {
        // SAFETY: as above.
        unsafe {
            let to = (self.0.scaleFactor() * by).clamp(self.0.minScaleFactor(), self.0.maxScaleFactor());
            self.0.setAutoScales(false);
            self.0.setScaleFactor(to);
        }
    }
    pub fn dress(&self, layout: &str, look: &str) {
        let (mode, book) = match layout {
            "single" => (PDFDisplayMode::SinglePage, false),
            "twoUp" => (PDFDisplayMode::TwoUpContinuous, true),
            _ => (PDFDisplayMode::SinglePageContinuous, false),
        };
        // SAFETY: as above.
        unsafe {
            self.0.setDisplayMode(mode);
            self.0.setDisplaysAsBook(book);
            self.0.enablePageShadows(look != "dark");
        }
        self.0.setContentFilters(&filters(look));
    }
    /// How wide the page you are on is for its height.
    pub fn aspect(&self) -> f64 {
        // SAFETY: as above.
        let page = unsafe { self.0.currentPage() }.or_else(|| self.document()?.page(0));
        let Some(p) = page else { return 0.75 };
        // SAFETY: as above.
        let (b, turned) =
            unsafe { (p.boundsForBox(objc2_pdf_kit::PDFDisplayBox::CropBox).size, p.rotation() % 180 != 0) };
        if b.width <= 0.0 || b.height <= 0.0 {
            0.75
        } else if turned {
            b.height / b.width
        } else {
            b.width / b.height
        }
    }
    /// The whole width of it is in view, so two fingers sideways have nothing to scroll.
    pub fn fits_across(&self) -> bool {
        let Some((d, s)) = self.inside().zip(self.scroller()) else { return false };
        d.frame().size.width <= s.contentView().bounds().size.width + 2.0
    }

    // Words in it.

    pub fn selected(&self) -> Option<(String, Option<i64>)> {
        // SAFETY: as above.
        unsafe {
            let s = self.0.currentSelection()?;
            let words = s.string()?.to_string();
            let page = s.pages().firstObject().and_then(|p| self.document()?.index(&p));
            (!words.is_empty()).then_some((words, page))
        }
    }
    /// The next place it says this, going round at the end. False: nowhere.
    pub fn find(&self, what: &str, back: bool, animated: bool) -> bool {
        let Some(d) = self.document() else { return false };
        let mut how =
            NSStringCompareOptions::CaseInsensitiveSearch | NSStringCompareOptions::DiacriticInsensitiveSearch;
        if back {
            how |= NSStringCompareOptions::BackwardsSearch;
        }
        // SAFETY: as above.
        unsafe {
            let from = self.0.currentSelection();
            let look = |from| d.0.findString_fromSelection_withOptions(&words(what), from, how);
            let Some(hit) = look(from.as_deref()).or_else(|| look(None)) else { return false };
            self.0.setCurrentSelection_animate(Some(&hit), animated);
            self.0.goToSelection(&hit);
        }
        true
    }

    // For the flight.

    /// The pages as they show now, on a card of this view's size. Made of PDFKit's own pictures of them, so it works
    /// whatever the view does inside.
    pub fn picture(&self, dots: f64) -> Retained<CALayer> {
        let size = rect(self.0.bounds()).size();
        let all = Rect::new(0.0, 0.0, size.width, size.height);
        let (card, pages) = (CALayer::new(), CALayer::new());
        still(|| {
            card.setFrame(cgr(all));
            card.setBackgroundColor(Some(&NSColor::windowBackgroundColor().colorWithAlphaComponent(0.92).CGColor()));
            pages.setFrame(cgr(all));
            // SAFETY: Core Image filters are what a layer takes here.
            unsafe { pages.setFilters(Some(self.0.contentFilters().cast_unchecked())) };
            card.addSublayer(&pages);
            for p in self.in_view() {
                if let Some(l) = self.page_layer(&p, size, dots) {
                    pages.addSublayer(&l);
                }
            }
        });
        card
    }
    fn page_layer(&self, p: &PDFPage, size: Size, dots: f64) -> Option<Retained<CALayer>> {
        // SAFETY: as above.
        let (mut r, frame) = unsafe {
            let of = self.0.displayBox();
            (rect(self.0.convertRect_fromPage(p.boundsForBox(of), p)), of)
        };
        if self.0.isFlipped() {
            r.y = size.height - r.max_y();
        }
        let across = r.max_x().min(size.width) - r.x.max(0.0);
        let down = r.max_y().min(size.height) - r.y.max(0.0);
        if across <= 1.0 || down <= 1.0 {
            return None;
        }
        let s = dots.min(3072.0 / r.width.max(r.height));
        // SAFETY: as above; an image is one of the kinds of contents a layer takes, and the way it fills is a constant.
        unsafe {
            let image = p.thumbnailOfSize_forBox(CGSize::new(r.width * s, r.height * s), frame);
            let l = CALayer::new();
            l.setFrame(cgr(r));
            l.setContents(Some(&image));
            l.setContentsGravity(kCAGravityResize);
            Some(l)
        }
    }
    /// PDFKit only knows which pages show once it has drawn. Before that: the current one and the next two.
    fn in_view(&self) -> Vec<Retained<PDFPage>> {
        // SAFETY: as above.
        let (shown, now) = unsafe { (self.0.visiblePages().to_vec(), self.0.currentPage()) };
        let Some((d, now)) = self.document().zip(now).filter(|_| shown.is_empty()) else { return shown };
        let i = d.index(&now).unwrap_or(0);
        (i..i + 3).filter_map(|i| d.page(i)).collect()
    }
}

/// Dark pages: turned inside out, then the hue turned back, so photos and colours stay recognisable.
fn filters(look: &str) -> Retained<NSArray<CIFilter>> {
    // SAFETY: names and numbers Core Image documents for these filters.
    let made = |name: &str, with: Option<(&str, f64)>| unsafe {
        match with {
            None => CIFilter::filterWithName(&words(name)),
            Some((key, v)) => {
                let v = NSNumber::new_f64(v);
                let all = NSDictionary::from_slices(&[&*words(key)], &[v.as_ref()]);
                CIFilter::filterWithName_withInputParameters(&words(name), Some(&all))
            }
        }
    };
    let all = match look {
        "dark" => {
            vec![made("CIColorInvert", None), made("CIHueAdjust", Some(("inputAngle", std::f64::consts::PI)))]
        }
        "sepia" => vec![made("CISepiaTone", Some(("inputIntensity", 0.55)))],
        _ => Vec::new(),
    };
    NSArray::from_retained_slice(&all.into_iter().flatten().collect::<Vec<_>>())
}
