//! One worker owns the document. Rapid page turns coalesce before rendering.
use hayro::{hayro_syntax::Pdf, PixmapSettings, RenderCache};
use std::sync::mpsc::{channel, Receiver, Sender};
use windows::Win32::Foundation::HWND;
pub const UPDATED: u32 = crate::win::WM_APP_EVENT + 3;
pub struct Page {
    pub number: u32,
    pub count: u32,
    pub width: u32,
    pub height: u32,
    pub pixels: Vec<u8>,
}
pub struct Reader {
    pub path: String,
    pub requested: u32,
    pub count: u32,
    pub status: String,
    requests: Sender<u32>,
    pub pages: Receiver<Option<Page>>,
}
impl Reader {
    pub fn open(h: HWND, path: String, requested: u32) -> Self {
        let (requests, rx) = channel::<u32>();
        let (tx, pages) = channel();
        let handle = h.0 as usize;
        let file = path.clone();
        std::thread::spawn(move || {
            let notify = |page| {
                if tx.send(page).is_ok() {
                    crate::win::post(HWND(handle as _), UPDATED, 0, 0)
                }
            };
            let run = || -> Option<()> {
                let doc = Pdf::new(std::fs::read(file).ok()?).ok()?;
                let count = u32::try_from(doc.pages().len()).ok()?;
                if count == 0 {
                    return None;
                }
                let cache = RenderCache::new();
                while let Ok(n) = rx.recv() {
                    let number = rx.try_iter().last().unwrap_or(n).clamp(1, count);
                    notify(render(&doc, &cache, number, count));
                }
                Some(())
            };
            if run().is_none() {
                notify(None);
            }
            crate::trace("PDF worker closed");
        });
        let _ = requests.send(requested);
        Self {
            path,
            requested,
            count: 0,
            status: "Opening PDF…".into(),
            requests,
            pages,
        }
    }
    pub fn turn(&mut self, delta: i32) {
        if self.count == 0 {
            return;
        }
        let n = self
            .requested
            .saturating_add_signed(delta)
            .clamp(1, self.count);
        if n != self.requested {
            self.requested = n;
            let _ = self.requests.send(n);
        }
    }
}
// Rasterize off the UI thread. The system PDF renderer retains a WARP
// device until DLL detach and can crash on exit on software-only displays.
fn render<'a>(doc: &'a Pdf, cache: &RenderCache<'a>, number: u32, count: u32) -> Option<Page> {
    let page = doc.pages().get((number - 1) as usize)?;
    let (w, h) = page.render_dimensions();
    let scale = (1800.0 / w.max(h)).min(4.0);
    if !w.is_finite() || !h.is_finite() || w * scale < 1.0 || h * scale < 1.0 {
        return None;
    }
    let settings = PixmapSettings {
        x_scale: scale,
        y_scale: scale,
        bg_color: hayro::vello_cpu::color::palette::css::WHITE,
    };
    let pixmap = hayro::render(
        page,
        cache,
        &Default::default(),
        &Default::default(),
        &settings,
    );
    let mut pixels = pixmap.data_as_u8_slice().to_vec();
    // Direct2D takes premultiplied BGRA.
    for pixel in pixels.chunks_exact_mut(4) {
        pixel.swap(0, 2);
    }
    Some(Page {
        number,
        count,
        width: pixmap.width().into(),
        height: pixmap.height().into(),
        pixels,
    })
}

#[derive(Default)]
pub struct View {
    level: u8,
    x: f32,
    y: f32,
}
impl View {
    pub fn zoom(&mut self, step: i8) {
        self.level = self.level.saturating_add_signed(step).min(6);
        if self.level == 0 {
            *self = Self::default();
        }
    }
    pub fn pan(&mut self, x: f32, y: f32) -> bool {
        if self.level == 0 {
            return false;
        }
        self.x = (self.x + x).clamp(-1., 1.);
        self.y = (self.y + y).clamp(-1., 1.);
        true
    }
    pub fn bounds(&self, w: f32, h: f32, width: f32, height: f32) -> crate::ui::Rect {
        let scale = (width / w).min(height / h) * (1. + self.level as f32 * 0.5);
        let dx = (width - w * scale) / 2.;
        let dy = (height - h * scale) / 2.;
        crate::ui::Rect::new(
            14. + dx + dx.min(0.) * self.x,
            12. + dy + dy.min(0.) * self.y,
            w * scale,
            h * scale,
        )
    }
}
#[test]
fn zoom_stays_inside_page_and_resets() {
    let mut v = View::default();
    assert!(!v.pan(1., 1.));
    v.zoom(2);
    assert!(v.pan(4., -3.));
    let b = v.bounds(100., 100., 200., 200.);
    assert_eq!((b.x, b.y), (-186., 12.));
    v.zoom(-6);
    let b = v.bounds(100., 100., 200., 200.);
    assert_eq!((b.x, b.y), (14., 12.));
}
