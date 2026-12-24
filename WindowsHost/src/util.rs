//! Small things everything else leans on.
use serde_json::Value;
use std::path::PathBuf;
use windows::core::{PCWSTR, PWSTR};
use windows::Win32::Foundation::*;
use windows::Win32::System::Registry::*;

pub fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain([0]).collect()
}
pub fn narrow(w: &[u16]) -> String {
    String::from_utf16_lossy(&w[..w.iter().position(|&c| c == 0).unwrap_or(w.len())])
}
/// Takes a string the shell made, and gives its memory back.
pub unsafe fn taken(p: PWSTR) -> String {
    if p.is_null() {
        return String::new();
    }
    let s = p.to_string().unwrap_or_default();
    windows::Win32::System::Com::CoTaskMemFree(Some(p.0.cast()));
    s
}
pub fn num(v: &Value, k: &str) -> f64 {
    v[k].as_f64().unwrap_or(0.)
}
pub fn int(v: &Value, k: &str) -> i64 {
    v[k].as_i64().or_else(|| v[k].as_f64().map(|f| f as i64)).unwrap_or(0)
}
pub fn text<'a>(v: &'a Value, k: &str) -> &'a str {
    v[k].as_str().unwrap_or("")
}
pub fn yes(v: &Value, k: &str) -> bool {
    v[k].as_bool().unwrap_or_else(|| v[k].as_i64().unwrap_or(0) != 0)
}
pub fn list(v: &Value, k: &str) -> Vec<String> {
    v[k].as_array().map(|a| a.iter().filter_map(|x| x.as_str().map(str::to_owned)).collect()).unwrap_or_default()
}
/// Paths as Windows writes them. Swift's come with forward slashes, sometimes with one before the drive.
pub fn path(s: &str) -> String {
    let s = s.replace('/', "\\");
    match s.as_bytes() {
        [b'\\', d, b':', ..] if d.is_ascii_alphabetic() => s[1..].into(),
        _ => s,
    }
}
/// `NOOK_DATA` moves everything, for tests that mustn't touch anyone's own.
pub fn data() -> PathBuf {
    let d = std::env::var_os("NOOK_DATA").map(PathBuf::from).unwrap_or_else(|| PathBuf::from(std::env::var_os("LOCALAPPDATA").unwrap_or_else(|| ".".into())).join("Nook"));
    let _ = std::fs::create_dir_all(&d);
    d
}
/// What went wrong, for whoever looks into it. Never what anyone typed or copied.
pub fn log(s: &str) {
    use std::io::Write;
    let f = data().join("host.log");
    if std::fs::metadata(&f).is_ok_and(|m| m.len() > 200_000) {
        let _ = std::fs::remove_file(&f);
    }
    if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(f) {
        let _ = writeln!(f, "{s}");
    }
    if std::env::var_os("NOOK_LOG").is_some() {
        eprintln!("{s}");
    }
}
static DOING: std::sync::Mutex<String> = std::sync::Mutex::new(String::new());
/// What Nook is asking Windows for right now. Only kept while being checked.
pub fn doing(what: &str) {
    if watched() {
        *DOING.lock().unwrap() = what.into();
    }
}
pub fn now_doing() -> String {
    DOING.lock().unwrap().clone()
}
pub fn watched() -> bool {
    static W: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    *W.get_or_init(|| std::env::var_os("NOOK_LOG").is_some())
}
/// Only while being checked: says so when Nook stops answering, and what it was waiting for.
pub fn watch() {
    use windows::Win32::UI::WindowsAndMessaging::*;
    if !watched() {
        return;
    }
    std::thread::spawn(|| loop {
        std::thread::sleep(std::time::Duration::from_secs(2));
        let (began, mut r) = (std::time::Instant::now(), 0);
        while unsafe { SendMessageTimeoutW(crate::window::desk(), WM_NULL, WPARAM(0), LPARAM(0), SMTO_NORMAL, 3000, Some(&mut r)) }.0 == 0 {
            let at = DOING.lock().unwrap().clone();
            log(&format!("Nook hasn't answered for {} s, in {}", began.elapsed().as_secs(), if at.is_empty() { "its own code" } else { &at }));
            if began.elapsed().as_secs() > 60 {
                return;
            }
        }
    });
}
/// Notes a failure, once it matters what it was.
pub trait Noted<T> {
    fn noted(self, what: &str) -> Option<T>;
}
impl<T> Noted<T> for windows::core::Result<T> {
    fn noted(self, what: &str) -> Option<T> {
        self.map_err(|e| log(&format!("{what}: {e}"))).ok()
    }
}

pub const ALPHABET: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
pub fn base64(b: &[u8]) -> String {
    let mut s = String::with_capacity(b.len().div_ceil(3) * 4);
    for c in b.chunks(3) {
        let n = (c[0] as u32) << 16 | (*c.get(1).unwrap_or(&0) as u32) << 8 | *c.get(2).unwrap_or(&0) as u32;
        for i in 0..4 {
            s.push(if i <= c.len() { ALPHABET[(n >> (18 - 6 * i) & 63) as usize] as char } else { '=' });
        }
    }
    s
}
pub fn unbase64(s: &str) -> Vec<u8> {
    let (mut out, mut n, mut bits) = (Vec::with_capacity(s.len() / 4 * 3), 0u32, 0);
    for c in s.bytes() {
        let Some(v) = ALPHABET.iter().position(|&a| a == c) else { continue };
        n = n << 6 | v as u32;
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            out.push((n >> bits) as u8);
        }
    }
    out
}

pub fn reg_text(root: HKEY, key: &str, value: &str) -> Option<String> {
    let (k, v, mut b) = (wide(key), wide(value), vec![0u16; 4096]);
    let mut n = (b.len() * 2) as u32;
    unsafe { RegGetValueW(root, PCWSTR(k.as_ptr()), PCWSTR(v.as_ptr()), RRF_RT_REG_SZ, None, Some(b.as_mut_ptr().cast()), Some(&mut n)) }.is_ok().then(|| narrow(&b))
}
pub fn reg_num(root: HKEY, key: &str, value: &str) -> Option<u32> {
    let (k, v, mut d, mut n) = (wide(key), wide(value), 0u32, 4u32);
    unsafe { RegGetValueW(root, PCWSTR(k.as_ptr()), PCWSTR(v.as_ptr()), RRF_RT_REG_DWORD, None, Some((&raw mut d).cast()), Some(&mut n)) }.is_ok().then_some(d)
}
pub fn reg_set(root: HKEY, key: &str, value: &str, data: Option<&str>) -> bool {
    let (k, v) = (wide(key), wide(value));
    unsafe {
        let mut h = HKEY::default();
        if RegCreateKeyExW(root, PCWSTR(k.as_ptr()), None, PCWSTR::null(), REG_OPTION_NON_VOLATILE, KEY_WRITE, None, &mut h, None).is_err() {
            return false;
        }
        let ok = match data {
            Some(d) => {
                let d = wide(d);
                RegSetValueExW(h, PCWSTR(v.as_ptr()), None, REG_SZ, Some(std::slice::from_raw_parts(d.as_ptr().cast(), d.len() * 2))).is_ok()
            }
            None => matches!(RegDeleteValueW(h, PCWSTR(v.as_ptr())), ERROR_SUCCESS | ERROR_FILE_NOT_FOUND),
        };
        let _ = RegCloseKey(h);
        ok
    }
}

/// Where this person's commands are looked for, with anything like %USERPROFILE% in it left as it is.
pub fn reg_path() -> Option<String> {
    let (k, v, mut b) = (wide("Environment"), wide("Path"), vec![0u16; 32768]);
    let mut n = (b.len() * 2) as u32;
    unsafe { RegGetValueW(HKEY_CURRENT_USER, PCWSTR(k.as_ptr()), PCWSTR(v.as_ptr()), RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ | RRF_NOEXPAND, None, Some(b.as_mut_ptr().cast()), Some(&mut n)) }.is_ok().then(|| narrow(&b))
}
pub fn reg_path_set(s: &str) -> bool {
    let (k, v, d) = (wide("Environment"), wide("Path"), wide(s));
    unsafe { RegSetKeyValueW(HKEY_CURRENT_USER, PCWSTR(k.as_ptr()), PCWSTR(v.as_ptr()), REG_EXPAND_SZ.0, Some(d.as_ptr().cast()), (d.len() * 2) as u32) }.is_ok()
}

/// Seconds on the clock everything on screen moves by.
pub fn now() -> f64 {
    use windows::Win32::System::Performance::*;
    let (mut c, mut f) = (0, 1);
    unsafe {
        let _ = QueryPerformanceCounter(&mut c);
        let _ = QueryPerformanceFrequency(&mut f);
    }
    c as f64 / f as f64
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn base64_round_trips() {
        for n in 0..20 {
            let b: Vec<u8> = (0..n).map(|i| (i * 37) as u8).collect();
            assert_eq!(unbase64(&base64(&b)), b);
        }
        assert_eq!(base64(b"Nook!"), "Tm9vayE=");
    }
    #[test]
    fn paths_from_swift() {
        assert_eq!(path("/C:/Users/me/a b.pdf"), r"C:\Users\me\a b.pdf");
        assert_eq!(path(r"C:\x"), r"C:\x");
        assert_eq!(path("//server/share"), r"\\server\share");
    }
}
