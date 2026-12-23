//! The notch's window. It never takes the keyboard from the app you are in until you ask it to.

use super::notch;
use nook_core::Rect;
use objc2::{DefinedClass, MainThreadMarker, MainThreadOnly, define_class, msg_send, rc::Retained, runtime::Sel, sel};
use objc2_app_kit::{
    NSApplication, NSBackingStoreType, NSColor, NSEvent, NSEventModifierFlags, NSEventType, NSPanel, NSResponder,
    NSWindow, NSWindowAnimationBehavior, NSWindowCollectionBehavior, NSWindowStyleMask,
};
use objc2_foundation::{NSObjectProtocol, ns_string};
use std::cell::Cell;

/// Above the menu bar's icons, below real menus.
pub const SHELF: isize = 100;

#[derive(Default)]
pub struct PanelIvars {
    asked: Cell<bool>,
}
define_class!(
    // SAFETY: a panel whose own methods only pass things on; nothing needs dropping specially.
    #[unsafe(super(NSPanel, NSWindow, NSResponder))]
    #[thread_kind = MainThreadOnly]
    #[name = "NookPanel"]
    #[ivars = PanelIvars]
    pub struct Panel;

    // SAFETY: NSObjectProtocol has no requirements of its own.
    unsafe impl NSObjectProtocol for Panel {}

    impl Panel {
        #[unsafe(method(canBecomeKeyWindow))]
        fn can_key(&self) -> bool {
            // A check never takes the keyboard from whoever is using this Mac. It only says it has it.
            !cfg!(feature = "check") && self.ivars().asked.get()
        }
        #[unsafe(method(isKeyWindow))]
        fn is_key(&self) -> bool {
            if cfg!(feature = "check") {
                self.ivars().asked.get()
            } else {
                // SAFETY: the superclass's own answer to the same question.
                unsafe { msg_send![super(self), isKeyWindow] }
            }
        }
        #[unsafe(method(canBecomeMainWindow))]
        fn can_main(&self) -> bool {
            false
        }
        #[unsafe(method(resignKeyWindow))]
        fn resign(&self) {
            // SAFETY: the superclass's own method, with nothing passed.
            let _: () = unsafe { msg_send![super(self), resignKeyWindow] };
            self.ivars().asked.set(false);
            notch().keyboard_moved();
        }
        #[unsafe(method(becomeKeyWindow))]
        fn became(&self) {
            // SAFETY: as above.
            let _: () = unsafe { msg_send![super(self), becomeKeyWindow] };
            notch().keyboard_moved();
        }
        #[unsafe(method(cancelOperation:))]
        fn cancel(&self, _sender: Option<&objc2::runtime::AnyObject>) {
            notch().hide(true);
        }
        #[unsafe(method(performKeyEquivalent:))]
        fn equivalent(&self, e: &NSEvent) -> bool {
            e.r#type() == NSEventType::KeyDown && notch().key(e) || self.command(e) || {
                // SAFETY: the superclass's own answer to the same question.
                unsafe { msg_send![super(self), performKeyEquivalent: e] }
            }
        }
        #[unsafe(method(sendEvent:))]
        fn send(&self, e: &NSEvent) {
            let kind = e.r#type();
            if [NSEventType::LeftMouseDown, NSEventType::RightMouseDown, NSEventType::OtherMouseDown].contains(&kind) {
                self.ivars().asked.set(true);
            }
            let taken = match kind {
                NSEventType::ScrollWheel => notch().scroll(e),
                NSEventType::FlagsChanged => {
                    notch().flags(e.modifierFlags());
                    false
                }
                NSEventType::KeyDown => notch().key(e) || self.command(e),
                _ => false,
            };
            if !taken {
                // SAFETY: the superclass's own method, given the event it was sent.
                let _: () = unsafe { msg_send![super(self), sendEvent: e] };
            }
        }
    }
);

impl Panel {
    pub fn new(mtm: MainThreadMarker, r: Rect) -> Retained<Self> {
        let this = Self::alloc(mtm).set_ivars(PanelIvars::default());
        let mask = NSWindowStyleMask::Borderless | NSWindowStyleMask::NonactivatingPanel;
        // SAFETY: NSPanel's own designated initialiser.
        let w: Retained<Self> = unsafe {
            msg_send![super(this), initWithContentRect: crate::ui::canvas::cgr(r), styleMask: mask, backing: NSBackingStoreType::Buffered, defer: true]
        };
        w.setFloatingPanel(true);
        bare(&w);
        w.setTitle(ns_string!("Nook Notch"));
        w
    }

    pub fn take_keyboard(&self) {
        self.ivars().asked.set(true);
        self.makeKeyWindow();
        if cfg!(feature = "check") {
            notch().keyboard_moved();
        }
    }

    fn command(&self, e: &NSEvent) -> bool {
        if edits(e, self) {
            return true;
        }
        let closes = is_close(e);
        if closes {
            notch().hide(true);
        }
        closes
    }
}

/// Whether it is ⌘W.
pub fn is_close(e: &NSEvent) -> bool {
    held(e.modifierFlags()) == NSEventModifierFlags::Command
        && e.charactersIgnoringModifiers().is_some_and(|c| c.to_string().eq_ignore_ascii_case("w"))
}
/// Nook has no Edit menu, so cutting, copying, pasting, selecting all and undoing are sent to the field from here.
pub fn edits(e: &NSEvent, from: &NSWindow) -> bool {
    let mods = held(e.modifierFlags());
    let Some(k) = e.charactersIgnoringModifiers().map(|c| c.to_string().to_lowercase()) else { return false };
    let command = NSEventModifierFlags::Command;
    let edit: Option<Sel> = match k.as_str() {
        "x" if mods == command => Some(sel!(cut:)),
        "c" if mods == command => Some(sel!(copy:)),
        "v" if mods == command => Some(sel!(paste:)),
        "a" if mods == command => Some(sel!(selectAll:)),
        "z" if mods == command => Some(sel!(undo:)),
        "z" if mods == command | NSEventModifierFlags::Shift => Some(sel!(redo:)),
        _ => None,
    };
    if let Some(what) = edit {
        let app = NSApplication::sharedApplication(from.mtm());
        // SAFETY: each is an ordinary action taking its sender.
        return unsafe { app.sendAction_to_from(what, None, Some(from)) };
    }
    false
}

pub fn held(f: NSEventModifierFlags) -> NSEventModifierFlags {
    f & (NSEventModifierFlags::Command
        | NSEventModifierFlags::Option
        | NSEventModifierFlags::Control
        | NSEventModifierFlags::Shift)
}

/// What every window in the camera's strip has in common.
pub fn bare(w: &NSWindow) {
    w.setLevel(SHELF);
    w.setBackgroundColor(Some(&NSColor::clearColor()));
    w.setOpaque(false);
    w.setHasShadow(false);
    w.setHidesOnDeactivate(false);
    // SAFETY: Rust keeps its own hold on the window, so AppKit mustn't let go of it when it closes.
    unsafe { w.setReleasedWhenClosed(false) };
    w.setAnimationBehavior(NSWindowAnimationBehavior::None);
    w.setAcceptsMouseMovedEvents(true);
    w.setIgnoresMouseEvents(cfg!(feature = "check"));
    w.setCollectionBehavior(
        NSWindowCollectionBehavior::CanJoinAllSpaces
            | NSWindowCollectionBehavior::FullScreenAuxiliary
            | NSWindowCollectionBehavior::Stationary,
    );
}
