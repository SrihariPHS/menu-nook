//! Acts out steps for `scripts/check.sh`, inside a copy of Nook that has its own settings, files and pasteboard. Presses
//! and keys are made here and given straight to Nook's own windows: nobody's real pointer or keyboard is touched.

use crate::{
    app::{self, POINTER, after},
    notch::{notch, rect, stage::Part},
};
use nook_core::Point;
use objc2::rc::Retained;
use objc2_app_kit::{NSApplication, NSEvent, NSEventModifierFlags, NSEventType, NSWindow};
use objc2_core_foundation::CGPoint;
use objc2_foundation::{NSData, NSProcessInfo, NSString};
use std::{env, process::Command};

thread_local! {
    /// The menu that would be down, for `choose`.
    pub static MENU: std::cell::RefCell<Vec<crate::ui::menu::Line>> = const { std::cell::RefCell::new(Vec::new()) };
}

pub fn start() {
    let steps = env::var("NOOK_STEPS").unwrap_or_default();
    let steps: Vec<String> = steps.split(';').map(|s| s.trim().to_owned()).filter(|s| !s.is_empty()).collect();
    after(0.4, move || run(steps.into_iter()));
}

fn run(mut steps: std::vec::IntoIter<String>) {
    let Some(s) = steps.next() else { return };
    let wait = step(&s);
    after(wait, move || run(steps));
}

fn step(s: &str) -> f64 {
    let (what, rest) = s.split_once(' ').unwrap_or((s, ""));
    let n = notch();
    match what {
        "wait" => return rest.parse().unwrap_or(0.5),
        "open" => {
            // Under the pointer it is given, so where the real one happens to be changes nothing.
            if let Some(i) = n.islands.borrow().first() {
                let t = i.target();
                POINTER.with(|p| p.set(Some(Point::new(t.mid_x(), t.mid_y()))));
            }
            n.show(None, false, false, None);
        }
        "close" => n.hide(true),
        "page" => n.activate(rest, false),
        "hover" => {
            if let Some(i) = n.islands.borrow().first() {
                let t = i.target();
                POINTER.with(|p| p.set(Some(Point::new(t.mid_x(), t.mid_y()))));
            }
            let e = event(NSEventType::MouseMoved, Point::default(), None);
            if let (Some(i), Some(e)) = (n.islands.borrow().first(), e) {
                i.view().mouseMoved(&e);
            }
        }
        "away" => {
            POINTER.with(|p| p.set(Some(Point::new(40.0, 40.0))));
            n.left();
        }
        "in" => {
            if let Some(w) = n.window() {
                let f = rect(w.frame());
                POINTER.with(|p| p.set(Some(Point::new(f.mid_x(), f.max_y() - 60.0))));
                n.inside();
            }
        }
        "type" => rest.chars().for_each(|c| key(0, &c.to_string(), NSEventModifierFlags::empty())),
        "key" => {
            let mut mods = NSEventModifierFlags::empty();
            let mut name = rest;
            if let Some(r) = rest.strip_prefix("cmd+") {
                (mods, name) = (NSEventModifierFlags::Command, r);
            }
            let codes = [
                ("esc", 53, "\u{1b}"),
                ("return", 36, "\r"),
                ("left", 123, "\u{f702}"),
                ("right", 124, "\u{f703}"),
                ("down", 125, "\u{f701}"),
                ("up", 126, "\u{f700}"),
                ("space", 49, " "),
                ("delete", 51, "\u{7f}"),
            ];
            let (code, c) = codes.iter().find(|k| k.0 == name).map_or((0, name), |k| (k.1, k.2));
            key(code, c, mods);
        }
        "press" => press(rest, false),
        // A link, as `nook …` would send it.
        "link" => {
            if let Some(c) = nook_core::Command::from_args(&rest.split(' ').map(str::to_owned).collect::<Vec<_>>()) {
                crate::tools::perform(&c);
            }
        }
        // Another app copies something: `copy words hello`, `copy secret …`, `copy file /path` or `copy picture /path`.
        "copy" => {
            let (kind, what) = rest.split_once(' ').unwrap_or((rest, ""));
            let b = crate::clip::board();
            match kind {
                "file" => {
                    b.clearContents();
                    crate::clip::put_files(&b, &[what.to_owned()]);
                }
                "picture" => {
                    b.clearContents();
                    let data = NSData::with_bytes(&std::fs::read(what).unwrap_or_default());
                    // SAFETY: a constant that lives as long as AppKit.
                    b.setData_forType(Some(&data), unsafe { objc2_app_kit::NSPasteboardTypePNG });
                }
                _ => crate::clip::put(what),
            }
            if kind == "secret" {
                b.setString_forType(&NSString::from_str(""), &NSString::from_str("org.nspasteboard.ConcealedType"));
            }
            crate::tools::clipboard::check();
        }
        "copied" => {
            // SAFETY: a constant that lives as long as AppKit.
            let words = crate::clip::board().stringForType(unsafe { objc2_app_kit::NSPasteboardTypeString });
            println!("on the clipboard: {}", words.map(|w| w.to_string()).unwrap_or_default());
        }
        "shot" => shot(rest),
        "state" => {
            let s = n.state.borrow();
            println!(
                "open={} page={} size={:.0}x{:.0} held={} pinned={} query={:?}",
                s.open, s.page, s.size.width, s.size.height, s.held, s.pinned, s.query
            );
        }
        "words" => {
            for part in Part::ALL {
                if let Some(w) = n.with(part, |c| c.words()) {
                    println!("{part:?}: {}", w.join(" | "));
                }
            }
            if let Some(w) = n.islands.borrow().first().and_then(|i| i.words()) {
                println!("Island: {}", w.join(" | "));
            }
        }
        "focus" => n.focus(rest),
        // Right-clicks a thing by name, then picks from its menu.
        "menu" => press(rest, true),
        "choose" => {
            use crate::ui::menu::Line;
            fn find(lines: &[Line], name: &str) -> Option<crate::ui::Act> {
                lines.iter().find_map(|l| match l {
                    Line::Do(w, _, a) | Line::Tick(w, _, a) if w.starts_with(name) => Some(a.clone()),
                    Line::More(_, _, all) => find(all, name),
                    _ => None,
                })
            }
            match MENU.with_borrow(|m| find(m, rest)) {
                Some(a) => a(),
                None => println!("nothing called {rest:?} to choose"),
            }
        }
        "quit" => NSApplication::sharedApplication(app::mtm()).terminate(None),
        _ => println!("unknown step: {s}"),
    }
    0.05
}

fn event(kind: NSEventType, at: Point, w: Option<&NSWindow>) -> Option<Retained<NSEvent>> {
    NSEvent::mouseEventWithType_location_modifierFlags_timestamp_windowNumber_context_eventNumber_clickCount_pressure(
        kind,
        CGPoint::new(at.x, at.y),
        NSEventModifierFlags::empty(),
        NSProcessInfo::processInfo().systemUptime(),
        w.map_or(0, NSWindow::windowNumber),
        None,
        0,
        1,
        1.0,
    )
}

fn key(code: u16, c: &str, mods: NSEventModifierFlags) {
    let Some(w) = notch().window() else { return println!("no window for a key") };
    let c = NSString::from_str(c);
    let e = NSEvent::keyEventWithType_location_modifierFlags_timestamp_windowNumber_context_characters_charactersIgnoringModifiers_isARepeat_keyCode(
        NSEventType::KeyDown, CGPoint::ZERO, mods, NSProcessInfo::processInfo().systemUptime(), w.windowNumber(), None, &c, &c, false, code,
    );
    if let Some(e) = e {
        w.sendEvent(&e);
    }
}

/// Presses the first button whose name starts with this, by where it is.
fn press(name: &str, right: bool) {
    let n = notch();
    let Some(w) = n.window() else { return println!("no window to press in") };
    for part in Part::ALL {
        let found = n.with(part, |c| {
            let all = c.buttons();
            let (_, p) = all.iter().find(|(l, _)| l.starts_with(name))?;
            let q = c.view.convertPoint_toView(CGPoint::new(p.x, p.y), None);
            Some(Point::new(q.x, q.y))
        });
        if let Some(p) = found.flatten() {
            let f = w.frame().origin;
            POINTER.with(|q| q.set(Some(Point::new(f.x + p.x, f.y + p.y))));
            if right {
                if let Some(e) = event(NSEventType::RightMouseDown, p, Some(&w)) {
                    n.menu_at(&e);
                }
                return;
            }
            for kind in [NSEventType::LeftMouseDown, NSEventType::LeftMouseUp] {
                if let Some(e) = event(kind, p, Some(&w)) {
                    w.sendEvent(&e);
                }
            }
            return;
        }
    }
    println!("nothing called {name:?} to press");
}

/// A picture of the notch's own window as it is on screen, or of the island.
fn shot(path: &str) {
    let n = notch();
    let number = n
        .window()
        .filter(|w| w.isVisible())
        .map(|w| w.windowNumber())
        .or_else(|| n.islands.borrow().first().and_then(|i| i.view().window()).map(|w| w.windowNumber()));
    let Some(number) = number else { return println!("nothing to picture") };
    let done = Command::new("/usr/sbin/screencapture").args(["-x", "-o", &format!("-l{number}"), path]).status();
    if !done.is_ok_and(|s| s.success()) {
        println!("no picture");
    }
}
