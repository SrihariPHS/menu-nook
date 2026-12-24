//! Files: their pictures, showing them in Explorer, the Recycle Bin, and folders to keep an eye on.
use crate::draw::pictures;
use crate::util::{self, int, list, num, path, text, wide, Noted};
use crate::{answer, apps, post, window};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::sync::atomic::{AtomicU8, AtomicUsize, Ordering::*};
use std::sync::mpsc::channel;
use std::sync::{Arc, Mutex};
use std::time::Duration;
use windows::core::{Interface, HSTRING, PCWSTR};
use windows::ApplicationModel::DataTransfer::{DataRequestedEventArgs, DataTransferManager};
use windows::Foundation::TypedEventHandler;
use windows::Storage::{IStorageItem, StorageFile};
use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Imaging::*;
use windows::Win32::Storage::FileSystem::*;
use windows::Win32::System::Com::*;
use windows::Win32::System::Threading::*;
use windows::Win32::UI::Shell::*;
use windows::Win32::UI::WindowsAndMessaging::GetForegroundWindow;

pub fn call(kind: &str, rest: &str, v: &Value) -> Option<Value> {
    match (kind, rest) {
        ("file", "icon") => {
            let (f, side) = (apps::shell(text(v, "file")), num(v, "side").max(16.) as i32);
            icon(text(v, "file").into(), move || unsafe { picture(&f, side, true) }).map(|id| json!({"picture": id}))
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

/// Icons come from Explorer's part of Windows, which usually has them at once and sometimes takes seconds, or for ever. So each is
/// fetched on a thread of its own. A quick one is here straight away; a slow one gets a number now, and Nook hears when it is here.
fn icon(file: String, fetch: impl FnOnce() -> Option<pictures::Picture> + Send + 'static) -> Option<i64> {
    static LATE: AtomicUsize = AtomicUsize::new(0);
    const FETCHING: u8 = 0;
    const HERE: u8 = 1;
    const NONE: u8 = 2;
    const WAITED: u8 = 3;
    let (id, how, (tx, rx)) = (pictures::promise(), Arc::new(AtomicU8::new(FETCHING)), channel::<()>());
    let theirs = how.clone();
    std::thread::spawn(move || {
        let p = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| unsafe {
            let began = CoInitializeEx(None, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE).is_ok();
            let p = fetch();
            pictures::done();
            if began {
                CoUninitialize();
            }
            p
        }))
        .unwrap_or(None);
        let ok = p.is_some();
        pictures::arrived(id, p);
        if theirs.swap(if ok { HERE } else { NONE }, AcqRel) == WAITED {
            LATE.fetch_sub(1, AcqRel);
            post("icon", json!({"file": file, "ok": ok}));
        }
        let _ = tx.send(());
    });
    // With one already late, the rest aren't waited for either: a page of them would add up.
    if LATE.load(Acquire) == 0 {
        let _ = rx.recv_timeout(Duration::from_millis(80));
    }
    LATE.fetch_add(1, AcqRel);
    let was = how.compare_exchange(FETCHING, WAITED, AcqRel, Acquire).unwrap_or_else(|now| {
        LATE.fetch_sub(1, AcqRel);
        now
    });
    (was != NONE).then_some(id)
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
/// Windows' own sharing: nearby computers and phones, mail, and whatever else is set up.
fn share(files: &[String]) {
    if unsafe { sheet(files) }.noted("sharing").is_none() {
        if let Some(f) = files.first() {
            let _ = call("file", "reveal", &json!({"file": f}));
        }
    }
}
unsafe fn sheet(files: &[String]) -> windows::core::Result<()> {
    let front = GetForegroundWindow();
    let on = if window::ours(front) { front } else { window::all().iter().find(|w| w.visible.get()).map(|w| w.hwnd).ok_or(E_FAIL)? };
    let door = windows::core::factory::<DataTransferManager, IDataTransferManagerInterop>()?;
    let m: DataTransferManager = door.GetForWindow(on)?;
    thread_local! { static WAS: std::cell::Cell<Option<(DataTransferManager, i64)>> = const { std::cell::Cell::new(None) }; }
    if let Some((m, t)) = WAS.take() {
        let _ = m.RemoveDataRequested(t);
    }
    let files: Vec<String> = files.iter().map(|f| path(f)).collect();
    let t = m.DataRequested(&TypedEventHandler::<DataTransferManager, DataRequestedEventArgs>::new(move |_, a| {
        let Some(a) = a.as_ref() else { return Ok(()) };
        let r = a.Request()?;
        let (d, wait) = (r.Data()?, r.GetDeferral()?);
        let title = match files.as_slice() {
            [f] => f.rsplit('\\').next().unwrap_or("File").to_string(),
            l => format!("{} files", l.len()),
        };
        d.Properties()?.SetTitle(&HSTRING::from(title))?;
        let files = files.clone();
        std::thread::spawn(move || {
            let l: Vec<Option<IStorageItem>> = files.iter().filter_map(|f| StorageFile::GetFileFromPathAsync(&HSTRING::from(f)).and_then(|a| a.join()).and_then(|f| f.cast()).noted("sharing").map(Some)).collect();
            let _ = d.SetStorageItemsReadOnly(&windows_collections::IIterable::from(l)).noted("sharing");
            let _ = wait.Complete();
        });
        Ok(())
    }))?;
    WAS.set(Some((m, t)));
    door.ShowShareUIForWindow(on)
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

#[cfg(test)]
mod tests {
    use super::*;
    fn dot() -> Option<pictures::Picture> {
        Some(pictures::Picture { w: 1, h: 1, pixels: vec![255; 4] })
    }
    #[test]
    fn a_slow_icon_is_never_waited_for() {
        let here = |id| pictures::with(id, |p| p.w).is_some();
        let slow = || {
            std::thread::sleep(Duration::from_millis(600));
            dot()
        };
        assert!(here(icon("quick".into(), dot).unwrap()));
        assert!(icon("none".into(), || None).is_none());
        let began = std::time::Instant::now();
        let (late, unwanted) = (icon("late".into(), slow).unwrap(), icon("unwanted".into(), slow).unwrap());
        assert!(began.elapsed() < Duration::from_millis(400) && !here(late));
        pictures::drop(unwanted);
        std::thread::sleep(Duration::from_millis(1200));
        assert!(here(late) && !here(unwanted));
        // Quick ones are waited for again.
        assert!(here(icon("quick again".into(), dot).unwrap()));
    }
}
