//! Starting up, and what Windows itself has to say: screens, sleep, colours, a second Nook.
use crate::util::{int, narrow, Noted};
use crate::{apps, input, tell, util, window};
use serde_json::{json, Value};
use std::cell::Cell;
use windows::core::{w, PCWSTR};
use windows::Win32::Devices::Display::*;
use windows::Win32::Foundation::*;
use windows::Win32::NetworkManagement::IpHelper::*;
use windows::Win32::System::Com::*;
use windows::Win32::System::DataExchange::COPYDATASTRUCT;
use windows::Win32::System::Power::*;
use windows::Win32::System::SystemServices::{GUID_ACDC_POWER_SOURCE, GUID_BATTERY_PERCENTAGE_REMAINING, GUID_CONSOLE_DISPLAY_STATE, GUID_POWER_SAVING_STATUS};
use windows::Win32::System::Registry::*;
use windows::Win32::System::RemoteDesktop::*;
use windows::Win32::UI::Accessibility::*;
use windows::Win32::UI::WindowsAndMessaging::*;

thread_local! { static PLAIN: Cell<bool> = const { Cell::new(false) }; static SOON: Cell<u8> = const { Cell::new(0) }; }
const SCREENS: usize = 21;
const LOOK: usize = 22;

pub fn start() {
    unsafe {
        // Other threads can use Windows' services without saying so first.
        let _ = CoIncrementMTAUsage();
    }
    window::start();
    PLAIN.set(look()["solid"] == true);
}
/// Begins listening, once Nook is an app and not a command.
pub fn listen() {
    unsafe {
        let d = window::desk();
        let _ = WTSRegisterSessionNotification(d, NOTIFY_FOR_THIS_SESSION);
        for g in [GUID_CONSOLE_DISPLAY_STATE, GUID_ACDC_POWER_SOURCE, GUID_BATTERY_PERCENTAGE_REMAINING, GUID_POWER_SAVING_STATUS] {
            std::mem::forget(RegisterPowerSettingNotification(HANDLE(d.0), &g, DEVICE_NOTIFY_WINDOW_HANDLE));
        }
        let _ = SetWinEventHook(EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND, None, Some(front), 0, 0, WINEVENT_OUTOFCONTEXT);
    }
    tell("look", look());
    std::thread::spawn(crate::update::tidy);
}
unsafe extern "system" fn front(_: HWINEVENTHOOK, _: u32, _: HWND, _: i32, _: i32, _: u32, _: u32) {
    tell("front", Value::Null);
}
/// See-through surfaces are off, or can't be drawn here.
pub fn plain_look() -> bool {
    PLAIN.get()
}
fn look() -> Value {
    let theme = "Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
    let solid = util::reg_num(HKEY_CURRENT_USER, theme, "EnableTransparency") == Some(0) || build() < 22000;
    let mut move_ = windows::core::BOOL(1);
    unsafe {
        let _ = SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, Some((&raw mut move_).cast()), SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0));
    }
    let mut v = json!({"solid": solid, "still": !move_.as_bool()});
    if let Some(c) = util::reg_num(HKEY_CURRENT_USER, "Software\\Microsoft\\Windows\\DWM", "AccentColor") {
        // Kept as alpha, blue, green, red.
        v["r"] = json!((c & 255) as f64 / 255.);
        v["g"] = json!((c >> 8 & 255) as f64 / 255.);
        v["b"] = json!((c >> 16 & 255) as f64 / 255.);
    }
    v
}
pub fn build() -> u32 {
    util::reg_text(HKEY_LOCAL_MACHINE, "SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion", "CurrentBuildNumber").and_then(|b| b.parse().ok()).unwrap_or(0)
}

/// Messages to no window in particular.
pub fn heard(_: HWND, m: u32, w: WPARAM, l: LPARAM) -> Option<LRESULT> {
    let soon = |id| unsafe {
        SetTimer(Some(window::desk()), id, 250, None);
    };
    match m {
        window::WM_POINTER => input::moved(),
        window::WM_PRESS => input::pressed(w, l),
        window::WM_TRAY => crate::notices::tray(l),
        WM_HOTKEY => input::hot(w.0 as i32),
        WM_TIMER => match w.0 {
            input::ROLL_ENDS => input::rolled(),
            window::KEYS => window::focus_again(),
            SCREENS => {
                unsafe { let _ = KillTimer(Some(window::desk()), SCREENS); }
                tell("screens", Value::Null);
            }
            LOOK => {
                unsafe { let _ = KillTimer(Some(window::desk()), LOOK); }
                let v = look();
                PLAIN.set(v["solid"] == true);
                tell("look", v);
            }
            _ => return None,
        },
        // A change of screens comes as a flurry; Nook hears about it once it settles.
        WM_DISPLAYCHANGE => soon(SCREENS),
        WM_SETTINGCHANGE => {
            soon(LOOK);
            if w.0 as u32 == SPI_SETWORKAREA.0 {
                soon(SCREENS)
            }
        }
        WM_DWMCOLORIZATIONCOLORCHANGED | WM_THEMECHANGED => soon(LOOK),
        WM_POWERBROADCAST => {
            match w.0 as u32 {
                PBT_APMSUSPEND => {
                    tell("sleep", Value::Null);
                }
                PBT_APMRESUMEAUTOMATIC => {
                    tell("wake", Value::Null);
                }
                PBT_POWERSETTINGCHANGE => {
                    let s = unsafe { &*(l.0 as *const POWERBROADCAST_SETTING) };
                    if s.PowerSetting == GUID_CONSOLE_DISPLAY_STATE {
                        // It says how things are when asked to listen; only changes after that matter.
                        if s.Data[0] != 2 && SOON.replace(s.Data[0] + 1) != 0 {
                            tell(if s.Data[0] == 0 { "screen.off" } else { "screen.on" }, Value::Null);
                        }
                    } else {
                        tell("power.changed", Value::Null);
                    }
                }
                _ => {}
            }
            return Some(LRESULT(1));
        }
        WM_WTSSESSION_CHANGE => {
            if matches!(w.0 as u32, WTS_SESSION_LOCK | WTS_SESSION_UNLOCK) {
                tell("session", json!({"here": w.0 as u32 == WTS_SESSION_UNLOCK}));
            }
        }
        WM_COPYDATA => {
            let d = unsafe { &*(l.0 as *const COPYDATASTRUCT) };
            if d.dwData != apps::LINK || d.cbData > 65536 {
                return Some(LRESULT(0));
            }
            let s = String::from_utf8_lossy(unsafe { std::slice::from_raw_parts(d.lpData as *const u8, d.cbData as usize) }).into_owned();
            // Answered at once: whoever sent it is waiting.
            if s.starts_with("nook:") {
                crate::post("opened", json!(s));
            }
            return Some(LRESULT(1));
        }
        WM_QUERYENDSESSION => return Some(LRESULT(1)),
        WM_ENDSESSION if w.0 != 0 => {
            tell("quit", Value::Null);
        }
        WM_CLOSE => {
            tell("quit", Value::Null);
        }
        m if m == crate::notices::taskbar_made() => crate::notices::again(),
        _ => return None,
    }
    Some(LRESULT(0))
}

/// Each screen's own name, and whether it is part of the computer.
pub fn displays() -> Vec<(String, String, bool)> {
    unsafe {
        let (mut n, mut m) = (0, 0);
        if GetDisplayConfigBufferSizes(QDC_ONLY_ACTIVE_PATHS, &mut n, &mut m).is_err() {
            return vec![];
        }
        let (mut paths, mut modes) = (vec![DISPLAYCONFIG_PATH_INFO::default(); n as usize], vec![DISPLAYCONFIG_MODE_INFO::default(); m as usize]);
        if QueryDisplayConfig(QDC_ONLY_ACTIVE_PATHS, &mut n, paths.as_mut_ptr(), &mut m, modes.as_mut_ptr(), None).is_err() {
            return vec![];
        }
        paths
            .iter()
            .take(n as usize)
            .filter_map(|p| {
                let mut s = DISPLAYCONFIG_SOURCE_DEVICE_NAME::default();
                s.header = DISPLAYCONFIG_DEVICE_INFO_HEADER { r#type: DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME, size: std::mem::size_of_val(&s) as u32, adapterId: p.sourceInfo.adapterId, id: p.sourceInfo.id };
                (DisplayConfigGetDeviceInfo(&mut s.header) == 0).then_some(())?;
                let mut t = DISPLAYCONFIG_TARGET_DEVICE_NAME::default();
                t.header = DISPLAYCONFIG_DEVICE_INFO_HEADER { r#type: DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME, size: std::mem::size_of_val(&t) as u32, adapterId: p.targetInfo.adapterId, id: p.targetInfo.id };
                let _ = DisplayConfigGetDeviceInfo(&mut t.header);
                let own = matches!(t.outputTechnology, DISPLAYCONFIG_OUTPUT_TECHNOLOGY_INTERNAL | DISPLAYCONFIG_OUTPUT_TECHNOLOGY_DISPLAYPORT_EMBEDDED | DISPLAYCONFIG_OUTPUT_TECHNOLOGY_UDI_EMBEDDED | DISPLAYCONFIG_OUTPUT_TECHNOLOGY_LVDS);
                let name = narrow(&t.monitorFriendlyDeviceName);
                Some((narrow(&s.viewGdiDeviceName), if name.is_empty() { if own { "Built-in Display".into() } else { "Display".into() } } else { name }, own))
            })
            .collect()
    }
}

/// Whether something here listens on a port, and whether anyone else is talking to it.
pub fn port(v: &Value) -> Option<Value> {
    let port = int(v, "port") as u16;
    unsafe {
        let mut n = 0;
        GetExtendedTcpTable(None, &mut n, false, 2, TCP_TABLE_OWNER_PID_ALL, 0);
        let mut b = vec![0u32; n as usize / 4 + 64];
        n = b.len() as u32 * 4;
        if GetExtendedTcpTable(Some(b.as_mut_ptr().cast()), &mut n, false, 2, TCP_TABLE_OWNER_PID_ALL, 0) != 0 {
            return None;
        }
        let t = &*(b.as_ptr() as *const MIB_TCPTABLE_OWNER_PID);
        let rows = std::slice::from_raw_parts(t.table.as_ptr(), t.dwNumEntries as usize);
        let mine = |r: &&MIB_TCPROW_OWNER_PID| u16::from_be(r.dwLocalPort as u16) == port;
        let listening = rows.iter().filter(mine).any(|r| r.dwState == MIB_TCP_STATE_LISTEN.0 as u32);
        // Nook's own windows onto it don't count.
        let me = std::process::id();
        let own: Vec<u16> = rows.iter().filter(|r| apps::child(r.dwOwningPid, me)).map(|r| u16::from_be(r.dwLocalPort as u16)).collect();
        let others = rows.iter().filter(mine).any(|r| r.dwState == MIB_TCP_STATE_ESTAB.0 as u32 && !own.contains(&u16::from_be(r.dwRemotePort as u16)));
        Some(json!({"listening": listening, "others": others}))
    }
}
/// What this Nook goes by. One with a folder of its own, as tests have, is a Nook apart: it neither finds yours nor is found by it.
pub fn own() -> Vec<u16> {
    util::wide(&std::env::var("NOOK_DATA").map(|d| format!("Nook {}", d.replace(['\\', '/'], "|"))).unwrap_or("Nook".into()))
}
/// Finds another Nook's hidden window.
pub fn other_desk() -> Option<HWND> {
    let own = own();
    unsafe {
        let mut h = HWND::default();
        while let Ok(n) = FindWindowExW(None, Some(h), w!("NookDesk"), PCWSTR(own.as_ptr())) {
            if !window::ours(n) {
                return Some(n);
            }
            h = n;
        }
        None
    }
}
#[allow(dead_code)]
pub fn com<T>(r: windows::core::Result<T>, what: &str) -> Option<T> {
    r.noted(what)
}
