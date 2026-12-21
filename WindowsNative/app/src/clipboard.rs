use windows::{
    core::w,
    Win32::{
        Foundation::*,
        System::{DataExchange::*, Memory::*},
    },
};
struct Session;
impl Drop for Session {
    fn drop(&mut self) {
        unsafe {
            let _ = CloseClipboard();
        }
    }
}
const TEXT: u32 = 13;
pub fn read(h: HWND, history: bool) -> Option<String> {
    unsafe {
        OpenClipboard(Some(h)).ok()?;
        let _session = Session;
        if history
            && [
                w!("ExcludeClipboardContentFromMonitorProcessing"),
                w!("CanIncludeInClipboardHistory"),
                w!("Clipboard Viewer Ignore"),
                w!("CanUploadToCloudClipboard"),
            ]
            .iter()
            .any(|name| IsClipboardFormatAvailable(RegisterClipboardFormatW(*name)).is_ok())
        {
            return None;
        }
        let mem = HGLOBAL(GetClipboardData(TEXT).ok()?.0);
        let len = GlobalSize(mem) / 2;
        if len == 0 || len > 65536 {
            return None;
        }
        let ptr = GlobalLock(mem) as *const u16;
        if ptr.is_null() {
            return None;
        }
        let s = crate::win::from_wide(std::slice::from_raw_parts(ptr, len));
        let _ = GlobalUnlock(mem);
        Some(s)
    }
}
pub fn copy(h: HWND, s: &str) -> windows::core::Result<()> {
    unsafe {
        OpenClipboard(Some(h))?;
        let _session = Session;
        let bytes = crate::win::wide(s);
        let mem = GlobalAlloc(GMEM_MOVEABLE, bytes.len() * 2)?;
        let ptr = GlobalLock(mem) as *mut u16;
        if ptr.is_null() {
            let err = windows::core::Error::from_thread();
            let _ = GlobalFree(Some(mem));
            return Err(err);
        }
        std::ptr::copy_nonoverlapping(bytes.as_ptr(), ptr, bytes.len());
        let _ = GlobalUnlock(mem);
        if let Err(e) = EmptyClipboard().and_then(|_| SetClipboardData(TEXT, Some(HANDLE(mem.0)))) {
            let _ = GlobalFree(Some(mem));
            return Err(e);
        }
        Ok(())
    }
}
