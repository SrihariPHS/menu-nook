//! What is copied. Checks use a pasteboard of their own, so nobody's real one is ever read or changed by them.

use objc2::{rc::Retained, runtime::ProtocolObject};
use objc2_app_kit::{NSPasteboard, NSPasteboardTypeString, NSPasteboardWriting};
use objc2_foundation::{NSArray, NSString, NSURL};

pub fn board() -> Retained<NSPasteboard> {
    if cfg!(feature = "check") {
        return NSPasteboard::pasteboardWithName(&NSString::from_str(
            &std::env::var("NOOK_PREFS").unwrap_or_else(|_| "app.nook.check".into()),
        ));
    }
    NSPasteboard::generalPasteboard()
}

pub fn put_files(b: &NSPasteboard, paths: &[String]) {
    let all: Vec<Retained<ProtocolObject<dyn NSPasteboardWriting>>> =
        paths.iter().map(|p| ProtocolObject::from_retained(NSURL::fileURLWithPath(&NSString::from_str(p)))).collect();
    b.writeObjects(&NSArray::from_retained_slice(&all));
}
pub fn put(words: &str) {
    let b = board();
    b.clearContents();
    // SAFETY: a constant that lives as long as AppKit.
    b.setString_forType(&NSString::from_str(words), unsafe { NSPasteboardTypeString });
}
