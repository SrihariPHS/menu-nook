//! Acts out steps for `scripts/check.sh`, inside a copy of Nook that has its own settings, files and pasteboard. Presses
//! and keys are made here and given straight to Nook's own windows: nobody's real pointer or keyboard is touched.

use crate::{
    app::{self, POINTER, after},
    notch::{notch, rect, stage::Part},
    ui::board::shown,
};
use nook_core::Point;
use objc2::{rc::Retained, sel};
use objc2_app_kit::{
    NSApplication, NSEvent, NSEventModifierFlags, NSEventType, NSPasteboard, NSTextInputClient, NSTextView, NSWindow,
};
use objc2_core_foundation::CGPoint;
use objc2_foundation::{NSData, NSNotFound, NSProcessInfo, NSString};
use std::{env, process::Command};

thread_local! {
    /// The window of Nook's own that keys, presses and pictures are for, when it isn't the notch.
    static ON: std::cell::RefCell<String> = const { std::cell::RefCell::new(String::new()) };
    /// The menu that would be down, for `choose`.
    pub static MENU: std::cell::RefCell<Vec<crate::ui::menu::Line>> = const { std::cell::RefCell::new(Vec::new()) };
}

pub fn start() {
    if env::var_os("NOOK_LIGHT").is_some() {
        // SAFETY: a constant that lives as long as AppKit.
        let light = objc2_app_kit::NSAppearance::appearanceNamed(unsafe { objc2_app_kit::NSAppearanceNameAqua });
        objc2_app_kit::NSAppearanceCustomization::setAppearance(
            &*NSApplication::sharedApplication(app::mtm()),
            light.as_deref(),
        );
    }
    let steps = env::var("NOOK_STEPS").unwrap_or_default();
    let steps: Vec<String> = steps.split(';').map(|s| s.trim().to_owned()).filter(|s| !s.is_empty()).collect();
    after(0.4, move || run(steps.into_iter()));
}

fn run(mut steps: std::vec::IntoIter<String>) {
    let Some(s) = steps.next() else { return };
    let wait = step(&s);
    after(wait, move || run(steps));
}

fn fail(message: &str) -> ! {
    eprintln!("{message}");
    std::process::exit(1);
}

fn step(s: &str) -> f64 {
    let (what, rest) = s.split_once(' ').unwrap_or((s, ""));
    let n = notch();
    match what {
        // `on flick`: what follows is for that window. `on notch`: back again.
        "on" => ON.set(if rest == "notch" { String::new() } else { rest.into() }),
        // The pointer rests on something by name.
        "over" => {
            if let (Some(p), Some((w, b))) = (find(rest), board())
                && let Some(e) = event(NSEventType::MouseMoved, p, Some(&w))
            {
                b.mouseMoved(&e);
            }
        }
        // Takes hold of a window's own page and pulls it down this far.
        "tug" => {
            if let Some((_, b)) = board() {
                let f = rect(b.frame());
                let (x, y) = (f.width / 2.0, f.height - 40.0);
                let by: f64 = rest.parse().unwrap_or(0.0);
                mouse(NSEventType::LeftMouseDown, Point::new(x, y));
                for i in 1..=4 {
                    mouse(NSEventType::LeftMouseDragged, Point::new(x, y - by * f64::from(i) / 4.0));
                }
                mouse(NSEventType::LeftMouseUp, Point::new(x, y - by));
            }
        }
        "gone" => println!("{rest}: {}", if shown::all().iter().any(|w| w.0 == rest) { "still there" } else { "gone" }),
        // Has Flick's stand-in do something of its own accord.
        "flick" => crate::tools::flick::send(serde_json::from_str(rest).unwrap_or_default()),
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
            for (word, flag) in [("cmd+", NSEventModifierFlags::Command), ("shift+", NSEventModifierFlags::Shift)] {
                if let Some(r) = name.strip_prefix(word) {
                    (mods, name) = (mods | flag, r);
                }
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
        // The pointer moves onto a thing, by name, and stays there.
        "point" => {
            if let Some(p) = find(rest) {
                mouse(NSEventType::MouseMoved, p);
            }
        }
        "press" => press(rest, false),
        // A link, as `nook …` would send it.
        "link" => {
            if let Some(c) = nook_core::Command::from_args(&rest.split(' ').map(str::to_owned).collect::<Vec<_>>()) {
                crate::tools::perform(&c);
            }
        }
        // Another app copies something: `copy words hello`, `copy secret …`, `copy file /path` or `copy picture /path`.
        // A picture, and words right behind it: `copy both /path words`.
        "copy" if rest.starts_with("both ") => {
            let (path, words) = rest[5..].split_once(' ').unwrap_or_default();
            step(&format!("copy picture {path}"));
            step(&format!("copy words {words}"));
        }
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
        // Files dragged in from another app: `drag /a/file|/b/file`, then `drag to 200` across, and `drag away` or `drop`.
        "drag" if rest == "away" => dragged::tell(dragged::Step::Left),
        "drag" => match rest.strip_prefix("to ") {
            Some(x) => dragged::tell(dragged::Step::To(x.parse().unwrap_or(0.0))),
            None => {
                let b = NSPasteboard::pasteboardWithUniqueName();
                crate::clip::put_files(&b, &rest.split('|').map(str::to_owned).collect::<Vec<_>>());
                dragged::begin(b);
            }
        },
        "drop" => dragged::tell(dragged::Step::Dropped),
        // Takes hold of something by name and pulls it away.
        "pull" => pull(rest),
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
            for (name, _, b) in shown::all() {
                println!("{name}: {}", b.words().join(" | "));
            }
        }
        "focus" => n.focus(rest),
        // Something happens outside Nook: `run mv /a /b`.
        "run" => {
            let mut words = rest.split(' ');
            let what = words.next().unwrap_or_default();
            if !Command::new(what).args(words).status().is_ok_and(|s| s.success()) {
                fail(&format!("command failed: {rest}"));
            }
        }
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
        _ => fail(&format!("unknown step: {s}")),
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
    let Some(w) = window() else { return println!("no window for a key") };
    let c = NSString::from_str(c);
    // macOS keeps made-up keys from a field that hides what is typed, so its editor is told instead.
    let editor = w.firstResponder().and_then(|r| r.downcast::<NSTextView>().ok());
    if let Some(t) = editor.filter(|t| t.class().name().to_bytes().starts_with(b"NSSecure")) {
        // SAFETY: a string is what it takes, and the other is the action Return sends.
        unsafe {
            match code {
                36 => t.doCommandBySelector(sel!(insertNewline:)),
                _ => t.insertText_replacementRange(&c, objc2_foundation::NSRange::new(NSNotFound as usize, 0)),
            }
        }
        return;
    }
    let e = NSEvent::keyEventWithType_location_modifierFlags_timestamp_windowNumber_context_characters_charactersIgnoringModifiers_isARepeat_keyCode(
        NSEventType::KeyDown, CGPoint::ZERO, mods, NSProcessInfo::processInfo().systemUptime(), w.windowNumber(), None, &c, &c, false, code,
    );
    if let Some(e) = e {
        app::SHIFT.set(mods.contains(NSEventModifierFlags::Shift));
        w.sendEvent(&e);
        app::SHIFT.set(false);
    }
}

fn board() -> Option<(Retained<NSWindow>, Retained<crate::ui::board::Board>)> {
    let name = ON.with_borrow(Clone::clone);
    shown::all().into_iter().find(|w| w.0 == name).map(|(_, w, b)| (w, b))
}
fn window() -> Option<Retained<NSWindow>> {
    if !ON.with_borrow(String::is_empty) {
        return board().map(|b| b.0);
    }
    notch().window().map(|w| Retained::into_super(Retained::into_super(w)))
}

/// The first button whose name starts with this, by where it is in the window. The pointer is said to be there.
fn find(name: &str) -> Option<Point> {
    let n = notch();
    let w = window()?;
    let own = board().map(|(_, b)| b.buttons().into_iter().find(|(l, _)| l.starts_with(name)).map(|b| b.1));
    let in_notch = || {
        Part::ALL.into_iter().find_map(|part| {
            n.with(part, |c| {
                let all = c.buttons();
                let (_, p) = all.iter().find(|(l, _)| l.starts_with(name))?;
                let q = c.view.convertPoint_toView(CGPoint::new(p.x, p.y), None);
                Some(Point::new(q.x, q.y))
            })
            .flatten()
        })
    };
    let found = own.unwrap_or_else(in_notch);
    match found {
        Some(p) => {
            let f = w.frame().origin;
            POINTER.with(|q| q.set(Some(Point::new(f.x + p.x, f.y + p.y))));
        }
        None => println!("nothing called {name:?} to press"),
    }
    found
}
fn mouse(kind: NSEventType, p: Point) {
    if let Some(w) = window()
        && let Some(e) = event(kind, p, Some(&w))
    {
        w.sendEvent(&e);
    }
}
fn press(name: &str, right: bool) {
    let Some(p) = find(name) else { return };
    if right {
        let e = event(NSEventType::RightMouseDown, p, window().as_deref());
        match (e, board()) {
            (Some(e), Some((_, b))) => b.rightMouseDown(&e),
            (Some(e), None) => notch().menu_at(&e),
            _ => {}
        }
        return;
    }
    mouse(NSEventType::LeftMouseDown, p);
    mouse(NSEventType::LeftMouseUp, p);
}
/// Takes hold of something and pulls it away.
fn pull(name: &str) {
    let Some(p) = find(name) else { return };
    mouse(NSEventType::LeftMouseDown, p);
    mouse(NSEventType::LeftMouseDragged, Point::new(p.x + 9.0, p.y - 9.0));
    mouse(NSEventType::LeftMouseUp, Point::new(p.x + 9.0, p.y - 9.0));
}

/// A picture of the notch's own window as it is on screen, or of the island.
fn shot(path: &str) {
    let n = notch();
    let number = window()
        .filter(|w| w.isVisible())
        .map(|w| w.windowNumber())
        .or_else(|| n.islands.borrow().first().and_then(|i| i.view().window()).map(|w| w.windowNumber()));
    let Some(number) = number else { fail("nothing to picture") };
    let done = Command::new("/usr/sbin/screencapture").args(["-x", "-o", &format!("-l{number}"), path]).status();
    if !done.is_ok_and(|s| s.success()) || !std::fs::metadata(path).is_ok_and(|m| m.is_file() && m.len() > 0) {
        fail(&format!("no picture: {path}"));
    }
}

/// A drag from another app as AppKit would tell of it, to whichever of Nook's views is there to hear.
mod dragged {
    use super::*;
    use objc2::{AnyThread, DefinedClass, define_class, msg_send};
    use objc2_app_kit::{NSDragOperation, NSView};
    use objc2_core_foundation::CGPoint;
    use objc2_foundation::NSInteger;
    use std::cell::{Cell, RefCell};

    pub enum Step {
        To(f64),
        Left,
        Dropped,
    }
    pub struct Info {
        board: Retained<NSPasteboard>,
        window: RefCell<Option<Retained<NSWindow>>>,
        at: Cell<CGPoint>,
        number: NSInteger,
    }
    define_class!(
        // SAFETY: a plain object that answers what is asked of a drag.
        #[unsafe(super(objc2_foundation::NSObject))]
        #[name = "NookCheckDrag"]
        #[ivars = Info]
        pub struct Drag;
        impl Drag {
            #[unsafe(method_id(draggingPasteboard))]
            fn board(&self) -> Retained<NSPasteboard> {
                self.ivars().board.clone()
            }
            #[unsafe(method(draggingSequenceNumber))]
            fn number(&self) -> NSInteger {
                self.ivars().number
            }
            #[unsafe(method(draggingSourceOperationMask))]
            fn mask(&self) -> NSDragOperation {
                NSDragOperation::Every
            }
            #[unsafe(method(draggingLocation))]
            fn at(&self) -> CGPoint {
                self.ivars().at.get()
            }
            #[unsafe(method_id(draggingDestinationWindow))]
            fn window(&self) -> Option<Retained<NSWindow>> {
                self.ivars().window.borrow().clone()
            }
        }
    );
    thread_local! {
        static NOW: RefCell<Option<Retained<Drag>>> = RefCell::default();
        static COUNT: Cell<NSInteger> = const { Cell::new(0) };
    }
    /// The open notch, or the island.
    fn hears() -> Option<Retained<NSView>> {
        if let Some((_, b)) = board() {
            return Some(Retained::into_super(b));
        }
        let n = notch();
        let open = n.window().filter(|_| n.is_open()).and_then(|w| w.contentView());
        open.or_else(|| n.islands.borrow().first().map(|i| Retained::from(i.view())))
    }
    pub fn begin(board: Retained<NSPasteboard>) {
        COUNT.set(COUNT.get() + 1);
        let at = Cell::new(CGPoint::ZERO);
        let info = Info { board, window: RefCell::default(), at, number: COUNT.get() };
        let this = Drag::alloc().set_ivars(info);
        // SAFETY: the superclass's own way of being made.
        let drag: Retained<Drag> = unsafe { msg_send![super(this), init] };
        NOW.set(Some(drag));
        ask(true);
    }
    fn ask(arrives: bool) {
        let (Some(d), Some(v)) = (NOW.with_borrow(Clone::clone), hears()) else {
            return println!("nothing hears drags");
        };
        *d.ivars().window.borrow_mut() = v.window();
        if v.registeredDraggedTypes().is_empty() {
            return println!("it takes no drags");
        }
        // SAFETY: what the view asks of a drag, the object above answers.
        let op: NSDragOperation =
            unsafe { if arrives { msg_send![&v, draggingEntered: &*d] } else { msg_send![&v, draggingUpdated: &*d] } };
        if op.is_empty() {
            println!("it can't go there");
        }
    }
    pub fn tell(s: Step) {
        let (Some(d), Some(v)) = (NOW.with_borrow(Clone::clone), hears()) else {
            return println!("nothing is dragged");
        };
        match s {
            Step::To(x) => {
                let wide = v.window().map_or(0.0, |w| w.frame().size.width);
                d.ivars().at.set(CGPoint::new(wide / 2.0 + x, v.frame().size.height - 90.0));
                ask(false);
            }
            // SAFETY: as above.
            Step::Left => unsafe { msg_send![&v, draggingExited: &*d] },
            Step::Dropped => {
                *d.ivars().window.borrow_mut() = v.window();
                // SAFETY: as above.
                if !unsafe { msg_send![&v, performDragOperation: &*d] } {
                    println!("it didn't take it");
                }
                NOW.take();
            }
        }
    }
}
