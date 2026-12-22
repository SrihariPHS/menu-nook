//! Choosing: files, a colour or some words on the screen. And reading and spelling words.
use crate::draw::pictures::{self, Picture};
use crate::util::{self, int, path, text, wide, yes, Noted};
use crate::{answer, apps, window};
use serde_json::{json, Value};
use std::cell::RefCell;
use windows::core::{w, Interface, Result, HSTRING, PCWSTR};
use windows::Graphics::Imaging::{BitmapPixelFormat, SoftwareBitmap};
use windows::Media::Ocr::OcrEngine;
use windows::Security::Cryptography::CryptographicBuffer;
use windows::Win32::Foundation::*;
use windows::Win32::Globalization::*;
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::System::Com::*;
use windows::Win32::System::WinRT::*;
use windows::Win32::UI::Input::KeyboardAndMouse::*;
use windows::Win32::UI::Shell::Common::COMDLG_FILTERSPEC;
use windows::Win32::UI::Shell::*;
use windows::Win32::UI::WindowsAndMessaging::*;

pub fn call(kind: &str, rest: &str, v: &Value) -> Option<Value> {
    match (kind, rest) {
        ("pick", "open") => unsafe { files(v) }.noted("open panel").map(|l| json!(l)),
        ("pick", _) => unsafe { save(v) }.noted("save panel").map(|l| json!(l)),
        ("people", _) => {
            // Windows took its list of people away.
            answer(int(v, "ask"), Value::Null);
            None
        }
        ("words", "spelled") => Some(json!({"ok": unsafe { spelled(text(v, "text")) }.unwrap_or(true)})),
        ("words", "read") => {
            let (ask, f) = (int(v, "ask"), path(text(v, "file")));
            std::thread::spawn(move || {
                unsafe {
                    let _ = RoInitialize(RO_INIT_MULTITHREADED);
                }
                let s = std::fs::read(f).ok().and_then(|b| pictures::decode(&b)).and_then(|p| words(p).noted("reading"));
                answer(ask, json!(s));
            });
            None
        }
        ("words", _) | ("colour", _) => {
            let (ask, colour) = (int(v, "ask"), kind == "colour");
            std::thread::spawn(move || {
                unsafe {
                    let _ = RoInitialize(RO_INIT_MULTITHREADED);
                }
                let got = unsafe { over(colour) };
                answer(
                    ask,
                    match got {
                        Some(Got::Colour(r, g, b)) => json!(format!("#{r:02X}{g:02X}{b:02X}")),
                        Some(Got::Part(p)) => json!(words(p).noted("reading").unwrap_or_default()),
                        None => Value::Null,
                    },
                );
            });
            None
        }
        _ => None,
    }
}

// MARK: Files

/// What Windows needs told about kinds of file, kept alive while the window is up.
struct Kinds(Vec<(Vec<u16>, Vec<u16>)>);
impl Kinds {
    fn new(v: &Value) -> Kinds {
        Kinds(v["kinds"].as_array().into_iter().flatten().map(|k| (wide(text(k, "name")), wide(text(k, "files")))).collect())
    }
    fn list(&self) -> Vec<COMDLG_FILTERSPEC> {
        self.0.iter().map(|(n, f)| COMDLG_FILTERSPEC { pszName: PCWSTR(n.as_ptr()), pszSpec: PCWSTR(f.as_ptr()) }).collect()
    }
}
unsafe fn show(d: &IFileDialog, v: &Value) -> Result<()> {
    if !text(v, "title").is_empty() {
        d.SetTitle(&HSTRING::from(text(v, "title")))?;
    }
    if !text(v, "at").is_empty() {
        if let Ok(f) = SHCreateItemFromParsingName::<_, _, IShellItem>(&HSTRING::from(path(text(v, "at"))), None) {
            let _ = d.SetFolder(&f);
        }
    }
    let on = GetForegroundWindow();
    d.Show(Some(if window::ours(on) { on } else { window::desk() }))
}
unsafe fn files(v: &Value) -> Result<Vec<String>> {
    let d: IFileOpenDialog = CoCreateInstance(&FileOpenDialog, None, CLSCTX_ALL)?;
    let k = Kinds::new(v);
    let mut o = d.GetOptions()? | FOS_FORCEFILESYSTEM | FOS_FILEMUSTEXIST;
    if yes(v, "many") {
        o |= FOS_ALLOWMULTISELECT;
    }
    if yes(v, "folders") {
        o |= FOS_PICKFOLDERS;
    } else if !k.0.is_empty() {
        d.SetFileTypes(&k.list())?;
    }
    d.SetOptions(o)?;
    if show(&d.cast()?, v).is_err() {
        return Ok(vec![]);
    }
    let r = d.GetResults()?;
    Ok((0..r.GetCount()?).filter_map(|i| r.GetItemAt(i).and_then(|i| i.GetDisplayName(SIGDN_FILESYSPATH)).ok()).map(|p| util::taken(p)).collect())
}
unsafe fn save(v: &Value) -> Result<Option<String>> {
    let d: IFileSaveDialog = CoCreateInstance(&FileSaveDialog, None, CLSCTX_ALL)?;
    let k = Kinds::new(v);
    if !k.0.is_empty() {
        d.SetFileTypes(&k.list())?;
    }
    let name = text(v, "name");
    d.SetFileName(&HSTRING::from(name))?;
    if let Some((_, e)) = name.rsplit_once('.') {
        d.SetDefaultExtension(&HSTRING::from(e))?;
    }
    d.SetOptions(d.GetOptions()? | FOS_FORCEFILESYSTEM | FOS_OVERWRITEPROMPT)?;
    if show(&d.cast()?, v).is_err() {
        return Ok(None);
    }
    Ok(Some(util::taken(d.GetResult()?.GetDisplayName(SIGDN_FILESYSPATH)?)))
}

// MARK: Words

/// The words in a picture, read by Windows on this PC.
fn words(p: Picture) -> Result<String> {
    let e = OcrEngine::TryCreateFromUserProfileLanguages()?;
    // Small letters read better at twice the size.
    let p = if p.w.max(p.h) < 1200 && p.w.min(p.h) > 0 { twice(p) } else { p };
    let most = OcrEngine::MaxImageDimension()? as i32;
    if p.w > most || p.h > most {
        return Ok(String::new());
    }
    let b = SoftwareBitmap::CreateCopyFromBuffer(&CryptographicBuffer::CreateFromByteArray(&p.pixels)?, BitmapPixelFormat::Bgra8, p.w, p.h)?;
    let r = e.RecognizeAsync(&b)?.join()?;
    Ok(r.Lines()?.into_iter().filter_map(|l| l.Text().ok()).map(|t| t.to_string()).collect::<Vec<_>>().join("\n"))
}
fn twice(p: Picture) -> Picture {
    let (w, h) = (p.w as usize, p.h as usize);
    let mut o = vec![0u8; w * h * 16];
    for y in 0..h * 2 {
        for x in 0..w * 2 {
            let (x0, y0) = (x / 2, y / 2);
            let (x1, y1) = ((x0 + x % 2).min(w - 1), (y0 + y % 2).min(h - 1));
            for c in 0..4 {
                let g = |x: usize, y: usize| p.pixels[(y * w + x) * 4 + c] as u32;
                o[(y * w * 2 + x) * 4 + c] = ((g(x0, y0) + g(x1, y0) + g(x0, y1) + g(x1, y1)) / 4) as u8;
            }
        }
    }
    Picture { w: p.w * 2, h: p.h * 2, pixels: o }
}
unsafe fn spelled(s: &str) -> Option<bool> {
    thread_local! { static CHECK: RefCell<Option<ISpellChecker>> = const { RefCell::new(None) }; }
    CHECK.with(|c| {
        let mut c = c.borrow_mut();
        if c.is_none() {
            let f: ISpellCheckerFactory = CoCreateInstance(&SpellCheckerFactory, None, CLSCTX_ALL).ok()?;
            let mut b = [0u16; 85];
            GetUserDefaultLocaleName(&mut b);
            let own = HSTRING::from(util::narrow(&b));
            let l = if f.IsSupported(&own).ok()?.as_bool() { own } else { HSTRING::from("en-US") };
            *c = f.CreateSpellChecker(&l).ok();
        }
        let e = c.as_ref()?.Check(&HSTRING::from(s)).ok()?;
        let mut n = None;
        Some(e.Next(&mut n) != S_OK || n.is_none())
    })
}

// MARK: On the screen

enum Got {
    Colour(u8, u8, u8),
    Part(Picture),
}
/// The whole screen as it was, held still while something on it is chosen.
struct Still {
    shot: Picture,
    dc: HDC,
    colour: bool,
    at: POINT,
    press: Option<POINT>,
    got: Option<Got>,
    was: RECT,
}
thread_local! { static STILL: RefCell<Option<Still>> = const { RefCell::new(None) }; }

unsafe fn over(colour: bool) -> Option<Got> {
    let (x, y) = (GetSystemMetrics(SM_XVIRTUALSCREEN), GetSystemMetrics(SM_YVIRTUALSCREEN));
    let r = RECT { left: x, top: y, right: x + GetSystemMetrics(SM_CXVIRTUALSCREEN), bottom: y + GetSystemMetrics(SM_CYVIRTUALSCREEN) };
    let shot = apps::grab(r)?;
    let screen = GetDC(None);
    let dc = CreateCompatibleDC(Some(screen));
    let bmp = CreateCompatibleBitmap(screen, shot.w, shot.h);
    let i = BITMAPINFO { bmiHeader: BITMAPINFOHEADER { biSize: std::mem::size_of::<BITMAPINFOHEADER>() as u32, biWidth: shot.w, biHeight: -shot.h, biPlanes: 1, biBitCount: 32, ..Default::default() }, ..Default::default() };
    SetDIBits(Some(screen), bmp, 0, shot.h as u32, shot.pixels.as_ptr().cast(), &i, DIB_RGB_COLORS);
    let old = SelectObject(dc, bmp.into());
    ReleaseDC(None, screen);
    let (w, h) = (shot.w, shot.h);
    let mut p = POINT::default();
    let _ = GetCursorPos(&mut p);
    let at = POINT { x: p.x - x, y: p.y - y };
    STILL.with(|s| *s.borrow_mut() = Some(Still { shot, dc, colour, at, press: None, got: None, was: RECT::default() }));
    let class = w!("NookPick");
    RegisterClassW(&WNDCLASSW { lpfnWndProc: Some(proc), hInstance: window::instance(), lpszClassName: class, hCursor: LoadCursorW(None, IDC_CROSS).unwrap_or_default(), ..Default::default() });
    if let Ok(win) = CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW, class, w!("Nook"), WS_POPUP, x, y, w, h, None, None, Some(window::instance()), None) {
        let _ = ShowWindow(win, SW_SHOW);
        window::focus(win);
        let mut m = MSG::default();
        while GetMessageW(&mut m, None, 0, 0).0 > 0 {
            DispatchMessageW(&m);
        }
    }
    SelectObject(dc, old);
    let _ = DeleteObject(bmp.into());
    let _ = DeleteDC(dc);
    STILL.with(|s| s.borrow_mut().take())?.got
}
fn between(a: POINT, b: POINT) -> RECT {
    RECT { left: a.x.min(b.x), top: a.y.min(b.y), right: a.x.max(b.x), bottom: a.y.max(b.y) }
}
const LENS: i32 = 156;
const DOTS: i32 = 13;
unsafe extern "system" fn proc(h: HWND, m: u32, wp: WPARAM, l: LPARAM) -> LRESULT {
    let at = POINT { x: (l.0 & 0xFFFF) as i16 as i32, y: (l.0 >> 16 & 0xFFFF) as i16 as i32 };
    let mut done = false;
    match m {
        WM_ERASEBKGND => return LRESULT(1),
        WM_PAINT => {
            let mut p = PAINTSTRUCT::default();
            let dc = BeginPaint(h, &mut p);
            STILL.with(|s| {
                if let Some(s) = &mut *s.borrow_mut() {
                    draw(s, dc, &p.rcPaint);
                }
            });
            let _ = EndPaint(h, &p);
            return LRESULT(0);
        }
        WM_MOUSEMOVE => STILL.with(|s| {
            if let Some(s) = &mut *s.borrow_mut() {
                s.at = at;
                let new = around(s);
                for r in [s.was, new] {
                    let _ = InvalidateRect(Some(h), Some(&r), false);
                }
                s.was = new;
            }
        }),
        WM_LBUTTONDOWN => {
            SetCapture(h);
            STILL.with(|s| {
                if let Some(s) = &mut *s.borrow_mut() {
                    s.at = at;
                    s.press = Some(at);
                }
            });
        }
        WM_LBUTTONUP => {
            let _ = ReleaseCapture();
            STILL.with(|s| {
                if let Some(s) = &mut *s.borrow_mut() {
                    let Some(from) = s.press.take() else { return };
                    if s.colour {
                        let i = ((at.y.clamp(0, s.shot.h - 1) * s.shot.w + at.x.clamp(0, s.shot.w - 1)) * 4) as usize;
                        let q = &s.shot.pixels[i..i + 3];
                        s.got = Some(Got::Colour(q[2], q[1], q[0]));
                        done = true;
                        return;
                    }
                    let r = between(from, at);
                    let r = RECT { left: r.left.max(0), top: r.top.max(0), right: r.right.min(s.shot.w), bottom: r.bottom.min(s.shot.h) };
                    // A press without a drag starts again.
                    if r.right - r.left > 4 && r.bottom - r.top > 4 {
                        let mut px = vec![];
                        for y in r.top..r.bottom {
                            let i = ((y * s.shot.w + r.left) * 4) as usize;
                            px.extend_from_slice(&s.shot.pixels[i..i + ((r.right - r.left) * 4) as usize]);
                        }
                        s.got = Some(Got::Part(Picture { w: r.right - r.left, h: r.bottom - r.top, pixels: px }));
                        done = true;
                    }
                }
            });
        }
        WM_KEYDOWN if wp.0 == VK_ESCAPE.0 as usize => done = true,
        WM_RBUTTONDOWN => done = true,
        WM_ACTIVATE if wp.0 & 0xFFFF == 0 => done = true,
        WM_DESTROY => {
            PostQuitMessage(0);
            return LRESULT(0);
        }
        _ => return DefWindowProcW(h, m, wp, l),
    }
    if done {
        let _ = DestroyWindow(h);
    }
    LRESULT(0)
}
/// What of the screen changes with the pointer where it is.
fn around(s: &Still) -> RECT {
    let r = match (s.colour, s.press) {
        (true, _) => RECT { left: s.at.x - LENS / 2, top: s.at.y - LENS / 2, right: s.at.x + LENS / 2, bottom: s.at.y + LENS / 2 },
        (_, Some(p)) => between(p, s.at),
        _ => RECT { left: s.at.x, top: s.at.y, right: s.at.x, bottom: s.at.y },
    };
    RECT { left: r.left - 3, top: r.top - 3, right: r.right + 3, bottom: r.bottom + 3 }
}
unsafe fn draw(s: &Still, dc: HDC, r: &RECT) {
    let (w, h) = (r.right - r.left, r.bottom - r.top);
    if w <= 0 || h <= 0 {
        return;
    }
    // Put together out of sight, then shown at once.
    let m = CreateCompatibleDC(Some(dc));
    let b = CreateCompatibleBitmap(dc, w, h);
    let old = SelectObject(m, b.into());
    let _ = BitBlt(m, 0, 0, w, h, Some(s.dc), r.left, r.top, SRCCOPY);
    SetViewportOrgEx(m, -r.left, -r.top, None).as_bool();
    if s.colour {
        let (x, y) = (s.at.x - LENS / 2, s.at.y - LENS / 2);
        let g = CreateEllipticRgn(x - r.left, y - r.top, x + LENS - r.left, y + LENS - r.top);
        SelectClipRgn(m, Some(g));
        SetStretchBltMode(m, COLORONCOLOR);
        let d = LENS / DOTS;
        let _ = StretchBlt(m, x, y, LENS, LENS, Some(s.dc), s.at.x - DOTS / 2, s.at.y - DOTS / 2, DOTS, DOTS, SRCCOPY);
        let pen = CreatePen(PS_SOLID, 1, COLORREF(0x909090));
        let was = SelectObject(m, pen.into());
        for i in 1..DOTS {
            let _ = MoveToEx(m, x + i * d, y, None);
            let _ = LineTo(m, x + i * d, y + LENS);
            let _ = MoveToEx(m, x, y + i * d, None);
            let _ = LineTo(m, x + LENS, y + i * d);
        }
        SelectObject(m, was);
        let _ = DeleteObject(pen.into());
        SelectClipRgn(m, None);
        let _ = DeleteObject(g.into());
        let none = SelectObject(m, GetStockObject(NULL_BRUSH));
        for (c, w, e) in [(0xFFFFFF, 5, 2), (0x808080, 1, 0)] {
            let pen = CreatePen(PS_SOLID, w, COLORREF(c));
            let was = SelectObject(m, pen.into());
            let _ = Ellipse(m, x + e, y + e, x + LENS - e, y + LENS - e);
            if w > 1 {
                let k = DOTS / 2 * d;
                let _ = Rectangle(m, x + k - 1, y + k - 1, x + k + d + 2, y + k + d + 2);
            }
            SelectObject(m, was);
            let _ = DeleteObject(pen.into());
        }
        SelectObject(m, none);
    } else if let Some(p) = s.press {
        // The grey the Mac lays over what is being chosen, with a thin edge.
        let q = between(p, s.at);
        let one = CreateCompatibleDC(Some(dc));
        let dot = CreateCompatibleBitmap(dc, 1, 1);
        let was = SelectObject(one, dot.into());
        SetPixel(one, 0, 0, COLORREF(0x808080));
        let _ = AlphaBlend(m, q.left, q.top, q.right - q.left, q.bottom - q.top, one, 0, 0, 1, 1, BLENDFUNCTION { BlendOp: AC_SRC_OVER as u8, SourceConstantAlpha: 70, ..Default::default() });
        SelectObject(one, was);
        let _ = DeleteObject(dot.into());
        let _ = DeleteDC(one);
        let e = CreateSolidBrush(COLORREF(0xF0F0F0));
        FrameRect(m, &q, e);
        let _ = DeleteObject(e.into());
    }
    let _ = SetViewportOrgEx(m, 0, 0, None);
    let _ = BitBlt(dc, r.left, r.top, w, h, Some(m), 0, 0, SRCCOPY);
    SelectObject(m, old);
    let _ = DeleteObject(b.into());
    let _ = DeleteDC(m);
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn a_picture_twice_the_size() {
        let p = twice(Picture { w: 2, h: 1, pixels: vec![0, 0, 0, 255, 200, 200, 200, 255] });
        assert_eq!((p.w, p.h, p.pixels.len()), (4, 2, 32));
        assert_eq!([p.pixels[0], p.pixels[4], p.pixels[8]], [0, 100, 200]);
    }
}
