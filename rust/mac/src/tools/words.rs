//! Words and colours, straight off the screen or out of a picture. All of it happens on this Mac.

use super::clipboard;
use crate::{app, notch::notch};
use objc2::{AnyThread, rc::Retained};
use objc2_foundation::{NSArray, NSString, NSURL};
use objc2_vision::{VNImageRequestHandler, VNRecognizeTextRequest, VNRequest, VNRequestTextRecognitionLevel};
use std::{cell::Cell, env, fs, path::PathBuf, process::Command};

/// The helper below, by a name nobody would type.
pub const HELPER: &str = "read-the-words-in";

/// The words in a picture. macOS's reader takes a lot of memory and keeps it, so it runs in a Nook of its own that is gone
/// once it has answered.
pub fn read(picture: PathBuf, then: impl FnOnce(Option<String>) + 'static) {
    app::aside(
        move || {
            let out = Command::new(env::current_exe().ok()?).arg(HELPER).arg(picture).output().ok()?;
            out.status.success().then(|| String::from_utf8_lossy(&out.stdout).trim_end().to_owned())
        },
        then,
    );
}
pub fn helper(picture: &str) -> Option<String> {
    let url = NSURL::fileURLWithPath(&NSString::from_str(picture));
    let ask = VNRecognizeTextRequest::new();
    ask.setRecognitionLevel(VNRequestTextRecognitionLevel::Accurate);
    ask.setUsesLanguageCorrection(true);
    ask.setAutomaticallyDetectsLanguage(true);
    // SAFETY: a file, and no options.
    let by = unsafe {
        VNImageRequestHandler::initWithURL_options(
            VNImageRequestHandler::alloc(),
            &url,
            &objc2_foundation::NSDictionary::new(),
        )
    };
    let one: Retained<VNRequest> = Retained::into_super(Retained::into_super(ask.clone()));
    by.performRequests_error(&NSArray::from_retained_slice(&[one])).ok()?;
    let found = ask.results()?;
    let lines = found.iter().filter_map(|o| o.topCandidates(1).firstObject()).map(|t| t.string().to_string());
    Some(lines.collect::<Vec<_>>().join("\n"))
}

thread_local! {
    static BUSY: Cell<bool> = const { Cell::new(false) };
}

/// Drag around words anywhere, with macOS's own crosshair.
pub fn from_screen() {
    use objc2_core_graphics::{CGPreflightScreenCaptureAccess, CGRequestScreenCaptureAccess};
    if cfg!(feature = "check") {
        return notch().tell("Would copy words from the screen", "text.viewfinder");
    }
    if BUSY.get() {
        return;
    }
    notch().hide(true);
    if !CGPreflightScreenCaptureAccess() {
        // macOS asks in a window of its own, once. After that only System Settings can change it.
        app::after(0.5, || {
            if !CGRequestScreenCaptureAccess() {
                let words = "Allow Nook under Screen Recording in System Settings, then open Nook again";
                notch().tell(words, "text.viewfinder");
            }
        });
        return;
    }
    BUSY.set(true);
    let file = env::temp_dir().join(format!("nook-text-{}.png", nook_core::Uuid::new()));
    let to = file.clone();
    // Out of the picture first.
    app::after(0.35, move || {
        app::aside(
            move || {
                let _ = Command::new("/usr/sbin/screencapture").args(["-i", "-x", "-o"]).arg(&to).status();
                to.exists()
            },
            move |taken| {
                BUSY.set(false);
                // Esc leaves no file: nothing to say.
                if !taken {
                    return;
                }
                let waiting = std::rc::Rc::new(Cell::new(true));
                let still = waiting.clone();
                app::after(1.2, move || {
                    if still.get() {
                        // Its reader is got ready the first time an app asks.
                        notch().tell("Getting ready to read. The first time takes up to a minute", "text.viewfinder");
                    }
                });
                read(file.clone(), move |found| {
                    waiting.set(false);
                    let _ = fs::remove_file(&file);
                    match found.filter(|w| !w.is_empty()) {
                        Some(w) => {
                            clipboard::put_words(&w);
                            notch().tell("Words copied", "checkmark");
                        }
                        None => notch().tell("No words found there", "text.viewfinder"),
                    }
                });
            },
        );
    });
}

/// macOS's own magnifier. It needs no permission.
pub fn colour() {
    use objc2_app_kit::{NSColor, NSColorSampler, NSColorSpace};
    if cfg!(feature = "check") {
        return notch().tell("Would copy a colour from the screen", "eyedropper.halffull");
    }
    notch().hide(true);
    let picked = block2::RcBlock::new(|c: *mut NSColor| {
        // SAFETY: a colour, or nothing when it was given up.
        let Some(c) = (unsafe { c.as_ref() }).and_then(|c| c.colorUsingColorSpace(&NSColorSpace::sRGBColorSpace()))
        else {
            return;
        };
        let part = |v: f64| (v * 255.0).round() as u8;
        let code =
            format!("#{:02X}{:02X}{:02X}", part(c.redComponent()), part(c.greenComponent()), part(c.blueComponent()));
        clipboard::put_words(&code);
        notch().tell(&format!("{code} copied"), "eyedropper.halffull");
    });
    // SAFETY: the block takes what this passes, a colour or nothing, and is copied by it.
    unsafe { NSColorSampler::new().showSamplerWithSelectionHandler(&picked) };
}
