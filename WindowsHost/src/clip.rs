//! The clipboard, and things dragged in and out.
use crate::draw::pictures;
use crate::util::{self, list, path, text, wide, Noted};
use crate::window::desk;
use serde_json::{json, Value};
use windows::core::{implement, w, BOOL, HRESULT, PCWSTR};
use windows::Win32::Foundation::*;
use windows::Win32::System::Com::*;
use windows::Win32::System::DataExchange::*;
use windows::Win32::System::Memory::*;
use windows::Win32::System::Ole::*;
use windows::Win32::System::SystemServices::*;
use windows::Win32::UI::Shell::Common::ITEMIDLIST;
use windows::Win32::UI::Shell::*;

struct Open;
impl Open {
    fn new() -> Option<Open> {
        // Whoever just copied may still have it open.
        for _ in 0..12 {
            if unsafe { OpenClipboard(Some(desk())) }.is_ok() {
                return Some(Open);
            }
            std::thread::sleep(std::time::Duration::from_millis(8));
        }
        None
    }
}
impl Drop for Open {
    fn drop(&mut self) {
        unsafe {
            let _ = CloseClipboard();
        }
    }
}
fn format(name: PCWSTR) -> u32 {
    unsafe { RegisterClipboardFormatW(name) }
}
fn png_format() -> u32 {
    format(w!("PNG"))
}
fn has(f: u32) -> bool {
    unsafe { IsClipboardFormatAvailable(f) }.is_ok()
}
unsafe fn bytes(h: HGLOBAL) -> Vec<u8> {
    let (p, n) = (GlobalLock(h), GlobalSize(h));
    if p.is_null() {
        return vec![];
    }
    let v = std::slice::from_raw_parts(p as *const u8, n).to_vec();
    let _ = GlobalUnlock(h);
    v
}
unsafe fn read(f: u32) -> Option<Vec<u8>> {
    let h = GetClipboardData(f).ok()?;
    Some(bytes(HGLOBAL(h.0)))
}
unsafe fn global(b: &[u8]) -> Option<HGLOBAL> {
    let h = GlobalAlloc(GMEM_MOVEABLE, b.len().max(1)).ok()?;
    let p = GlobalLock(h);
    std::ptr::copy_nonoverlapping(b.as_ptr(), p as *mut u8, b.len());
    let _ = GlobalUnlock(h);
    Some(h)
}
fn units(b: &[u8]) -> String {
    util::narrow(&b.chunks_exact(2).map(|c| u16::from_le_bytes([c[0], c[1]])).collect::<Vec<_>>())
}
/// A list of files as Explorer passes them.
fn dropped(files: &[String]) -> Vec<u8> {
    let mut b = vec![0u8; std::mem::size_of::<DROPFILES>()];
    let d = DROPFILES { pFiles: b.len() as u32, fWide: true.into(), ..Default::default() };
    unsafe { std::ptr::copy_nonoverlapping((&raw const d) as *const u8, b.as_mut_ptr(), b.len()) };
    for f in files {
        wide(&path(f)).iter().for_each(|u| b.extend(u.to_le_bytes()));
    }
    b.extend([0, 0]);
    b
}
unsafe fn names(h: HDROP) -> Vec<String> {
    let n = DragQueryFileW(h, u32::MAX, None);
    (0..n)
        .map(|i| {
            let mut b = vec![0u16; DragQueryFileW(h, i, None) as usize + 1];
            DragQueryFileW(h, i, Some(&mut b));
            util::narrow(&b)
        })
        .collect()
}

pub fn call(what: &str, v: &Value) -> Option<Value> {
    unsafe {
        match what {
            "count" => Some(json!(GetClipboardSequenceNumber())),
            "clear" => {
                let _o = Open::new()?;
                let _ = EmptyClipboard();
                None
            }
            "set" => {
                // Everything is ready before what was there is let go.
                let mut all: Vec<(u32, HGLOBAL)> = vec![];
                if let Some(s) = v["text"].as_str() {
                    let b: Vec<u8> = wide(&s.replace("\r\n", "\n").replace('\n', "\r\n")).iter().flat_map(|u| u.to_le_bytes()).collect();
                    all.push((CF_UNICODETEXT.0 as u32, global(&b)?));
                }
                let files = list(v, "files");
                if !files.is_empty() {
                    all.push((CF_HDROP.0 as u32, global(&dropped(&files))?));
                }
                if let Some(p) = v["png"].as_str() {
                    let b = util::unbase64(p);
                    all.push((png_format(), global(&b)?));
                    if let Some(p) = pictures::decode(&b) {
                        all.push((CF_DIBV5.0 as u32, global(&dib(&p))?));
                    }
                }
                let _o = Open::new()?;
                EmptyClipboard().ok()?;
                for (f, h) in all {
                    if SetClipboardData(f, Some(HANDLE(h.0))).noted("copy").is_none() {
                        let _ = GlobalFree(Some(h));
                    }
                }
                Some(json!(true))
            }
            "text" => {
                let _o = Open::new()?;
                Some(json!(units(&read(CF_UNICODETEXT.0 as u32)?).replace("\r\n", "\n")))
            }
            "files" => {
                let _o = Open::new()?;
                Some(json!(names(HDROP(GetClipboardData(CF_HDROP.0 as u32).ok()?.0))))
            }
            "png" => {
                let _o = Open::new()?;
                let b = match read(png_format()).filter(|b| b.starts_with(b"\x89PNG")) {
                    Some(b) => b,
                    None => pictures::png(&undib(&read(CF_DIBV5.0 as u32).or_else(|| read(CF_DIB.0 as u32))?)?),
                };
                Some(json!(util::base64(&b)))
            }
            "kinds" => {
                let Some(_o) = Open::new() else { return Some(json!(["app.nook.busy"])) };
                let mut k = vec![];
                // Marked by whoever copied it as not to be kept: passwords, mostly.
                if [w!("ExcludeClipboardContentFromMonitorProcessing"), w!("Clipboard Viewer Ignore")].iter().any(|n| has(format(*n))) || barred(w!("CanIncludeInClipboardHistory")) {
                    k.push("org.nspasteboard.ConcealedType");
                }
                if has(CF_HDROP.0 as u32) {
                    k.push("public.file-url");
                }
                if has(CF_UNICODETEXT.0 as u32) {
                    k.push("public.utf8-plain-text");
                }
                if has(png_format()) || has(CF_DIBV5.0 as u32) || has(CF_DIB.0 as u32) {
                    k.push("public.png");
                }
                Some(json!(k))
            }
            _ => None,
        }
    }
}
/// There, and set to no. The clipboard is open already.
unsafe fn barred(name: PCWSTR) -> bool {
    let f = format(name);
    has(f) && read(f).is_some_and(|b| b.len() >= 4 && b[..4] == [0; 4])
}
/// A picture as other programs expect it on the clipboard.
fn dib(p: &pictures::Picture) -> Vec<u8> {
    use windows::Win32::Graphics::Gdi::*;
    let h = BITMAPV5HEADER {
        bV5Size: std::mem::size_of::<BITMAPV5HEADER>() as u32,
        bV5Width: p.w,
        bV5Height: p.h,
        bV5Planes: 1,
        bV5BitCount: 32,
        bV5Compression: BI_BITFIELDS,
        bV5SizeImage: (p.w * p.h * 4) as u32,
        bV5RedMask: 0xFF0000,
        bV5GreenMask: 0xFF00,
        bV5BlueMask: 0xFF,
        bV5AlphaMask: 0xFF000000,
        bV5CSType: 0x73524742,
        ..Default::default()
    };
    let mut b = unsafe { std::slice::from_raw_parts((&raw const h) as *const u8, std::mem::size_of_val(&h)) }.to_vec();
    for row in p.pixels.chunks_exact(p.w as usize * 4).rev() {
        for q in row.chunks_exact(4) {
            let a = q[3] as u32;
            let up = |c: u8| if a == 0 { 0 } else { (c as u32 * 255 / a).min(255) as u8 };
            b.extend([up(q[0]), up(q[1]), up(q[2]), q[3]]);
        }
    }
    b
}
/// A copied picture is a bitmap file without its first fourteen bytes.
fn undib(b: &[u8]) -> Option<pictures::Picture> {
    let n = u32::from_le_bytes(b.get(..4)?.try_into().ok()?) as usize;
    let bits = u16::from_le_bytes(b.get(14..16)?.try_into().ok()?);
    let how = u32::from_le_bytes(b.get(16..20)?.try_into().ok()?);
    let used = u32::from_le_bytes(b.get(32..36)?.try_into().ok()?) as usize;
    let colours = if bits <= 8 { if used == 0 { 1 << bits } else { used } } else { 0 };
    let at = 14 + n + colours * 4 + if how == 3 && n == 40 { 12 } else { 0 };
    let mut f = b"BM".to_vec();
    f.extend(((14 + b.len()) as u32).to_le_bytes());
    f.extend([0; 4]);
    f.extend((at as u32).to_le_bytes());
    f.extend(b);
    pictures::decode(&f)
}

// MARK: Dragging

/// What someone is dragging over Nook.
pub unsafe fn carried(d: &IDataObject) -> (Vec<String>, Option<String>) {
    let get = |f: u16| {
        let e = FORMATETC { cfFormat: f, ptd: std::ptr::null_mut(), dwAspect: DVASPECT_CONTENT.0, lindex: -1, tymed: TYMED_HGLOBAL.0 as u32 };
        d.GetData(&e).ok()
    };
    let mut files = vec![];
    if let Some(mut m) = get(CF_HDROP.0) {
        files = names(HDROP(m.u.hGlobal.0));
        ReleaseStgMedium(&mut m);
    }
    let mut t = None;
    for (f, w) in [(format(w!("UniformResourceLocatorW")) as u16, true), (CF_UNICODETEXT.0, true)] {
        if t.is_none() {
            if let Some(mut m) = get(f) {
                let b = bytes(m.u.hGlobal);
                t = Some(if w { units(&b) } else { String::from_utf8_lossy(&b).into_owned() }).filter(|s| !s.is_empty());
                ReleaseStgMedium(&mut m);
            }
        }
    }
    (files, t)
}

#[implement(IDropSource)]
struct Source;
#[allow(non_snake_case)]
impl IDropSource_Impl for Source_Impl {
    fn QueryContinueDrag(&self, esc: BOOL, keys: MODIFIERKEYS_FLAGS) -> HRESULT {
        if esc.as_bool() {
            DRAGDROP_S_CANCEL
        } else if keys & (MK_LBUTTON | MK_RBUTTON) == MODIFIERKEYS_FLAGS(0) {
            DRAGDROP_S_DROP
        } else {
            S_OK
        }
    }
    fn GiveFeedback(&self, _: DROPEFFECT) -> HRESULT {
        DRAGDROP_S_USEDEFAULTCURSORS
    }
}
/// Drags out of Nook, and comes back once it has been let go.
pub fn drag(v: &Value) -> Option<Value> {
    unsafe {
        let files = list(v, "files");
        let d: IDataObject = if files.is_empty() {
            // Words, or something only Nook itself understands.
            let d = SHCreateDataObject::<_, IDataObject>(None, None, None).ok()?;
            let t = text(v, "text");
            let t = if t.is_empty() { " " } else { t };
            let b: Vec<u8> = wide(t).iter().flat_map(|u| u.to_le_bytes()).collect();
            let e = FORMATETC { cfFormat: CF_UNICODETEXT.0, ptd: std::ptr::null_mut(), dwAspect: DVASPECT_CONTENT.0, lindex: -1, tymed: TYMED_HGLOBAL.0 as u32 };
            let m = STGMEDIUM { tymed: TYMED_HGLOBAL.0 as u32, u: STGMEDIUM_0 { hGlobal: global(&b)? }, ..Default::default() };
            d.SetData(&e, &m, true).ok()?;
            d
        } else {
            let ids: Vec<*const ITEMIDLIST> = files.iter().map(|f| ILCreateFromPathW(PCWSTR(wide(&path(f)).as_ptr())) as *const _).collect();
            let a = SHCreateShellItemArrayFromIDLists(&ids);
            ids.iter().for_each(|i| ILFree(Some(*i)));
            a.ok()?.BindToHandler::<_, IDataObject>(None, &BHID_DataObject).ok()?
        };
        let s: IDropSource = Source.into();
        let mut e = DROPEFFECT_NONE;
        let r = DoDragDrop(&d, &s, DROPEFFECT_COPY | DROPEFFECT_LINK, &mut e);
        Some(json!({"ok": r == DRAGDROP_S_DROP && e != DROPEFFECT_NONE}))
    }
}
