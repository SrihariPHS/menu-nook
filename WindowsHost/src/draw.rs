//! Paints the frames Nook writes down. One Direct3D device for all of it; each window is a composition surface, with the
//! blurred desktop and web pages in layers of their own underneath.
use crate::{fonts, util, util::Noted};
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::rc::Rc;
use windows::core::{implement, Interface, Result};
use windows::Foundation::Size;
use windows::Graphics::DirectX::{DirectXAlphaMode, DirectXPixelFormat};
use windows::Graphics::{IGeometrySource2D, IGeometrySource2D_Impl};
use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Direct2D::Common::*;
use windows::Win32::Graphics::Direct2D::*;
use windows::Win32::Graphics::Direct3D::*;
use windows::Win32::Graphics::Direct3D11::*;
use windows::Win32::Graphics::Dxgi::Common::*;
use windows::Win32::Graphics::Dxgi::*;
use windows::Win32::System::WinRT::Composition::*;
use windows::Win32::System::WinRT::Graphics::Direct2D::{IGeometrySource2DInterop, IGeometrySource2DInterop_Impl};
use windows::UI::Composition::*;
use windows_numerics::{Matrix3x2, Vector2};

pub struct Gfx {
    pub device: ID2D1Device,
    pub factory: ID2D1Factory1,
    pub compositor: Compositor,
    graphics: CompositionGraphicsDevice,
    /// Draws what has to be a picture of its own first: shadows, blurs, masks.
    side: ID2D1DeviceContext,
    shapes: RefCell<HashMap<u64, (ID2D1PathGeometry, u32)>>,
    shadows: RefCell<HashMap<u64, (ID2D1Bitmap1, D2D_RECT_F, u32)>>,
    bitmaps: RefCell<HashMap<i64, ID2D1Bitmap1>>,
    pub backdrop: Option<CompositionBackdropBrush>,
    round: Cell<u32>,
}
thread_local! { static GFX: RefCell<Option<Rc<Gfx>>> = const { RefCell::new(None) }; }

pub fn gfx() -> Option<Rc<Gfx>> {
    if let Some(g) = GFX.with(|g| g.borrow().clone()) {
        return Some(g);
    }
    let g = Rc::new(unsafe { Gfx::new() }.noted("graphics")?);
    GFX.with(|s| *s.borrow_mut() = Some(g.clone()));
    Some(g)
}
/// The graphics card went away (a driver update, a remote session): everything is made again.
pub fn lost() {
    GFX.with(|g| *g.borrow_mut() = None);
    fonts::lost();
}

impl Gfx {
    unsafe fn new() -> Result<Gfx> {
        let mut d3d: Option<ID3D11Device> = None;
        let levels = [D3D_FEATURE_LEVEL_11_1, D3D_FEATURE_LEVEL_11_0, D3D_FEATURE_LEVEL_10_1, D3D_FEATURE_LEVEL_10_0];
        for kind in [D3D_DRIVER_TYPE_HARDWARE, D3D_DRIVER_TYPE_WARP] {
            if D3D11CreateDevice(None, kind, HMODULE::default(), D3D11_CREATE_DEVICE_BGRA_SUPPORT, Some(&levels), D3D11_SDK_VERSION, Some(&mut d3d), None, None).is_ok() {
                break;
            }
        }
        let dxgi: IDXGIDevice1 = d3d.ok_or(E_FAIL)?.cast()?;
        let _ = dxgi.SetMaximumFrameLatency(1);
        let factory: ID2D1Factory1 = D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, None)?;
        let device = factory.CreateDevice(&dxgi)?;
        let side = device.CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE)?;
        let compositor = Compositor::new()?;
        let graphics = compositor.cast::<ICompositorInterop>()?.CreateGraphicsDevice(&device)?;
        let backdrop = compositor.cast::<ICompositor3>().and_then(|_| compositor.CreateHostBackdropBrush()).noted("backdrop");
        Ok(Gfx { device, factory, compositor, graphics, side, shapes: Default::default(), shadows: Default::default(), bitmaps: Default::default(), backdrop, round: Cell::new(0) })
    }
    pub fn surface(&self, w: i32, h: i32) -> Result<CompositionDrawingSurface> {
        self.graphics.CreateDrawingSurface(Size { Width: w.max(1) as f32, Height: h.max(1) as f32 }, DirectXPixelFormat::B8G8R8A8UIntNormalized, DirectXAlphaMode::Premultiplied)
    }
    /// Lets go of what hasn't been drawn for a while.
    fn tidy(&self) {
        let r = self.round.get().wrapping_add(1);
        self.round.set(r);
        if r % 240 == 0 {
            self.shapes.borrow_mut().retain(|_, v| r.wrapping_sub(v.1) < 240);
            self.shadows.borrow_mut().retain(|_, v| r.wrapping_sub(v.2) < 240);
        }
    }
    unsafe fn bitmap(&self, id: i64) -> Option<ID2D1Bitmap1> {
        if let Some(b) = self.bitmaps.borrow().get(&id) {
            return Some(b.clone());
        }
        let b = pictures::with(id, |p| {
            let props = D2D1_BITMAP_PROPERTIES1 { pixelFormat: FORMAT, dpiX: 96., dpiY: 96., ..Default::default() };
            self.side.CreateBitmap(D2D_SIZE_U { width: p.w as u32, height: p.h as u32 }, Some(p.pixels.as_ptr().cast()), p.w as u32 * 4, &props).ok()
        })??;
        self.bitmaps.borrow_mut().insert(id, b.clone());
        Some(b)
    }
}
const FORMAT: D2D1_PIXEL_FORMAT = D2D1_PIXEL_FORMAT { format: DXGI_FORMAT_B8G8R8A8_UNORM, alphaMode: D2D1_ALPHA_MODE_PREMULTIPLIED };
const PLAIN: Matrix3x2 = Matrix3x2 { M11: 1., M12: 0., M21: 0., M22: 1., M31: 0., M32: 0. };
const EVERYWHERE: D2D_RECT_F = D2D_RECT_F { left: -4194304., top: -4194304., right: 4194304., bottom: 4194304. };

pub fn v2(x: f32, y: f32) -> Vector2 {
    Vector2 { X: x, Y: y }
}
/// `a` first, then `b`.
pub fn then(a: &Matrix3x2, b: &Matrix3x2) -> Matrix3x2 {
    Matrix3x2 {
        M11: a.M11 * b.M11 + a.M12 * b.M21,
        M12: a.M11 * b.M12 + a.M12 * b.M22,
        M21: a.M21 * b.M11 + a.M22 * b.M21,
        M22: a.M21 * b.M12 + a.M22 * b.M22,
        M31: a.M31 * b.M11 + a.M32 * b.M21 + b.M31,
        M32: a.M31 * b.M12 + a.M32 * b.M22 + b.M32,
    }
}

/// Reads a frame's numbers, in the order `ListPen` wrote them.
struct Read<'a> {
    b: &'a [u8],
    at: usize,
}
impl<'a> Read<'a> {
    fn take(&mut self, n: usize) -> &'a [u8] {
        let s = &self.b[self.at..self.at + n];
        self.at += n;
        s
    }
    fn u8(&mut self) -> u8 {
        self.take(1)[0]
    }
    fn u16(&mut self) -> u16 {
        u16::from_le_bytes(self.take(2).try_into().unwrap())
    }
    fn u32(&mut self) -> u32 {
        u32::from_le_bytes(self.take(4).try_into().unwrap())
    }
    fn i64(&mut self) -> i64 {
        i64::from_le_bytes(self.take(8).try_into().unwrap())
    }
    fn f(&mut self) -> f32 {
        f32::from_le_bytes(self.take(4).try_into().unwrap())
    }
    fn point(&mut self) -> Vector2 {
        v2(self.f(), self.f())
    }
    fn rect(&mut self) -> D2D_RECT_F {
        let (x, y, w, h) = (self.f(), self.f(), self.f(), self.f());
        D2D_RECT_F { left: x, top: y, right: x + w, bottom: y + h }
    }
    fn colour(&mut self) -> D2D1_COLOR_F {
        D2D1_COLOR_F { r: self.f(), g: self.f(), b: self.f(), a: self.f() }
    }
    /// Steps over a path and says which it is.
    fn path(&mut self) -> Shape<'a> {
        let from = self.at;
        self.u8();
        let n = self.u32();
        for _ in 0..n {
            let k = self.u8();
            self.at += [8, 8, 16, 24, 0][k as usize];
        }
        Shape { b: &self.b[from..self.at] }
    }
    fn paint(&mut self) -> Paint {
        let kind = self.u8();
        if kind == 0 {
            return Paint { kind, rect: EVERYWHERE, at: [0.; 4], stops: vec![(0., self.colour())] };
        }
        let rect = self.rect();
        let at = [self.f(), self.f(), self.f(), self.f()];
        let n = self.u16();
        Paint { kind, rect, at, stops: (0..n).map(|_| (self.f(), self.colour())).collect() }
    }
}
fn hash(b: &[u8]) -> u64 {
    let mut h = 0xcbf29ce484222325u64 ^ b.len() as u64;
    let mut c = b.chunks_exact(8);
    for x in &mut c {
        h = (h ^ u64::from_le_bytes(x.try_into().unwrap())).wrapping_mul(0x9E3779B97F4A7C15).rotate_left(29);
    }
    for &x in c.remainder() {
        h = (h ^ x as u64).wrapping_mul(0x100000001b3);
    }
    h ^ h >> 31
}

#[derive(Clone, Copy)]
struct Shape<'a> {
    b: &'a [u8],
}
impl Shape<'_> {
    /// The rectangle it is, if that is all it is.
    fn square(&self) -> Option<D2D_RECT_F> {
        let mut r = Read { b: self.b, at: 1 };
        let n = r.u32();
        if !(4..=6).contains(&n) {
            return None;
        }
        let mut p = vec![];
        for _ in 0..n {
            match r.u8() {
                0 | 1 => p.push(r.point()),
                4 => {}
                _ => return None,
            }
        }
        if p.len() == 5 && (p[4].X - p[0].X).abs() < 0.001 && (p[4].Y - p[0].Y).abs() < 0.001 {
            p.pop();
        }
        if p.len() != 4 {
            return None;
        }
        let same = |a: f32, b: f32| (a - b).abs() < 0.001;
        let ok = (same(p[0].Y, p[1].Y) && same(p[1].X, p[2].X) && same(p[2].Y, p[3].Y) && same(p[3].X, p[0].X)) || (same(p[0].X, p[1].X) && same(p[1].Y, p[2].Y) && same(p[2].X, p[3].X) && same(p[3].Y, p[0].Y));
        ok.then(|| D2D_RECT_F { left: p[0].X.min(p[2].X), top: p[0].Y.min(p[2].Y), right: p[0].X.max(p[2].X), bottom: p[0].Y.max(p[2].Y) })
    }
    unsafe fn made(&self, g: &Gfx) -> Option<(ID2D1PathGeometry, u64)> {
        let h = hash(self.b);
        if let Some(s) = g.shapes.borrow_mut().get_mut(&h) {
            s.1 = g.round.get();
            return Some((s.0.clone(), h));
        }
        let geo = g.factory.CreatePathGeometry().ok()?;
        let sink = geo.Open().ok()?;
        let mut r = Read { b: self.b, at: 0 };
        sink.SetFillMode(if r.u8() == 1 { D2D1_FILL_MODE_ALTERNATE } else { D2D1_FILL_MODE_WINDING });
        let (mut open, mut start, mut last) = (false, v2(0., 0.), v2(0., 0.));
        for _ in 0..r.u32() {
            let k = r.u8();
            if k == 0 {
                if open {
                    sink.EndFigure(D2D1_FIGURE_END_OPEN);
                    open = false;
                }
                start = r.point();
                last = start;
                continue;
            }
            if k == 4 {
                if open {
                    sink.EndFigure(D2D1_FIGURE_END_CLOSED);
                    open = false;
                }
                last = start;
                continue;
            }
            if !open {
                sink.BeginFigure(last, D2D1_FIGURE_BEGIN_FILLED);
                start = last;
                open = true;
            }
            match k {
                1 => {
                    last = r.point();
                    sink.AddLine(last)
                }
                2 => {
                    let c = r.point();
                    last = r.point();
                    sink.AddQuadraticBezier(&D2D1_QUADRATIC_BEZIER_SEGMENT { point1: c, point2: last })
                }
                _ => {
                    let (a, b) = (r.point(), r.point());
                    last = r.point();
                    sink.AddBezier(&D2D1_BEZIER_SEGMENT { point1: a, point2: b, point3: last })
                }
            }
        }
        if open {
            sink.EndFigure(D2D1_FIGURE_END_OPEN);
        }
        sink.Close().ok()?;
        g.shapes.borrow_mut().insert(h, (geo.clone().into(), g.round.get()));
        Some((geo.into(), h))
    }
}

struct Paint {
    kind: u8,
    rect: D2D_RECT_F,
    at: [f32; 4],
    stops: Vec<(f32, D2D1_COLOR_F)>,
}
impl Paint {
    fn place(&self, x: f32, y: f32) -> Vector2 {
        v2(self.rect.left + x * (self.rect.right - self.rect.left), self.rect.top + y * (self.rect.bottom - self.rect.top))
    }
    unsafe fn brush(&self, dc: &ID2D1DeviceContext) -> Option<ID2D1Brush> {
        if self.kind == 0 || self.stops.len() < 2 || self.kind == 3 {
            return dc.CreateSolidColorBrush(&self.stops.first()?.1, None).ok()?.cast().ok();
        }
        // A gradient that starts away from the middle has its stops moved along to match.
        let (r0, r1) = (self.at[2], self.at[3].max(0.01));
        let stops: Vec<_> = self.stops.iter().map(|(a, c)| D2D1_GRADIENT_STOP { position: if self.kind == 2 { (r0 + a * (r1 - r0)) / r1 } else { *a }, color: *c }).collect();
        let set = dc.CreateGradientStopCollection(&stops, D2D1_COLOR_SPACE_SRGB, D2D1_COLOR_SPACE_SRGB, D2D1_BUFFER_PRECISION_8BPC_UNORM, D2D1_EXTEND_MODE_CLAMP, D2D1_COLOR_INTERPOLATION_MODE_PREMULTIPLIED).ok()?;
        if self.kind == 1 {
            let p = D2D1_LINEAR_GRADIENT_BRUSH_PROPERTIES { startPoint: self.place(self.at[0], self.at[1]), endPoint: self.place(self.at[2], self.at[3]) };
            dc.CreateLinearGradientBrush(&p, None, &set).ok()?.cast().ok()
        } else {
            let p = D2D1_RADIAL_GRADIENT_BRUSH_PROPERTIES { center: self.place(self.at[0], self.at[1]), gradientOriginOffset: v2(0., 0.), radiusX: r1, radiusY: r1 };
            dc.CreateRadialGradientBrush(&p, None, &set).ok()?.cast().ok()
        }
    }
    fn at(&self, t: f32) -> D2D1_COLOR_F {
        let mut last = self.stops[0];
        for &s in &self.stops {
            if t < s.0 {
                let k = if s.0 > last.0 { (t - last.0) / (s.0 - last.0) } else { 1. };
                let m = |a: f32, b: f32| a + (b - a) * k;
                return D2D1_COLOR_F { r: m(last.1.r, s.1.r), g: m(last.1.g, s.1.g), b: m(last.1.b, s.1.b), a: m(last.1.a, s.1.a) };
            }
            last = s;
        }
        last.1
    }
    /// Colour going round a point, in thin slices, wherever drawing is let through.
    unsafe fn round(&self, g: &Gfx, dc: &ID2D1DeviceContext) {
        let (m, from, to) = (self.place(self.at[0], self.at[1]), self.at[2], self.at[3]);
        let far = (self.rect.right - self.rect.left).hypot(self.rect.bottom - self.rect.top) + 40.;
        let was = dc.GetAntialiasMode();
        dc.SetAntialiasMode(D2D1_ANTIALIAS_MODE_ALIASED);
        let slices = 240;
        let full = std::f32::consts::TAU;
        for i in 0..slices {
            let (a, b) = (from + full * i as f32 / slices as f32, from + full * (i as f32 + 1.02) / slices as f32);
            let span = (to - from).abs().max(0.0001);
            let t = (full * (i as f32 + 0.5) / slices as f32) / span;
            let Ok(geo) = g.factory.CreatePathGeometry() else { continue };
            let Ok(s) = geo.Open() else { continue };
            s.BeginFigure(m, D2D1_FIGURE_BEGIN_FILLED);
            s.AddLine(v2(m.X + far * a.cos(), m.Y + far * a.sin()));
            s.AddLine(v2(m.X + far * b.cos(), m.Y + far * b.sin()));
            s.EndFigure(D2D1_FIGURE_END_CLOSED);
            let _ = s.Close();
            if let Ok(br) = dc.CreateSolidColorBrush(&self.at(t), None) {
                dc.FillGeometry(&geo, &br, None);
            }
        }
        dc.SetAntialiasMode(was);
    }
}

/// Part of the desktop, blurred, or a web page: where it shows, and through what shape.
pub struct Hole {
    pub page: Option<(i32, f32, f32)>,
    pub shape: Option<(ID2D1Geometry, u64)>,
    pub place: Matrix3x2,
    pub opacity: f32,
}
enum Hold {
    Mark(Matrix3x2),
    Clip,
    Layer,
}
/// A clip that isn't a plain rectangle, in the window's pixels.
#[derive(Clone)]
struct Cut {
    depth: usize,
    shape: ID2D1PathGeometry,
    hash: u64,
    place: Matrix3x2,
}
struct Group {
    dc: ID2D1DeviceContext,
    list: Option<ID2D1CommandList>,
    opacity: f32,
    blur: f32,
    saturation: f32,
    mask: Option<Paint>,
    place: Matrix3x2,
    holds: usize,
    was: f32,
}

/// Draws one frame. What it says about the desktop and pages behind comes back, to be put there.
pub unsafe fn frame(g: &Gfx, surface: &CompositionDrawingSurface, bytes: &[u8], scale: f32, solid: bool) -> Result<Vec<Hole>> {
    let inner: ICompositionDrawingSurfaceInterop = surface.cast()?;
    let mut off = POINT::default();
    let dc: ID2D1DeviceContext = inner.BeginDraw(None, &mut off)?;
    dc.SetDpi(96., 96.);
    dc.SetTransform(&PLAIN);
    dc.Clear(None);
    dc.SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
    let base = Matrix3x2 { M11: scale, M12: 0., M21: 0., M22: scale, M31: off.x as f32, M32: off.y as f32 };
    let mut p = Pen { g, dc, t: base, off: (off.x as f32, off.y as f32), scale, holds: vec![], cuts: vec![], groups: vec![], opacity: 1., holes: vec![], solid };
    p.dc.SetTransform(&base);
    let ok = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| p.play(bytes)));
    while !p.groups.is_empty() {
        p.end();
    }
    while let Some(h) = p.holds.pop() {
        p.undo(h);
    }
    if ok.is_err() {
        util::log("a frame didn't finish");
    }
    inner.EndDraw()?;
    g.tidy();
    Ok(p.holes)
}

struct Pen<'a> {
    g: &'a Gfx,
    dc: ID2D1DeviceContext,
    t: Matrix3x2,
    off: (f32, f32),
    scale: f32,
    holds: Vec<Hold>,
    cuts: Vec<Cut>,
    groups: Vec<Group>,
    opacity: f32,
    holes: Vec<Hole>,
    solid: bool,
}
impl Pen<'_> {
    fn turned(&self) -> bool {
        self.t.M12.abs() > 0.0001 || self.t.M21.abs() > 0.0001
    }
    unsafe fn undo(&mut self, h: Hold) {
        match h {
            Hold::Mark(t) => {
                self.t = t;
                self.dc.SetTransform(&t);
            }
            Hold::Clip => self.dc.PopAxisAlignedClip(),
            Hold::Layer => self.dc.PopLayer(),
        }
    }
    unsafe fn layer(&self, dc: &ID2D1DeviceContext, shape: Option<&ID2D1Geometry>, opacity: f32, brush: Option<&ID2D1Brush>) {
        let l = D2D1_LAYER_PARAMETERS1 {
            contentBounds: EVERYWHERE,
            geometricMask: std::mem::ManuallyDrop::new(shape.cloned()),
            maskAntialiasMode: D2D1_ANTIALIAS_MODE_PER_PRIMITIVE,
            maskTransform: PLAIN,
            opacity,
            opacityBrush: std::mem::ManuallyDrop::new(brush.cloned()),
            layerOptions: D2D1_LAYER_OPTIONS1_NONE,
        };
        dc.PushLayer(&l, None);
        drop(std::mem::ManuallyDrop::into_inner(l.geometricMask));
        drop(std::mem::ManuallyDrop::into_inner(l.opacityBrush));
    }
    /// Fills a shape, or the inside of its outline, with a paint.
    unsafe fn pour(&self, geo: &ID2D1Geometry, paint: &Paint, line: Option<(f32, &ID2D1StrokeStyle1)>) {
        if paint.kind == 3 {
            let shape: Option<ID2D1Geometry> = match line {
                None => Some(geo.clone()),
                Some((w, s)) => (|| {
                    let wide = self.g.factory.CreatePathGeometry().ok()?;
                    let sink = wide.Open().ok()?;
                    geo.Widen(w, s, None, 0.05, &sink).ok()?;
                    sink.Close().ok()?;
                    wide.cast().ok()
                })(),
            };
            self.layer(&self.dc, shape.as_ref(), 1., None);
            paint.round(self.g, &self.dc);
            self.dc.PopLayer();
            return;
        }
        let Some(b) = paint.brush(&self.dc) else { return };
        match line {
            None => self.dc.FillGeometry(geo, &b, None),
            Some((w, s)) => self.dc.DrawGeometry(geo, &b, w, s),
        }
    }
    unsafe fn begin(&mut self, r: &mut Read) {
        let (opacity, blur, saturation) = (r.f(), r.f() * self.scale, r.f());
        let mask = (r.u8() == 1).then(|| r.paint());
        let was = self.opacity;
        self.opacity *= opacity;
        let mut group = Group { dc: self.dc.clone(), list: None, opacity, blur, saturation, mask, place: self.t, holds: self.holds.len(), was };
        if blur > 0.2 || (saturation - 1.).abs() > 0.001 {
            // Drawn on its own first, then laid down through the blur.
            if let (Ok(dc), Ok(list)) = (self.g.device.CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE), self.dc.CreateCommandList()) {
                dc.SetTarget(&list);
                dc.BeginDraw();
                dc.SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
                dc.SetTransform(&self.t);
                self.dc = dc;
                group.list = Some(list);
            }
        }
        if group.list.is_none() {
            let b = group.mask.as_ref().and_then(|m| m.brush(&self.dc));
            self.layer(&self.dc, None, opacity, b.as_ref());
        }
        self.groups.push(group);
    }
    unsafe fn end(&mut self) {
        let Some(g) = self.groups.pop() else { return };
        while self.holds.len() > g.holds {
            let h = self.holds.pop().unwrap();
            self.undo(h);
        }
        self.opacity = g.was;
        self.t = g.place;
        let Some(list) = g.list else {
            self.dc.PopLayer();
            self.dc.SetTransform(&self.t);
            return;
        };
        let _ = self.dc.EndDraw(None, None);
        self.dc.SetTarget(None);
        let _ = list.Close();
        self.dc = g.dc;
        self.dc.SetTransform(&g.place);
        let b = g.mask.as_ref().and_then(|m| m.brush(&self.dc));
        self.layer(&self.dc, None, g.opacity, b.as_ref());
        self.dc.SetTransform(&PLAIN);
        let mut image: Option<ID2D1Image> = list.cast().ok();
        if (g.saturation - 1.).abs() > 0.001 {
            if let Ok(e) = self.dc.CreateEffect(&CLSID_D2D1Saturation) {
                e.SetInput(0, image.as_ref(), true);
                let _ = e.SetValue(D2D1_SATURATION_PROP_SATURATION.0 as u32, D2D1_PROPERTY_TYPE_FLOAT, &g.saturation.clamp(0., 2.).to_le_bytes());
                image = e.GetOutput().ok();
            }
        }
        if g.blur > 0.2 {
            if let Some(e) = blurred(&self.dc, image.as_ref(), g.blur) {
                image = Some(e);
            }
        }
        if let Some(i) = image {
            self.dc.DrawImage(&i, None, None, D2D1_INTERPOLATION_MODE_LINEAR, D2D1_COMPOSITE_MODE_SOURCE_OVER);
        }
        self.dc.PopLayer();
        self.dc.SetTransform(&self.t);
    }
    unsafe fn shadow(&mut self, r: &mut Read) {
        let s = r.path();
        let (c, sigma, dx, dy) = (r.colour(), r.f() * self.scale, r.f(), r.f());
        let Some((geo, h)) = s.made(self.g) else { return };
        let t = self.t;
        // The same shadow is drawn again and again, so it is kept as a picture.
        let flat = Matrix3x2 { M31: 0., M32: 0., ..t };
        let mut k = vec![];
        k.extend(h.to_le_bytes());
        for f in [c.r, c.g, c.b, c.a, sigma, flat.M11, flat.M12, flat.M21, flat.M22] {
            k.extend(((f * 512.).round() as i32).to_le_bytes());
        }
        let k = hash(&k);
        let g = self.g;
        let found = g.shadows.borrow_mut().get_mut(&k).map(|s| {
            s.2 = g.round.get();
            (s.0.clone(), s.1)
        });
        let made = found.or_else(|| {
            let b = geo.GetBounds(Some(&flat)).ok()?;
            let pad = (sigma * 3.).ceil() + 2.;
            let (x, y) = ((b.left - pad).floor(), (b.top - pad).floor());
            let (w, h) = ((b.right + pad).ceil() - x, (b.bottom + pad).ceil() - y);
            if w < 1. || h < 1. || w > 8000. || h > 8000. {
                return None;
            }
            let props = D2D1_BITMAP_PROPERTIES1 { pixelFormat: FORMAT, dpiX: 96., dpiY: 96., bitmapOptions: D2D1_BITMAP_OPTIONS_TARGET, ..Default::default() };
            let out = g.side.CreateBitmap(D2D_SIZE_U { width: w as u32, height: h as u32 }, None, 0, &props).ok()?;
            let list = g.side.CreateCommandList().ok()?;
            g.side.SetTarget(&list);
            g.side.BeginDraw();
            g.side.SetTransform(&then(&flat, &Matrix3x2 { M31: -x, M32: -y, ..PLAIN }));
            let brush = g.side.CreateSolidColorBrush(&c, None).ok()?;
            g.side.FillGeometry(&geo, &brush, None);
            g.side.EndDraw(None, None).ok()?;
            list.Close().ok()?;
            let image = blurred(&g.side, list.cast::<ID2D1Image>().ok().as_ref(), sigma.max(0.1))?;
            g.side.SetTarget(&out);
            g.side.BeginDraw();
            g.side.SetTransform(&PLAIN);
            g.side.Clear(None);
            g.side.DrawImage(&image, None, None, D2D1_INTERPOLATION_MODE_LINEAR, D2D1_COMPOSITE_MODE_SOURCE_OVER);
            g.side.EndDraw(None, None).ok()?;
            g.side.SetTarget(None);
            let r = D2D_RECT_F { left: x, top: y, right: x + w, bottom: y + h };
            g.shadows.borrow_mut().insert(k, (out.clone(), r, g.round.get()));
            Some((out, r))
        });
        let Some((b, at)) = made else { return };
        let (ox, oy) = (t.M31 + dx * t.M11 + dy * t.M21, t.M32 + dx * t.M12 + dy * t.M22);
        self.dc.SetTransform(&PLAIN);
        let to = D2D_RECT_F { left: at.left + ox, top: at.top + oy, right: at.right + ox, bottom: at.bottom + oy };
        self.dc.DrawBitmap(&b, Some(&to), 1., D2D1_INTERPOLATION_MODE_LINEAR, None, None);
        self.dc.SetTransform(&t);
    }
    /// Clears a shape right through what is drawn, for what is behind.
    unsafe fn hole(&mut self, geo: Option<&ID2D1Geometry>, rect: Option<D2D_RECT_F>, page: Option<(i32, f32, f32)>, alpha: f32) {
        let clear = D2D1_COLOR_F::default();
        let Ok(b) = self.dc.CreateSolidColorBrush(&clear, None) else { return };
        self.dc.SetPrimitiveBlend(D2D1_PRIMITIVE_BLEND_COPY);
        match (geo, rect) {
            (Some(g), _) => self.dc.FillGeometry(g, &b, None),
            (_, Some(r)) => self.dc.FillRectangle(&r, &b),
            _ => {}
        }
        self.dc.SetPrimitiveBlend(D2D1_PRIMITIVE_BLEND_SOURCE_OVER);
        // In the window's own pixels, wherever the surface keeps them.
        let (dx, dy) = self.off;
        let home = |t: &Matrix3x2| Matrix3x2 { M31: t.M31 - dx, M32: t.M32 - dy, ..*t };
        let shape = match self.cuts.last() {
            Some(c) => self.g.factory.CreateTransformedGeometry(&c.shape, &home(&c.place)).ok().and_then(|x| x.cast().ok()).map(|x| (x, c.hash ^ key(&home(&c.place)))),
            None => geo.and_then(|x| self.g.factory.CreateTransformedGeometry(x, &home(&self.t)).ok()).and_then(|x| x.cast().ok()).map(|x: ID2D1Geometry| (x, key(&home(&self.t)))),
        };
        self.holes.push(Hole { page, shape, place: home(&self.t), opacity: self.opacity * alpha });
    }

    unsafe fn play(&mut self, b: &[u8]) {
        let mut r = Read { b, at: 0 };
        while r.at < b.len() {
            match r.u8() {
                1 => self.holds.push(Hold::Mark(self.t)),
                2 => {
                    while let Some(h) = self.holds.pop() {
                        let mark = matches!(h, Hold::Mark(_));
                        self.undo(h);
                        if mark {
                            break;
                        }
                    }
                    let n = self.holds.len();
                    self.cuts.retain(|c| c.depth <= n);
                }
                3 => {
                    let m = Matrix3x2 { M11: r.f(), M12: r.f(), M21: r.f(), M22: r.f(), M31: r.f(), M32: r.f() };
                    self.t = then(&m, &self.t);
                    self.dc.SetTransform(&self.t);
                }
                4 => {
                    let (s, p) = (r.path(), r.paint());
                    if let (Some(q), true) = (s.square(), p.kind != 3) {
                        if let Some(b) = p.brush(&self.dc) {
                            self.dc.FillRectangle(&q, &b);
                        }
                    } else if let Some((geo, _)) = s.made(self.g) {
                        self.pour(&geo, &p, None);
                    }
                }
                5 => {
                    let (s, p) = (r.path(), r.paint());
                    let (w, miter, phase) = (r.f(), r.f(), r.f());
                    let (cap, join, n) = (r.u8(), r.u8(), r.u8());
                    let dash: Vec<f32> = (0..n).map(|_| r.f() / w.max(0.001)).collect();
                    let c = [D2D1_CAP_STYLE_FLAT, D2D1_CAP_STYLE_ROUND, D2D1_CAP_STYLE_SQUARE][cap.min(2) as usize];
                    let props = D2D1_STROKE_STYLE_PROPERTIES1 {
                        startCap: c,
                        endCap: c,
                        dashCap: c,
                        lineJoin: [D2D1_LINE_JOIN_MITER_OR_BEVEL, D2D1_LINE_JOIN_ROUND, D2D1_LINE_JOIN_BEVEL][join.min(2) as usize],
                        miterLimit: miter,
                        dashStyle: if n > 0 { D2D1_DASH_STYLE_CUSTOM } else { D2D1_DASH_STYLE_SOLID },
                        dashOffset: phase / w.max(0.001),
                        transformType: D2D1_STROKE_TRANSFORM_TYPE_NORMAL,
                    };
                    if let (Some((geo, _)), Ok(style)) = (s.made(self.g), self.g.factory.CreateStrokeStyle(&props, if n > 0 { Some(&dash) } else { None })) {
                        self.pour(&geo, &p, Some((w, &style)));
                    }
                }
                6 => {
                    let s = r.path();
                    match s.square() {
                        Some(q) if !self.turned() => {
                            self.dc.PushAxisAlignedClip(&q, D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);
                            self.holds.push(Hold::Clip);
                        }
                        _ => {
                            let Some((geo, hash)) = s.made(self.g) else { continue };
                            self.layer(&self.dc, geo.cast().ok().as_ref(), 1., None);
                            self.holds.push(Hold::Layer);
                            self.cuts.push(Cut { depth: self.holds.len(), shape: geo, hash, place: self.t });
                        }
                    }
                }
                7 => self.begin(&mut r),
                8 => self.end(),
                9 => {
                    let font = [r.f(), r.u16() as f32, r.u8() as f32, r.u8() as f32, r.f()];
                    let p = r.paint();
                    let n = r.u16() as usize;
                    let units: Vec<u16> = r.take(n * 2).chunks_exact(2).map(|c| u16::from_le_bytes([c[0], c[1]])).collect();
                    let x: Vec<f32> = (0..=n).map(|_| r.f()).collect();
                    if let Some(b) = p.brush(&self.dc) {
                        fonts::draw(&self.dc, &self.t, &units, &x, &font, &b);
                    }
                }
                10 => {
                    let (id, to, smooth, alpha) = (r.i64(), r.rect(), r.u8() == 1, r.f());
                    let tint = (r.u8() == 1).then(|| r.paint());
                    let Some(b) = self.g.bitmap(id) else { continue };
                    if let Some(tint) = tint {
                        let z = b.GetSize();
                        let (sx, sy) = ((to.right - to.left) / z.width, (to.bottom - to.top) / z.height);
                        // The brush is in the picture's own box.
                        self.dc.SetTransform(&then(&Matrix3x2 { M31: to.left, M32: to.top, ..PLAIN }, &self.t));
                        if let Some(br) = tint.brush(&self.dc) {
                            let was = self.dc.GetAntialiasMode();
                            self.dc.SetAntialiasMode(D2D1_ANTIALIAS_MODE_ALIASED);
                            let q = D2D_RECT_F { left: 0., top: 0., right: z.width * sx, bottom: z.height * sy };
                            self.dc.FillOpacityMask(&b, &br, Some(&q), None);
                            self.dc.SetAntialiasMode(was);
                        }
                        self.dc.SetTransform(&self.t);
                    } else {
                        let how = if smooth { D2D1_INTERPOLATION_MODE_HIGH_QUALITY_CUBIC } else { D2D1_INTERPOLATION_MODE_NEAREST_NEIGHBOR };
                        self.dc.DrawBitmap(&b, Some(&to), alpha, how, None, None);
                    }
                }
                11 => self.shadow(&mut r),
                12 => {
                    let (s, alpha) = (r.path(), r.f());
                    let Some((geo, _)) = s.made(self.g) else { continue };
                    let geo: ID2D1Geometry = geo.cast().unwrap();
                    if self.solid || self.g.backdrop.is_none() {
                        if let Ok(b) = self.dc.CreateSolidColorBrush(&D2D1_COLOR_F { r: 0.12, g: 0.125, b: 0.14, a: alpha }, None) {
                            self.dc.FillGeometry(&geo, &b, None);
                        }
                    } else {
                        self.hole(Some(&geo), None, None, alpha);
                    }
                }
                13 => {
                    let id = r.u32() as i32;
                    let (w, h) = (r.f(), r.f());
                    self.hole(None, Some(D2D_RECT_F { left: 0., top: 0., right: w, bottom: h }), Some((id, w, h)), 1.);
                }
                n => {
                    util::log(&format!("a frame went wrong at {} ({n})", r.at));
                    return;
                }
            }
        }
    }
}
unsafe fn blurred(dc: &ID2D1DeviceContext, i: Option<&ID2D1Image>, sigma: f32) -> Option<ID2D1Image> {
    let e = dc.CreateEffect(&CLSID_D2D1GaussianBlur).ok()?;
    e.SetInput(0, i, true);
    let _ = e.SetValue(D2D1_GAUSSIANBLUR_PROP_STANDARD_DEVIATION.0 as u32, D2D1_PROPERTY_TYPE_FLOAT, &sigma.to_le_bytes());
    let _ = e.SetValue(D2D1_GAUSSIANBLUR_PROP_OPTIMIZATION.0 as u32, D2D1_PROPERTY_TYPE_ENUM, &(D2D1_GAUSSIANBLUR_OPTIMIZATION_BALANCED.0 as u32).to_le_bytes());
    e.GetOutput().ok()
}
/// Tells one place from another, near enough to not notice.
fn key(t: &Matrix3x2) -> u64 {
    let mut b = vec![];
    for f in [t.M11, t.M12, t.M21, t.M22, t.M31, t.M32] {
        b.extend(((f * 256.).round() as i64).to_le_bytes());
    }
    hash(&b)
}

/// A Direct2D shape, handed to composition as a clip.
#[implement(IGeometrySource2D, IGeometrySource2DInterop)]
struct Source(ID2D1Geometry);
impl IGeometrySource2D_Impl for Source_Impl {}
impl IGeometrySource2DInterop_Impl for Source_Impl {
    fn GetGeometry(&self) -> Result<ID2D1Geometry> {
        Ok(self.0.clone())
    }
    fn TryGetGeometryUsingFactory(&self, _: windows::core::Ref<'_, ID2D1Factory>) -> Result<ID2D1Geometry> {
        Err(E_NOTIMPL.into())
    }
}
pub fn clip(c: &Compositor, g: &ID2D1Geometry) -> Result<CompositionGeometricClip> {
    let s: IGeometrySource2D = Source(g.clone()).into();
    let path = CompositionPath::Create(&s)?;
    let geo = c.CreatePathGeometryWithPath(&path)?;
    c.CreateGeometricClipWithGeometry(&geo)
}

/// Pictures Nook has handed over, kept as plain pixels until they are drawn.
pub mod pictures {
    use super::*;
    use serde_json::{json, Value};
    use std::sync::{Arc, Mutex};
    use windows::Win32::Graphics::Imaging::*;
    use windows::Win32::System::Com::*;

    pub struct Picture {
        pub w: i32,
        pub h: i32,
        pub pixels: Vec<u8>,
    }
    static ALL: Mutex<Option<HashMap<i64, Arc<Picture>>>> = Mutex::new(None);
    static LAST: std::sync::atomic::AtomicI64 = std::sync::atomic::AtomicI64::new(0);
    static GONE: Mutex<Vec<i64>> = Mutex::new(vec![]);
    static COMING: Mutex<Vec<i64>> = Mutex::new(vec![]);

    pub fn keep(p: Picture) -> i64 {
        let id = LAST.fetch_add(1, std::sync::atomic::Ordering::Relaxed) + 1;
        ALL.lock().unwrap().get_or_insert_default().insert(id, Arc::new(p));
        id
    }
    /// A number for a picture that is still on its way. Nothing is drawn for it until it is here.
    pub fn promise() -> i64 {
        let id = LAST.fetch_add(1, std::sync::atomic::Ordering::Relaxed) + 1;
        COMING.lock().unwrap().push(id);
        id
    }
    /// It is here, or never will be. Nothing is kept if it has been let go of meanwhile.
    pub fn arrived(id: i64, p: Option<Picture>) {
        let mut coming = COMING.lock().unwrap();
        let Some(i) = coming.iter().position(|c| *c == id) else { return };
        coming.swap_remove(i);
        if let Some(p) = p {
            ALL.lock().unwrap().get_or_insert_default().insert(id, Arc::new(p));
        }
    }
    /// From a file's bytes, or from plain pixels when it says how big they are.
    pub fn add(b: &[u8], w: i32, h: i32) -> Option<(i64, i32, i32)> {
        if w > 0 && h > 0 {
            return (b.len() >= (w * h * 4) as usize).then(|| (keep(Picture { w, h, pixels: b[..(w * h * 4) as usize].to_vec() }), w, h));
        }
        let p = decode(b)?;
        let (w, h) = (p.w, p.h);
        Some((keep(p), w, h))
    }
    pub fn with<T>(id: i64, f: impl FnOnce(&Picture) -> T) -> Option<T> {
        let p = ALL.lock().unwrap().as_ref()?.get(&id)?.clone();
        Some(f(&p))
    }
    pub fn drop(id: i64) {
        COMING.lock().unwrap().retain(|c| *c != id);
        if let Some(a) = ALL.lock().unwrap().as_mut() {
            a.remove(&id);
        }
        GONE.lock().unwrap().push(id);
    }
    /// The card's copies go too, on the thread that made them.
    pub fn sweep() {
        let gone = std::mem::take(&mut *GONE.lock().unwrap());
        if gone.is_empty() {
            return;
        }
        GFX.with(|g| {
            if let Some(g) = &*g.borrow() {
                let mut b = g.bitmaps.borrow_mut();
                gone.iter().for_each(|i| {
                    b.remove(i);
                });
            }
        });
    }
    pub fn call(rest: &str, v: &Value) -> Option<Value> {
        match rest {
            "size" => with(util::int(v, "picture"), |p| json!({"w": p.w, "h": p.h})),
            _ => None,
        }
    }
    thread_local! { static WIC: RefCell<Option<IWICImagingFactory>> = const { RefCell::new(None) }; }
    pub fn wic() -> Option<IWICImagingFactory> {
        WIC.with(|w| {
            let mut w = w.borrow_mut();
            if w.is_none() {
                *w = unsafe { CoCreateInstance(&CLSID_WICImagingFactory, None, CLSCTX_INPROC_SERVER) }.noted("pictures");
            }
            w.clone()
        })
    }
    /// Before a thread that made pictures says goodbye to COM.
    pub fn done() {
        WIC.with(|w| w.take());
    }
    /// Any kind of picture Windows can read. Very large ones are brought down to what a screen can show.
    pub fn decode(b: &[u8]) -> Option<Picture> {
        unsafe {
            let f = wic()?;
            let s = f.CreateStream().ok()?;
            s.InitializeFromMemory(b).ok()?;
            let d = f.CreateDecoderFromStream(&s, std::ptr::null(), WICDecodeMetadataCacheOnDemand).ok()?;
            from(&f, &d.GetFrame(0).ok()?.cast().ok()?, 3000)
        }
    }
    pub unsafe fn from(f: &IWICImagingFactory, src: &IWICBitmapSource, most: u32) -> Option<Picture> {
        let (mut w, mut h) = (0, 0);
        src.GetSize(&mut w, &mut h).ok()?;
        let mut src = src.clone();
        if w.max(h) > most {
            let k = most as f64 / w.max(h) as f64;
            (w, h) = (((w as f64 * k) as u32).max(1), ((h as f64 * k) as u32).max(1));
            let z = f.CreateBitmapScaler().ok()?;
            z.Initialize(&src, w, h, WICBitmapInterpolationModeFant).ok()?;
            src = z.cast().ok()?;
        }
        let c = f.CreateFormatConverter().ok()?;
        c.Initialize(&src, &GUID_WICPixelFormat32bppPBGRA, WICBitmapDitherTypeNone, None, 0., WICBitmapPaletteTypeCustom).ok()?;
        let mut pixels = vec![0; (w * h * 4) as usize];
        c.CopyPixels(std::ptr::null(), w * 4, &mut pixels).ok()?;
        Some(Picture { w: w as i32, h: h as i32, pixels })
    }
    /// As a PNG, with the see-through part no longer multiplied in.
    pub fn png(p: &Picture) -> Vec<u8> {
        let mut rgba = Vec::with_capacity(p.pixels.len());
        for q in p.pixels.chunks_exact(4) {
            let a = q[3] as u32;
            let up = |c: u8| if a == 0 { 0 } else { (c as u32 * 255 / a).min(255) as u8 };
            rgba.extend([up(q[2]), up(q[1]), up(q[0]), q[3]]);
        }
        let mut out = vec![];
        let mut e = png::Encoder::new(&mut out, p.w as u32, p.h as u32);
        e.set_color(png::ColorType::Rgba);
        e.set_depth(png::BitDepth::Eight);
        if let Ok(mut w) = e.write_header() {
            let _ = w.write_image_data(&rgba);
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn rect(pts: &[(u8, f32, f32)]) -> Vec<u8> {
        let mut b = vec![0u8];
        b.extend((pts.len() as u32).to_le_bytes());
        for &(k, x, y) in pts {
            b.push(k);
            if k < 4 {
                b.extend(x.to_le_bytes());
                b.extend(y.to_le_bytes());
            }
        }
        b
    }
    #[test]
    fn plain_rectangles_are_noticed() {
        let b = rect(&[(0, 1., 2.), (1, 5., 2.), (1, 5., 9.), (1, 1., 9.), (4, 0., 0.)]);
        let q = Shape { b: &b }.square().unwrap();
        assert_eq!((q.left, q.top, q.right, q.bottom), (1., 2., 5., 9.));
        let b = rect(&[(0, 1., 2.), (1, 5., 3.), (1, 5., 9.), (1, 1., 9.), (4, 0., 0.)]);
        assert!(Shape { b: &b }.square().is_none());
    }
    #[test]
    fn one_turn_after_another() {
        let grow = Matrix3x2 { M11: 2., M22: 2., ..PLAIN };
        let along = Matrix3x2 { M31: 3., M32: 4., ..PLAIN };
        assert_eq!(then(&along, &grow).M31, 6.);
        assert_eq!(then(&grow, &along).M31, 3.);
    }
}
