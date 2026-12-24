//! The line to Flick. It opens a pipe for Nook; only Flick itself, run by the same person, is listened to.
use crate::post;
use crate::util::{self, Noted};
use serde_json::{json, Value};
use std::sync::{Arc, Mutex};
use windows::core::{PCWSTR, PWSTR};
use windows::Win32::Foundation::*;
use windows::Win32::Security::Authorization::ConvertSidToStringSidW;
use windows::Win32::Security::*;
use windows::Win32::Storage::FileSystem::*;
use windows::Win32::System::Pipes::GetNamedPipeServerProcessId;
use windows::Win32::System::Threading::*;
use windows::Win32::System::IO::*;

pub struct Owned(pub HANDLE);
unsafe impl Send for Owned {}
unsafe impl Sync for Owned {}
impl Drop for Owned {
    fn drop(&mut self) {
        unsafe {
            let _ = CloseHandle(self.0);
        }
    }
}
static LINE: Mutex<Option<Arc<Owned>>> = Mutex::new(None);

pub unsafe fn user(process: HANDLE) -> Option<String> {
    let mut t = HANDLE::default();
    OpenProcessToken(process, TOKEN_QUERY, &mut t).ok()?;
    let t = Owned(t);
    let mut n = 0;
    let _ = GetTokenInformation(t.0, TokenUser, None, 0, &mut n);
    let mut b = vec![0usize; (n as usize).div_ceil(std::mem::size_of::<usize>())];
    GetTokenInformation(t.0, TokenUser, Some(b.as_mut_ptr().cast()), n, &mut n).ok()?;
    let mut s = PWSTR::null();
    ConvertSidToStringSidW((*b.as_ptr().cast::<TOKEN_USER>()).User.Sid, &mut s).ok()?;
    let out = s.to_string().ok();
    let _ = LocalFree(Some(HLOCAL(s.0.cast())));
    out
}
unsafe fn trusted(pipe: HANDLE, me: &str) -> bool {
    let mut pid = 0;
    if GetNamedPipeServerProcessId(pipe, &mut pid).is_err() {
        return false;
    }
    let Ok(p) = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid) else { return false };
    let p = Owned(p);
    user(p.0).as_deref() == Some(me) && crate::apps::exe(pid).is_some_and(|e| e.rsplit('\\').next().is_some_and(|n| n.eq_ignore_ascii_case("Flick.exe")))
}
/// Reads or writes, waiting for it.
unsafe fn wait(h: HANDLE, o: &mut OVERLAPPED, r: windows::core::Result<()>) -> Option<u32> {
    if let Err(e) = r {
        if e.code() != ERROR_IO_PENDING.to_hresult() {
            return None;
        }
    }
    let mut n = 0;
    GetOverlappedResult(h, o, &mut n, true).ok().map(|_| n)
}
unsafe fn overlapped() -> Option<(OVERLAPPED, Owned)> {
    let e = Owned(CreateEventW(None, true, false, PCWSTR::null()).ok()?);
    Some((OVERLAPPED { hEvent: e.0, ..Default::default() }, e))
}

pub fn call(what: &str, v: &Value) -> Option<Value> {
    match what {
        "join" => Some(json!({"ok": join().is_some()})),
        "send" => {
            let l = LINE.lock().unwrap().clone()?;
            let mut b = v["line"].to_string().into_bytes();
            b.push(b'\n');
            unsafe {
                let (mut o, _e) = overlapped()?;
                let r = WriteFile(l.0, Some(&b), None, Some(&mut o));
                // Two seconds, then it is taken to have gone.
                if r.is_err() && WaitForSingleObject(o.hEvent, 2000) != WAIT_OBJECT_0 {
                    let _ = CancelIoEx(l.0, Some(&o));
                }
                if wait(l.0, &mut o, r) != Some(b.len() as u32) {
                    leave();
                }
            }
            None
        }
        _ => {
            leave();
            None
        }
    }
}
fn leave() {
    if let Some(l) = LINE.lock().unwrap().take() {
        unsafe {
            let _ = CancelIoEx(l.0, None);
        }
    }
}
fn join() -> Option<()> {
    leave();
    unsafe {
        let me = user(GetCurrentProcess())?;
        let name = std::env::var("FLICK_NOOK_PIPE").ok().filter(|n| n.starts_with(r"\\.\pipe\Flick.Nook.")).unwrap_or_else(|| format!(r"\\.\pipe\Flick.Nook.v1.{me}"));
        let w = util::wide(&name);
        // Flick may look at who is calling, and nothing more.
        let h = CreateFileW(PCWSTR(w.as_ptr()), (FILE_GENERIC_READ | FILE_GENERIC_WRITE).0, FILE_SHARE_NONE, None, OPEN_EXISTING, FILE_FLAG_OVERLAPPED | SECURITY_SQOS_PRESENT | SECURITY_IDENTIFICATION, None).noted("flick")?;
        let l = Arc::new(Owned(h));
        if !trusted(l.0, &me) {
            util::log("flick: someone else is at the other end");
            return None;
        }
        *LINE.lock().unwrap() = Some(l.clone());
        std::thread::spawn(move || {
            let mut line = vec![];
            let mut b = vec![0u8; 65536];
            'all: while let Some((mut o, _e)) = overlapped() {
                let r = ReadFile(l.0, Some(&mut b), None, Some(&mut o));
                let Some(n) = wait(l.0, &mut o, r).filter(|n| *n > 0) else { break };
                for &c in &b[..n as usize] {
                    if c != b'\n' {
                        line.push(c);
                        if line.len() > 1_000_000 {
                            break 'all;
                        }
                        continue;
                    }
                    if let Ok(v) = serde_json::from_slice::<Value>(&line) {
                        post("flick", json!({"line": v}));
                    }
                    line.clear();
                }
            }
            // Only if it went by itself: when Nook hung up there is nobody to tell.
            let mut now = LINE.lock().unwrap();
            if now.as_ref().is_some_and(|n| Arc::ptr_eq(n, &l)) {
                *now = None;
                post("flick", json!({}));
            }
        });
        Some(())
    }
}
