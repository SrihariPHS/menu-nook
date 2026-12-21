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
