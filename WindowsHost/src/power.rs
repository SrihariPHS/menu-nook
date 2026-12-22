//! The battery, and keeping the computer awake.
use crate::util::{self, yes, Noted};
use serde_json::{json, Value};
use std::cell::Cell;
use std::sync::mpsc::{channel, Sender};
use windows::core::GUID;
use windows::Win32::Foundation::*;
use windows::Win32::System::Power::*;

thread_local! { static AWAKE: Cell<Option<Sender<()>>> = const { Cell::new(None) }; }
const BUTTONS: GUID = GUID::from_u128(0x4f971e89_eebd_4455_a8de_9e59040e7347);
const LID: GUID = GUID::from_u128(0x5ca83367_6e45_459f_a27b_476b1d01c936);

pub fn call(what: &str, v: &Value) -> Option<Value> {
    match what {
        "read" => {
            let mut s = SYSTEM_POWER_STATUS::default();
            unsafe { GetSystemPowerStatus(&mut s) }.ok()?;
            let battery = s.BatteryFlag & 128 == 0 && s.BatteryLifePercent <= 100;
            let mut out = json!({"onBattery": s.ACLineStatus == 0, "saver": s.SystemStatusFlag == 1});
            if battery {
                out["percent"] = json!(s.BatteryLifePercent);
            }
            Some(out)
        }
        "awake" => {
            // Held by a thread of its own: it lasts as long as the thread does.
            AWAKE.take();
            if yes(v, "on") {
                let (tx, rx) = channel::<()>();
                let f = ES_CONTINUOUS | ES_SYSTEM_REQUIRED | if yes(v, "screen") { ES_DISPLAY_REQUIRED } else { EXECUTION_STATE(0) };
                std::thread::spawn(move || {
                    unsafe { SetThreadExecutionState(f) };
                    let _ = rx.recv();
                    unsafe { SetThreadExecutionState(ES_CONTINUOUS) };
                });
                AWAKE.set(Some(tx));
            }
            Some(json!({"ok": true}))
        }
        "lid" => {
            let kept = util::data().join("lid.json");
            if v["on"].is_null() {
                return Some(json!({"stays": kept.exists() && lid(false) == Some(0)}));
            }
            let ok = if yes(v, "on") {
                if !kept.exists() {
                    let _ = std::fs::write(&kept, json!({"ac": lid(true), "dc": lid(false)}).to_string());
                }
                set(Some(0), Some(0))
            } else {
                let was: Value = std::fs::read(&kept).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or(Value::Null);
                let n = |k: &str| was[k].as_u64().map(|n| n as u32);
                let ok = was.is_null() || set(n("ac"), n("dc"));
                if ok {
                    let _ = std::fs::remove_file(&kept);
                }
                ok
            };
            Some(json!({"ok": ok}))
        }
        _ => None,
    }
}
fn scheme() -> Option<GUID> {
    unsafe {
        let mut p = std::ptr::null_mut();
        PowerGetActiveScheme(None, &mut p).ok().noted("power")?;
        let g = *p;
        let _ = LocalFree(Some(HLOCAL(p.cast())));
        Some(g)
    }
}
/// What closing the lid does now: 0 is nothing.
fn lid(plugged: bool) -> Option<u32> {
    let (s, mut n) = (scheme()?, 0);
    let r = unsafe { if plugged { PowerReadACValueIndex(None, Some(&s), Some(&BUTTONS), Some(&LID), &mut n).0 } else { PowerReadDCValueIndex(None, Some(&s), Some(&BUTTONS), Some(&LID), &mut n) } };
    (r == 0).then_some(n)
}
fn set(ac: Option<u32>, dc: Option<u32>) -> bool {
    let Some(s) = scheme() else { return false };
    unsafe {
        let a = ac.is_none_or(|n| PowerWriteACValueIndex(None, &s, Some(&BUTTONS), Some(&LID), n).is_ok());
        let d = dc.is_none_or(|n| PowerWriteDCValueIndex(None, &s, Some(&BUTTONS), Some(&LID), n) == 0);
        a && d && PowerSetActiveScheme(None, Some(&s)).is_ok()
    }
}
