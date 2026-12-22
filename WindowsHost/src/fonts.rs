//! Letters. Inter stands where the Mac has San Francisco, and Source Serif where it has New York; Nook has already said
//! where each one goes. Anything they don't have, such as emoji, is set by Windows.
use crate::draw::v2;
use std::cell::RefCell;
use std::collections::HashMap;
use std::ffi::c_void;
use windows::core::{w, Interface, Result, PCWSTR};
use windows::Win32::Graphics::Direct2D::*;
use windows::Win32::Graphics::DirectWrite::*;
use windows_numerics::Matrix3x2;

static INTER: &[u8] = include_bytes!("../fonts/InterVariable.ttf");
static INTER_SLANT: &[u8] = include_bytes!("../fonts/InterVariable-Italic.ttf");
static SERIF: &[u8] = include_bytes!("../fonts/SourceSerif4Variable-Roman.ttf");
static SERIF_SLANT: &[u8] = include_bytes!("../fonts/SourceSerif4Variable-Italic.ttf");

struct Face {
    face: IDWriteFontFace,
    em: f32,
    /// How much smaller than its number it is drawn, so its capitals are as tall as the Mac's.
    fit: f32,
    wide: RefCell<HashMap<u16, f32>>,
}
struct Fonts {
    f: IDWriteFactory6,
    memory: IDWriteInMemoryFontFileLoader,
    sources: RefCell<HashMap<(u8, bool), IDWriteFontResource>>,
    faces: RefCell<HashMap<(u8, bool, u16, u16), Option<std::rc::Rc<Face>>>>,
    formats: RefCell<HashMap<(u8, bool, u16, u32), IDWriteTextFormat>>,
    look: IDWriteRenderingParams,
}
thread_local! { static FONTS: RefCell<Option<std::rc::Rc<Fonts>>> = const { RefCell::new(None) }; }
fn fonts() -> Option<std::rc::Rc<Fonts>> {
    FONTS.with(|f| {
        let mut f = f.borrow_mut();
        if f.is_none() {
            *f = unsafe { Fonts::new() }.map_err(|e| crate::util::log(&format!("fonts: {e}"))).ok().map(std::rc::Rc::new);
        }
        f.clone()
    })
}
pub fn lost() {}

const fn axis(n: &[u8; 4]) -> DWRITE_FONT_AXIS_TAG {
    DWRITE_FONT_AXIS_TAG(n[0] as u32 | (n[1] as u32) << 8 | (n[2] as u32) << 16 | (n[3] as u32) << 24)
}
impl Fonts {
    unsafe fn new() -> Result<Fonts> {
        let f: IDWriteFactory6 = DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED)?;
        let memory = f.CreateInMemoryFontFileLoader()?;
        f.RegisterFontFileLoader(&memory)?;
        // Just as much ink as the letters cover: Windows would thicken them for its own look.
        let look = f.cast::<IDWriteFactory3>()?.CreateCustomRenderingParams(1., 0., 0., 0., DWRITE_PIXEL_GEOMETRY_FLAT, DWRITE_RENDERING_MODE1_NATURAL_SYMMETRIC, DWRITE_GRID_FIT_MODE_DISABLED)?;
        Ok(Fonts { f, memory, sources: Default::default(), faces: Default::default(), formats: Default::default(), look: look.cast()? })
    }
    unsafe fn source(&self, kind: u8, slant: bool) -> Option<IDWriteFontResource> {
        if let Some(s) = self.sources.borrow().get(&(kind, slant)) {
            return Some(s.clone());
        }
        let b = match (kind, slant) {
            (2, false) => SERIF,
            (2, true) => SERIF_SLANT,
            (_, false) => INTER,
            _ => INTER_SLANT,
        };
        let file = self.memory.CreateInMemoryFontFileReference(&self.f, b.as_ptr() as *const c_void, b.len() as u32, None).ok()?;
        let r = self.f.CreateFontResource(&file, 0).ok()?;
        self.sources.borrow_mut().insert((kind, slant), r.clone());
        Some(r)
    }
    unsafe fn face(&self, kind: u8, slant: bool, weight: u16, size: f32) -> Option<std::rc::Rc<Face>> {
        let optical = if kind == 2 { size.clamp(8., 60.) } else { size.clamp(14., 32.) }.round();
        let k = (kind, slant, weight, optical as u16);
        if let Some(f) = self.faces.borrow().get(&k) {
            return f.clone();
        }
        let made = (|| {
            let face: IDWriteFontFace = if kind == 3 {
                let mut all = None;
                self.f.cast::<IDWriteFactory>().ok()?.GetSystemFontCollection(&mut all, false).ok()?;
                let all = all?;
                let find = |name: PCWSTR| {
                    let (mut i, mut there) = (0, windows::core::BOOL(0));
                    all.FindFamilyName(name, &mut i, &mut there).ok()?;
                    there.as_bool().then_some(i)
                };
                let i = find(w!("Cascadia Mono")).or_else(|| find(w!("Consolas")))?;
                let font = all.GetFontFamily(i).ok()?.GetFirstMatchingFont(DWRITE_FONT_WEIGHT(weight as i32), DWRITE_FONT_STRETCH_NORMAL, if slant { DWRITE_FONT_STYLE_ITALIC } else { DWRITE_FONT_STYLE_NORMAL }).ok()?;
                font.CreateFontFace().ok()?
            } else {
                let axes = [DWRITE_FONT_AXIS_VALUE { axisTag: axis(b"wght"), value: if kind == 1 { weight as f32 * 0.94 } else { weight as f32 } }, DWRITE_FONT_AXIS_VALUE { axisTag: axis(b"opsz"), value: optical }];
                self.source(kind, slant)?.CreateFontFace(DWRITE_FONT_SIMULATIONS_NONE, &axes).ok()?.cast().ok()?
            };
            let mut m = DWRITE_FONT_METRICS::default();
            face.GetMetrics(&mut m);
            let em = m.designUnitsPerEm as f32;
            // San Francisco's capitals are 0.705 of its size, New York's 0.708.
            let fit = match kind {
                2 => 0.708 / (m.capHeight as f32 / em),
                3 => 0.95,
                _ => 0.705 / (m.capHeight as f32 / em),
            };
            Some(std::rc::Rc::new(Face { face, em, fit: if (0.7..1.3).contains(&fit) { fit } else { 1. }, wide: Default::default() }))
        })();
        self.faces.borrow_mut().insert(k, made.clone());
        made
    }
    unsafe fn format(&self, kind: u8, slant: bool, weight: u16, size: f32) -> Option<IDWriteTextFormat> {
        let k = (kind, slant, weight, (size * 16.) as u32);
        if let Some(f) = self.formats.borrow().get(&k) {
            return Some(f.clone());
        }
        let name = if kind == 3 { w!("Cascadia Mono") } else if kind == 2 { w!("Georgia") } else { w!("Segoe UI Variable") };
        let f = self.f.cast::<IDWriteFactory>().ok()?.CreateTextFormat(name, None, DWRITE_FONT_WEIGHT(weight as i32), if slant { DWRITE_FONT_STYLE_ITALIC } else { DWRITE_FONT_STYLE_NORMAL }, DWRITE_FONT_STRETCH_NORMAL, size, w!("")).ok()?;
        let _ = f.SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);
        self.formats.borrow_mut().insert(k, f.clone());
        Some(f)
    }
    unsafe fn layout(&self, s: &[u16], kind: u8, slant: bool, weight: u16, size: f32) -> Option<IDWriteTextLayout> {
        self.f.cast::<IDWriteFactory>().ok()?.CreateTextLayout(s, &self.format(kind, slant, weight, size)?, 1e6, 1e6).ok()
    }
}
impl Face {
    unsafe fn wide(&self, g: u16) -> f32 {
        *self.wide.borrow_mut().entry(g).or_insert_with(|| {
            let mut m = DWRITE_GLYPH_METRICS::default();
            let _ = self.face.GetDesignGlyphMetrics(&g, 1, &mut m, false);
            m.advanceWidth as f32 / self.em
        })
    }
}

/// Where each unit of some text starts, for letters the Mac's table doesn't have. `font`: size, weight, design, slanted, wide.
pub fn measure(s: &[u16], font: &[f32], out: &mut [f32]) {
    unsafe {
        let Some(l) = fonts().and_then(|f| f.layout(s, font[2] as u8, font[3] != 0., font[1] as u16, font[0])) else { return };
        let mut n = 0;
        let _ = l.GetClusterMetrics(None, &mut n);
        let mut c = vec![DWRITE_CLUSTER_METRICS::default(); n as usize];
        if l.GetClusterMetrics(Some(&mut c), &mut n).is_err() {
            return;
        }
        let (mut i, mut x) = (0, 0.);
        for m in c {
            for _ in 0..m.length {
                if i < out.len() {
                    out[i] = x;
                    i += 1;
                }
            }
            x += m.width;
        }
        let last = out.len() - 1;
        out[i.min(last)..].fill(x);
    }
}

/// Puts each letter where Nook said, in the middle of the room the Mac gives it.
pub unsafe fn draw(dc: &ID2D1DeviceContext, t: &Matrix3x2, s: &[u16], x: &[f32], font: &[f32; 5], ink: &ID2D1Brush) {
    let Some(f) = fonts() else { return };
    let (size, weight, kind, slant, stretch) = (font[0], font[1] as u16, font[2] as u8, font[3] as u8 & 1 == 1, if font[4] > 1.05 { 1.26 } else { 1. });
    dc.SetTextRenderingParams(&f.look);
    let face = f.face(kind, slant, weight, size);
    let code: Vec<u32> = char::decode_utf16(s.iter().copied()).map(|c| c.map_or(0xFFFD, |c| c as u32)).collect();
    let mut glyphs = vec![0u16; code.len()];
    if let Some(face) = &face {
        let _ = face.face.GetGlyphIndices(code.as_ptr(), code.len() as u32, glyphs.as_mut_ptr());
    }
    // A letter made of several parts stays in one piece.
    let joins = |c: u32| matches!(c, 0x200D | 0xFE0F | 0xFE0E | 0x20E3 | 0x1F3FB..=0x1F3FF | 0x300..=0x36F | 0xE0020..=0xE007F);
    for i in 0..code.len() {
        if glyphs[i] == 0 && code[i] == 0xFE0F && i > 0 {
            glyphs[i - 1] = 0;
        }
    }
    let ours = |i: usize| glyphs[i] != 0 && !joins(code[i]) && !(i + 1 < code.len() && joins(code[i + 1]));
    let (mut i, mut u) = (0, 0);
    while i < code.len() {
        let mine = ours(i);
        let (from, start) = (i, u);
        while i < code.len() && ours(i) == mine {
            u += if code[i] > 0xFFFF { 2 } else { 1 };
            i += 1;
        }
        if mine {
            let face = face.as_ref().unwrap();
            let em = size * face.fit;
            let (mut slots, mut shifts, mut at) = (vec![], vec![], start);
            for (j, &g) in glyphs[from..i].iter().enumerate() {
                let n = if code[from + j] > 0xFFFF { 2 } else { 1 };
                let room = (x[at + n] - x[at]) / stretch;
                slots.push(room);
                shifts.push(DWRITE_GLYPH_OFFSET { advanceOffset: (room - face.wide(g) * em) / 2., ascenderOffset: 0. });
                at += n;
            }
            let run = DWRITE_GLYPH_RUN {
                fontFace: std::mem::ManuallyDrop::new(Some(face.face.clone())),
                fontEmSize: em,
                glyphCount: slots.len() as u32,
                glyphIndices: glyphs[from..i].as_ptr(),
                glyphAdvances: slots.as_ptr(),
                glyphOffsets: shifts.as_ptr(),
                isSideways: false.into(),
                bidiLevel: 0,
            };
            if stretch != 1. {
                dc.SetTransform(&crate::draw::then(&Matrix3x2 { M11: stretch, M12: 0., M21: 0., M22: 1., M31: x[start], M32: 0. }, t));
            }
            let from = v2(if stretch == 1. { x[start] } else { 0. }, 0.);
            dc.DrawGlyphRun(from, &run, None, ink, DWRITE_MEASURING_MODE_NATURAL);
            if kind == 1 {
                soften(dc, &run, from, em, ink);
            }
            if stretch != 1. {
                dc.SetTransform(t);
            }
            drop(std::mem::ManuallyDrop::into_inner(run.fontFace));
        } else if let Some(l) = f.layout(&s[start..u], kind, slant, weight, size) {
            let mut m = [DWRITE_LINE_METRICS::default()];
            let mut n = 0;
            let _ = l.GetLineMetrics(Some(&mut m), &mut n);
            dc.DrawTextLayout(v2(x[start], -m[0].baseline), &l, ink, D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT);
        }
    }
}
/// Rounds the corners off, for the Mac's rounded figures.
unsafe fn soften(dc: &ID2D1DeviceContext, run: &DWRITE_GLYPH_RUN, at: windows_numerics::Vector2, em: f32, ink: &ID2D1Brush) {
    let Some(g) = crate::draw::gfx() else { return };
    let Ok(geo) = g.factory.CreatePathGeometry() else { return };
    let Ok(sink) = geo.Open() else { return };
    let Some(face) = &*run.fontFace else { return };
    let _ = face.GetGlyphRunOutline(em, run.glyphIndices, Some(run.glyphAdvances), Some(run.glyphOffsets), run.glyphCount, false, false, &sink);
    let _ = sink.Close();
    let props = D2D1_STROKE_STYLE_PROPERTIES1 { startCap: D2D1_CAP_STYLE_ROUND, endCap: D2D1_CAP_STYLE_ROUND, dashCap: D2D1_CAP_STYLE_ROUND, lineJoin: D2D1_LINE_JOIN_ROUND, miterLimit: 1., ..Default::default() };
    let Ok(style) = g.factory.CreateStrokeStyle(&props, None) else { return };
    let mut was = Matrix3x2::default();
    dc.GetTransform(&mut was);
    dc.SetTransform(&crate::draw::then(&Matrix3x2 { M11: 1., M12: 0., M21: 0., M22: 1., M31: at.X, M32: at.Y }, &was));
    dc.DrawGeometry(&geo, ink, em * 0.028, &style);
    dc.SetTransform(&was);
}
