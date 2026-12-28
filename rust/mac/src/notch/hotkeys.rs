//! Keys that work in any app: the shortcuts you choose, and Esc and the arrows while the pointer is in the open notch.

use crate::prefs;
use objc2_app_kit::NSEventModifierFlags;
use std::{
    cell::{Cell, RefCell},
    collections::HashMap,
    ffi::c_void,
    ptr,
    rc::Rc,
};

/// "45:1572864:N": the key, what is held with it, and what to call it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Shortcut {
    pub key: u32,
    pub mods: usize,
    pub name: String,
}

impl Shortcut {
    pub fn parse(saved: &str) -> Option<Self> {
        let mut p = saved.splitn(3, ':');
        Some(Self { key: p.next()?.parse().ok()?, mods: p.next()?.parse().ok()?, name: p.next()?.into() })
    }
    /// "⌥⌘N"
    pub fn label(&self) -> String {
        let f = NSEventModifierFlags(self.mods);
        let signs = [
            (NSEventModifierFlags::Control, "⌃"),
            (NSEventModifierFlags::Option, "⌥"),
            (NSEventModifierFlags::Shift, "⇧"),
            (NSEventModifierFlags::Command, "⌘"),
        ];
        signs.iter().filter(|(m, _)| f.contains(*m)).map(|(_, s)| *s).chain([self.name.as_str()]).collect()
    }
    fn carbon(&self) -> u32 {
        let f = NSEventModifierFlags(self.mods);
        let codes = [
            (NSEventModifierFlags::Command, 1 << 8),
            (NSEventModifierFlags::Shift, 1 << 9),
            (NSEventModifierFlags::Option, 1 << 11),
            (NSEventModifierFlags::Control, 1 << 12),
        ];
        codes.iter().filter(|(m, _)| f.contains(*m)).map(|(_, c)| c).sum()
    }
}

// Carbon's hot keys: still the only way to be told of one key without watching them all.
#[repr(C)]
#[derive(Clone, Copy)]
struct KeyId {
    signature: u32,
    id: u32,
}
#[repr(C)]
struct EventType {
    class: u32,
    kind: u32,
}
type Ref = *mut c_void;
type Handler = extern "C" fn(Ref, Ref, *mut c_void) -> i32;
#[link(name = "Carbon", kind = "framework")]
unsafe extern "C" {
    fn GetApplicationEventTarget() -> Ref;
    fn InstallEventHandler(
        target: Ref,
        handler: Handler,
        n: usize,
        types: *const EventType,
        user: *mut c_void,
        out: *mut Ref,
    ) -> i32;
    fn RegisterEventHotKey(key: u32, mods: u32, id: KeyId, target: Ref, options: u32, out: *mut Ref) -> i32;
    fn UnregisterEventHotKey(r: Ref) -> i32;
    fn GetEventParameter(
        e: Ref,
        name: u32,
        kind: u32,
        actual: *mut u32,
        size: usize,
        got: *mut usize,
        out: *mut c_void,
    ) -> i32;
}
const fn code(s: &[u8; 4]) -> u32 {
    u32::from_be_bytes(*s)
}

struct Held(Ref);
impl Drop for Held {
    fn drop(&mut self) {
        // SAFETY: it was registered when this was made, and is let go of once.
        unsafe { UnregisterEventHotKey(self.0) };
    }
}

type Act = Rc<dyn Fn()>;
#[derive(Default)]
struct Keys {
    on: RefCell<HashMap<u32, (Held, Act)>>,
    installed: Cell<bool>,
    last: RefCell<Vec<String>>,
    nine: Cell<bool>,
}
thread_local! {
    static KEYS: Keys = Keys::default();
}

extern "C" fn pressed(_: Ref, event: Ref, _: *mut c_void) -> i32 {
    let mut id = KeyId { signature: 0, id: 0 };
    let size = size_of::<KeyId>();
    // SAFETY: the event is the one being handled, and there is room for exactly what is asked for.
    let status = unsafe {
        GetEventParameter(
            event,
            code(b"----"),
            code(b"hkid"),
            ptr::null_mut(),
            size,
            ptr::null_mut(),
            ptr::from_mut(&mut id).cast(),
        )
    };
    if status == 0 {
        // Carbon calls this on the main thread, where the keys are.
        let act = KEYS.with(|k| k.on.borrow().get(&id.id).map(|(_, a)| a.clone()));
        if let Some(a) = act {
            a();
        }
    }
    0
}

/// Checks must never take a key from whoever is using this Mac.
fn quiet() -> bool {
    cfg!(feature = "check")
}

fn add(id: u32, s: &Shortcut, act: Act) -> bool {
    if quiet() {
        return true;
    }
    KEYS.with(|k| {
        // SAFETY: called with what the headers ask for; the handler and the types outlive the call.
        unsafe {
            let target = GetApplicationEventTarget();
            if !k.installed.replace(true) {
                let kind = EventType { class: code(b"keyb"), kind: 5 };
                InstallEventHandler(target, pressed, 1, &raw const kind, ptr::null_mut(), ptr::null_mut());
            }
            let mut r = ptr::null_mut();
            let name = KeyId { signature: code(b"NOOK"), id };
            let ok = RegisterEventHotKey(s.key, s.carbon(), name, target, 0, &raw mut r) == 0 && !r.is_null();
            if ok {
                k.on.borrow_mut().insert(id, (Held(r), act));
            }
            ok
        }
    })
}
fn remove(id: u32) {
    let gone = KEYS.with(|k| k.on.borrow_mut().remove(&id));
    drop(gone);
}

/// Every shortcut there is something for, by its setting.
type Binding = (&'static str, fn());
fn bindings() -> Vec<Binding> {
    let mut out: Vec<Binding> = vec![("shortcut.notch", || super::notch().toggle(None, true))];
    let tools: [Binding; 6] = [
        ("timer", || super::notch().reveal("timer", true)),
        ("plan", || super::notch().reveal("plan", true)),
        ("clipboard", || super::notch().flip("clipboard")),
        ("tray", || super::notch().flip("tray")),
        ("book", crate::tools::book::toggle_from_keyboard),
        ("flick", || super::notch().flip("flick")),
    ];
    let names = [
        ("timer", "shortcut.timer"),
        ("plan", "shortcut.plan"),
        ("clipboard", "shortcut.clipboard"),
        ("tray", "shortcut.tray"),
        ("book", "shortcut.book"),
        ("flick", "shortcut.flick"),
    ];
    for ((id, act), (_, key)) in tools.into_iter().zip(names) {
        if super::strip::made(id).is_some() {
            out.push((key, act));
        }
    }
    out
}

/// Takes up what Settings says, if that has changed.
pub fn reload() {
    nine(prefs::bool("clipboard.quick") && prefs::bool("clipboard.show"));
    let all = bindings();
    let saved: Vec<String> = all.iter().map(|(k, _)| prefs::string(k)).collect();
    if KEYS.with(|k| std::mem::replace(&mut *k.last.borrow_mut(), saved.clone()) == saved) {
        return;
    }
    for (i, ((_, act), saved)) in all.into_iter().zip(saved).enumerate() {
        let id = 1 + i as u32;
        remove(id);
        if let Some(s) = Shortcut::parse(&saved) {
            add(id, &s, Rc::new(act));
        }
    }
}

/// ⌃⌘1–9 paste the last nine things you copied, while that is asked for.
fn nine(on: bool) {
    const FIRST: u32 = 300;
    let mods = NSEventModifierFlags::Control | NSEventModifierFlags::Command;
    if KEYS.with(|k| k.nine.replace(on)) == on {
        return;
    }
    for (i, key) in [18, 19, 20, 21, 23, 22, 26, 28, 25].into_iter().enumerate() {
        let id = FIRST + i as u32;
        if on {
            let s = Shortcut { key, mods: mods.0, name: String::new() };
            add(id, &s, Rc::new(move || crate::tools::clipboard::quick(i + 1)));
        } else {
            remove(id);
        }
    }
}

const ESCAPE: u32 = 250;
const ARROWS: u32 = 200;

fn plain(key: u32) -> Shortcut {
    Shortcut { key, mods: 0, name: String::new() }
}
pub fn escape(act: Option<fn()>) {
    let has = KEYS.with(|k| k.on.borrow().contains_key(&ESCAPE));
    match act {
        Some(a) if !has => {
            add(ESCAPE, &plain(53), Rc::new(a));
        }
        None => remove(ESCAPE),
        _ => {}
    }
}
/// ← → ↑ ↓ while the pointer is in the notch and the keyboard is elsewhere.
pub fn arrows(act: Option<fn(u16)>) {
    let has = KEYS.with(|k| k.on.borrow().contains_key(&ARROWS));
    match act {
        Some(a) if !has => {
            for i in 0..4 {
                add(ARROWS + i, &plain(123 + i), Rc::new(move || a(123 + i as u16)));
            }
        }
        None => (0..4).for_each(|i| remove(ARROWS + i)),
        _ => {}
    }
}

#[cfg(test)]
mod tests {
    use super::Shortcut;
    #[test]
    fn shortcuts_read_as_the_swift_app_saves_them() {
        let s = Shortcut::parse("45:1572864:N").unwrap();
        assert_eq!((s.label().as_str(), s.key, s.carbon()), ("⌥⌘N", 45, (1 << 8) | (1 << 11)));
        assert_eq!(Shortcut::parse(""), None);
    }
}
