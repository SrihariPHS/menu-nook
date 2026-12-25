//! Reading other apps' windows, for which macOS asks you once (Accessibility). Nook only reads, and only when asked to.

use objc2_core_foundation::{CFRetained, CFString, CFType};
use std::{ffi::c_void, ptr::NonNull};

#[link(name = "ApplicationServices", kind = "framework")]
unsafe extern "C" {
    fn AXIsProcessTrusted() -> bool;
    fn AXUIElementGetTypeID() -> usize;
    fn CFGetTypeID(value: &CFType) -> usize;
    fn AXUIElementCreateApplication(pid: i32) -> *mut c_void;
    fn AXUIElementSetMessagingTimeout(element: &CFType, seconds: f32) -> i32;
    fn AXUIElementCopyAttributeValue(element: &CFType, name: &CFString, value: *mut *const CFType) -> i32;
}

pub fn allowed() -> bool {
    // SAFETY: takes nothing and answers yes or no.
    !cfg!(feature = "check") && unsafe { AXIsProcessTrusted() }
}

/// An app, a window or something in one.
pub struct Element(CFRetained<CFType>);

impl Element {
    pub fn app(pid: i32) -> Option<Self> {
        // SAFETY: makes a new object, which is ours to let go of.
        let e = unsafe {
            NonNull::new(AXUIElementCreateApplication(pid).cast::<CFType>()).map(|p| CFRetained::from_raw(p))
        }?;
        // An app that is busy must not hold up the notch.
        // SAFETY: an element, as made above.
        unsafe { AXUIElementSetMessagingTimeout(&e, 0.4) };
        Some(Self(e))
    }
    fn read(&self, name: &str) -> Option<CFRetained<CFType>> {
        let mut out: *const CFType = std::ptr::null();
        // SAFETY: an element, a name, and a place for the answer, which is ours to let go of when there is one.
        unsafe {
            let ok = AXUIElementCopyAttributeValue(&self.0, &CFString::from_str(name), &raw mut out) == 0;
            NonNull::new(out.cast_mut()).filter(|_| ok).map(|p| CFRetained::from_raw(p))
        }
    }
    pub fn text(&self, name: &str) -> Option<String> {
        let words = self.read(name)?.downcast::<CFString>().ok()?.to_string();
        Some(words).filter(|w| !w.is_empty())
    }
    /// Another element, such as its window with the keyboard.
    pub fn part(&self, name: &str) -> Option<Element> {
        let v = self.read(name)?;
        // SAFETY: both only say what kind of thing something is.
        let is_one = unsafe { CFGetTypeID(&v) == AXUIElementGetTypeID() };
        is_one.then_some(Element(v))
    }
}

/// Asks to be allowed, in macOS's own window, which leads to the switch in System Settings.
pub fn ask() {
    #[link(name = "ApplicationServices", kind = "framework")]
    unsafe extern "C" {
        fn AXIsProcessTrustedWithOptions(options: &objc2_core_foundation::CFDictionary) -> bool;
        static kAXTrustedCheckOptionPrompt: &'static CFString;
    }
    if cfg!(feature = "check") {
        return;
    }
    // SAFETY: the one option there is, with the kind of value it documents.
    unsafe {
        let yes = objc2_core_foundation::CFBoolean::new(true);
        let options = objc2_core_foundation::CFDictionary::from_slices(&[kAXTrustedCheckOptionPrompt], &[yes]);
        AXIsProcessTrustedWithOptions(options.as_opaque());
    }
}
/// Presses ⌘ and a key, by its number, for the app in front.
pub fn press_command(key: u16) {
    use objc2_core_graphics::{CGEvent, CGEventFlags, CGEventSource, CGEventSourceStateID, CGEventTapLocation};
    if !allowed() {
        return;
    }
    let from = CGEventSource::new(CGEventSourceStateID::HIDSystemState);
    for down in [true, false] {
        let e = CGEvent::new_keyboard_event(from.as_deref(), key, down);
        CGEvent::set_flags(e.as_deref(), CGEventFlags::MaskCommand);
        CGEvent::post(CGEventTapLocation::SessionEventTap, e.as_deref());
    }
}
