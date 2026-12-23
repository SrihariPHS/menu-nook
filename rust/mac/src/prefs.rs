//! Settings, kept where macOS keeps every app's: `defaults read app.nook.NookRust`. The keys and what they mean are the
//! Swift app's (`Sources/Nook/App/Prefs.swift`), so they can be copied across as they are.

use objc2_core_foundation::{CFBoolean, CFNumber, CFPreferencesCopyAppValue, CFPropertyList, CFRetained, CFString};
use std::{cell::OnceCell, env};

thread_local! {
    static DOMAIN: OnceCell<CFRetained<CFString>> = const { OnceCell::new() };
}

/// `NOOK_PREFS` names another set, so checks never touch yours.
fn domain() -> CFRetained<CFString> {
    DOMAIN.with(|d| {
        d.get_or_init(|| {
            let name = env::var("NOOK_PREFS").ok().filter(|n| !n.is_empty());
            CFString::from_str(name.as_deref().unwrap_or("app.nook.NookRust"))
        })
        .clone()
    })
}

fn saved(key: &str) -> Option<CFRetained<CFPropertyList>> {
    CFPreferencesCopyAppValue(&CFString::from_str(key), &domain())
}

/// What a setting is until you change it.
fn usual(key: &str) -> &'static str {
    USUAL.iter().find(|(k, _)| *k == key).map_or("", |(_, v)| v)
}

pub fn string(key: &str) -> String {
    let Some(v) = saved(key) else { return usual(key).into() };
    match v.downcast::<CFString>() {
        Ok(s) => s.to_string(),
        Err(v) => number_of(&v).map_or_else(|| usual(key).into(), |n| n.to_string()),
    }
}

fn number_of(v: &CFPropertyList) -> Option<f64> {
    if let Some(b) = v.downcast_ref::<CFBoolean>() {
        return Some(f64::from(u8::from(b.value())));
    }
    if let Some(n) = v.downcast_ref::<CFNumber>() {
        return n.as_f64();
    }
    let s = v.downcast_ref::<CFString>()?.to_string();
    // `defaults write` without a type writes words.
    match s.to_lowercase().as_str() {
        "yes" | "true" => Some(1.0),
        "no" | "false" => Some(0.0),
        s => s.parse().ok(),
    }
}

pub fn double(key: &str) -> f64 {
    saved(key).and_then(|v| number_of(&v)).unwrap_or_else(|| match usual(key) {
        "true" => 1.0,
        s => s.parse().unwrap_or(0.0),
    })
}
pub fn bool(key: &str) -> bool {
    double(key) != 0.0
}
pub fn int(key: &str) -> i64 {
    double(key) as i64
}

/// Every setting something reads, and what it is in a new Nook.
const USUAL: &[(&str, &str)] = &[
    ("live.kinds", "timer,video,charging,reminder,word,event,sound,sharing,flick"),
    ("live.shape", "dot"),
    ("live.side", "right"),
    ("live.timers", "next"),
    ("notch.activity", "true"),
    ("speak.everyMinutes", "60"),
    ("speak.fromMinutes", "540"),
    ("speak.toMinutes", "1260"),
    ("wisdom.books", "true"),
    ("wisdom.classics", "true"),
    ("wisdom.everyMinutes", "120"),
    ("wisdom.saved", "true"),
];
