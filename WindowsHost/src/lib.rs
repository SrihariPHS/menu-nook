//! Nook's hands on Windows. Nook itself is the Mac's own Swift source; it asks for what it needs by name through
//! `nook_call`, writes each frame down for `draw` to paint, and hears what happens through one callback.
#![allow(clippy::missing_safety_doc, unsafe_op_in_unsafe_fn, clippy::too_many_arguments)]
#![cfg(windows)]

mod apps;
mod camera;
mod clip;
mod draw;
mod files;
mod fonts;
mod input;
mod link;
mod mail;
mod media;
mod notices;
mod pdf;
mod pick;
mod power;
mod sound;
mod stats;
mod system;
mod update;
mod util;
mod web;
mod window;

use serde_json::{json, Value};
use std::cell::{Cell, RefCell};
use std::collections::VecDeque;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::{Mutex, OnceLock};

type Heard = extern "C" fn(*const u8, isize, *const u8, isize) -> i32;
type Paint = extern "C" fn(i32, f64);
type Solid = extern "C" fn(i32, f64, f64) -> i32;
static DOORS: OnceLock<(Heard, Paint, Solid)> = OnceLock::new();
static WAITING: Mutex<VecDeque<(String, Value)>> = Mutex::new(VecDeque::new());

thread_local! {
    static BUSY: Cell<bool> = const { Cell::new(false) };
    static LATER: RefCell<VecDeque<(String, Value)>> = const { RefCell::new(VecDeque::new()) };
}

/// Tells Nook something, from the main thread. It may answer with a number.
///
/// Showing a window or changing who has the pointer makes Windows deliver more on the spot, while Nook is still in the
/// middle of the last thing. A Mac never does that to a press or a drag, and Swift stops the app over it, so those wait
/// their turn. What Nook has to hear at once, such as a window that moved, still gets through.
pub fn tell(name: &str, v: Value) -> i32 {
    if BUSY.get() && matches!(name, "mouse" | "wheel" | "global") {
        if util::watched() {
            util::log(&format!("early: {name} {} during {}", util::text(&v, "kind"), util::now_doing()));
        }
        LATER.with_borrow_mut(|l| {
            // Only where the pointer got to matters, not each step on the way.
            let kind = &v["kind"];
            if matches!(kind.as_str(), Some("move" | "drag")) && l.back().is_some_and(|(n, b)| n == name && b["kind"] == *kind && b["id"] == v["id"]) {
                l.pop_back();
            }
            l.push_back((name.into(), v));
        });
        return 0;
    }
    let was = BUSY.replace(true);
    let r = hand(name, v);
    if !was {
        catch_up();
    }
    BUSY.set(was);
    r
}
fn hand(name: &str, v: Value) -> i32 {
    let Some(d) = DOORS.get() else { return 0 };
    let j = if v.is_null() { vec![] } else { v.to_string().into_bytes() };
    (d.0)(name.as_ptr(), name.len() as isize, j.as_ptr(), j.len() as isize)
}
fn catch_up() {
    while let Some((n, v)) = LATER.with_borrow_mut(|l| l.pop_front()) {
        hand(&n, v);
    }
}
/// For what waits on purpose until somebody has answered, dropped or chosen: presses reach Nook meanwhile.
pub fn meanwhile<T>(f: impl FnOnce() -> T) -> T {
    catch_up();
    let was = BUSY.replace(false);
    let r = f();
    BUSY.set(was);
    r
}
/// Tells Nook something from any thread. It hears about it on its own.
pub fn post(name: &str, v: Value) {
    WAITING.lock().unwrap().push_back((name.into(), v));
    window::wake();
}
/// The answer to something Nook asked for and didn't wait for.
pub fn answer(ask: i64, v: Value) {
    post("answer", json!({"ask": ask, "value": v}));
}
/// Hands over whatever other threads have posted.
pub fn deliver() {
    while let Some((n, v)) = { WAITING.lock().unwrap().pop_front() } {
        if n == "opened" {
            apps::opened(v.as_str().unwrap_or(""));
        } else {
            tell(&n, v);
            if n == "camera.frame" {
                camera::taken();
            }
        }
    }
}
pub fn paint(id: i32, now: f64) {
    if let Some(d) = DOORS.get() {
        (d.1)(id, now)
    }
}
pub fn solid(id: i32, x: f64, y: f64) -> bool {
    DOORS.get().is_some_and(|d| (d.2)(id, x, y) != 0)
}

unsafe fn bytes<'a>(p: *const u8, n: isize) -> &'a [u8] {
    if p.is_null() || n <= 0 { &[] } else { std::slice::from_raw_parts(p, n as usize) }
}
/// Nothing that goes wrong in here may take Nook with it.
fn safely<T>(what: &str, f: impl FnOnce() -> T) -> Option<T> {
    catch_unwind(AssertUnwindSafe(f)).map_err(|_| util::log(&format!("failed: {what}"))).ok()
}

#[no_mangle]
pub extern "C" fn nook_start(heard: Heard, paint: Paint, solid: Solid) -> i32 {
    let _ = DOORS.set((heard, paint, solid));
    std::panic::set_hook(Box::new(|i| util::log(&format!("panic: {i}"))));
    safely("start", system::start);
    1
}
#[no_mangle]
pub unsafe extern "C" fn nook_call(name: *const u8, n: isize, data: *const u8, m: isize, size: *mut isize) -> *mut u8 {
    let name = std::str::from_utf8(bytes(name, n)).unwrap_or("");
    let v: Value = serde_json::from_slice(bytes(data, m)).unwrap_or(Value::Null);
    util::doing(name);
    let done = safely(name, || call(name, &v));
    util::doing("");
    let Some(Some(out)) = done else { return std::ptr::null_mut() };
    let b = out.to_string().into_bytes().into_boxed_slice();
    *size = b.len() as isize;
    Box::into_raw(b) as *mut u8
}
#[no_mangle]
pub unsafe extern "C" fn nook_free(p: *mut u8, n: isize) {
    drop(Box::from_raw(std::ptr::slice_from_raw_parts_mut(p, n as usize)))
}
#[no_mangle]
pub unsafe extern "C" fn nook_measure(s: *const u16, n: isize, font: *const f32, out: *mut f32) {
    let (s, f, out) = (std::slice::from_raw_parts(s, n as usize), std::slice::from_raw_parts(font, 5), std::slice::from_raw_parts_mut(out, n as usize + 1));
    safely("measure", || fonts::measure(s, f, out));
}
#[no_mangle]
pub unsafe extern "C" fn nook_frame(id: i32, p: *const u8, n: isize, moving: i32) {
    safely("frame", || window::frame(id, bytes(p, n), moving != 0));
}
#[no_mangle]
pub unsafe extern "C" fn nook_picture(p: *const u8, n: isize, w: i32, h: i32, ow: *mut i32, oh: *mut i32) -> i64 {
    match safely("picture", || draw::pictures::add(bytes(p, n), w, h)) {
        Some(Some((id, w, h))) => {
            (*ow, *oh) = (w, h);
            id
        }
        _ => 0,
    }
}
/// The pixels of a picture, blue, green, red and alpha already multiplied in.
#[no_mangle]
pub unsafe extern "C" fn nook_pixels(id: i64, out: *mut u8, n: isize) -> i32 {
    draw::pictures::with(id, |p| {
        let k = p.pixels.len().min(n as usize);
        std::ptr::copy_nonoverlapping(p.pixels.as_ptr(), out, k);
        k as i32
    })
    .unwrap_or(0)
}
#[no_mangle]
pub extern "C" fn nook_drop(id: i64) {
    draw::pictures::drop(id)
}
#[no_mangle]
pub extern "C" fn nook_run() {
    window::run()
}

/// Everything Nook can ask for, by the first part of its name.
fn call(name: &str, v: &Value) -> Option<Value> {
    let (kind, rest) = name.split_once('.').unwrap_or((name, ""));
    let out = match kind {
        "window" => window::call(rest, v),
        "loop" if rest == "stop" => window::nested(rest),
        "loop" => meanwhile(|| window::nested(rest)),
        "screens" => Some(window::screens()),
        "cursor" | "typing" | "pointer" | "idle" | "keys" | "hotkey" | "menu" => input::call(kind, rest, v),
        "clip" => clip::call(rest, v),
        "drag" => meanwhile(|| clip::drag(v)),
        "app" | "process" | "front" | "self" => apps::call(kind, rest, v),
        "file" | "folder" | "look" => files::call(kind, rest, v),
        "picture" => draw::pictures::call(rest, v),
        "pick" => meanwhile(|| pick::call(kind, rest, v)),
        "colour" | "people" | "words" => pick::call(kind, rest, v),
        "sound" | "screen" | "say" => sound::call(kind, rest, v),
        "power" => power::call(rest, v),
        "tray" | "notice" => notices::call(kind, rest, v),
        "stats" => stats::call(rest, v),
        "music" => media::call(rest, v),
        "camera" => camera::call(rest, v),
        "pdf" => pdf::call(rest, v),
        "port" => system::port(v),
        "flick" => link::call(rest, v),
        "mail" => mail::call(rest, v),
        "web" => web::call(rest, v),
        _ => {
            util::log(&format!("unknown: {name}"));
            None
        }
    };
    // Whoever waits is told, even when there is nothing to say.
    if let (None, Some(ask)) = (&out, v["ask"].as_i64()) {
        if !matches!(kind, "web" | "music" | "mail" | "camera" | "pdf" | "pick" | "colour" | "people" | "words" | "file" | "app") {
            answer(ask, Value::Null);
        }
    }
    out
}
