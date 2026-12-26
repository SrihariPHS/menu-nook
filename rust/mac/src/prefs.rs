//! Settings, kept where macOS keeps every app's: `defaults read app.nook.NookRust`. The keys and what they mean are the
//! Swift app's (`Sources/Nook/App/Prefs.swift`), so they can be copied across as they are.

use objc2_core_foundation::{
    CFArray, CFBoolean, CFNumber, CFPreferencesCopyAppValue, CFPreferencesSetAppValue, CFPropertyList, CFRetained,
    CFString,
};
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

fn save(key: &str, v: Option<&CFPropertyList>) {
    // SAFETY: the value is one of the kinds settings hold, made just above.
    unsafe { CFPreferencesSetAppValue(&CFString::from_str(key), v, &domain()) };
}
pub fn set_string(key: &str, v: &str) {
    save(key, Some(&CFString::from_str(v)));
}
pub fn set_double(key: &str, v: f64) {
    save(key, Some(&CFNumber::new_f64(v)));
}
#[allow(dead_code)]
pub fn set_bool(key: &str, v: bool) {
    save(key, Some(CFBoolean::new(v)));
}
/// Back to what it is in a new Nook.
#[allow(dead_code)]
pub fn forget(key: &str) {
    save(key, None);
}

/// Every setting something reads, and what it is in a new Nook. The same as the Swift app's.
const USUAL: &[(&str, &str)] = &[
    ("appearance.motion", "bouncy"),
    ("advanced.readerMemory", "free"),
    ("book.animateShortcut", "true"),
    ("book.ghost", "true"),
    ("book.ghostOpacity", "0.35"),
    ("book.layout", "continuous"),
    ("book.pageLook", "original"),
    ("book.showTimeLeft", "true"),
    ("book.style", "quickLook"),
    ("clipboard.after", "close"),
    ("clipboard.keep", "medium"),
    ("clipboard.show", "true"),
    ("clipboard.syncUnused", "240"),
    ("clipboard.watch", "often"),
    ("float.edgeDrop", "true"),
    ("flick.place", "below"),
    ("live.kinds", "timer,video,charging,reminder,word,event,sound,sharing,flick,watched"),
    ("live.lead", "30"),
    ("live.shape", "dot"),
    ("live.side", "right"),
    ("live.timers", "next"),
    ("notch.activity", "true"),
    ("notch.calendar", "wide"),
    ("notch.closeSpeed", "1"),
    ("notch.corners", "1"),
    ("notch.glass", "0.7"),
    ("notch.homeHeight", "184"),
    ("notch.homeTiles", "sky,timer,book,next,clipboard"),
    ("notch.hoverDelay", "0.08"),
    ("notch.island", "always"),
    ("notch.islandMotion", "standard"),
    ("notch.islandShape", "dip"),
    ("notch.leaveDelay", "0.12"),
    ("notch.leaveDistance", "20"),
    ("notch.numbers", "plain"),
    ("notch.open", "hover"),
    ("notch.openSpeed", "1"),
    ("notch.opening", "pour"),
    ("notch.scale", "1"),
    ("notch.start", "home"),
    ("notch.stripNames", "true"),
    ("notch.stripSize", "34"),
    ("notch.swipeClose", "true"),
    ("notch.tiles", "0.1"),
    ("notch.type", "true"),
    ("notch.weight", "medium"),
    ("plan.alert.banner", "true"),
    ("plan.alert.card", "true"),
    ("plan.alert.sound", "true"),
    ("plan.finished", "nextDay"),
    ("plan.snoozeMinutes", "10"),
    ("plan.startMinutes", "25"),
    ("plan.upNext", "true"),
    ("shortcut.book", "11:1572864:B"),
    ("shortcut.notch", "45:1572864:N"),
    ("shortcut.plan", "35:1572864:P"),
    ("shortcut.timer", "17:1572864:T"),
    ("speak.everyMinutes", "60"),
    ("speak.fromMinutes", "540"),
    ("speak.toMinutes", "1260"),
    ("tray.tell", "true"),
    ("timer.alert.glow", "true"),
    ("timer.alert.sound", "true"),
    ("timer.hapticEveryStep", "true"),
    ("timer.haptics", "subtle"),
    ("timer.alert.banner", "true"),
    ("timer.glowColor", "blue"),
    ("timer.linearMax", "60"),
    ("timer.menuBar", "ring"),
    ("timer.multiple", "true"),
    ("timer.scale", "progressive"),
    ("timer.sensitivity", "9"),
    ("timer.snoozeMinutes", "5"),
    ("timer.soundName", "Glass"),
    ("timer.studyFocus", "1500"),
    ("timer.studyRest", "300"),
    ("timer.studyRounds", "4"),
    ("wisdom.books", "true"),
    ("wisdom.classics", "true"),
    ("wisdom.everyMinutes", "120"),
    ("wisdom.saved", "true"),
];

/// A list of numbers, such as lengths used lately.
pub fn doubles(key: &str) -> Vec<f64> {
    let Some(v) = saved(key).and_then(|v| v.downcast::<CFArray>().ok()) else { return Vec::new() };
    // SAFETY: what settings hold is always one of the kinds a property list can, so each item is an object.
    let v: &CFArray<CFPropertyList> = unsafe { v.cast_unchecked() };
    v.iter().filter_map(|n| number_of(&n)).collect()
}
pub fn set_doubles(key: &str, all: &[f64]) {
    let all: Vec<_> = all.iter().map(|v| CFNumber::new_f64(*v)).collect();
    save(key, Some(CFArray::from_retained_objects(&all).as_opaque()));
}
