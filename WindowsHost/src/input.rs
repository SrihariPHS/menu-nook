//! The pointer where Nook isn't, shortcuts from anywhere, the wheel, and keys pressed for you.
use crate::util::{int, text, yes};
use crate::window::{self, all, cursor, desk, WM_POINTER, WM_PRESS};
use crate::{post, solid, tell};
use serde_json::{json, Value};
use std::cell::{Cell, RefCell};
use std::sync::atomic::{AtomicBool, AtomicI64, AtomicU32, Ordering::*};
use windows::core::w;
use windows::Win32::Foundation::*;
use windows::Win32::System::SystemInformation::GetTickCount;
use windows::Win32::System::Threading::GetCurrentThreadId;
use windows::Win32::UI::Input::KeyboardAndMouse::*;
use windows::Win32::UI::WindowsAndMessaging::*;

static WATCH: AtomicBool = AtomicBool::new(false);
static ON: AtomicBool = AtomicBool::new(false);
static THREAD: AtomicU32 = AtomicU32::new(0);
static WHERE: AtomicI64 = AtomicI64::new(0);
static TOLD: AtomicBool = AtomicBool::new(false);
static LOCK: AtomicU32 = AtomicU32::new(0);
thread_local! {
    static SHAPE: Cell<PCWSTRId> = const { Cell::new(32512) };
    static KEYS: RefCell<Vec<i32>> = const { RefCell::new(vec![]) };
    static LAST: Cell<i32> = const { Cell::new(0) };
    static ROLL: Cell<(i32, bool)> = const { Cell::new((0, false)) };
}
type PCWSTRId = usize;

pub fn start() {
    follow();
}
pub fn call(kind: &str, rest: &str, v: &Value) -> Option<Value> {
    match (kind, rest) {
        ("cursor", _) => {
            // The numbers of Windows' own pointers.
            SHAPE.set(match text(v, "shape") {
                "link" => 32649,
                "text" => 32513,
                "grab" => 32649,
                "grabbing" => 32646,
                "across" => 32644,
                "upDown" => 32645,
                "slant" => 32642,
                "slantBack" => 32643,
                _ => 32512,
            });
            if all().iter().any(|w| w.visible.get() && w.hwnd == unsafe { WindowFromPoint(cursor()) }) {
                point();
            }
            None
        }
        ("typing", _) => {
            window::typing(v);
            None
        }
        ("pointer", _) => {
            WATCH.store(yes(v, "on"), Release);
            follow();
            None
        }
        ("idle", _) => {
            let mut i = LASTINPUTINFO { cbSize: std::mem::size_of::<LASTINPUTINFO>() as u32, dwTime: 0 };
            unsafe {
                let _ = GetLastInputInfo(&mut i);
                Some(json!({"seconds": GetTickCount().wrapping_sub(i.dwTime) as f64 / 1000.}))
            }
        }
        ("hotkey", "add") => {
            let id = LAST.get() + 1;
            LAST.set(id);
            let on = |k, f: HOT_KEY_MODIFIERS| if yes(v, k) { f } else { HOT_KEY_MODIFIERS(0) };
            let m = on("ctrl", MOD_CONTROL) | on("alt", MOD_ALT) | on("shift", MOD_SHIFT) | on("win", MOD_WIN) | MOD_NOREPEAT;
            unsafe { RegisterHotKey(Some(desk()), id, m, int(v, "vk") as u32) }.ok()?;
            KEYS.with(|k| k.borrow_mut().push((int(v, "id")) as i32));
            HOT.with(|h| h.borrow_mut().push((id, int(v, "id"))));
            Some(json!({"ref": id}))
        }
        ("hotkey", _) => {
            let id = int(v, "ref") as i32;
            HOT.with(|h| h.borrow_mut().retain(|x| x.0 != id));
            unsafe {
                let _ = UnregisterHotKey(Some(desk()), id);
            }
            None
        }
        ("keys", "paste") => {
            paste();
            None
        }
        ("keys", _) => Some(json!({"ok": lock(yes(v, "on"))})),
        // Another app has a menu down.
        ("menu", _) => unsafe { Some(json!({"on": FindWindowW(w!("#32768"), None).is_ok_and(|h| IsWindowVisible(h).as_bool() && !window::ours(h))})) },
        _ => None,
    }
}
thread_local! { static HOT: RefCell<Vec<(i32, i64)>> = const { RefCell::new(vec![]) }; }
pub fn hot(id: i32) {
    if let Some(n) = HOT.with(|h| h.borrow().iter().find(|x| x.0 == id).map(|x| x.1)) {
        // Windows lets whoever a shortcut is for take the keyboard, but only just now, and Nook opens a moment later.
        unsafe {
            let _ = AllowSetForegroundWindow(std::process::id());
        }
        tell("hotkey", json!({"id": n}));
    }
}
/// Shows the pointer Nook asked for.
pub fn point() {
    unsafe {
        if let Ok(c) = LoadCursorW(None, windows::core::PCWSTR(crate::web::shape().map(|n| n as usize).unwrap_or(SHAPE.get() as usize) as _)) {
            SetCursor(Some(c));
        }
    }
}
fn paste() {
    let k = |vk: VIRTUAL_KEY, up: bool| INPUT { r#type: INPUT_KEYBOARD, Anonymous: INPUT_0 { ki: KEYBDINPUT { wVk: vk, dwFlags: if up { KEYEVENTF_KEYUP } else { KEYBD_EVENT_FLAGS(0) }, ..Default::default() } } };
    let mut l = vec![];
    // Whatever is still held from the shortcut would change what Ctrl+V means.
    for m in [VK_MENU, VK_SHIFT, VK_LWIN, VK_RWIN] {
        if unsafe { GetAsyncKeyState(m.0 as i32) } < 0 {
            l.push(k(m, true));
        }
    }
    l.extend([k(VK_CONTROL, false), k(VK_V, false), k(VK_V, true), k(VK_CONTROL, true)]);
    unsafe { SendInput(&l, std::mem::size_of::<INPUT>() as i32) };
}

// MARK: Following the pointer

/// Listens to the pointer everywhere, only while something needs it: a see-through window, or Nook waiting for a press outside.
pub fn follow() {
    let want = WATCH.load(Acquire) || all().iter().any(|w| w.visible.get() && !w.plain.get() && !w.through.get());
    if want == ON.swap(want, AcqRel) {
        return;
    }
    if want {
        // On a thread of its own, so a busy moment in Nook never holds up anyone's mouse.
        std::thread::spawn(|| unsafe {
            THREAD.store(GetCurrentThreadId(), Release);
            let Ok(h) = SetWindowsHookExW(WH_MOUSE_LL, Some(heard), Some(window::instance()), 0) else { return };
            let mut m = MSG::default();
            while ON.load(Acquire) && GetMessageW(&mut m, None, 0, 0).0 > 0 {}
            let _ = UnhookWindowsHookEx(h);
        });
        let p = cursor();
        WHERE.store((p.x as i64) << 32 | p.y as u32 as i64, Release);
        look_again();
    } else {
        unsafe {
            let _ = PostThreadMessageW(THREAD.load(Acquire), WM_NULL, WPARAM(0), LPARAM(0));
        }
    }
}
unsafe extern "system" fn heard(code: i32, w: WPARAM, l: LPARAM) -> LRESULT {
    if code == HC_ACTION as i32 {
        let i = &*(l.0 as *const MSLLHOOKSTRUCT);
        WHERE.store((i.pt.x as i64) << 32 | i.pt.y as u32 as i64, Release);
        let m = w.0 as u32;
        if m == WM_MOUSEMOVE {
            if !TOLD.swap(true, AcqRel) {
                let _ = PostMessageW(Some(desk()), WM_POINTER, WPARAM(0), LPARAM(0));
            }
        } else {
            let _ = PostMessageW(Some(desk()), WM_PRESS, WPARAM(m as usize | (i.mouseData as usize & 0xFFFF0000)), LPARAM((i.pt.y as isize) << 32 | i.pt.x as u32 as isize));
        }
    }
    CallNextHookEx(None, code, w, l)
}
/// Whether the pointer is on something of Nook's. Windows it is over but not on let it through.
fn land(p: POINT) -> bool {
    let mut on = false;
    for w in all() {
        if !w.visible.get() || w.through.get() {
            continue;
        }
        let r = w.rect.get();
        let inside = p.x >= r.left && p.x < r.right && p.y >= r.top && p.y < r.bottom;
        if w.plain.get() {
            on |= inside;
            continue;
        }
        let hit = inside && solid(w.id, (p.x - r.left) as f64, (p.y - r.top) as f64);
        if hit != w.open.replace(hit) {
            w.let_through(!hit);
        }
        on |= hit;
    }
    on
}
pub fn moved() {
    TOLD.store(false, Release);
    let at = WHERE.load(Acquire);
    let p = POINT { x: (at >> 32) as i32, y: at as i32 };
    if !land(p) && WATCH.load(Acquire) {
        let b = window::buttons();
        let kind = if b & 1 != 0 { "drag" } else if b & 2 != 0 { "rightDrag" } else { "move" };
        tell("global", json!({"kind": kind, "sx": p.x, "sy": p.y, "buttons": b, "mods": held()}));
    }
}
/// What is under a still pointer can change too.
pub fn look_again() {
    if ON.load(Acquire) {
        land(cursor());
    }
}
pub fn pressed(m: WPARAM, l: LPARAM) {
    if !WATCH.load(Acquire) {
        return;
    }
    let p = POINT { x: l.0 as i32, y: (l.0 >> 32) as i32 };
    let d = (m.0 >> 16) as i16 as f64 / 120.;
    let kind = match m.0 as u32 & 0xFFFF {
        WM_LBUTTONDOWN => "down",
        WM_LBUTTONUP => "up",
        WM_RBUTTONDOWN => "right",
        WM_RBUTTONUP => "rightUp",
        WM_MBUTTONDOWN | WM_XBUTTONDOWN => "other",
        WM_MBUTTONUP | WM_XBUTTONUP => "otherUp",
        WM_MOUSEWHEEL | WM_MOUSEHWHEEL => "wheel",
        _ => return,
    };
    if land(p) {
        return;
    }
    let mut b = window::buttons();
    if kind == "down" {
        b |= 1
    }
    tell("global", json!({"kind": kind, "sx": p.x, "sy": p.y, "buttons": b, "mods": held(), "clicks": 1, "dy": if kind == "wheel" { d } else { 0. }}));
}
fn held() -> i32 {
    let on = |k: VIRTUAL_KEY| unsafe { GetAsyncKeyState(k.0 as i32) } < 0;
    on(VK_SHIFT) as i32 | (on(VK_CONTROL) as i32) << 1 | (on(VK_MENU) as i32) << 2 | ((on(VK_LWIN) || on(VK_RWIN)) as i32) << 3
}

// MARK: The wheel

pub const ROLL_ENDS: usize = 7;
/// A mouse's wheel comes in clicks and is passed on as they are. A touchpad's comes in small steps, with a beginning and an
/// end that Windows doesn't say, so those are worked out here.
pub fn wheel(id: i32, x: i32, y: i32, d: f64, across: bool, mods: i32) {
    let coarse = d as i64 % 120 == 0;
    let (dx, dy) = if across { (-d, 0.) } else { (0., d) };
    let (dx, dy) = if mods & 1 != 0 && !across { (dy, 0.) } else { (dx, dy) };
    let r = window::get(id).map(|w| w.rect.get()).unwrap_or_default();
    let p = (r.left + x, r.top + y);
    let send = |dx: f64, dy: f64, fine: bool, phase: i32| {
        tell("wheel", json!({"id": id, "kind": "wheel", "x": x, "y": y, "sx": p.0, "sy": p.1, "dx": dx, "dy": dy, "fine": fine, "phase": phase, "mods": mods, "buttons": window::buttons()}));
    };
    if coarse && !ROLL.get().1 {
        return send(dx / 120., dy / 120., false, 0);
    }
    let phase = if ROLL.get().1 { 4 } else { 1 };
    ROLL.set((id, true));
    unsafe { SetTimer(Some(desk()), ROLL_ENDS, 110, None) };
    send(dx * 0.5, dy * 0.5, true, phase);
}
pub fn rolled() {
    unsafe {
        let _ = KillTimer(Some(desk()), ROLL_ENDS);
    }
    let (id, on) = ROLL.replace((0, false));
    if let (true, Some(w)) = (on, window::get(id)) {
        let (p, r) = (cursor(), w.rect.get());
        tell("wheel", json!({"id": id, "kind": "wheel", "x": p.x - r.left, "y": p.y - r.top, "sx": p.x, "sy": p.y, "dx": 0, "dy": 0, "fine": true, "phase": 8, "mods": held(), "buttons": window::buttons()}));
    }
}

// MARK: Wiping the keyboard

/// While it is on, keys go nowhere.
fn lock(on: bool) -> bool {
    let was = LOCK.swap(0, AcqRel);
    if was != 0 {
        unsafe {
            let _ = PostThreadMessageW(was, WM_QUIT, WPARAM(0), LPARAM(0));
        }
    }
    if !on {
        return true;
    }
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || unsafe {
        let h = SetWindowsHookExW(WH_KEYBOARD_LL, Some(swallow), Some(window::instance()), 0);
        LOCK.store(GetCurrentThreadId(), Release);
        let _ = tx.send(h.is_ok());
        let Ok(h) = h else { return };
        // Whatever happens to Nook, the keyboard comes back.
        SetTimer(None, 1, 65_000, None);
        let mut m = MSG::default();
        while GetMessageW(&mut m, None, 0, 0).0 > 0 && m.message != WM_TIMER {}
        let _ = UnhookWindowsHookEx(h);
    });
    rx.recv().unwrap_or(false)
}
unsafe extern "system" fn swallow(code: i32, w: WPARAM, l: LPARAM) -> LRESULT {
    if code == HC_ACTION as i32 {
        if matches!(w.0 as u32, WM_KEYDOWN | WM_SYSKEYDOWN) {
            post("keys.pressed", Value::Null);
        }
        return LRESULT(1);
    }
    CallNextHookEx(None, code, w, l)
}
