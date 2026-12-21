//! State on disk: JSON files in %APPDATA%\Nook, written whole and swapped in, so a crash never leaves half a
//! file. And the few registry values Nook reads or writes.

use serde::{de::DeserializeOwned, Serialize};
use std::path::PathBuf;
use windows::core::PCWSTR;
use windows::Win32::System::Registry::*;

use crate::win::wide;

/// `NOOK_DATA` moves everything, for tests that must not touch anyone's real state.
pub fn dir() -> PathBuf {
    let base = std::env::var_os("NOOK_DATA")
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            PathBuf::from(std::env::var_os("APPDATA").unwrap_or_else(|| ".".into())).join("Nook")
        });
    let _ = std::fs::create_dir_all(&base);
    base
}

pub fn path(name: &str) -> PathBuf {
    dir().join(format!("{name}.json"))
}

pub fn load<T: DeserializeOwned + Default>(name: &str) -> Option<T> {
    match std::fs::read(path(name)) {
        Ok(bytes) => serde_json::from_slice(&bytes).ok(),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Some(T::default()),
        Err(_) => None,
    }
}

pub fn save<T: Serialize>(name: &str, value: &T) {
    let target = path(name);
    let tmp = target.with_extension("json.new");
    let write = || -> std::io::Result<()> {
        std::fs::write(&tmp, serde_json::to_vec_pretty(value)?)?;
        std::fs::rename(&tmp, &target)
    };
    if write().is_err() {
        crate::win::message_box(
            "Nook could not save changes. Check available space and folder permissions.",
            "Nook",
        )
    }
}

pub fn reg_dword(root: HKEY, key: &str, value: &str) -> Option<u32> {
    let (k, v) = (wide(key), wide(value));
    let mut data = 0u32;
    let mut size = 4u32;
    unsafe {
        RegGetValueW(
            root,
            PCWSTR(k.as_ptr()),
            PCWSTR(v.as_ptr()),
            RRF_RT_REG_DWORD,
            None,
            Some(&mut data as *mut _ as _),
            Some(&mut size),
        )
        .is_ok()
        .then_some(data)
    }
}

pub fn reg_string(root: HKEY, key: &str, value: &str) -> Option<String> {
    let (k, v) = (wide(key), wide(value));
    let mut buf = vec![0u16; 2048];
    let mut size = (buf.len() * 2) as u32;
    unsafe {
        RegGetValueW(
            root,
            PCWSTR(k.as_ptr()),
            PCWSTR(v.as_ptr()),
            RRF_RT_REG_SZ,
            None,
            Some(buf.as_mut_ptr() as _),
            Some(&mut size),
        )
        .is_ok()
        .then(|| crate::win::from_wide(&buf))
    }
}

pub fn reg_set_string(root: HKEY, key: &str, value: &str, data: &str) -> bool {
    let (k, v, d) = (wide(key), wide(value), wide(data));
    unsafe {
        let mut h = HKEY::default();
        if RegCreateKeyExW(
            root,
            PCWSTR(k.as_ptr()),
            None,
            PCWSTR::null(),
            REG_OPTION_NON_VOLATILE,
            KEY_WRITE,
            None,
            &mut h,
            None,
        )
        .is_err()
        {
            return false;
        }
        let bytes = std::slice::from_raw_parts(d.as_ptr() as *const u8, d.len() * 2);
        let ok = RegSetValueExW(h, PCWSTR(v.as_ptr()), None, REG_SZ, Some(bytes)).is_ok();
        let _ = RegCloseKey(h);
        ok
    }
}

pub fn reg_set_dword(root: HKEY, key: &str, value: &str, data: u32) -> bool {
    let (k, v) = (wide(key), wide(value));
    unsafe {
        let mut h = HKEY::default();
        if RegCreateKeyExW(
            root,
            PCWSTR(k.as_ptr()),
            None,
            PCWSTR::null(),
            REG_OPTION_NON_VOLATILE,
            KEY_WRITE,
            None,
            &mut h,
            None,
        )
        .is_err()
        {
            return false;
        }
        let ok = RegSetValueExW(
            h,
            PCWSTR(v.as_ptr()),
            None,
            REG_DWORD,
            Some(&data.to_le_bytes()),
        )
        .is_ok();
        let _ = RegCloseKey(h);
        ok
    }
}

pub fn reg_delete_value(root: HKEY, key: &str, value: &str) {
    let (k, v) = (wide(key), wide(value));
    unsafe {
        let mut h = HKEY::default();
        if RegOpenKeyExW(root, PCWSTR(k.as_ptr()), None, KEY_WRITE, &mut h).is_ok() {
            let _ = RegDeleteValueW(h, PCWSTR(v.as_ptr()));
            let _ = RegCloseKey(h);
        }
    }
}

pub fn reg_delete_tree(root: HKEY, key: &str) {
    let k = wide(key);
    unsafe {
        let _ = RegDeleteTreeW(root, PCWSTR(k.as_ptr()));
        let _ = RegDeleteKeyW(root, PCWSTR(k.as_ptr()));
    }
}
