//! Files: their pictures, showing them in Explorer, the Recycle Bin, and folders to keep an eye on.
use crate::draw::pictures;
use crate::util::{self, int, list, num, path, text, wide, Noted};
use crate::{answer, apps, post};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::sync::Mutex;
use windows::core::{HSTRING, PCWSTR};
use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Imaging::*;
use windows::Win32::Storage::FileSystem::*;
use windows::Win32::System::Com::*;
use windows::Win32::System::Threading::*;
use windows::Win32::UI::Shell::*;

pub fn call(kind: &str, rest: &str, v: &Value) -> Option<Value> {
    match (kind, rest) {
        ("file", "icon") => {
            let p = unsafe { picture(&apps::shell(text(v, "file")), num(v, "side").max(16.) as i32, true) }?;
            Some(json!({"picture": pictures::keep(p)}))
        }
        ("file", "picture") => {
            let (ask, f, side) = (v["ask"].as_i64()?, apps::shell(text(v, "file")), (num(v, "side") * 2.).max(32.) as i32);
            std::thread::spawn(move || {
                let p = unsafe { picture(&f, side, false) };
                answer(ask, p.map(|p| json!(util::base64(&pictures::png(&p)))).unwrap_or(Value::Null));
            });
            None
        }
        ("file", "reveal") => {
            let f = path(text(v, "file"));
            unsafe {
                let id = ILCreateFromPathW(PCWSTR(wide(&f).as_ptr()));
                if !id.is_null() {
                    let _ = SHOpenFolderAndSelectItems(id, None, 0);
                    ILFree(Some(id));
                }
            }
            None
        }
        ("file", "bin") => {
            let l: Vec<String> = list(v, "files").iter().map(|f| path(f)).collect();
            unsafe {
                let o: IFileOperation = CoCreateInstance(&FileOperation, None, CLSCTX_ALL).ok()?;
                o.SetOperationFlags(FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_NOERRORUI | FOF_SILENT).ok()?;
                for f in l {
                    if let Ok(i) = SHCreateItemFromParsingName::<_, _, IShellItem>(&HSTRING::from(f), None) {
                        let _ = o.DeleteItem(&i, None);
                    }
                }
                let _ = o.PerformOperations().noted("bin");
            }
            None
        }
        ("file", "share") => {
            share(&list(v, "files"));
            None
        }
        ("folder", "watch") => {
            watch(int(v, "id"), path(text(v, "path")));
            None
        }
        ("folder", _) => {
            if let Some(h) = WATCHED.lock().unwrap().as_mut().and_then(|w| w.remove(&int(v, "id"))) {
                unsafe {
                    let _ = SetEvent(HANDLE(h as _));
                }
            }
            None
        }
        // Windows' own viewer for that kind of file.
        ("look", "show") => {
            apps::go(&path(text(v, "file")));
            None
        }
        _ => None,
    }
}

/// A file's icon, or what is in it if Explorer knows how to show that.
unsafe fn picture(f: &str, side: i32, icon: bool) -> Option<pictures::Picture> {
    let i: IShellItemImageFactory = SHCreateItemFromParsingName(&HSTRING::from(f), None).ok()?;
    let how = if icon { SIIGBF_ICONONLY | SIIGBF_BIGGERSIZEOK } else { SIIGBF_BIGGERSIZEOK };
    let b = i.GetImage(SIZE { cx: side, cy: side }, how).ok()?;
    let w = pictures::wic()?;
    let s = w.CreateBitmapFromHBITMAP(b, Default::default(), WICBitmapUsePremultipliedAlpha);
    let _ = windows::Win32::Graphics::Gdi::DeleteObject(b.into());
    let s: IWICBitmapSource = windows::core::Interface::cast(&s.ok()?).ok()?;
    let mut p = pictures::from(&w, &s, 1024)?;
    // Thumbnails have no see-through part, and say so by leaving it empty.
    if p.pixels.iter().skip(3).step_by(4).all(|a| *a == 0) {
        p.pixels.iter_mut().skip(3).step_by(4).for_each(|a| *a = 255);
    }
    Some(p)
}
/// The share sheet needs a Store app's papers, so this is what Explorer's “Send to” does for an email.
fn share(files: &[String]) {
    if let Some(f) = files.first() {
        let _ = call("file", "reveal", &json!({"file": f}));
    }
}

static WATCHED: Mutex<Option<HashMap<i64, isize>>> = Mutex::new(None);
fn watch(id: i64, folder: String) {
    unsafe {
        let Ok(stop) = CreateEventW(None, true, false, PCWSTR::null()) else { return };
        WATCHED.lock().unwrap().get_or_insert_default().insert(id, stop.0 as isize);
        let stop = stop.0 as isize;
        std::thread::spawn(move || {
            let stop = HANDLE(stop as _);
            let f = wide(&folder);
            if let Ok(h) = FindFirstChangeNotificationW(PCWSTR(f.as_ptr()), false, FILE_NOTIFY_CHANGE_FILE_NAME | FILE_NOTIFY_CHANGE_DIR_NAME) {
                while WaitForMultipleObjects(&[stop, h], false, INFINITE) == WAIT_EVENT(1) {
                    post("folder", json!({"id": id}));
                    // A flurry counts once.
                    Sleep(300);
                    if FindNextChangeNotification(h).is_err() {
                        break;
                    }
                }
                let _ = FindCloseChangeNotification(h);
            }
            let _ = CloseHandle(stop);
        });
    }
}
