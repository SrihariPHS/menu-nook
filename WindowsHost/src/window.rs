//! Nook's windows and the loop they live in. Places are in pixels from the top left of the main screen.
use crate::draw::{self, gfx};
use crate::util::{int, num, text, yes, Noted};
use crate::{input, tell, util};
use serde_json::{json, Value};
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::rc::Rc;
use std::sync::atomic::{AtomicBool, AtomicIsize, Ordering::*};
use windows::core::{implement, w, Interface, Ref, Result, BOOL, PCSTR, PCWSTR};
use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Dwm::*;
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::System::Com::*;
use windows::Win32::System::LibraryLoader::*;
use windows::Win32::System::Ole::*;
use windows::Win32::System::SystemServices::MODIFIERKEYS_FLAGS;
use windows::Win32::System::Threading::*;
use windows::Win32::System::WinRT::Composition::*;
use windows::Win32::UI::Controls::*;
use windows::Win32::UI::HiDpi::*;
use windows::Win32::UI::Input::Ime::*;
use windows::Win32::UI::Input::KeyboardAndMouse::*;
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::UI::Composition::Desktop::DesktopWindowTarget;
use windows::UI::Composition::*;
use windows_numerics::{Matrix3x2, Vector2, Vector3};

pub const WM_WAKE: u32 = WM_APP + 1;
pub const WM_FRAME: u32 = WM_APP + 2;
pub const WM_MAIN: u32 = WM_APP + 3;
pub const WM_TRAY: u32 = WM_APP + 4;
pub const WM_POINTER: u32 = WM_APP + 5;
pub const WM_PRESS: u32 = WM_APP + 6;
const WM_HOLD: u32 = WM_APP + 7;

/// What a window shows: the desktop blurred, web pages, and Nook's own drawing over both.
struct Layers {
    _target: DesktopWindowTarget,
    back: ContainerVisual,
    pages: ContainerVisual,
    top: SpriteVisual,
    surface: CompositionDrawingSurface,
    size: Cell<(i32, i32)>,
    glass: RefCell<Vec<(SpriteVisual, u64)>>,
}
pub struct Win {
    pub id: i32,
    pub hwnd: HWND,
    pub titled: bool,
    resizable: bool,
    /// Never comes to the front when pressed.
    quiet: bool,
    pub scale: Cell<f32>,
    pub rect: Cell<RECT>,
    pub visible: Cell<bool>,
    dirty: Cell<bool>,
    drawn: Cell<bool>,
    level: Cell<i64>,
    /// Lets the pointer through, all of it.
    pub through: Cell<bool>,
    /// Takes the pointer wherever it is, so nobody has to follow it.
    pub plain: Cell<bool>,
    pub open: Cell<bool>,
    least: Cell<(i32, i32)>,
    most: Cell<(i32, i32)>,
    ratio: Cell<(i32, i32)>,
    layers: RefCell<Option<Layers>>,
    inside: Cell<bool>,
    press: Cell<(i32, i32, i32, u32)>,
    held: Cell<u32>,
    /// Put away while something was being dragged out of it, so it goes once the button is let go of.
    leaving: Cell<bool>,
    _drop: RefCell<Option<IDropTarget>>,
}
thread_local! {
    static ALL: RefCell<HashMap<i32, Rc<Win>>> = RefCell::new(HashMap::new());
    static NESTED: Cell<bool> = const { Cell::new(false) };
    /// Who had the keyboard before Nook took it.
    static BEFORE: Cell<HWND> = const { Cell::new(HWND(std::ptr::null_mut())) };
    /// The window to give the keyboard back from, once nothing is held.
    static OWED: Cell<HWND> = const { Cell::new(HWND(std::ptr::null_mut())) };
    static CARET: Cell<(i32, i32, i32, i32)> = const { Cell::new((0, 0, 0, 0)) };
}
static DESK: AtomicIsize = AtomicIsize::new(0);
static WAKING: AtomicBool = AtomicBool::new(false);
static MOVING: AtomicIsize = AtomicIsize::new(0);

/// The hidden window that hears what belongs to no window in particular.
pub fn desk() -> HWND {
    HWND(DESK.load(Acquire) as _)
}
pub fn all() -> Vec<Rc<Win>> {
    ALL.with(|a| a.borrow().values().cloned().collect())
}
pub fn get(id: i32) -> Option<Rc<Win>> {
    ALL.with(|a| a.borrow().get(&id).cloned())
}
pub fn of(h: HWND) -> Option<Rc<Win>> {
    ALL.with(|a| a.borrow().values().find(|w| w.hwnd == h).cloned())
}
pub fn ours(h: HWND) -> bool {
    let mut pid = 0;
    unsafe { GetWindowThreadProcessId(h, Some(&mut pid)) };
    pid == std::process::id()
}
pub fn instance() -> HINSTANCE {
    unsafe { GetModuleHandleW(None).map(|h| HINSTANCE(h.0)).unwrap_or_default() }
}
/// Another thread has something for Nook.
pub fn wake() {
    if !WAKING.swap(true, AcqRel) {
        unsafe {
            let _ = PostMessageW(Some(desk()), WM_WAKE, WPARAM(0), LPARAM(0));
        }
    }
}

// MARK: The loop

type Drain = unsafe extern "C" fn(*mut std::ffi::c_void);
thread_local! { static DRAIN: Cell<Option<Drain>> = const { Cell::new(None) }; }

pub fn start() {
    unsafe {
        let _ = SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        let _ = OleInitialize(None);
        let q = windows::Win32::System::WinRT::CreateDispatcherQueueController(windows::Win32::System::WinRT::DispatcherQueueOptions {
            dwSize: std::mem::size_of::<windows::Win32::System::WinRT::DispatcherQueueOptions>() as u32,
            threadType: windows::Win32::System::WinRT::DQTYPE_THREAD_CURRENT,
            apartmentType: windows::Win32::System::WinRT::DQTAT_COM_NONE,
        });
        std::mem::forget(q.noted("queue"));
        for (name, f) in [(w!("NookDesk"), desk_proc as unsafe extern "system" fn(_, _, _, _) -> _), (w!("NookWindow"), proc)] {
            let c = WNDCLASSEXW {
                cbSize: std::mem::size_of::<WNDCLASSEXW>() as u32,
                lpfnWndProc: Some(f),
                hInstance: instance(),
                hIcon: LoadIconW(Some(instance()), PCWSTR(1 as _)).unwrap_or_default(),
                lpszClassName: name,
                ..Default::default()
            };
            RegisterClassExW(&c);
        }
        // Not message-only: it has to hear about screens, sessions and a second Nook.
        let h = CreateWindowExW(WS_EX_TOOLWINDOW, w!("NookDesk"), PCWSTR(crate::system::own().as_ptr()), WS_POPUP, 0, 0, 0, 0, None, None, Some(instance()), None);
        DESK.store(h.map(|h| h.0 as isize).unwrap_or(0), Release);
    }
}
/// Swift's main queue rings a bell when it has work; a thread waits for that and passes it on.
unsafe fn follow_swift() {
    let Ok(lib) = GetModuleHandleW(w!("dispatch.dll")) else { return util::log("dispatch.dll isn't here") };
    let (Some(bell), Some(drain)) = (GetProcAddress(lib, PCSTR(b"_dispatch_get_main_queue_handle_4CF\0".as_ptr())), GetProcAddress(lib, PCSTR(b"_dispatch_main_queue_callback_4CF\0".as_ptr()))) else {
        return util::log("Swift's main queue can't be followed");
    };
    let bell: unsafe extern "C" fn() -> HANDLE = std::mem::transmute(bell);
    DRAIN.set(Some(std::mem::transmute::<unsafe extern "system" fn() -> isize, Drain>(drain)));
    let bell = bell().0 as isize;
    std::thread::spawn(move || loop {
        WaitForSingleObject(HANDLE(bell as _), INFINITE);
        let _ = PostMessageW(Some(desk()), WM_MAIN, WPARAM(0), LPARAM(0));
    });
    drain_now();
}
fn drain_now() {
    if let Some(d) = DRAIN.get() {
        unsafe { d(std::ptr::null_mut()) }
    }
}
/// One frame each time the screen is ready for one, and none when nothing moves.
fn follow_screen() {
    let (tx, rx) = std::sync::mpsc::channel::<()>();
    FRAMES.with(|f| *f.borrow_mut() = Some(tx));
    std::thread::spawn(move || {
        while rx.recv().is_ok() {
            unsafe {
                if DwmFlush().is_err() {
                    Sleep(16);
                }
                let _ = PostMessageW(Some(desk()), WM_FRAME, WPARAM(0), LPARAM(0));
            }
        }
    });
}
thread_local! {
    static FRAMES: RefCell<Option<std::sync::mpsc::Sender<()>>> = const { RefCell::new(None) };
    static ASKED: Cell<bool> = const { Cell::new(false) };
}
fn ask_frame() {
    // Before the loop starts nobody is there to ask; it looks for whatever is waiting when it does.
    FRAMES.with(|f| {
        if let Some(f) = &*f.borrow() {
            if !ASKED.replace(true) {
                let _ = f.send(());
            }
        }
    });
}
pub fn run() {
    unsafe {
        follow_swift();
        follow_screen();
        input::start();
        // Anything shown before now has been waiting for this.
        if all().iter().any(|w| w.dirty.get()) {
            ask_frame();
        }
        let mut m = MSG::default();
        while GetMessageW(&mut m, None, 0, 0).0 > 0 {
            each(&m);
        }
    }
}
/// A loop inside the loop, for a question that waits for its answer.
pub fn nested(what: &str) -> Option<Value> {
    if what == "stop" {
        NESTED.set(false);
        unsafe {
            let _ = PostMessageW(Some(desk()), WM_NULL, WPARAM(0), LPARAM(0));
        }
        return Some(json!(true));
    }
    let was = NESTED.replace(true);
    let mut m = MSG::default();
    while NESTED.get() && unsafe { GetMessageW(&mut m, None, 0, 0) }.0 > 0 {
        each(&m);
    }
    NESTED.set(was);
    Some(json!(true))
}
fn each(m: &MSG) {
    unsafe {
        if matches!(m.message, WM_KEYDOWN | WM_KEYUP | WM_SYSKEYDOWN | WM_SYSKEYUP) {
            if let Some(w) = of(m.hwnd) {
                if key(&w, m) {
                    return;
                }
            }
        }
        let _ = TranslateMessage(m);
        DispatchMessageW(m);
    }
}

unsafe extern "system" fn desk_proc(h: HWND, m: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    match m {
        WM_WAKE => {
            WAKING.store(false, Release);
            crate::deliver();
            LRESULT(0)
        }
        WM_MAIN => {
            drain_now();
            LRESULT(0)
        }
        WM_FRAME => {
            ASKED.set(false);
            let now = util::now();
            for w in all() {
                if w.visible.get() && w.dirty.replace(false) {
                    crate::paint(w.id, now);
                }
            }
            draw::pictures::sweep();
            input::look_again();
            LRESULT(0)
        }
        _ => crate::system::heard(h, m, w, l).unwrap_or_else(|| DefWindowProcW(h, m, w, l)),
    }
}

// MARK: What Nook asks of them

pub fn call(what: &str, v: &Value) -> Option<Value> {
    let id = int(v, "id") as i32;
    if what == "new" {
        make(id, v);
        return None;
    }
    if what == "other" {
        return other(v);
    }
    let w = get(id)?;
    unsafe {
        match what {
            "frame" => {
                let (x, y) = (int(v, "x") as i32, int(v, "y") as i32);
                let r = RECT { left: x, top: y, right: x + int(v, "w") as i32, bottom: y + int(v, "h") as i32 };
                w.scale.set(num(v, "scale").max(0.5) as f32);
                w.rect.set(r);
                let _ = SetWindowPos(w.hwnd, None, r.left, r.top, r.right - r.left, r.bottom - r.top, SWP_NOACTIVATE | SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_NOREDRAW);
                w.dirty();
            }
            "scale" => {
                w.scale.set(num(v, "scale").max(0.5) as f32);
                w.dirty();
            }
            "letgo" => {
                if holding() {
                    OWED.set(w.hwnd);
                } else if GetForegroundWindow() == w.hwnd {
                    give_back();
                }
            }
            "show" => show(&w, text(v, "how"), yes(v, "key")),
            "style" => style(&w, v),
            "dirty" => w.dirty(),
            "title" => {
                let t = util::wide(text(v, "title"));
                let _ = SetWindowTextW(w.hwnd, PCWSTR(t.as_ptr()));
            }
            "drag" => {
                let _ = PostMessageW(Some(w.hwnd), WM_HOLD, WPARAM(0), LPARAM(0));
            }
            "size" => {
                let how = match text(v, "how") {
                    "min" => SW_MINIMIZE,
                    _ if IsZoomed(w.hwnd).as_bool() => SW_RESTORE,
                    _ => SW_MAXIMIZE,
                };
                let _ = ShowWindow(w.hwnd, how);
            }
            "close" => {
                ALL.with(|a| a.borrow_mut().remove(&id));
                w.layers.borrow_mut().take();
                let _ = RevokeDragDrop(w.hwnd);
                let _ = DestroyWindow(w.hwnd);
                input::follow();
            }
            _ => {}
        }
    }
    None
}
fn make(id: i32, v: &Value) {
    let (titled, resizable) = (yes(v, "titled"), yes(v, "resizable"));
    unsafe {
        let (style, ex) = if titled {
            (WS_OVERLAPPEDWINDOW & !if resizable { WINDOW_STYLE(0) } else { WS_THICKFRAME | WS_MAXIMIZEBOX }, WS_EX_APPWINDOW)
        } else {
            (WS_POPUP, WS_EX_TOOLWINDOW)
        };
        let Some(h) = CreateWindowExW(ex | WS_EX_NOREDIRECTIONBITMAP, w!("NookWindow"), w!("Nook"), style, 0, 0, 1, 1, None, None, Some(instance()), None).noted("window") else { return };
        let on = BOOL(1);
        let _ = DwmSetWindowAttribute(h, DWMWA_USE_IMMERSIVE_DARK_MODE, (&raw const on).cast(), 4);
        let _ = DwmSetWindowAttribute(h, DWMWA_USE_HOSTBACKDROPBRUSH, (&raw const on).cast(), 4);
        if titled {
            // The whole window is Nook's to draw; the shadow, the corners and the edges to pull are Windows' own.
            let m = MARGINS { cxLeftWidth: 0, cxRightWidth: 0, cyTopHeight: 1, cyBottomHeight: 0 };
            let _ = DwmExtendFrameIntoClientArea(h, &m);
        }
        let corner = if titled { DWMWCP_ROUND } else { DWMWCP_DONOTROUND };
        let _ = DwmSetWindowAttribute(h, DWMWA_WINDOW_CORNER_PREFERENCE, (&raw const corner).cast(), 4);
        let none = if titled { 0x00403c3cu32 } else { 0xFFFFFFFE };
        let _ = DwmSetWindowAttribute(h, DWMWA_BORDER_COLOR, (&raw const none).cast(), 4);
        // Shown and hidden at once: Nook moves its own windows.
        let _ = DwmSetWindowAttribute(h, DWMWA_TRANSITIONS_FORCEDISABLED, (&raw const on).cast(), if titled { 0 } else { 4 });
        let win = Rc::new(Win {
            id,
            hwnd: h,
            titled,
            resizable,
            quiet: yes(v, "quiet"),
            scale: Cell::new(1.),
            rect: Cell::new(RECT::default()),
            visible: Cell::new(false),
            dirty: Cell::new(false),
            drawn: Cell::new(false),
            level: Cell::new(0),
            through: Cell::new(false),
            plain: Cell::new(true),
            open: Cell::new(false),
            least: Cell::new((0, 0)),
            most: Cell::new((0, 0)),
            ratio: Cell::new((0, 0)),
            layers: RefCell::new(None),
            inside: Cell::new(false),
            press: Cell::new((0, 0, 0, 0)),
            held: Cell::new(0),
            leaving: Cell::new(false),
            _drop: RefCell::new(None),
        });
        ALL.with(|a| a.borrow_mut().insert(id, win.clone()));
        let t: IDropTarget = Drops { id, inside: Cell::new(false) }.into();
        let _ = RegisterDragDrop(h, &t);
        *win._drop.borrow_mut() = Some(t);
        SetWindowPos(h, None, 0, 0, 0, 0, SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE).ok();
    }
}
fn style(w: &Rc<Win>, v: &Value) {
    let pair = |a, b| (int(v, a) as i32, int(v, b) as i32);
    w.least.set(pair("minW", "minH"));
    w.most.set(pair("maxW", "maxH"));
    w.ratio.set(pair("ratioW", "ratioH"));
    w.through.set(yes(v, "through"));
    w.plain.set(yes(v, "plain"));
    let was = w.level.replace(int(v, "level"));
    unsafe {
        let keep = if yes(v, "private") { WDA_EXCLUDEFROMCAPTURE } else { WDA_NONE };
        let _ = SetWindowDisplayAffinity(w.hwnd, keep);
        if was != w.level.get() && w.visible.get() {
            let _ = SetWindowPos(w.hwnd, Some(if w.level.get() > 0 { HWND_TOPMOST } else { HWND_NOTOPMOST }), 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER);
        }
    }
    w.let_through(w.through.get() || !w.plain.get() && !w.open.get());
    input::follow();
}
/// The keyboard goes back to whoever had it.
unsafe fn give_back() {
    let to = BEFORE.replace(HWND::default());
    if IsWindow(Some(to)).as_bool() && IsWindowVisible(to).as_bool() && !ours(to) {
        let _ = SetForegroundWindow(to);
    }
}
/// Whether a button pressed on one of Nook's windows is still down. Putting that window away or handing over the keyboard
/// makes Windows take the pointer too, and a drag would end in the middle.
fn holding() -> bool {
    all().iter().any(|w| w.held.get() != 0)
}
/// What had to wait for the button.
fn let_go() {
    if holding() {
        return;
    }
    let owed = OWED.replace(HWND::default());
    for w in all() {
        if w.leaving.replace(false) {
            show(&w, "out", false);
        }
    }
    unsafe {
        if !owed.is_invalid() && GetForegroundWindow() == owed {
            give_back();
        }
    }
}
fn show(w: &Rc<Win>, how: &str, key: bool) {
    unsafe {
        w.leaving.set(how == "out" && w.held.get() != 0);
        if w.leaving.get() {
            return;
        }
        if how == "out" {
            let mine = GetForegroundWindow() == w.hwnd;
            w.visible.set(false);
            w.inside.set(false);
            let _ = ShowWindow(w.hwnd, SW_HIDE);
            if mine {
                give_back();
            }
            input::follow();
            return;
        }
        let new = !w.visible.replace(true);
        if new {
            // Something to show before it is seen.
            w.dirty.set(false);
            crate::paint(w.id, util::now());
        }
        let after = match how {
            "below" => HWND_BOTTOM,
            _ if w.level.get() > 0 => HWND_TOPMOST,
            _ => HWND_TOP,
        };
        let _ = SetWindowPos(w.hwnd, Some(after), 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW | SWP_NOOWNERZORDER | SWP_NOACTIVATE);
        if IsIconic(w.hwnd).as_bool() {
            let _ = ShowWindow(w.hwnd, SW_RESTORE);
        }
        if key {
            focus(w.hwnd);
        }
        input::follow();
    }
}
/// Takes the keyboard. Windows only gives it to whoever was used last, so Nook stands in with the window in front.
pub fn focus(h: HWND) {
    OWED.set(HWND::default());
    unsafe {
        let front = GetForegroundWindow();
        if front == h {
            return;
        }
        if !front.is_invalid() && !ours(front) {
            BEFORE.set(front);
        }
        if !SetForegroundWindow(h).as_bool() || GetForegroundWindow() != h {
            let (me, them) = (GetCurrentThreadId(), GetWindowThreadProcessId(front, None));
            if them != 0 && them != me {
                let _ = AttachThreadInput(me, them, true);
                let _ = BringWindowToTop(h);
                let _ = SetForegroundWindow(h);
                let _ = AttachThreadInput(me, them, false);
            }
            if GetForegroundWindow() != h {
                // A key nobody uses counts as being used.
                let k = |f| INPUT { r#type: INPUT_KEYBOARD, Anonymous: INPUT_0 { ki: KEYBDINPUT { wVk: VIRTUAL_KEY(0xE8), dwFlags: f, ..Default::default() } } };
                SendInput(&[k(KEYBD_EVENT_FLAGS(0)), k(KEYEVENTF_KEYUP)], std::mem::size_of::<INPUT>() as i32);
                let _ = SetForegroundWindow(h);
            }
        }
        let _ = SetFocus(Some(h));
        if GetForegroundWindow() != h {
            util::log("Windows kept the keyboard");
        }
    }
}
/// Another app's window: where it is and whose.
fn other(v: &Value) -> Option<Value> {
    unsafe {
        let h = if v["x"].is_null() { HWND(int(v, "id") as _) } else { GetAncestor(WindowFromPoint(POINT { x: int(v, "x") as i32, y: int(v, "y") as i32 }), GA_ROOT) };
        let (mut r, mut pid) = (RECT::default(), 0);
        if h.is_invalid() || GetWindowRect(h, &mut r).is_err() {
            return None;
        }
        GetWindowThreadProcessId(h, Some(&mut pid));
        Some(json!({"id": h.0 as isize, "pid": pid, "x": r.left, "y": r.top, "w": r.right - r.left, "h": r.bottom - r.top}))
    }
}

pub fn screens() -> Value {
    unsafe extern "system" fn each(m: HMONITOR, _: HDC, _: *mut RECT, l: LPARAM) -> BOOL {
        (*(l.0 as *mut Vec<HMONITOR>)).push(m);
        true.into()
    }
    let mut found: Vec<HMONITOR> = vec![];
    unsafe {
        let _ = EnumDisplayMonitors(None, None, Some(each), LPARAM((&raw mut found) as isize));
        let names = crate::system::displays();
        let mut out: Vec<(bool, Value)> = found
            .into_iter()
            .filter_map(|m| {
                let mut i = MONITORINFOEXW::default();
                i.monitorInfo.cbSize = std::mem::size_of::<MONITORINFOEXW>() as u32;
                GetMonitorInfoW(m, (&raw mut i).cast()).ok().ok()?;
                let (mut x, mut y) = (96, 96);
                let _ = GetDpiForMonitor(m, MDT_EFFECTIVE_DPI, &mut x, &mut y);
                let mut mode = DEVMODEW { dmSize: std::mem::size_of::<DEVMODEW>() as u16, ..Default::default() };
                let _ = EnumDisplaySettingsW(PCWSTR(i.szDevice.as_ptr()), ENUM_CURRENT_SETTINGS, &mut mode);
                let (r, k) = (i.monitorInfo.rcMonitor, i.monitorInfo.rcWork);
                let device = util::narrow(&i.szDevice);
                let (name, own) = names.iter().find(|n| n.0 == device).map(|n| (n.1.clone(), n.2)).unwrap_or(("Display".into(), false));
                // Stays the same from one start to the next, as long as the screen is plugged in where it was.
                let id = device.bytes().fold(7u32, |h, b| h.wrapping_mul(31).wrapping_add(b as u32)) & 0xFFFFFF;
                let main = i.monitorInfo.dwFlags & 1 == 1;
                Some((main, json!({"id": id, "px": [r.left, r.top, r.right - r.left, r.bottom - r.top], "work": [k.left, k.top, k.right - k.left, k.bottom - k.top], "scale": x as f64 / 96., "name": name, "builtin": own, "hertz": mode.dmDisplayFrequency.max(30)})))
            })
            .collect();
        out.sort_by_key(|o| !o.0);
        Value::Array(out.into_iter().map(|o| o.1).collect())
    }
}

// MARK: Drawing them

impl Win {
    pub fn dirty(&self) {
        self.dirty.set(true);
        if self.visible.get() {
            ask_frame();
        }
    }
    /// Lets the pointer past to whatever is behind, or not.
    pub fn let_through(&self, on: bool) {
        unsafe {
            let was = GetWindowLongPtrW(self.hwnd, GWL_EXSTYLE);
            let bits = (WS_EX_TRANSPARENT.0 | WS_EX_LAYERED.0) as isize;
            let new = if on { was | bits } else { was & !bits };
            if new != was {
                SetWindowLongPtrW(self.hwnd, GWL_EXSTYLE, new);
            }
        }
    }
    unsafe fn build(&self) -> Result<Layers> {
        let g = gfx().ok_or(E_FAIL)?;
        let c = &g.compositor;
        let target = c.cast::<ICompositorDesktopInterop>()?.CreateDesktopWindowTarget(self.hwnd, false)?;
        let (root, back, pages, top) = (c.CreateContainerVisual()?, c.CreateContainerVisual()?, c.CreateContainerVisual()?, c.CreateSpriteVisual()?);
        for v in [back.cast::<Visual>()?, pages.cast()?, top.cast()?] {
            root.Children()?.InsertAtTop(&v)?;
        }
        target.SetRoot(&root)?;
        let surface = g.surface(1, 1)?;
        let brush = c.CreateSurfaceBrushWithSurface(&surface)?;
        brush.SetStretch(CompositionStretch::None)?;
        brush.SetHorizontalAlignmentRatio(0.)?;
        brush.SetVerticalAlignmentRatio(0.)?;
        top.SetBrush(&brush)?;
        Ok(Layers { _target: target, back, pages, top, surface, size: Cell::new((1, 1)), glass: Default::default() })
    }
}
/// Nook has drawn a window; this puts it on screen.
pub fn frame(id: i32, bytes: &[u8], moving: bool) {
    let Some(w) = get(id) else { return };
    if let Err(e) = unsafe { put(&w, bytes) } {
        if e.code() == D2DERR_RECREATE_TARGET || e.code() == windows::Win32::Graphics::Dxgi::DXGI_ERROR_DEVICE_REMOVED || e.code() == windows::Win32::Graphics::Dxgi::DXGI_ERROR_DEVICE_RESET {
            util::log("the graphics card came back");
            draw::lost();
            for w in all() {
                w.layers.borrow_mut().take();
                w.dirty();
            }
        } else {
            util::log(&format!("frame: {e}"));
        }
        return;
    }
    if moving {
        w.dirty();
    }
}
unsafe fn put(w: &Rc<Win>, bytes: &[u8]) -> Result<()> {
    let Some(g) = gfx() else { return Ok(()) };
    if w.layers.borrow().is_none() {
        let l = w.build()?;
        *w.layers.borrow_mut() = Some(l);
    }
    let l = w.layers.borrow();
    let l = l.as_ref().unwrap();
    let r = w.rect.get();
    let size = ((r.right - r.left).max(1), (r.bottom - r.top).max(1));
    if size != l.size.get() {
        l.surface.cast::<ICompositionDrawingSurfaceInterop>()?.Resize(SIZE { cx: size.0, cy: size.1 })?;
        let v = Vector2 { X: size.0 as f32, Y: size.1 as f32 };
        l.top.SetSize(v)?;
        l.back.SetSize(v)?;
        l.pages.SetSize(v)?;
        l.size.set(size);
    }
    let holes = draw::frame(&g, &l.surface, bytes, w.scale.get(), crate::system::plain_look())?;
    // The desktop, blurred, through each shape that asked for it.
    let mut glass = l.glass.borrow_mut();
    let mut n = 0;
    let mut pages = vec![];
    for h in holes {
        if let Some(p) = h.page {
            pages.push((p, h));
            continue;
        }
        let Some(b) = &g.backdrop else { continue };
        if glass.len() <= n {
            let v = g.compositor.CreateSpriteVisual()?;
            v.SetBrush(b)?;
            l.back.Children()?.InsertAtTop(&v)?;
            glass.push((v, 0));
        }
        let (v, was) = &mut glass[n];
        v.SetSize(Vector2 { X: size.0 as f32, Y: size.1 as f32 })?;
        v.SetOpacity(h.opacity.clamp(0., 1.))?;
        v.SetIsVisible(true)?;
        if let Some((geo, key)) = &h.shape {
            if key != was {
                v.SetClip(&draw::clip(&g.compositor, geo)?)?;
                *was = *key;
            }
        }
        n += 1;
    }
    for (v, _) in &glass[n..] {
        v.SetIsVisible(false)?;
    }
    drop(glass);
    crate::web::place(w, &l.pages, pages.into_iter().map(|((id, wide, tall), h)| (id, wide, tall, h.place, h.shape.map(|s| s.0), h.opacity)).collect());
    w.drawn.set(true);
    Ok(())
}
/// Sets a page's own layer where the drawing left room for it.
pub fn set(v: &Visual, t: &Matrix3x2, from: f32) -> Result<()> {
    let k = 1. / from;
    v.SetOffset(Vector3 { X: t.M31, Y: t.M32, Z: 0. })?;
    v.SetTransformMatrix(windows_numerics::Matrix4x4 { M11: t.M11 * k, M12: t.M12 * k, M21: t.M21 * k, M22: t.M22 * k, M33: 1., M44: 1., ..Default::default() })
}

// MARK: What happens to them

fn mods() -> i32 {
    let on = |k: VIRTUAL_KEY| unsafe { GetKeyState(k.0 as i32) } < 0;
    on(VK_SHIFT) as i32 | (on(VK_CONTROL) as i32) << 1 | (on(VK_MENU) as i32) << 2 | ((on(VK_LWIN) || on(VK_RWIN)) as i32) << 3 | ((unsafe { GetKeyState(VK_CAPITAL.0 as i32) } & 1) as i32) << 4
}
pub fn buttons() -> i32 {
    let on = |k: VIRTUAL_KEY| unsafe { GetAsyncKeyState(k.0 as i32) } < 0;
    let swap = unsafe { GetSystemMetrics(SM_SWAPBUTTON) } != 0;
    let (l, r) = if swap { (VK_RBUTTON, VK_LBUTTON) } else { (VK_LBUTTON, VK_RBUTTON) };
    on(l) as i32 | (on(r) as i32) << 1 | (on(VK_MBUTTON) as i32) << 2
}
pub fn cursor() -> POINT {
    let mut p = POINT::default();
    let _ = unsafe { GetCursorPos(&mut p) };
    p
}
fn mouse(w: &Win, kind: &str, x: i32, y: i32, more: Value) {
    let r = w.rect.get();
    let mut v = json!({"id": w.id, "kind": kind, "x": x, "y": y, "sx": r.left + x, "sy": r.top + y, "buttons": buttons(), "mods": mods()});
    if let (Some(o), Some(m)) = (v.as_object_mut(), more.as_object()) {
        o.extend(m.clone());
    }
    tell(if kind == "wheel" { "wheel" } else { "mouse" }, v);
}
fn at(l: LPARAM) -> (i32, i32) {
    ((l.0 & 0xFFFF) as i16 as i32, (l.0 >> 16 & 0xFFFF) as i16 as i32)
}

/// What a key would write with nothing held but Shift.
unsafe fn letters(vk: u32, scan: u32, held: i32) -> String {
    let mut state = [0u8; 256];
    if held & 1 != 0 {
        state[VK_SHIFT.0 as usize] = 0x80;
    }
    if held & 16 != 0 {
        state[VK_CAPITAL.0 as usize] = 1;
    }
    let mut b = [0u16; 8];
    let n = ToUnicodeEx(vk, scan, &state, &mut b, 4, Some(GetKeyboardLayout(0)));
    String::from_utf16_lossy(&b[..n.max(0) as usize])
}
/// A key pressed in a web page that Nook may want for itself.
pub fn shortcut(w: &Win, vk: u32) -> bool {
    let held = mods();
    let plain = unsafe { letters(vk, MapVirtualKeyW(vk, MAPVK_VK_TO_VSC), held) };
    tell("key", json!({"id": w.id, "down": true, "vk": vk, "mods": held, "repeat": false, "text": plain, "plain": plain, "page": true})) != 0
}
/// The keyboard comes back from a web page to the window it is in.
pub fn typing_here(h: HWND) {
    unsafe {
        if GetForegroundWindow() == h && GetFocus() != h {
            let _ = SetFocus(Some(h));
        }
    }
}

/// A key, with the letters it makes. False leaves it to Windows.
unsafe fn key(w: &Rc<Win>, m: &MSG) -> bool {
    let vk = m.wParam.0 as i32;
    let down = matches!(m.message, WM_KEYDOWN | WM_SYSKEYDOWN);
    if vk == VK_PROCESSKEY.0 as i32 || vk == VK_PACKET.0 as i32 {
        return false;
    }
    let mut held = mods();
    // Alt+F4 and Alt+Space stay Windows' own.
    if held & 4 != 0 && (vk == VK_F4.0 as i32 || vk == VK_SPACE.0 as i32) && w.titled {
        return false;
    }
    let mut typed = String::new();
    if down {
        let _ = TranslateMessage(m);
        let mut c = MSG::default();
        let mut units = vec![];
        while PeekMessageW(&mut c, Some(m.hwnd), WM_CHAR, WM_DEADCHAR, PM_REMOVE).as_bool() || PeekMessageW(&mut c, Some(m.hwnd), WM_SYSCHAR, WM_SYSDEADCHAR, PM_REMOVE).as_bool() {
            if c.message == WM_CHAR || c.message == WM_SYSCHAR {
                units.push(c.wParam.0 as u16);
            }
        }
        typed = String::from_utf16_lossy(&units);
    }
    let printed = typed.chars().next().is_some_and(|c| c >= ' ' && c != '\u{7f}');
    // Ctrl with Alt is how some keyboards write @ and €.
    if held & 6 == 6 && printed {
        held &= !6;
    }
    if !printed {
        typed.clear();
    }
    let plain = letters(vk as u32, (m.lParam.0 >> 16 & 0xFF) as u32, held);
    let v = json!({"id": w.id, "down": down, "vk": vk, "mods": held, "repeat": down && m.lParam.0 >> 30 & 1 == 1, "text": if typed.is_empty() && held & 14 != 0 { plain.clone() } else { typed }, "plain": plain});
    tell("key", v) != 0
}

unsafe extern "system" fn proc(h: HWND, m: u32, wp: WPARAM, l: LPARAM) -> LRESULT {
    let Some(w) = of(h) else {
        return if m == WM_NCCALCSIZE && wp.0 != 0 { LRESULT(0) } else { DefWindowProcW(h, m, wp, l) };
    };
    match on(&w, m, wp, l) {
        Some(r) => LRESULT(r),
        None => DefWindowProcW(h, m, wp, l),
    }
}
unsafe fn on(w: &Rc<Win>, m: u32, wp: WPARAM, l: LPARAM) -> Option<isize> {
    let h = w.hwnd;
    match m {
        WM_NCCALCSIZE if wp.0 != 0 => {
            if w.titled && IsZoomed(h).as_bool() {
                // Filling the screen, Windows puts the edges just outside it.
                let p = &mut *(l.0 as *mut NCCALCSIZE_PARAMS);
                let mut i = MONITORINFO { cbSize: std::mem::size_of::<MONITORINFO>() as u32, ..Default::default() };
                if GetMonitorInfoW(MonitorFromWindow(h, MONITOR_DEFAULTTONEAREST), &mut i).as_bool() {
                    p.rgrc[0] = i.rcWork;
                }
            }
            Some(0)
        }
        WM_NCHITTEST => {
            let ((x, y), r) = (at(l), w.rect.get());
            if w.resizable && !IsZoomed(h).as_bool() {
                let e = (6. * w.scale.get()) as i32;
                let (a, b, c, d) = (x < r.left + e, x >= r.right - e, y < r.top + e, y >= r.bottom - e);
                let hit = match (a, b, c, d) {
                    (true, _, true, _) => HTTOPLEFT,
                    (_, true, true, _) => HTTOPRIGHT,
                    (true, _, _, true) => HTBOTTOMLEFT,
                    (_, true, _, true) => HTBOTTOMRIGHT,
                    (true, ..) => HTLEFT,
                    (_, true, ..) => HTRIGHT,
                    (_, _, true, _) => HTTOP,
                    (.., true) => HTBOTTOM,
                    _ => HTCLIENT,
                };
                return Some(hit as isize);
            }
            Some(HTCLIENT as isize)
        }
        WM_NCACTIVATE => Some(1),
        WM_NCPAINT if !w.titled => Some(0),
        WM_ERASEBKGND => Some(1),
        WM_PAINT => {
            let _ = ValidateRect(Some(h), None);
            Some(0)
        }
        WM_MOUSEACTIVATE => Some(if w.quiet { MA_NOACTIVATE } else { MA_ACTIVATE } as isize),
        WM_SETCURSOR if (l.0 & 0xFFFF) as u32 == HTCLIENT => {
            input::point();
            Some(1)
        }
        WM_MOUSEMOVE => {
            let (x, y) = at(l);
            // Windows says it moved when only the window did.
            let here = x + (y << 16);
            if !w.inside.replace(true) {
                let mut t = TRACKMOUSEEVENT { cbSize: std::mem::size_of::<TRACKMOUSEEVENT>() as u32, dwFlags: TME_LEAVE, hwndTrack: h, dwHoverTime: 0 };
                let _ = TrackMouseEvent(&mut t);
            } else if MOVING.load(Relaxed) == here as isize {
                return Some(0);
            }
            MOVING.store(here as isize, Relaxed);
            let kind = match w.held.get() {
                0 => "move",
                1 => "drag",
                2 => "rightDrag",
                _ => "otherDrag",
            };
            mouse(w, kind, x, y, Value::Null);
            Some(0)
        }
        WM_MOUSELEAVE => {
            w.inside.set(false);
            if w.held.get() == 0 {
                mouse(w, "leave", -100000, -100000, Value::Null);
            }
            Some(0)
        }
        WM_LBUTTONDOWN | WM_RBUTTONDOWN | WM_MBUTTONDOWN | WM_XBUTTONDOWN | WM_LBUTTONDBLCLK => {
            let (x, y) = at(l);
            let (kind, which) = match m {
                WM_RBUTTONDOWN => ("right", 2),
                WM_MBUTTONDOWN => ("other", 3),
                WM_XBUTTONDOWN => ("other", 3 + (wp.0 >> 16 & 3) as u32),
                _ => ("down", 1),
            };
            let (px, py, n, when) = w.press.get();
            let t = GetMessageTime() as u32;
            let near = (x - px).abs() <= 5 && (y - py).abs() <= 5 && t.wrapping_sub(when) <= GetDoubleClickTime();
            let clicks = if which == 1 && near { n + 1 } else { 1 };
            w.press.set((x, y, if which == 1 { clicks } else { 0 }, t));
            w.held.set(which);
            SetCapture(h);
            mouse(w, kind, x, y, json!({"clicks": clicks, "button": which - 1}));
            Some(0)
        }
        WM_LBUTTONUP | WM_RBUTTONUP | WM_MBUTTONUP | WM_XBUTTONUP => {
            let (x, y) = at(l);
            let kind = match m {
                WM_LBUTTONUP => "up",
                WM_RBUTTONUP => "rightUp",
                _ => "otherUp",
            };
            w.held.set(0);
            let _ = ReleaseCapture();
            mouse(w, kind, x, y, json!({"clicks": w.press.get().2.max(1)}));
            if !w.inside.get() {
                mouse(w, "leave", -100000, -100000, Value::Null);
            }
            let_go();
            Some(0)
        }
        WM_CAPTURECHANGED => {
            // Taken away in the middle of a press: it ends here.
            if HWND(l.0 as _) != h && w.held.replace(0) == 1 {
                let (p, r) = (cursor(), w.rect.get());
                mouse(w, "up", p.x - r.left, p.y - r.top, json!({"clicks": 1}));
                let_go();
            }
            Some(0)
        }
        WM_MOUSEWHEEL | WM_MOUSEHWHEEL => {
            let ((x, y), r) = (at(l), w.rect.get());
            input::wheel(w.id, x - r.left, y - r.top, (wp.0 >> 16 & 0xFFFF) as i16 as f64, m == WM_MOUSEHWHEEL, mods());
            Some(0)
        }
        WM_HOLD => {
            // Follows the pointer until it lets go, as holding a title bar does.
            w.held.set(0);
            let _ = ReleaseCapture();
            let p = cursor();
            DefWindowProcW(h, WM_NCLBUTTONDOWN, WPARAM(HTCAPTION as usize), LPARAM((p.y as isize & 0xFFFF) << 16 | p.x as isize & 0xFFFF));
            let r = w.rect.get();
            let p = cursor();
            mouse(w, "up", p.x - r.left, p.y - r.top, json!({"clicks": 1}));
            let_go();
            Some(0)
        }
        WM_ENTERSIZEMOVE | WM_EXITSIZEMOVE => {
            tell("window", json!({"id": w.id, "what": if m == WM_ENTERSIZEMOVE { "sizing" } else { "sized" }}));
            Some(0)
        }
        WM_GETMINMAXINFO => {
            let i = &mut *(l.0 as *mut MINMAXINFO);
            let (a, b) = (w.least.get(), w.most.get());
            if a.0 > 0 && a.1 > 0 {
                i.ptMinTrackSize = POINT { x: a.0, y: a.1 };
            }
            if b.0 > 0 && b.0 < 30000 {
                i.ptMaxTrackSize = POINT { x: b.0, y: b.1.max(1) };
            }
            Some(0)
        }
        WM_SIZING if w.ratio.get().0 > 0 && w.ratio.get().1 > 0 => {
            let r = &mut *(l.0 as *mut RECT);
            let (a, b) = w.ratio.get();
            // The strip with the title isn't part of the picture.
            let strip = if w.titled { (32. * w.scale.get()) as i32 } else { 0 };
            let (wide, tall) = (r.right - r.left, r.bottom - r.top - strip);
            let edge = wp.0 as u32;
            if edge == WMSZ_TOP || edge == WMSZ_BOTTOM {
                r.right = r.left + (tall as i64 * a as i64 / b as i64) as i32;
            } else {
                let t = (wide as i64 * b as i64 / a as i64) as i32 + strip;
                if edge == WMSZ_TOPLEFT || edge == WMSZ_TOPRIGHT { r.top = r.bottom - t } else { r.bottom = r.top + t }
            }
            Some(1)
        }
        WM_WINDOWPOSCHANGED => {
            let p = &*(l.0 as *const WINDOWPOS);
            if p.flags.0 & (SWP_NOMOVE | SWP_NOSIZE).0 != (SWP_NOMOVE | SWP_NOSIZE).0 && !IsIconic(h).as_bool() {
                let mut r = RECT::default();
                let _ = GetWindowRect(h, &mut r);
                if w.titled && IsZoomed(h).as_bool() {
                    let mut c = RECT::default();
                    let mut o = POINT::default();
                    let _ = GetClientRect(h, &mut c);
                    let _ = ClientToScreen(h, &mut o);
                    r = RECT { left: o.x, top: o.y, right: o.x + c.right, bottom: o.y + c.bottom };
                }
                if r != w.rect.get() {
                    w.rect.set(r);
                    tell("window", json!({"id": w.id, "what": "moved", "x": r.left, "y": r.top, "w": r.right - r.left, "h": r.bottom - r.top}));
                    // Drawn now, not at the next frame, so its edge and what is in it stay together.
                    if w.visible.get() {
                        w.dirty.set(false);
                        crate::paint(w.id, util::now());
                    }
                }
            }
            Some(0)
        }
        WM_DPICHANGED => Some(0),
        WM_ACTIVATE => {
            let on = (wp.0 & 0xFFFF) as u32 != WA_INACTIVE;
            if on {
                let from = HWND(l.0 as _);
                if !from.is_invalid() && !ours(from) {
                    BEFORE.set(from);
                }
                let _ = SetFocus(Some(h));
            }
            tell("window", json!({"id": w.id, "what": if on { "focus" } else { "unfocus" }}));
            Some(0)
        }
        WM_CLOSE => {
            tell("window", json!({"id": w.id, "what": "close"}));
            Some(0)
        }
        WM_SYSCOMMAND if wp.0 as u32 & 0xFFF0 == SC_KEYMENU => Some(0),
        WM_IME_SETCONTEXT => Some(DefWindowProcW(h, m, wp, LPARAM(l.0 & !(ISC_SHOWUICOMPOSITIONWINDOW as isize))).0),
        WM_IME_STARTCOMPOSITION => {
            caret(w);
            Some(0)
        }
        WM_IME_COMPOSITION => {
            let c = ImmGetContext(h);
            let read = |what| {
                let n = ImmGetCompositionStringW(c, what, None, 0);
                let mut b = vec![0u16; n.max(0) as usize / 2];
                ImmGetCompositionStringW(c, what, Some(b.as_mut_ptr().cast()), n.max(0) as u32);
                String::from_utf16_lossy(&b)
            };
            if l.0 as u32 & GCS_RESULTSTR.0 != 0 {
                tell("commit", json!({"id": w.id, "text": read(GCS_RESULTSTR)}));
            }
            if l.0 as u32 & GCS_COMPSTR.0 != 0 {
                tell("compose", json!({"id": w.id, "text": read(GCS_COMPSTR)}));
            }
            let _ = ImmReleaseContext(h, c);
            caret(w);
            Some(0)
        }
        WM_IME_ENDCOMPOSITION => {
            tell("compose", json!({"id": w.id, "text": ""}));
            Some(0)
        }
        // Letters that came without a key: the emoji panel, dictation, another app typing for you.
        WM_CHAR => {
            if let Some(c) = char::from_u32(wp.0 as u32).filter(|c| *c >= ' ' && *c != '\u{7f}') {
                tell("commit", json!({"id": w.id, "text": c.to_string()}));
            } else if (0xD800..0xDC00).contains(&wp.0) {
                HIGH.set(wp.0 as u16);
            } else if (0xDC00..0xE000).contains(&wp.0) {
                tell("commit", json!({"id": w.id, "text": String::from_utf16_lossy(&[HIGH.get(), wp.0 as u16])}));
            }
            Some(0)
        }
        WM_GETOBJECT => None,
        _ => None,
    }
}
thread_local! { static HIGH: Cell<u16> = const { Cell::new(0) }; }

/// Where typing is happening, so what Windows offers stands beside it.
pub fn typing(v: &Value) {
    CARET.set((int(v, "id") as i32, num(v, "x") as i32, num(v, "y") as i32, num(v, "h") as i32));
    if let Some(w) = get(int(v, "id") as i32) {
        caret(&w);
    }
}
fn caret(w: &Win) {
    let (id, x, y, tall) = CARET.get();
    if id != w.id {
        return;
    }
    unsafe {
        let c = ImmGetContext(w.hwnd);
        if c.is_invalid() {
            return;
        }
        let area = RECT { left: x, top: y, right: x + 2, bottom: y + tall };
        let _ = ImmSetCandidateWindow(c, &CANDIDATEFORM { dwIndex: 0, dwStyle: CFS_EXCLUDE, ptCurrentPos: POINT { x, y: y + tall }, rcArea: area });
        let _ = ImmSetCompositionWindow(c, &COMPOSITIONFORM { dwStyle: CFS_POINT, ptCurrentPos: POINT { x, y }, rcArea: area });
        let _ = ImmReleaseContext(w.hwnd, c);
    }
}

// MARK: Things dropped on them

#[implement(IDropTarget)]
struct Drops {
    id: i32,
    inside: Cell<bool>,
}
impl Drops {
    fn say(&self, kind: &str, p: &POINTL, more: Value) -> i32 {
        let Some(w) = get(self.id) else { return 0 };
        let r = w.rect.get();
        let mut v = json!({"id": self.id, "kind": kind, "x": p.x - r.left, "y": p.y - r.top, "sx": p.x, "sy": p.y});
        if let (Some(o), Some(m)) = (v.as_object_mut(), more.as_object()) {
            o.extend(m.clone());
        }
        tell("drop", v)
    }
    unsafe fn effect(op: i32, e: *mut DROPEFFECT) {
        // Copying is what everything here does, whatever Shift says.
        *e = if op != 0 && (*e).contains(DROPEFFECT_COPY) { DROPEFFECT_COPY } else if op != 0 { DROPEFFECT(e.read().0 & (DROPEFFECT_LINK.0 | DROPEFFECT_MOVE.0)) } else { DROPEFFECT_NONE };
    }
}
#[allow(non_snake_case)]
impl IDropTarget_Impl for Drops_Impl {
    fn DragEnter(&self, d: Ref<'_, IDataObject>, _: MODIFIERKEYS_FLAGS, p: &POINTL, e: *mut DROPEFFECT) -> Result<()> {
        let (files, text) = d.as_ref().map(|d| unsafe { crate::clip::carried(d) }).unwrap_or_default();
        self.inside.set(true);
        let mut v = json!({"files": files});
        if let Some(t) = text {
            v["text"] = json!(t);
        }
        unsafe { Drops::effect(self.say("enter", p, v), e) };
        Ok(())
    }
    fn DragOver(&self, _: MODIFIERKEYS_FLAGS, p: &POINTL, e: *mut DROPEFFECT) -> Result<()> {
        unsafe { Drops::effect(self.say("over", p, Value::Null), e) };
        Ok(())
    }
    fn DragLeave(&self) -> Result<()> {
        if self.inside.replace(false) {
            self.say("leave", &POINTL { x: -100000, y: -100000 }, Value::Null);
        }
        Ok(())
    }
    fn Drop(&self, _: Ref<'_, IDataObject>, _: MODIFIERKEYS_FLAGS, p: &POINTL, e: *mut DROPEFFECT) -> Result<()> {
        self.inside.set(false);
        unsafe { Drops::effect(self.say("drop", p, Value::Null), e) };
        Ok(())
    }
}
