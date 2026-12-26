//! System notifications: one waits in macOS for each timer and reminder, so it arrives even if Nook isn't running.

use crate::app;
use block2::RcBlock;
use objc2::{MainThreadOnly, define_class, msg_send, rc::Retained, runtime::ProtocolObject};
use objc2_foundation::{NSArray, NSBundle, NSDictionary, NSObject, NSObjectProtocol, NSSet, NSString};
use objc2_user_notifications::{
    UNAuthorizationOptions, UNMutableNotificationContent, UNNotification, UNNotificationAction,
    UNNotificationActionOptions, UNNotificationCategory, UNNotificationCategoryOptions,
    UNNotificationDefaultActionIdentifier, UNNotificationPresentationOptions, UNNotificationRequest,
    UNNotificationResponse, UNTimeIntervalNotificationTrigger, UNUserNotificationCenter,
    UNUserNotificationCenterDelegate,
};
use std::{
    cell::{Cell, RefCell},
    collections::HashMap,
};

pub struct Notice {
    pub tool: &'static str,
    pub id: String,
    /// Which buttons it has.
    pub kind: &'static str,
    pub title: String,
    pub body: String,
    /// Seconds from now.
    pub wait: f64,
}

thread_local! {
    static ASKED: Cell<bool> = const { Cell::new(false) };
    static WAITING: RefCell<HashMap<&'static str, Vec<String>>> = RefCell::default();
}

/// Only an app can notify, and a check never may.
fn can() -> bool {
    !cfg!(feature = "check") && NSBundle::mainBundle().bundlePath().to_string().ends_with(".app")
}
fn words(s: &str) -> Retained<NSString> {
    NSString::from_str(s)
}

define_class!(
    // SAFETY: a delegate with only the methods below.
    #[unsafe(super(NSObject))]
    #[thread_kind = MainThreadOnly]
    #[name = "NookNotices"]
    struct Delegate;
    // SAFETY: NSObjectProtocol has no requirements of its own.
    unsafe impl NSObjectProtocol for Delegate {}
    // SAFETY: the signatures are the protocol's.
    unsafe impl UNUserNotificationCenterDelegate for Delegate {
        #[unsafe(method(userNotificationCenter:willPresentNotification:withCompletionHandler:))]
        fn present(
            &self,
            _c: &UNUserNotificationCenter,
            _n: &UNNotification,
            done: &block2::DynBlock<dyn Fn(UNNotificationPresentationOptions)>,
        ) {
            done.call((UNNotificationPresentationOptions::Banner | UNNotificationPresentationOptions::List,));
        }
        #[unsafe(method(userNotificationCenter:didReceiveNotificationResponse:withCompletionHandler:))]
        fn answered(
            &self,
            _c: &UNUserNotificationCenter,
            r: &UNNotificationResponse,
            done: &block2::DynBlock<dyn Fn()>,
        ) {
            let action = r.actionIdentifier();
            // SAFETY: a constant that lives as long as the framework.
            let plain = *action == *unsafe { UNNotificationDefaultActionIdentifier };
            let action = if plain { "open".into() } else { action.to_string() };
            let asked = r.notification().request();
            let (id, tool) = (asked.identifier().to_string(), asked.content().categoryIdentifier().to_string());
            // It may be told on another thread.
            dispatch2::DispatchQueue::main().exec_async(move || super::answered(&tool, &action, &id));
            done.call(());
        }
    }
);

pub fn start() {
    if !can() {
        return;
    }
    let centre = UNUserNotificationCenter::currentNotificationCenter();
    // SAFETY: NSObject's own initialiser.
    let d: Retained<Delegate> = unsafe { msg_send![Delegate::alloc(app::mtm()), init] };
    centre.setDelegate(Some(ProtocolObject::from_ref(&*d)));
    // The centre keeps no hold on it, and it is needed for as long as Nook runs.
    std::mem::forget(d);
    let kinds: [(&str, &[(&str, &str)]); 4] = [
        ("timer", &[("snooze", "Snooze"), ("restart", "Restart"), ("done", "Done")]),
        ("timer-linked", &[("markdone", "Mark done"), ("snooze", "Snooze"), ("done", "Dismiss")]),
        ("plan-todo", &[("done", "Done"), ("snooze", "Snooze"), ("start", "Start")]),
        ("plan-note", &[("revised", "Revised"), ("later", "Later")]),
    ];
    let made = kinds.map(|(id, actions)| {
        let actions: Vec<_> = actions
            .iter()
            .map(|(id, title)| {
                UNNotificationAction::actionWithIdentifier_title_options(
                    &words(id),
                    &words(title),
                    UNNotificationActionOptions::empty(),
                )
            })
            .collect();
        UNNotificationCategory::categoryWithIdentifier_actions_intentIdentifiers_options(
            &words(id),
            &NSArray::from_retained_slice(&actions),
            &NSArray::new(),
            UNNotificationCategoryOptions::empty(),
        )
    });
    centre.setNotificationCategories(&NSSet::from_retained_slice(&made));
}

/// What `tool` has waiting is now exactly this.
pub fn replace(tool: &'static str, all: Vec<Notice>) {
    if !can() {
        return;
    }
    let centre = UNUserNotificationCenter::currentNotificationCenter();
    let ids: Vec<String> = all.iter().map(|n| n.id.clone()).collect();
    let mut gone = WAITING.with_borrow_mut(|w| w.insert(tool, ids.clone())).unwrap_or_default();
    gone.extend(ids);
    let gone: Vec<_> = gone.iter().map(|i| words(i)).collect();
    centre.removePendingNotificationRequestsWithIdentifiers(&NSArray::from_retained_slice(&gone));
    // Asked the first time there is something to tell.
    if !all.is_empty() && !ASKED.replace(true) {
        let done = RcBlock::new(|_, _| {});
        centre.requestAuthorizationWithOptions_completionHandler(
            UNAuthorizationOptions::Alert | UNAuthorizationOptions::Sound,
            &done,
        );
    }
    for n in all {
        send(&centre, &n);
    }
}

fn send(centre: &UNUserNotificationCenter, n: &Notice) {
    let c = UNMutableNotificationContent::new();
    c.setTitle(&words(&n.title));
    c.setBody(&words(&n.body));
    c.setCategoryIdentifier(&words(n.kind));
    let info = NSDictionary::from_slices(&[&*words("tool"), &*words("id")], &[&*words(n.tool), &*words(&n.id)]);
    // SAFETY: a dictionary of strings, which is a kind that can be saved, as the header asks.
    unsafe { c.setUserInfo(info.cast_unchecked()) };
    let when =
        (n.wait > 0.0).then(|| UNTimeIntervalNotificationTrigger::triggerWithTimeInterval_repeats(n.wait, false));
    let ask =
        UNNotificationRequest::requestWithIdentifier_content_trigger(&words(&n.id), &c, when.as_deref().map(|t| &**t));
    centre.addNotificationRequest_withCompletionHandler(&ask, None);
}

/// Something went wrong that you should know of.
pub fn say(what: &str) {
    if can() {
        let id = nook_core::Uuid::new().to_string();
        let n = Notice { tool: "nook", id, kind: "", title: "Nook".into(), body: what.into(), wait: 0.0 };
        send(&UNUserNotificationCenter::currentNotificationCenter(), &n);
    } else {
        eprintln!("{what}");
    }
}
