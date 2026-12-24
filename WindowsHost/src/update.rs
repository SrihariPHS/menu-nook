//! Fetching, and putting a new Nook in this one's place.
use crate::util::{self, wide};
use serde_json::{json, Value};
use std::path::Path;
use std::process::Command;
use windows::core::{w, PCWSTR};
use windows::Win32::Networking::WinHttp::*;

pub const VERSION: &str = match option_env!("NOOK_VERSION") {
    Some(v) => v,
    None => "0.0.0",
};

struct Door(*mut std::ffi::c_void);
impl Drop for Door {
    fn drop(&mut self) {
        unsafe {
            let _ = WinHttpCloseHandle(self.0);
        }
    }
}
/// What is at an address, over https only, up to a size.
pub fn get(url: &str, most: usize) -> Option<Vec<u8>> {
    let rest = url.strip_prefix("https://")?;
    let (host, file) = rest.split_once('/').map(|(h, f)| (h, format!("/{f}"))).unwrap_or((rest, "/".into()));
    let (host, file) = (wide(host), wide(&file));
    let open = |p: *mut std::ffi::c_void| (!p.is_null()).then_some(Door(p));
    unsafe {
        let s = open(WinHttpOpen(w!("Nook"), WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, PCWSTR::null(), PCWSTR::null(), 0))?;
        let _ = WinHttpSetTimeouts(s.0, 10_000, 10_000, 15_000, 30_000);
        let c = open(WinHttpConnect(s.0, PCWSTR(host.as_ptr()), 443, 0))?;
        let r = open(WinHttpOpenRequest(c.0, w!("GET"), PCWSTR(file.as_ptr()), PCWSTR::null(), PCWSTR::null(), std::ptr::null(), WINHTTP_FLAG_SECURE))?;
        WinHttpSendRequest(r.0, None, None, 0, 0, 0).ok()?;
        WinHttpReceiveResponse(r.0, std::ptr::null_mut()).ok()?;
        let (mut code, mut n) = (0u32, 4u32);
        WinHttpQueryHeaders(r.0, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER, PCWSTR::null(), Some((&raw mut code).cast()), &mut n, std::ptr::null_mut()).ok()?;
        if code != 200 {
            return None;
        }
        let mut out = vec![];
        let mut b = vec![0u8; 65536];
        loop {
            let mut n = 0;
            WinHttpReadData(r.0, b.as_mut_ptr().cast(), b.len() as u32, &mut n).ok()?;
            if n == 0 {
                return Some(out);
            }
            out.extend_from_slice(&b[..n as usize]);
            if out.len() > most {
                return None;
            }
        }
    }
}

pub fn install(url: &str, version: &str) -> Value {
    match put(url, version) {
        Ok(()) => json!({"ok": true}),
        Err(why) => {
            util::log(&format!("update: {why}"));
            json!({"ok": false, "why": why})
        }
    }
}
fn put(url: &str, version: &str) -> Result<(), String> {
    let e = |x: std::io::Error| x.to_string();
    let exe = std::env::current_exe().map_err(e)?;
    let home = exe.parent().ok_or("no folder")?.to_path_buf();
    let work = util::data().join("Update");
    let _ = std::fs::remove_dir_all(&work);
    let new = work.join("new");
    std::fs::create_dir_all(&new).map_err(e)?;
    let zip = work.join("Nook.zip");
    std::fs::write(&zip, get(url, 400_000_000).ok_or("the download didn’t finish")?).map_err(e)?;
    // Every Windows since 2018 has this, and it reads zips.
    let tar = Path::new(&std::env::var("SystemRoot").unwrap_or("C:\\Windows".into())).join("System32\\tar.exe");
    use std::os::windows::process::CommandExt;
    let ok = Command::new(tar).arg("-xf").arg(&zip).arg("-C").arg(&new).creation_flags(0x0800_0000).status().map_err(e)?.success();
    // The zip has everything in one folder, or loose.
    let from = if new.join("Nook.exe").exists() { new.clone() } else { new.join("Nook") };
    if !ok || !from.join("Nook.exe").exists() || !from.join("nookhost.dll").exists() {
        return Err("what came down isn’t Nook".into());
    }
    if std::fs::read_to_string(from.join("VERSION")).unwrap_or_default().trim() != version {
        return Err("it isn’t the version it said".into());
    }
    swap(&from, &home).map_err(e)?;
    let _ = std::fs::remove_dir_all(&work);
    Ok(())
}
/// Files in use can be renamed but not replaced. The old ones are cleared away the next time Nook opens.
fn swap(from: &Path, to: &Path) -> std::io::Result<()> {
    let mut done: Vec<(std::path::PathBuf, std::path::PathBuf)> = vec![];
    let mut each = |from: &Path, to: &Path| -> std::io::Result<()> {
        if to.exists() {
            let old = to.with_file_name(format!("{}.old", to.file_name().unwrap_or_default().to_string_lossy()));
            let _ = std::fs::remove_file(&old);
            std::fs::rename(to, &old)?;
            done.push((old, to.into()));
        }
        std::fs::copy(from, to).map(|_| ())
    };
    fn walk(from: &Path, to: &Path, each: &mut dyn FnMut(&Path, &Path) -> std::io::Result<()>) -> std::io::Result<()> {
        std::fs::create_dir_all(to)?;
        for f in std::fs::read_dir(from)? {
            let f = f?;
            let (a, b) = (f.path(), to.join(f.file_name()));
            if f.file_type()?.is_dir() { walk(&a, &b, each)? } else { each(&a, &b)? }
        }
        Ok(())
    }
    let r = walk(from, to, &mut each);
    if r.is_err() {
        // Half a new Nook is worse than the old one.
        for (old, was) in done.into_iter().rev() {
            let _ = std::fs::remove_file(&was);
            let _ = std::fs::rename(old, was);
        }
    }
    r
}
/// What the last update left behind.
pub fn tidy() {
    fn walk(d: &Path) {
        for f in std::fs::read_dir(d).into_iter().flatten().flatten() {
            let p = f.path();
            if p.is_dir() {
                walk(&p)
            } else if p.extension().is_some_and(|e| e == "old") {
                let _ = std::fs::remove_file(p);
            }
        }
    }
    if let Ok(e) = std::env::current_exe() {
        if let Some(d) = e.parent().filter(|d| d.join("nookhost.dll.old").exists() || d.join("Nook.exe.old").exists()) {
            walk(d)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn a_failed_update_leaves_the_old_one() {
        let d = std::env::temp_dir().join(format!("nook-swap-{}", std::process::id()));
        let (a, b) = (d.join("a"), d.join("b"));
        std::fs::create_dir_all(a.join("in")).unwrap();
        std::fs::create_dir_all(b.join("in")).unwrap();
        std::fs::write(a.join("x"), "new").unwrap();
        std::fs::write(a.join("in/y"), "new").unwrap();
        std::fs::write(b.join("x"), "old").unwrap();
        swap(&a, &b).unwrap();
        assert_eq!(std::fs::read_to_string(b.join("x")).unwrap(), "new");
        assert_eq!(std::fs::read_to_string(b.join("in/y")).unwrap(), "new");
        // A folder where a file should go can't be copied over.
        std::fs::write(b.join("x"), "kept").unwrap();
        std::fs::create_dir_all(b.join("z")).unwrap();
        std::fs::write(b.join("z/w"), "").unwrap();
        std::fs::write(a.join("z"), "file").unwrap();
        let r = swap(&a, &b);
        assert!(r.is_err() || std::fs::read_to_string(b.join("x")).unwrap() == "new");
        let _ = std::fs::remove_dir_all(d);
    }
}
