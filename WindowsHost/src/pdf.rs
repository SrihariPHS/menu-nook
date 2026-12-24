//! Books: a PDF's pages as pictures, and the words on them with where each one is.
use crate::draw::pictures::{self, Picture};
use crate::util::{int, path, text};
use crate::{answer, util};
use hayro::hayro_interpret::font::{Glyph, GlyphRun};
use hayro::hayro_interpret::hayro_cmap::BfString;
use hayro::hayro_interpret::{interpret_page, TransformExt, BlendMode, ClipPath, Context, Device, DrawMode, DrawProps, Image, ImageDrawProps, InterpreterCache, InterpreterSettings, SoftMask};
use hayro::hayro_syntax::{DecryptionError, LoadPdfError, Pdf};
use hayro::kurbo::{Affine, BezPath, Point, Rect};
use hayro::{PixmapSettings, RenderCache, RenderSettings};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::sync::mpsc::{channel, Sender};
use std::sync::{Arc, Mutex};

struct Book {
    pdf: Option<Arc<Pdf>>,
    work: Option<Sender<Job>>,
}
struct Job {
    page: usize,
    wide: i64,
    look: String,
    ask: i64,
}
static BOOKS: Mutex<Option<HashMap<i64, Book>>> = Mutex::new(None);
static LAST: std::sync::atomic::AtomicI64 = std::sync::atomic::AtomicI64::new(0);

pub fn call(what: &str, v: &Value) -> Option<Value> {
    match what {
        "open" => open(v),
        "close" => {
            BOOKS.lock().unwrap().as_mut()?.remove(&int(v, "id"));
            None
        }
        "text" => {
            let pdf = BOOKS.lock().unwrap().as_ref()?.get(&int(v, "id"))?.pdf.clone()?;
            words(&pdf, int(v, "page") as usize)
        }
        "draw" => {
            let ask = v["ask"].as_i64()?;
            let j = Job { page: int(v, "page") as usize, wide: int(v, "wide"), look: text(v, "look").into(), ask };
            let sent = BOOKS.lock().unwrap().as_mut().and_then(|b| b.get_mut(&int(v, "id"))).is_some_and(|b| draw(b, j));
            if !sent {
                answer(ask, Value::Null);
            }
            None
        }
        _ => None,
    }
}
fn open(v: &Value) -> Option<Value> {
    let data = std::fs::read(path(text(v, "file"))).ok()?;
    let id = if v["id"].is_null() { LAST.fetch_add(1, std::sync::atomic::Ordering::Relaxed) + 1 } else { int(v, "id") };
    let (pdf, out) = match Pdf::new_with_password(data, text(v, "password")) {
        Ok(p) => {
            let pages: Vec<Value> = p.pages().iter().map(|p| { let (w, h) = p.render_dimensions(); json!([w, h]) }).collect();
            if pages.is_empty() {
                return None;
            }
            let title = p.metadata().title.as_deref().map(said).filter(|t| !t.trim().is_empty());
            (Some(Arc::new(p)), json!({"id": id, "locked": false, "title": title, "pages": pages}))
        }
        Err(LoadPdfError::Decryption(DecryptionError::PasswordProtected)) => (None, json!({"id": id, "locked": true, "pages": []})),
        Err(e) => {
            util::log(&format!("book: {e}"));
            return None;
        }
    };
    BOOKS.lock().unwrap().get_or_insert_default().insert(id, Book { pdf, work: None });
    Some(out)
}
/// Words kept in a PDF's own details: UTF-16 with a mark in front, UTF-8 with one, or plain letters.
fn said(b: &[u8]) -> String {
    match b {
        [0xFE, 0xFF, r @ ..] => String::from_utf16_lossy(&r.chunks_exact(2).map(|c| u16::from_be_bytes([c[0], c[1]])).collect::<Vec<_>>()),
        [0xEF, 0xBB, 0xBF, r @ ..] => String::from_utf8_lossy(r).into(),
        _ => b.iter().map(|&c| c as char).collect(),
    }
}

// MARK: Drawing

/// Each open book has one thread that draws its pages, the last one asked for first.
fn draw(b: &mut Book, j: Job) -> bool {
    let Some(pdf) = b.pdf.clone() else { return false };
    let tx = b.work.get_or_insert_with(|| {
        let (tx, rx) = channel::<Job>();
        std::thread::spawn(move || {
            let cache = RenderCache::new();
            let mut left: Vec<Job> = vec![];
            loop {
                if left.is_empty() {
                    match rx.recv() {
                        Ok(j) => left.push(j),
                        Err(_) => return,
                    }
                }
                left.extend(rx.try_iter());
                let j = left.pop().unwrap();
                let p = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| render(&pdf, &cache, &j))).ok().flatten();
                answer(j.ask, p.map(|p| json!({"picture": pictures::keep(p)})).unwrap_or(Value::Null));
            }
        });
        tx
    });
    tx.send(j).is_ok()
}
fn render<'a>(pdf: &'a Pdf, cache: &RenderCache<'a>, j: &Job) -> Option<Picture> {
    let page = pdf.pages().get(j.page)?;
    let (w, h) = page.render_dimensions();
    if !(w > 0. && h > 0.) {
        return None;
    }
    // Four thousand and ninety-six each way is as much as a screen can use.
    let k = (j.wide as f32 / w).min(4096. / w.max(h)).max(1. / w.min(h));
    let s = PixmapSettings { x_scale: k, y_scale: k, bg_color: hayro::vello_cpu::color::palette::css::WHITE };
    let m = hayro::render(page, cache, &InterpreterSettings::default(), &RenderSettings::default(), &s);
    let mut pixels = m.data_as_u8_slice().to_vec();
    coloured(&mut pixels, &j.look);
    Some(Picture { w: m.width() as i32, h: m.height() as i32, pixels })
}
/// Red, green, blue in; blue, green, red out, on white paper, warm paper or black.
fn coloured(px: &mut [u8], look: &str) {
    match look {
        // The Mac turns it inside out, then the colours back round.
        "CIColorInvert" | "CIHueAdjust" => {
            for q in px.chunks_exact_mut(4) {
                let (r, g, b) = (255 - q[0] as i32, 255 - q[1] as i32, 255 - q[2] as i32);
                let (hi, lo) = (r.max(g).max(b), r.min(g).min(b));
                let t = |c: i32| (hi + lo - c) as u8;
                (q[0], q[1], q[2], q[3]) = (t(b), t(g), t(r), 255);
            }
        }
        "CISepiaTone" => {
            for q in px.chunks_exact_mut(4) {
                let (r, g, b) = (q[0] as f32, q[1] as f32, q[2] as f32);
                (q[0], q[1], q[2], q[3]) = ((b * 0.87).min(255.) as u8, (g * 0.965).min(255.) as u8, r as u8, 255);
            }
        }
        _ => px.chunks_exact_mut(4).for_each(|q| q.swap(0, 2)),
    }
}

// MARK: Words

#[derive(Default)]
struct Reading {
    text: String,
    boxes: Vec<[f32; 4]>,
    /// Where the last letter ended, along which way, and how tall it was.
    last: Option<(Point, Point, f64)>,
}
impl Reading {
    fn put(&mut self, s: &str, b: [f32; 4]) {
        // Shared out between the letters a joined pair stands for.
        let n = s.encode_utf16().count().max(1);
        let w = b[2] / n as f32;
        self.text.push_str(s);
        (0..s.encode_utf16().count()).for_each(|i| self.boxes.push([b[0] + w * i as f32, b[1], w, b[3]]));
    }
    fn letter(&mut self, s: &str, t: Affine, advance: f64) {
        let (o, e, u) = (t * Point::ZERO, t * Point::new(advance, 0.), t * Point::new(0., 1000.));
        let size = (u - o).hypot();
        if !(size > 0.1 && size < 5000.) || !o.x.is_finite() || !o.y.is_finite() {
            return;
        }
        if let Some((end, along, was)) = self.last {
            let gap = o - end;
            let k = along.to_vec2();
            let (on, off) = (gap.dot(k), gap.cross(k).abs());
            let em = size.max(was);
            if off > em * 0.5 || on < -em * 1.5 {
                if !self.text.ends_with('\n') {
                    self.put("\n", [0.; 4]);
                }
            } else if on > em * 0.17 && !self.text.ends_with([' ', '\n']) && !s.starts_with(' ') {
                self.put(" ", [end.x as f32, (end.y - size * 0.8) as f32, on as f32, size as f32]);
            }
        }
        let d = e - o;
        let along = if d.hypot() > 0.001 { (d / d.hypot()).to_point() } else { Point::new(1., 0.) };
        // From a little under the line to the tops of the capitals.
        let up = (u - o) / 1000.;
        let r = Rect::from_points(o - up * 220., e + up * 780.).abs();
        self.put(s, [r.x0 as f32, r.y0 as f32, r.width() as f32, r.height() as f32]);
        self.last = Some((e, along, size));
    }
}
impl<'a> Device<'a> for Reading {
    fn draw_path(&mut self, _: &BezPath, _: DrawProps<'a>, _: &DrawMode) {}
    fn push_clip_path(&mut self, _: &ClipPath) {}
    fn push_transparency_group(&mut self, _: f32, _: Option<SoftMask<'a>>, _: BlendMode, _: bool, _: bool) {}
    fn draw_glyph_run(&mut self, run: &GlyphRun<'_, 'a>, props: DrawProps<'a>, _: &DrawMode) {
        for g in run.glyphs() {
            let s = match g.as_unicode() {
                Some(BfString::Char(c)) => c.to_string(),
                Some(BfString::String(s)) => s,
                None => continue,
            };
            let wide = match &**g {
                Glyph::Outline(o) => o.advance_width(),
                Glyph::Type3(t) => t.advance_width(),
            };
            let s: String = s.chars().filter(|c| !c.is_control()).collect();
            if !s.is_empty() {
                self.letter(&s, props.transform * g.transform(), wide.unwrap_or(500.) as f64);
            }
        }
    }
    fn draw_image(&mut self, _: Image<'a, '_>, _: ImageDrawProps<'a>) {}
    fn pop_clip(&mut self) {}
    fn pop_transparency_group(&mut self) {}
}
fn words(pdf: &Pdf, n: usize) -> Option<Value> {
    let page = pdf.pages().get(n)?;
    let (w, h) = page.render_dimensions();
    let mut r = Reading::default();
    let cache = InterpreterCache::new();
    let mut c = Context::new(page.initial_transform(true).to_kurbo(), Rect::new(0., 0., w as f64, h as f64), &cache, page.xref(), InterpreterSettings::default());
    interpret_page(page, &mut c, &mut r);
    let b: Vec<f32> = r.boxes.iter().flatten().map(|f| (f * 100.).round() / 100.).collect();
    Some(json!({"text": r.text, "boxes": b}))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn details_in_any_letters() {
        assert_eq!(said(b"Plain"), "Plain");
        assert_eq!(said(&[0xFE, 0xFF, 0, b'A', 0x20, 0x19]), "A\u{2019}");
    }
    #[test]
    fn night_pages_keep_their_colours() {
        let mut p = [255, 255, 255, 255, 0, 0, 0, 255, 200, 0, 0, 255];
        coloured(&mut p, "CIColorInvert");
        assert_eq!(p[..8], [0, 0, 0, 255, 255, 255, 255, 255]);
        // Red stays the strongest.
        assert!(p[10] > p[8]);
    }
    #[test]
    fn letters_apart_make_words() {
        let mut r = Reading::default();
        let at = |x: f64, y: f64| Affine::translate((x, y)) * Affine::scale(0.01);
        r.letter("a", at(0., 0.), 500.);
        r.letter("b", at(5., 0.), 500.);
        r.letter("c", at(13., 0.), 500.);
        r.letter("d", at(0., 14.), 500.);
        assert_eq!(r.text, "ab c\nd");
        assert_eq!(r.boxes.len(), 6);
    }
}
