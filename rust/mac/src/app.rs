//! The app itself, and the few things everything asks of macOS.

use crate::{
    notch::{notch, rect},
    prefs,
};
use block2::RcBlock;
use dispatch2::{DispatchQueue, DispatchTime};
use nook_core::{Command, Point};
use objc2::{
    MainThreadMarker, MainThreadOnly, define_class, msg_send, rc::Retained, runtime::AnyObject, runtime::ProtocolObject,
};
use objc2_app_kit::{
    NSAccessibilityAnnouncementKey, NSAccessibilityAnnouncementRequestedNotification,
    NSAccessibilityPostNotificationWithUserInfo, NSApplication, NSApplicationActivationPolicy, NSApplicationDelegate,
    NSApplicationDidChangeScreenParametersNotification, NSEvent, NSEventMask, NSEventModifierFlags, NSEventType,
    NSHapticFeedbackManager, NSHapticFeedbackPattern, NSHapticFeedbackPerformanceTime, NSHapticFeedbackPerformer,
    NSScreen, NSWorkspace, NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification,
};
use objc2_core_foundation::{CFArray, CFDictionary, CFNumber, CFString};
use objc2_core_graphics::{CGEventSource, CGEventSourceStateID, CGEventType, CGWindowListOption};
use objc2_foundation::{
    NSArray, NSDictionary, NSDistributedNotificationCenter, NSNotification, NSNotificationCenter, NSObject,
    NSObjectProtocol, NSString, NSURL, NSUserDefaultsDidChangeNotification,
};
use objc2_quartz_core::CATransaction;
use std::{cell::Cell, ptr::NonNull, time::Duration};

pub fn mtm() -> MainThreadMarker {
    MainThreadMarker::new().expect("Nook's interface only runs on the main thread")
}

/// Something carried to another thread and back without being touched there.
struct Carried<T>(T);
// SAFETY: only ever made on the main thread and opened on the main queue, which is that thread.
unsafe impl<T> Send for Carried<T> {}
impl<T> Carried<T> {
    fn open(self) -> T {
        self.0
    }
}

/// Later, on the main thread.
pub fn after(seconds: f64, work: impl FnOnce() + 'static) {
    let work = Carried(work);
    let run = move || work.open()();
    if seconds <= 0.0 {
        return DispatchQueue::main().exec_async(run);
    }
    let when = DispatchTime::try_from(Duration::from_secs_f64(seconds)).unwrap_or(DispatchTime::NOW);
    let _ = DispatchQueue::main().after(when, run);
}

/// Work away from the main thread, and its answer back on it.
pub fn aside<T: Send + 'static>(work: impl FnOnce() -> T + Send + 'static, then: impl FnOnce(T) + 'static) {
    let then = Carried(then);
    let queue = DispatchQueue::global_queue(dispatch2::GlobalQueueIdentifier::QualityOfService(
        dispatch2::DispatchQoS::UserInitiated,
    ));
    queue.exec_async(move || {
        let made = work();
        DispatchQueue::main().exec_async(move || then.open()(made));
    });
}

// The pointer, the keyboard and the screens.

#[cfg(feature = "check")]
thread_local! {
    /// Whether the key being pressed has ⇧ with it.
    pub static SHIFT: Cell<bool> = const { Cell::new(false) };
    /// Where the checks say the pointer is, so nobody's real one matters.
    pub static POINTER: Cell<Option<Point>> = const { Cell::new(None) };
}

pub fn pointer() -> Point {
    #[cfg(feature = "check")]
    if let Some(p) = POINTER.with(Cell::get) {
        return p;
    }
    let p = NSEvent::mouseLocation();
    Point::new(p.x, p.y)
}
pub fn buttons() -> usize {
    if cfg!(feature = "check") { 0 } else { NSEvent::pressedMouseButtons() }
}
pub fn option_held() -> bool {
    !cfg!(feature = "check") && NSEvent::modifierFlags_class().contains(NSEventModifierFlags::Option)
}
pub fn shift_held() -> bool {
    #[cfg(feature = "check")]
    if SHIFT.get() {
        return true;
    }
    !cfg!(feature = "check") && NSEvent::modifierFlags_class().contains(NSEventModifierFlags::Shift)
}
/// Whether ⌘ is down, for choosing several things.
pub fn command_held() -> bool {
    !cfg!(feature = "check") && NSEvent::modifierFlags_class().contains(NSEventModifierFlags::Command)
}
/// Seconds since anyone touched the keyboard or the pointer.
pub fn since_anything() -> f64 {
    // SAFETY: "any kind of event" is this number, which has no name of its own.
    let any = CGEventType(u32::MAX);
    if cfg!(feature = "check") {
        return 0.0;
    }
    CGEventSource::seconds_since_last_event_type(CGEventSourceStateID::CombinedSessionState, any)
}
/// Seconds since a key was pressed, in any app.
pub fn since_key() -> f64 {
    if cfg!(feature = "check") {
        return 60.0;
    }
    CGEventSource::seconds_since_last_event_type(CGEventSourceStateID::CombinedSessionState, CGEventType::KeyDown)
}
pub fn screen_at(p: Point) -> Option<Retained<NSScreen>> {
    NSScreen::screens(mtm()).iter().find(|s| rect(s.frame()).contains(p))
}

/// Watches for events wherever they go: those of other apps, and Nook's own (`true`).
pub fn watch(what: NSEventMask, act: fn(&NSEvent, bool)) -> Vec<Retained<AnyObject>> {
    let others = RcBlock::new(move |e: NonNull<NSEvent>| {
        // SAFETY: the event is alive for as long as it is being handled.
        act(unsafe { e.as_ref() }, false);
    });
    let ours = RcBlock::new(move |e: NonNull<NSEvent>| {
        // SAFETY: as above.
        act(unsafe { e.as_ref() }, true);
        e.as_ptr()
    });
    let mut out: Vec<_> = Vec::new();
    if !cfg!(feature = "check") {
        out.extend(NSEvent::addGlobalMonitorForEventsMatchingMask_handler(what, &others));
    }
    // SAFETY: the block gives back the event it was given.
    out.extend(unsafe { NSEvent::addLocalMonitorForEventsMatchingMask_handler(what, &ours) });
    out
}
pub fn unwatch(all: Vec<Retained<AnyObject>>) {
    for m in all {
        // SAFETY: each came from adding one, and is taken away once.
        unsafe { NSEvent::removeMonitor(&m) };
    }
}

/// Whether another app has a window at this height, such as an open menu.
pub fn windows_at(level: i64) -> bool {
    let options = CGWindowListOption::OptionOnScreenOnly | CGWindowListOption::ExcludeDesktopElements;
    let Some(all) = objc2_core_graphics::CGWindowListCopyWindowInfo(options, 0) else { return false };
    // SAFETY: documented as a list of dictionaries with these keys.
    let all: &CFArray<CFDictionary<CFString, objc2_core_foundation::CFType>> = unsafe { all.cast_unchecked() };
    let mine = i64::from(std::process::id());
    all.iter().any(|w| {
        let number = |key: &str| {
            w.get(&CFString::from_str(key)).and_then(|v| v.downcast::<CFNumber>().ok()).and_then(|n| n.as_f64())
        };
        number("kCGWindowLayer") == Some(level as f64)
            && number("kCGWindowOwnerPID") != Some(mine as f64)
            && number("kCGWindowAlpha").unwrap_or(1.0) > 0.0
    })
}

/// Where another app's window is, counted down from the top of the first screen. Nothing if it isn't that app's.
pub fn window_of(id: isize, pid: i32) -> Option<nook_core::Rect> {
    let id = u32::try_from(id).ok().filter(|i| *i > 0)?;
    let all = objc2_core_graphics::CGWindowListCopyWindowInfo(CGWindowListOption::OptionIncludingWindow, id)?;
    // SAFETY: documented as a list of dictionaries with these keys.
    let all: &CFArray<CFDictionary<CFString, objc2_core_foundation::CFType>> = unsafe { all.cast_unchecked() };
    let w = all.iter().next()?;
    let owner = w.get(&CFString::from_static_str("kCGWindowOwnerPID"))?.downcast::<CFNumber>().ok()?.as_i32()?;
    let b = w.get(&CFString::from_static_str("kCGWindowBounds"))?.downcast::<CFDictionary>().ok()?;
    let mut r = objc2_core_foundation::CGRect::ZERO;
    // SAFETY: a dictionary of the kind this makes, and room for the answer.
    let read = unsafe { objc2_core_graphics::CGRectMakeWithDictionaryRepresentation(Some(&b), &raw mut r) };
    (read && owner == pid).then(|| rect(r))
}

/// A tap from the trackpad, for things moving under the fingers. A click already taps back, so it gets none.
pub fn tick(major: bool) {
    thread_local!(static LAST: Cell<f64> = const { Cell::new(0.0) });
    let kind = NSApplication::sharedApplication(mtm()).currentEvent().map(|e| e.r#type());
    let click = [
        NSEventType::LeftMouseDown,
        NSEventType::LeftMouseUp,
        NSEventType::RightMouseDown,
        NSEventType::RightMouseUp,
        NSEventType::KeyDown,
        NSEventType::KeyUp,
    ];
    let now = crate::ui::motion::now();
    if kind.is_some_and(|k| click.contains(&k)) || now - LAST.with(Cell::get) <= 0.04 {
        return;
    }
    LAST.with(|l| l.set(now));
    let strength = prefs::string("timer.haptics");
    if strength == "off" || !major && !prefs::bool("timer.hapticEveryStep") {
        return;
    }
    let strong = major || strength == "strong";
    NSHapticFeedbackManager::defaultPerformer().performFeedbackPattern_performanceTime(
        if strong { NSHapticFeedbackPattern::LevelChange } else { NSHapticFeedbackPattern::Alignment },
        NSHapticFeedbackPerformanceTime::Now,
    );
}

/// Has VoiceOver say something.
pub fn announce(words: &str) {
    let app = NSApplication::sharedApplication(mtm());
    // SAFETY: the keys and values are the kinds this notification documents.
    unsafe {
        let info = NSDictionary::from_slices::<NSString>(
            &[NSAccessibilityAnnouncementKey],
            &[NSString::from_str(words).as_ref()],
        );
        NSAccessibilityPostNotificationWithUserInfo(
            &app,
            NSAccessibilityAnnouncementRequestedNotification,
            Some(&info),
        );
    }
}

/// Puts what has been drawn so far on screen before anything after it.
pub fn flush() {
    CATransaction::flush();
}

/// Hands memory nobody is using back to macOS.
pub fn give_back() {
    unsafe extern "C" {
        fn malloc_zone_pressure_relief(zone: *mut std::ffi::c_void, goal: usize) -> usize;
    }
    // SAFETY: no zone means all of them, and no goal means as much as there is.
    unsafe { malloc_zone_pressure_relief(std::ptr::null_mut(), 0) };
}

/// Opens something in the app that opens such things.
pub fn open(url: &NSURL) {
    if !cfg!(feature = "check") {
        NSWorkspace::sharedWorkspace().openURL(url);
    }
}

pub fn open_link(url: &str) {
    if let Some(u) = NSURL::URLWithString(&NSString::from_str(url)) {
        open(&u);
    }
}
pub fn show_in_finder(paths: &[String]) {
    let all: Vec<_> = paths.iter().map(|p| NSURL::fileURLWithPath(&NSString::from_str(p))).collect();
    if !cfg!(feature = "check") {
        NSWorkspace::sharedWorkspace().activateFileViewerSelectingURLs(&NSArray::from_retained_slice(&all));
    }
}

pub fn open_file(path: &str) {
    if cfg!(feature = "check") {
        println!("opening {path}");
    }
    open(&NSURL::fileURLWithPath(&NSString::from_str(path)));
}
/// For a window of the system's own, which has to be in front to be typed in.
pub fn come_forward() {
    NSApplication::sharedApplication(mtm()).activate();
}
/// Calls off what `soon` was going to do.
pub fn never(name: &'static str) {
    soon(name, 0.0, || {});
}
/// How many times in a row the pointer has been pressed.
pub fn clicks() -> isize {
    let e = NSApplication::sharedApplication(mtm()).currentEvent();
    e.filter(|e| e.r#type() == NSEventType::LeftMouseUp).map_or(1, |e| e.clickCount())
}
/// From any thread, on to the main one.
pub fn on_main(work: impl FnOnce() + Send + 'static) {
    DispatchQueue::main().exec_async(work);
}

/// Tells of a change of network, for as long as it is kept.
pub struct Network(std::ffi::c_int);
impl Network {
    pub fn watch(act: fn()) -> Option<Self> {
        unsafe extern "C" {
            fn notify_register_dispatch(
                name: *const std::ffi::c_char,
                token: *mut std::ffi::c_int,
                queue: &DispatchQueue,
                act: &block2::DynBlock<dyn Fn(std::ffi::c_int)>,
            ) -> u32;
        }
        let mut token = 0;
        let told = block2::RcBlock::new(move |_| act());
        let name = c"com.apple.system.config.network_change";
        // SAFETY: a name that lives for ever, room for the token, and a block it copies.
        let status = unsafe { notify_register_dispatch(name.as_ptr(), &raw mut token, DispatchQueue::main(), &told) };
        (status == 0).then_some(Self(token))
    }
}
impl Drop for Network {
    fn drop(&mut self) {
        unsafe extern "C" {
            fn notify_cancel(token: std::ffi::c_int) -> u32;
        }
        // SAFETY: the token it was given, let go of once.
        unsafe { notify_cancel(self.0) };
    }
}

// Notifications.

/// For as long as Nook runs.
pub fn on(name: &NSString, act: fn()) {
    let block = RcBlock::new(move |_: NonNull<NSNotification>| act());
    let centre = NSNotificationCenter::defaultCenter();
    // SAFETY: the block takes what such a block is given, and holds nothing.
    let kept = unsafe { centre.addObserverForName_object_queue_usingBlock(Some(name), None, None, &block) };
    std::mem::forget(kept);
}
/// The same about one thing only, until it is dropped.
pub struct Told(Retained<ProtocolObject<dyn NSObjectProtocol>>);
impl Told {
    pub fn of(name: &NSString, by: &AnyObject, act: fn()) -> Self {
        let block = RcBlock::new(move |_: NonNull<NSNotification>| act());
        let centre = NSNotificationCenter::defaultCenter();
        // SAFETY: the block takes what such a block is given, and holds nothing.
        Self(unsafe { centre.addObserverForName_object_queue_usingBlock(Some(name), Some(by), None, &block) })
    }
}
impl Drop for Told {
    fn drop(&mut self) {
        // SAFETY: what adding it gave back, taken away once.
        unsafe { NSNotificationCenter::defaultCenter().removeObserver(self.0.as_ref()) };
    }
}
/// Tells of each app that comes forward, by its bundle id, until it is dropped.
pub struct Forward(Retained<ProtocolObject<dyn NSObjectProtocol>>);
impl Forward {
    pub fn watch(act: fn(String)) -> Self {
        let block = RcBlock::new(move |_: NonNull<NSNotification>| {
            if let Some(id) = front().and_then(|a| a.bundleIdentifier()) {
                act(id.to_string());
            }
        });
        let centre = NSWorkspace::sharedWorkspace().notificationCenter();
        // SAFETY: the name is a constant, and the block takes what such a block is given.
        Self(unsafe {
            let name = objc2_app_kit::NSWorkspaceDidActivateApplicationNotification;
            centre.addObserverForName_object_queue_usingBlock(Some(name), None, None, &block)
        })
    }
}
impl Drop for Forward {
    fn drop(&mut self) {
        // SAFETY: what adding it gave back, taken away once.
        unsafe { NSWorkspace::sharedWorkspace().notificationCenter().removeObserver(self.0.as_ref()) };
    }
}
/// The app in front.
pub fn front() -> Option<Retained<objc2_app_kit::NSRunningApplication>> {
    NSWorkspace::sharedWorkspace().frontmostApplication()
}

/// The same for what the workspace says: apps coming forward, the Mac waking.
pub fn on_workspace(name: &NSString, act: fn()) {
    let block = RcBlock::new(move |_: NonNull<NSNotification>| act());
    let centre = NSWorkspace::sharedWorkspace().notificationCenter();
    // SAFETY: as above.
    let kept = unsafe { centre.addObserverForName_object_queue_usingBlock(Some(name), None, None, &block) };
    std::mem::forget(kept);
}

/// Tells of apps opening or closing, by their bundle ids, for as long as Nook runs.
pub fn on_apps(name: &NSString, act: fn(&str)) {
    let block = RcBlock::new(move |n: NonNull<NSNotification>| {
        // SAFETY: the notification is alive for as long as it is being handled.
        let info = unsafe { n.as_ref() }.userInfo();
        // SAFETY: a constant that lives as long as AppKit.
        let app = info.and_then(|i| i.objectForKey(unsafe { objc2_app_kit::NSWorkspaceApplicationKey }));
        let app = app.and_then(|a| a.downcast::<objc2_app_kit::NSRunningApplication>().ok());
        if let Some(id) = app.and_then(|a| a.bundleIdentifier()) {
            act(&id.to_string());
        }
    });
    let centre = NSWorkspace::sharedWorkspace().notificationCenter();
    // SAFETY: as above.
    let kept = unsafe { centre.addObserverForName_object_queue_usingBlock(Some(name), None, None, &block) };
    std::mem::forget(kept);
}

// Starting and stopping.

define_class!(
    // SAFETY: a delegate with only the methods below.
    #[unsafe(super(NSObject))]
    #[thread_kind = MainThreadOnly]
    #[name = "NookDelegate"]
    struct Delegate;
    // SAFETY: NSObjectProtocol has no requirements of its own.
    unsafe impl NSObjectProtocol for Delegate {}
    // SAFETY: the signatures are the protocol's.
    unsafe impl NSApplicationDelegate for Delegate {
        #[unsafe(method(applicationDidFinishLaunching:))]
        fn launched(&self, _n: &NSNotification) {
            started();
        }
        #[unsafe(method(application:openURLs:))]
        fn open(&self, _app: &NSApplication, urls: &NSArray<NSURL>) {
            // A link that opens Nook can come before it has read what it keeps, and must not be saved over that.
            started();
            for u in urls {
                let text = u.absoluteString().map(|s| s.to_string()).unwrap_or_default();
                if let Some(c) = Command::from_scheme(&text, "nook").or_else(|| Command::from_scheme(&text, "nook-rust")) {
                    crate::tools::perform(&c);
                }
            }
        }
        #[unsafe(method(applicationShouldHandleReopen:hasVisibleWindows:))]
        fn reopen(&self, _app: &NSApplication, _any: bool) -> bool {
            notch().show(None, false, true, None);
            false
        }
        #[unsafe(method(applicationWillTerminate:))]
        fn ending(&self, _n: &NSNotification) {
            crate::tools::save();
        }
    }
    impl Delegate {
        #[unsafe(method(menuOpened:))]
        fn menu_opened(&self, _n: &NSNotification) {
            notch().menu_opened();
        }
    }
);

fn started() {
    thread_local!(static DONE: Cell<bool> = const { Cell::new(false) });
    if DONE.replace(true) {
        return;
    }
    crate::tools::start();
    // SAFETY: constants that live as long as AppKit.
    unsafe {
        on(NSApplicationDidChangeScreenParametersNotification, || notch().screens_changed());
        on(NSUserDefaultsDidChangeNotification, || after(0.0, settings_changed));
    }
    // SAFETY: as above.
    on_workspace(unsafe { NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification }, || notch().restyle());
    notch().place_islands();
    crate::notch::hotkeys::reload();
    quit_politely();
    #[cfg(feature = "check")]
    crate::check::start();
}

fn settings_changed() {
    crate::notch::hotkeys::reload();
    crate::tools::clipboard::rearm();
    crate::tools::flick::settings_changed();
    crate::reader::settings_changed();
    notch().restyle();
}

/// Being told to stop is quitting: everything is saved first.
fn quit_politely() {
    unsafe extern "C" {
        fn signal(what: i32, how: usize) -> usize;
    }
    const TERM: i32 = 15;
    // SAFETY: ignoring it is one of the two answers the system defines, and lets the source below hear it instead.
    unsafe { signal(TERM, 1) };
    // SAFETY: the kind of source and its handle are a pair the headers document.
    let source = unsafe {
        dispatch2::DispatchSource::new(
            &raw const dispatch2::_dispatch_source_type_signal as *mut _,
            TERM as usize,
            0,
            Some(DispatchQueue::main()),
        )
    };
    extern "C" fn stop(_: *mut std::ffi::c_void) {
        #[cfg(feature = "check")]
        println!("told to stop from outside");
        NSApplication::sharedApplication(mtm()).terminate(None);
    }
    source.set_event_handler_f(stop);
    dispatch2::DispatchObject::resume(&*source);
    std::mem::forget(source);
}

pub fn run() {
    let mtm = mtm();
    let app = NSApplication::sharedApplication(mtm);
    app.setActivationPolicy(NSApplicationActivationPolicy::Accessory);
    // SAFETY: NSObject's own initialiser.
    let delegate: Retained<Delegate> = unsafe { msg_send![Delegate::alloc(mtm), init] };
    app.setDelegate(Some(ProtocolObject::from_ref(&*delegate)));
    let centre = NSDistributedNotificationCenter::defaultCenter();
    // SAFETY: the method takes the notification it is sent, and the delegate lives as long as the app.
    unsafe {
        centre.addObserver_selector_name_object(
            &delegate,
            objc2::sel!(menuOpened:),
            Some(&NSString::from_str("com.apple.HIToolbox.beginMenuTrackingNotification")),
            None,
        );
    }
    app.run();
}

/// One moment to come, by the clock on the wall, so time asleep counts. Dropping it calls it off.
pub struct Alarm(dispatch2::DispatchRetained<dispatch2::DispatchSource>);
impl Alarm {
    /// `leeway`: how many seconds late it may be, so macOS can wake for several things at once.
    pub fn at(when: nook_core::Date, leeway: f64, act: fn()) -> Self {
        Self::set(when.since(nook_core::Date::now()).clamp(0.0, 3.0e8), None, leeway, act)
    }
    /// Again and again. Only for what macOS never tells of, and only while it matters.
    pub fn every(seconds: f64, leeway: f64, act: fn()) -> Self {
        Self::set(seconds, Some(seconds), leeway, act)
    }
    fn set(wait: f64, every: Option<f64>, leeway: f64, act: fn()) -> Self {
        extern "C" fn ring(act: *mut std::ffi::c_void) {
            // SAFETY: what was put there just below, and a function lives for ever.
            let act: fn() = unsafe { std::mem::transmute(act) };
            act();
        }
        // SAFETY: the kind of source, its handle and its mask are a set the headers document; no moment given means now.
        unsafe {
            let kind = &raw const dispatch2::_dispatch_source_type_timer as *mut _;
            let s = dispatch2::DispatchSource::new(kind, 0, 0, Some(DispatchQueue::main()));
            dispatch2::DispatchObject::set_context(&*s, act as *mut std::ffi::c_void);
            s.set_event_handler_f(ring);
            let start = DispatchTime::walltime(std::ptr::null(), (wait * 1e9) as i64);
            s.set_timer(start, every.map_or(u64::MAX, |e| (e * 1e9) as u64), (leeway * 1e9) as u64);
            dispatch2::DispatchObject::resume(&*s);
            Self(s)
        }
    }
}
impl Drop for Alarm {
    fn drop(&mut self) {
        self.0.cancel();
    }
}

/// After things have been quiet for this long. Asking again under the same name starts the wait again.
pub fn soon(name: &'static str, wait: f64, act: impl FnOnce() + 'static) {
    thread_local!(static ASKED: std::cell::RefCell<std::collections::HashMap<&'static str, u64>> = std::cell::RefCell::default());
    let id = ASKED.with_borrow_mut(|a| {
        let n = a.entry(name).or_default();
        *n += 1;
        *n
    });
    after(wait, move || {
        if ASKED.with_borrow(|a| a.get(name) == Some(&id)) {
            act();
        }
    });
}
