//! Thin helpers over Win32: wide strings, windows, monitors, glass, the tray icon and sounds.

use windows::core::{w, PCWSTR};
use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Dwm::*;
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::UI::Controls::MARGINS;
use windows::Win32::UI::HiDpi::*;
use windows::Win32::UI::Shell::*;
use windows::Win32::UI::WindowsAndMessaging::*;

use crate::ui::Rect;

pub fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(std::iter::once(0)).collect()
}

pub fn from_wide(w: &[u16]) -> String {
    let end = w.iter().position(|&c| c == 0).unwrap_or(w.len());
    String::from_utf16_lossy(&w[..end])
}

pub const WM_APP_RENDER: u32 = WM_APP + 1;
pub const WM_APP_TRAY: u32 = WM_APP + 2;
pub const WM_APP_EVENT: u32 = WM_APP + 3;

pub fn instance() -> HINSTANCE {
    unsafe { GetModuleHandleW(None).map(|h| HINSTANCE(h.0)).unwrap_or_default() }
}

pub fn register_class(name: PCWSTR, proc_: WNDPROC) {
    unsafe {
        let icon = LoadIconW(Some(instance()), PCWSTR(1 as _)).unwrap_or_default();
        let wc = WNDCLASSEXW {
            cbSize: std::mem::size_of::<WNDCLASSEXW>() as u32,
            style: CS_HREDRAW | CS_VREDRAW,
            lpfnWndProc: proc_,
            hInstance: instance(),
            hCursor: LoadCursorW(None, IDC_ARROW).unwrap_or_default(),
            lpszClassName: name,
            hIcon: icon,
            hIconSm: icon,
            ..Default::default()
        };
        RegisterClassExW(&wc);
    }
}

pub fn dpi_aware() {
    unsafe {
        let _ = SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    }
}

pub fn scale_of(hwnd: HWND) -> f32 {
    let dpi = unsafe { GetDpiForWindow(hwnd) };
    if dpi == 0 { 1.0 } else { dpi as f32 / 96.0 }
}

/// The monitor's whole area and its work area (without the taskbar), in physical pixels, and its scale.
#[derive(Clone, Copy, Debug)]
pub struct Screen {
    pub full: RECT,
    pub work: RECT,
    pub scale: f32,
    pub handle: HMONITOR,
}

pub fn primary_screen() -> Screen {
    unsafe { screen_of(MonitorFromPoint(POINT { x: 0, y: 0 }, MONITOR_DEFAULTTOPRIMARY)) }
}

pub fn screen_of(m: HMONITOR) -> Screen {
    unsafe {
        let mut info = MONITORINFO { cbSize: std::mem::size_of::<MONITORINFO>() as u32, ..Default::default() };
        let _ = GetMonitorInfoW(m, &mut info);
        let (mut dx, mut dy) = (96u32, 96u32);
        let _ = GetDpiForMonitor(m, MDT_EFFECTIVE_DPI, &mut dx, &mut dy);
        Screen { full: info.rcMonitor, work: info.rcWork, scale: dx as f32 / 96.0, handle: m }
    }
}

/// Is there a screen right above this point? Then the island can't hide its top corners above the edge.
pub fn screen_above(x: i32, y: i32) -> bool {
    unsafe { !MonitorFromPoint(POINT { x, y: y - 2 }, MONITOR_DEFAULTTONULL).is_invalid() }
}

pub fn move_window(hwnd: HWND, r: RECT, show: bool) {
    unsafe {
        let mut flags = SWP_NOACTIVATE | SWP_NOOWNERZORDER;
        if show {
            flags |= SWP_SHOWWINDOW;
        }
        let _ = SetWindowPos(hwnd, Some(HWND_TOPMOST), r.left, r.top, r.right - r.left, r.bottom - r.top, flags);
    }
}

pub fn cursor() -> POINT {
    let mut p = POINT::default();
    unsafe {
        let _ = GetCursorPos(&mut p);
    }
    p
}

pub fn to_px(r: Rect, origin: (i32, i32), scale: f32) -> RECT {
    RECT {
        left: origin.0 + (r.x * scale).round() as i32,
        top: origin.1 + (r.y * scale).round() as i32,
        right: origin.0 + ((r.x + r.w) * scale).round() as i32,
        bottom: origin.1 + ((r.y + r.h) * scale).round() as i32,
    }
}

/// Which glass Windows can draw behind a window.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Glass {
    None,
    /// Acrylic, the frosted glass of menus and flyouts (Windows 11).
    Acrylic,
    /// Mica, the quiet material of app windows (Windows 11).
    Mica,
}

pub fn windows_build() -> u32 {
    use windows::Win32::System::SystemInformation::OSVERSIONINFOW;
    #[link(name = "ntdll")]
    unsafe extern "system" {
        fn RtlGetVersion(info: *mut OSVERSIONINFOW) -> i32;
    }
    let mut v = OSVERSIONINFOW { dwOSVersionInfoSize: std::mem::size_of::<OSVERSIONINFOW>() as u32, ..Default::default() };
    unsafe {
        RtlGetVersion(&mut v);
    }
    v.dwBuildNumber
}

/// Sets the glass behind a see-through window. Windows 11 22H2 (build 22621) and later draw it themselves;
/// earlier, the window stays clear and Nook draws a darker fill instead.
pub fn set_glass(hwnd: HWND, glass: Glass, dark: bool) -> bool {
    unsafe {
        let on: windows::core::BOOL = dark.into();
        let _ = DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, &on as *const _ as _, 4);
        if windows_build() < 22621 {
            return false;
        }
        let kind = match glass {
            Glass::None => DWMSBT_NONE,
            Glass::Acrylic => DWMSBT_TRANSIENTWINDOW,
            Glass::Mica => DWMSBT_MAINWINDOW,
        };
        DwmSetWindowAttribute(hwnd, DWMWA_SYSTEMBACKDROP_TYPE, &kind as *const _ as _, 4).is_ok()
    }
}

/// Lets the glass reach the whole window, and rounds its corners as Windows 11 does.
pub fn glass_frame(hwnd: HWND, round: bool) {
    unsafe {
        let m = MARGINS { cxLeftWidth: -1, cxRightWidth: -1, cyTopHeight: -1, cyBottomHeight: -1 };
        let _ = DwmExtendFrameIntoClientArea(hwnd, &m);
        let pref = if round { DWMWCP_ROUND } else { DWMWCP_DONOTROUND };
        let _ = DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, &pref as *const _ as _, 4);
        // No border line: the glass is the edge.
        let none: u32 = 0xFFFFFFFE;
        let _ = DwmSetWindowAttribute(hwnd, DWMWA_BORDER_COLOR, &none as *const _ as _, 4);
    }
}

/// Animations off in Settings › Accessibility › Visual effects: then only fades.
pub fn animations_on() -> bool {
    let mut on = windows::core::BOOL(1);
    unsafe {
        let _ = SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, Some(&mut on as *mut _ as _), SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0));
    }
    on.as_bool()
}

/// Apps in light mode: Settings › Personalisation › Colours.
pub fn light_apps() -> bool {
    crate::store::reg_dword(
        windows::Win32::System::Registry::HKEY_CURRENT_USER,
        "Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
        "AppsUseLightTheme",
    )
    .unwrap_or(0)
        == 1
}

pub fn twenty_four_hour() -> bool {
    use windows::Win32::Globalization::{GetLocaleInfoEx, LOCALE_ITIME};
    let mut buf = [0u16; 4];
    unsafe {
        GetLocaleInfoEx(PCWSTR::null(), LOCALE_ITIME, Some(&mut buf));
    }
    buf[0] == '1' as u16
}

pub fn beep() {
    unsafe {
        let _ = windows::Win32::System::Diagnostics::Debug::MessageBeep(MB_ICONASTERISK);
    }
}

/// The notification-area icon: click opens Nook, right-click has the menu.
pub fn tray_icon(hwnd: HWND, add: bool) {
    unsafe {
        let mut data = NOTIFYICONDATAW {
            cbSize: std::mem::size_of::<NOTIFYICONDATAW>() as u32,
            hWnd: hwnd,
            uID: 1,
            uFlags: NIF_ICON | NIF_MESSAGE | NIF_TIP,
            uCallbackMessage: WM_APP_TRAY,
            hIcon: LoadIconW(Some(instance()), PCWSTR(1 as _)).unwrap_or_else(|_| LoadIconW(None, IDI_APPLICATION).unwrap_or_default()),
            ..Default::default()
        };
        let tip = wide("Nook  (Ctrl+Alt+Space)");
        data.szTip[..tip.len().min(127)].copy_from_slice(&tip[..tip.len().min(127)]);
        if add {
            let _ = Shell_NotifyIconW(NIM_ADD, &data);
        } else {
            let _ = Shell_NotifyIconW(NIM_DELETE, &data);
        }
    }
}

/// A menu at the pointer; returns the chosen id or 0.
pub fn popup_menu(hwnd: HWND, items: &[(u32, &str)]) -> u32 {
    unsafe {
        let Ok(menu) = CreatePopupMenu() else { return 0 };
        for (id, label) in items {
            if *id == 0 {
                let _ = AppendMenuW(menu, MF_SEPARATOR, 0, None);
            } else {
                let w = wide(label);
                let _ = AppendMenuW(menu, MF_STRING, *id as usize, PCWSTR(w.as_ptr()));
            }
        }
        let p = cursor();
        let _ = SetForegroundWindow(hwnd);
        let chosen = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY, p.x, p.y, Some(0), hwnd, None);
        let _ = DestroyMenu(menu);
        chosen.0 as u32
    }
}

/// Opens a file, folder, link or app the way double-clicking would.
pub fn open(target: &str) -> bool {
    let w = wide(target);
    unsafe { ShellExecuteW(None, w!("open"), PCWSTR(w.as_ptr()), PCWSTR::null(), PCWSTR::null(), SW_SHOWNORMAL).0 as isize > 32 }
}

pub fn open_with_args(exe: &str, args: &str) -> bool {
    let (e, a) = (wide(exe), wide(args));
    unsafe { ShellExecuteW(None, w!("open"), PCWSTR(e.as_ptr()), PCWSTR(a.as_ptr()), PCWSTR::null(), SW_SHOWNORMAL).0 as isize > 32 }
}

pub fn post(hwnd: HWND, msg: u32, w: usize, l: isize) {
    unsafe {
        let _ = PostMessageW(Some(hwnd), msg, WPARAM(w), LPARAM(l));
    }
}

pub fn set_timer(hwnd: HWND, id: usize, ms: u32) {
    unsafe {
        SetTimer(Some(hwnd), id, ms.max(1), None);
    }
}

pub fn kill_timer(hwnd: HWND, id: usize) {
    unsafe {
        let _ = KillTimer(Some(hwnd), id);
    }
}

pub fn exe_path() -> String {
    std::env::current_exe().map(|p| p.to_string_lossy().into_owned()).unwrap_or_default()
}

/// Is the window in front covering a whole screen, like a game or a film? Then the island steps aside.
pub fn front_is_full_screen(on: HMONITOR) -> bool {
    unsafe {
        let fg = GetForegroundWindow();
        if fg.is_invalid() || fg == GetShellWindow() || fg == GetDesktopWindow() {
            return false;
        }
        let mut class = [0u16; 64];
        let n = GetClassNameW(fg, &mut class);
        let name = String::from_utf16_lossy(&class[..n.max(0) as usize]);
        if name == "WorkerW" || name == "Progman" || name.starts_with("Nook.") {
            return false;
        }
        let mut r = RECT::default();
        if GetWindowRect(fg, &mut r).is_err() {
            return false;
        }
        let m = MonitorFromWindow(fg, MONITOR_DEFAULTTONULL);
        if m != on {
            return false;
        }
        let s = screen_of(m);
        r.left <= s.full.left && r.top <= s.full.top && r.right >= s.full.right && r.bottom >= s.full.bottom
    }
}

pub fn message_box(text: &str, title: &str) {
    let (t, c) = (wide(text), wide(title));
    unsafe {
        MessageBoxW(None, PCWSTR(t.as_ptr()), PCWSTR(c.as_ptr()), MB_OK | MB_ICONINFORMATION);
    }
}

pub fn invalidate_region(hwnd: HWND) {
    unsafe {
        let _ = SetWindowRgn(hwnd, None, false);
    }
}

// Track a single arrival or departure. No cursor polling while the island is idle.
pub fn track_island(hwnd: HWND, hover: bool) {
    use windows::Win32::UI::Input::KeyboardAndMouse::*;
    let mut event = TRACKMOUSEEVENT {
        cbSize: std::mem::size_of::<TRACKMOUSEEVENT>() as u32,
        dwFlags: if hover { TME_HOVER | TME_LEAVE } else { TME_LEAVE },
        hwndTrack: hwnd,
        dwHoverTime: 80,
    };
    unsafe { let _ = TrackMouseEvent(&mut event); }
}
pub fn contains_pointer(hwnd: HWND) -> bool {
    let mut r=RECT::default();
    let p=cursor();
    unsafe{GetWindowRect(hwnd,&mut r).is_ok() && (r.left..r.right).contains(&p.x) && (r.top..r.bottom).contains(&p.y)}
}
