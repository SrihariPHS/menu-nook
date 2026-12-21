//! Drawing: one Direct3D/Direct2D device for the whole app, a DirectComposition swap chain per window so windows
//! can be see-through (the glass behind shows through), and a small canvas in device-independent pixels.

use std::cell::RefCell;
use std::collections::HashMap;
use windows::core::{Interface, PCWSTR};
use windows::Win32::Foundation::{HMODULE, HWND};
use windows::Win32::Graphics::Direct2D::Common::*;
use windows::Win32::Graphics::Direct2D::*;
use windows::Win32::Graphics::Direct3D::*;
use windows::Win32::Graphics::Direct3D11::*;
use windows::Win32::Graphics::DirectComposition::*;
use windows::Win32::Graphics::DirectWrite::*;
use windows::Win32::Graphics::Dxgi::Common::*;
use windows::Win32::Graphics::Dxgi::*;
use windows_numerics::{Matrix3x2, Vector2};

use crate::ui::{Color, Rect};

pub struct Gfx {
    pub d3d: ID3D11Device,
    pub dxgi: IDXGIDevice,
    pub factory: IDXGIFactory2,
    pub d2f: ID2D1Factory1,
    pub dc: ID2D1DeviceContext,
    pub dw: IDWriteFactory,
    pub dcomp: IDCompositionDevice,
    brush: ID2D1SolidColorBrush,
    formats: RefCell<HashMap<(u32, u16, u8), IDWriteTextFormat>>,
    layouts: RefCell<HashMap<(String, u32, u16, u8, u32, u8), IDWriteTextLayout>>,
}

thread_local! {
    static GFX: RefCell<Option<std::rc::Rc<Gfx>>> = const { RefCell::new(None) };
}

/// The shared device, made on first use. If the GPU is lost, `reset` drops it and the next draw makes a new one.
pub fn gfx() -> std::rc::Rc<Gfx> {
    GFX.with(|g| {
        let mut g = g.borrow_mut();
        if g.is_none() {
            *g = Some(std::rc::Rc::new(unsafe { Gfx::new() }.expect("graphics")));
        }
        g.as_ref().unwrap().clone()
    })
}

pub fn reset() {
    GFX.with(|g| *g.borrow_mut() = None);
}

#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug)]
pub enum Face {
    Text,
    Display,
    Icons,
    Mono,
}

impl Face {
    fn family(self) -> PCWSTR {
        match self {
            Face::Text => windows::core::w!("Segoe UI Variable Text"),
            Face::Display => windows::core::w!("Segoe UI Variable Display"),
            Face::Icons => windows::core::w!("Segoe Fluent Icons"),
            Face::Mono => windows::core::w!("Cascadia Mono"),
        }
    }
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Font {
    pub size: f32,
    pub weight: u16,
    pub face: Face,
}

impl Font {
    pub const fn text(size: f32, weight: u16) -> Font {
        Font { size, weight, face: Face::Text }
    }
    pub const fn display(size: f32, weight: u16) -> Font {
        Font { size, weight, face: Face::Display }
    }
    pub const fn icon(size: f32) -> Font {
        Font { size, weight: 400, face: Face::Icons }
    }
    fn key(&self) -> (u32, u16, u8) {
        ((self.size * 10.0) as u32, self.weight, self.face as u8)
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Align {
    Start,
    Center,
    End,
}

impl Gfx {
    unsafe fn new() -> windows::core::Result<Gfx> {
        unsafe {
            let mut d3d = None;
            let levels = [D3D_FEATURE_LEVEL_11_1, D3D_FEATURE_LEVEL_11_0, D3D_FEATURE_LEVEL_10_1, D3D_FEATURE_LEVEL_10_0];
            let made = D3D11CreateDevice(
                None,
                D3D_DRIVER_TYPE_HARDWARE,
                HMODULE::default(),
                D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                Some(&levels),
                D3D11_SDK_VERSION,
                Some(&mut d3d),
                None,
                None,
            );
            if made.is_err() {
                // No usable GPU (a remote session or a virtual machine): the software rasteriser draws the same.
                D3D11CreateDevice(
                    None,
                    D3D_DRIVER_TYPE_WARP,
                    HMODULE::default(),
                    D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                    Some(&levels),
                    D3D11_SDK_VERSION,
                    Some(&mut d3d),
                    None,
                    None,
                )?;
            }
            let d3d: ID3D11Device = d3d.unwrap();
            let dxgi: IDXGIDevice = d3d.cast()?;
            let factory: IDXGIFactory2 = CreateDXGIFactory2(DXGI_CREATE_FACTORY_FLAGS(0))?;
            let d2f: ID2D1Factory1 = D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, None)?;
            let device = d2f.CreateDevice(&dxgi)?;
            let dc = device.CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE)?;
            dc.SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
            let dw: IDWriteFactory = DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED)?;
            let dcomp: IDCompositionDevice = DCompositionCreateDevice(&dxgi)?;
            let brush = dc.CreateSolidColorBrush(&D2D1_COLOR_F { r: 1.0, g: 1.0, b: 1.0, a: 1.0 }, None)?;
            Ok(Gfx {
                d3d,
                dxgi,
                factory,
                d2f,
                dc,
                dw,
                dcomp,
                brush,
                formats: RefCell::new(HashMap::new()),
                layouts: RefCell::new(HashMap::new()),
            })
        }
    }

    pub fn format(&self, font: Font) -> IDWriteTextFormat {
        if let Some(f) = self.formats.borrow().get(&font.key()) {
            return f.clone();
        }
        let f = unsafe {
            let f = self
                .dw
                .CreateTextFormat(
                    font.face.family(),
                    None,
                    DWRITE_FONT_WEIGHT(font.weight as i32),
                    DWRITE_FONT_STYLE_NORMAL,
                    DWRITE_FONT_STRETCH_NORMAL,
                    font.size,
                    windows::core::w!(""),
                )
                .expect("text format");
            let _ = f.SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);
            if let Ok(sign) = self.dw.CreateEllipsisTrimmingSign(&f) {
                let trim = DWRITE_TRIMMING { granularity: DWRITE_TRIMMING_GRANULARITY_CHARACTER, delimiter: 0, delimiterCount: 0 };
                let _ = f.SetTrimming(&trim, &sign);
            }
            f
        };
        self.formats.borrow_mut().insert(font.key(), f.clone());
        f
    }

    /// A laid-out line (or lines, with `wrap`), kept while it is drawn again and again.
    pub fn layout(&self, text: &str, font: Font, width: f32, wrap: bool) -> IDWriteTextLayout {
        let (s, w, f) = font.key();
        let key = (text.to_owned(), s, w, f, width.to_bits(), wrap as u8);
        if let Some(l) = self.layouts.borrow().get(&key) {
            return l.clone();
        }
        let wide: Vec<u16> = text.encode_utf16().collect();
        let layout = unsafe {
            let l = self.dw.CreateTextLayout(&wide, &self.format(font), width.max(1.0), 10_000.0).expect("layout");
            if wrap {
                let _ = l.SetWordWrapping(DWRITE_WORD_WRAPPING_WRAP);
            }
            l
        };
        let mut cache = self.layouts.borrow_mut();
        if cache.len() > 600 {
            cache.clear();
        }
        cache.insert(key, layout.clone());
        layout
    }

    /// Width and height of a line of text, in DIPs.
    pub fn measure(&self, text: &str, font: Font) -> (f32, f32) {
        let l = self.layout(text, font, 4000.0, false);
        let mut m = DWRITE_TEXT_METRICS::default();
        unsafe {
            let _ = l.GetMetrics(&mut m);
        }
        (m.widthIncludingTrailingWhitespace, m.height)
    }

    /// Let go of text kept for drawing, when the island folds away.
    pub fn trim(&self) {
        self.layouts.borrow_mut().clear();
        unsafe {
            if let Ok(dxgi3) = self.dxgi.cast::<IDXGIDevice3>() {
                dxgi3.Trim();
            }
        }
    }
}

/// A window's drawing surface: a swap chain with see-through pixels, shown through DirectComposition.
#[path = "capture.rs"]
mod capture;
pub struct Surface {
    swap: IDXGISwapChain1,
    _target: IDCompositionTarget,
    _visual: IDCompositionVisual,
    pub px: (u32, u32),
    pub scale: f32,
}

impl Surface {
    pub fn new(hwnd: HWND, px: (u32, u32), scale: f32) -> windows::core::Result<Surface> {
        let g = gfx();
        unsafe {
            let desc = DXGI_SWAP_CHAIN_DESC1 {
                Width: px.0.max(1),
                Height: px.1.max(1),
                Format: DXGI_FORMAT_B8G8R8A8_UNORM,
                SampleDesc: DXGI_SAMPLE_DESC { Count: 1, Quality: 0 },
                BufferUsage: DXGI_USAGE_RENDER_TARGET_OUTPUT,
                BufferCount: 2,
                SwapEffect: DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL,
                AlphaMode: DXGI_ALPHA_MODE_PREMULTIPLIED,
                ..Default::default()
            };
            let swap = g.factory.CreateSwapChainForComposition(&g.d3d, &desc, None)?;
            let target = g.dcomp.CreateTargetForHwnd(hwnd, true)?;
            let visual = g.dcomp.CreateVisual()?;
            visual.SetContent(&swap)?;
            target.SetRoot(&visual)?;
            g.dcomp.Commit()?;
            Ok(Surface { swap, _target: target, _visual: visual, px, scale })
        }
    }

    // The compositor reveals the final layout from the island. Text never stretches.
    pub fn reveal(&self, rest:(f32,f32), quick:bool) -> windows::core::Result<()> {
        unsafe {
            let d=&gfx().dcomp;
            let duration=if quick{0.16_f32}else{0.32_f32};
            let curve=|start:f32,end:f32|->windows::core::Result<IDCompositionAnimation>{
                let a=d.CreateAnimation()?;
                let delta=end-start;
                a.AddCubic(0.,start,3.*delta/duration,-3.*delta/duration.powi(2),delta/duration.powi(3))?;
                a.End(duration as f64,end)?;
                Ok(a)
            };
            let w=self.px.0 as f32;
            let h=self.px.1 as f32;
            let inset=((w-rest.0*self.scale)/2.).max(0.);
            let clip=d.CreateRectangleClip()?;
            clip.SetLeft(&curve(inset,0.)?)?;
            clip.SetRight(&curve(w-inset,w)?)?;
            clip.SetTop2(0.)?;
            clip.SetBottom(&curve(rest.1*self.scale,h)?)?;
            self._visual.SetClip(&clip)?;
            d.Commit()
        }
    }
    pub fn resize(&mut self, px: (u32, u32), scale: f32) {
        // A page switch or close interrupts the previous reveal immediately.
        unsafe {
            let _=self._visual.SetClip(None::<&IDCompositionClip>);
            let _=gfx().dcomp.Commit();
        }
        self.scale = scale;
        if px == self.px {
            return;
        }
        self.px = px;
        let g = gfx();
        unsafe {
            g.dc.SetTarget(None);
            let _ = self.swap.ResizeBuffers(2, px.0.max(1), px.1.max(1), DXGI_FORMAT_B8G8R8A8_UNORM, DXGI_SWAP_CHAIN_FLAG(0));
        }
    }

    /// Draws a frame. Returns false when the GPU went away, so the caller can make a new surface.
    pub fn draw(&mut self, snapshot: Option<usize>, paint: impl FnOnce(&mut Canvas)) -> bool {
        let g = gfx();
        unsafe {
            let Ok(buffer) = self.swap.GetBuffer::<IDXGISurface>(0) else { return false };
            let dpi = 96.0 * self.scale;
            let props = D2D1_BITMAP_PROPERTIES1 {
                pixelFormat: D2D1_PIXEL_FORMAT { format: DXGI_FORMAT_B8G8R8A8_UNORM, alphaMode: D2D1_ALPHA_MODE_PREMULTIPLIED },
                dpiX: dpi,
                dpiY: dpi,
                bitmapOptions: D2D1_BITMAP_OPTIONS_TARGET | D2D1_BITMAP_OPTIONS_CANNOT_DRAW,
                colorContext: std::mem::ManuallyDrop::new(None),
            };
            let Ok(bitmap) = g.dc.CreateBitmapFromDxgiSurface(&buffer, Some(&props)) else { return false };
            g.dc.SetTarget(&bitmap);
            g.dc.SetDpi(dpi, dpi);
            g.dc.BeginDraw();
            g.dc.Clear(Some(&D2D1_COLOR_F::default()));
            {
                let mut c = Canvas { g: &g, alpha: 1.0, offset: (0.0, 0.0) };
                paint(&mut c);
            }
            let ended = g.dc.EndDraw(None, None);
            g.dc.SetTarget(None);
            if ended.is_err() {
                return false;
            }
            if let Some(index) = snapshot { let _ = capture::save(&g, &bitmap, index); }
            self.swap.Present(1, DXGI_PRESENT(0)).is_ok()
        }
    }
}

/// Drawing in device-independent pixels. `alpha` fades everything drawn through it.
pub struct Canvas<'a> {
    pub g: &'a Gfx,
    pub alpha: f32,
    offset: (f32, f32),
}

fn d2(r: Rect) -> D2D_RECT_F {
    D2D_RECT_F { left: r.x, top: r.y, right: r.x + r.w, bottom: r.y + r.h }
}

impl Canvas<'_> {
    fn brush(&self, c: Color) -> &ID2D1SolidColorBrush {
        unsafe {
            self.g.brush.SetColor(&D2D1_COLOR_F { r: c.r, g: c.g, b: c.b, a: c.a * self.alpha });
        }
        &self.g.brush
    }

    pub fn translate(&mut self, dx: f32, dy: f32) {
        self.offset = (self.offset.0 + dx, self.offset.1 + dy);
        self.apply();
    }

    fn apply(&self) {
        unsafe {
            self.g.dc.SetTransform(&Matrix3x2::translation(self.offset.0, self.offset.1));
        }
    }

    /// Draws with everything moved, scaled about `centre`, then puts it back.
    pub fn scaled(&mut self, scale: f32, centre: (f32, f32), body: impl FnOnce(&mut Self)) {
        let m = Matrix3x2 {
            m11: scale,
            m12: 0.0,
            m21: 0.0,
            m22: scale,
            m31: centre.0 * (1.0 - scale) + self.offset.0,
            m32: centre.1 * (1.0 - scale) + self.offset.1,
        };
        unsafe {
            self.g.dc.SetTransform(&m);
        }
        body(self);
        self.apply();
    }

    pub fn fill(&mut self, r: Rect, radius: f32, c: Color) {
        if c.a * self.alpha <= 0.0 || r.w <= 0.0 || r.h <= 0.0 {
            return;
        }
        unsafe {
            if radius > 0.0 {
                let rr = D2D1_ROUNDED_RECT { rect: d2(r), radiusX: radius.min(r.w / 2.0), radiusY: radius.min(r.h / 2.0) };
                self.g.dc.FillRoundedRectangle(&rr, self.brush(c));
            } else {
                self.g.dc.FillRectangle(&d2(r), self.brush(c));
            }
        }
    }

    pub fn stroke(&mut self, r: Rect, radius: f32, width: f32, c: Color) {
        unsafe {
            let rr = D2D1_ROUNDED_RECT { rect: d2(r), radiusX: radius, radiusY: radius };
            self.g.dc.DrawRoundedRectangle(&rr, self.brush(c), width, None);
        }
    }

    /// A shape with rounded bottom corners only and a square top: what hangs from the top of the screen.
    pub fn hanging(&mut self, r: Rect, radius: f32, c: Color) {
        if r.w <= 0.0 || r.h <= 0.0 {
            return;
        }
        // HoodShape on Mac joins the screen edge with two concave shoulders.
        let f=(r.h*0.45).min(9.).min(r.w*0.08);
        let rad=radius.min(r.h-f).min(r.w/2.-f);
        let (l,t,right,b)=(r.x+f,r.y,r.right()-f,r.bottom());
        let k=0.5522848;
        let point=|x,y|Vector2{x,y};
        let path=||->windows::core::Result<()>{
            unsafe{
                let geometry=self.g.d2f.CreatePathGeometry()?;
                let sink=geometry.Open()?;
                sink.BeginFigure(point(r.x,t),D2D1_FIGURE_BEGIN_FILLED);
                sink.AddLine(point(r.right(),t));
                let curve=|point1,point2,point3|sink.AddBezier(&D2D1_BEZIER_SEGMENT{point1,point2,point3});
                curve(point(right+f*(1.-k),t),point(right,t+f*(1.-k)),point(right,t+f));
                sink.AddLine(point(right,b-rad));
                curve(point(right,b-rad*(1.-k)),point(right-rad*(1.-k),b),point(right-rad,b));
                sink.AddLine(point(l+rad,b));
                curve(point(l+rad*(1.-k),b),point(l,b-rad*(1.-k)),point(l,b-rad));
                sink.AddLine(point(l,t+f));
                curve(point(l,t+f*(1.-k)),point(l-f*(1.-k),t),point(r.x,t));
                sink.EndFigure(D2D1_FIGURE_END_CLOSED);
                sink.Close()?;
                self.g.dc.FillGeometry(&geometry,self.brush(c),None);
                Ok(())
            }
        };
        if path().is_err(){ self.fill(r,rad,c); }
    }

    pub fn text(&mut self, s: &str, font: Font, r: Rect, align: Align, c: Color) {
        if s.is_empty() || r.w <= 0.0 {
            return;
        }
        let l = self.g.layout(s, font, r.w, false);
        unsafe {
            let _ = l.SetTextAlignment(match align {
                Align::Start => DWRITE_TEXT_ALIGNMENT_LEADING,
                Align::Center => DWRITE_TEXT_ALIGNMENT_CENTER,
                Align::End => DWRITE_TEXT_ALIGNMENT_TRAILING,
            });
            let mut m = DWRITE_TEXT_METRICS::default();
            let _ = l.GetMetrics(&mut m);
            let y = r.y + (r.h - m.height) / 2.0;
            self.g.dc.DrawTextLayout(Vector2 { x: r.x, y: y.round() }, &l, self.brush(c), D2D1_DRAW_TEXT_OPTIONS_CLIP);
        }
    }

    /// Text that wraps inside `r`, from its top. Returns the height used.
    pub fn para(&mut self, s: &str, font: Font, r: Rect, c: Color) -> f32 {
        let l = self.g.layout(s, font, r.w, true);
        unsafe {
            let mut m = DWRITE_TEXT_METRICS::default();
            let _ = l.GetMetrics(&mut m);
            self.g.dc.DrawTextLayout(Vector2 { x: r.x, y: r.y }, &l, self.brush(c), D2D1_DRAW_TEXT_OPTIONS_CLIP);
            m.height
        }
    }

    pub fn icon(&mut self, glyph: char, size: f32, r: Rect, c: Color) {
        let mut buf = [0u8; 4];
        self.text(glyph.encode_utf8(&mut buf), Font::icon(size), r, Align::Center, c);
    }

    pub fn bitmap(&mut self, b: &ID2D1Bitmap1, r: Rect, opacity: f32) {
        unsafe {
            self.g.dc.DrawBitmap(b, Some(&d2(r)), opacity * self.alpha, D2D1_INTERPOLATION_MODE_HIGH_QUALITY_CUBIC, None, None);
        }
    }

    pub fn clip(&mut self, r: Rect, body: impl FnOnce(&mut Self)) {
        unsafe {
            self.g.dc.PushAxisAlignedClip(&d2(r), D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);
        }
        body(self);
        unsafe {
            self.g.dc.PopAxisAlignedClip();
        }
    }

    /// Draws `body` faded to `a`.
    pub fn faded(&mut self, a: f32, body: impl FnOnce(&mut Self)) {
        let before = self.alpha;
        self.alpha *= a.clamp(0.0, 1.0);
        if self.alpha > 0.002 {
            body(self);
        }
        self.alpha = before;
    }
}

/// Makes a Direct2D bitmap from 32-bit premultiplied BGRA pixels.
pub fn bitmap_from_bgra(w: u32, h: u32, pixels: &[u8]) -> Option<ID2D1Bitmap1> {
    let g = gfx();
    unsafe {
        let props = D2D1_BITMAP_PROPERTIES1 {
            pixelFormat: D2D1_PIXEL_FORMAT { format: DXGI_FORMAT_B8G8R8A8_UNORM, alphaMode: D2D1_ALPHA_MODE_PREMULTIPLIED },
            dpiX: 96.0,
            dpiY: 96.0,
            bitmapOptions: D2D1_BITMAP_OPTIONS_NONE,
            colorContext: std::mem::ManuallyDrop::new(None),
        };
        g.dc.CreateBitmap(D2D_SIZE_U { width: w, height: h }, Some(pixels.as_ptr() as _), w * 4, &props).ok()
    }
}

pub fn cover(data:&[u8])->Option<ID2D1Bitmap1>{
 if data.len()!=144*144*4{return None}
 let props=D2D1_BITMAP_PROPERTIES1{
 pixelFormat:D2D1_PIXEL_FORMAT{format:DXGI_FORMAT_B8G8R8A8_UNORM,alphaMode:D2D1_ALPHA_MODE_PREMULTIPLIED},
 dpiX:96.,dpiY:96.,..Default::default()};
 unsafe{gfx().dc.CreateBitmap(D2D_SIZE_U{width:144,height:144},Some(data.as_ptr().cast()),144*4,&props).ok()}
}
