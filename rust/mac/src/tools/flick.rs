//! Nook's side of Flick. Flick listens, thinks and acts; its pill (`notch::pill`) shows it and passes back what you press.
//! They talk over a socket in your own Library folder. Flick says when something changes, so nothing here asks.

use crate::{
    app, live,
    notch::{pill, rect, strip},
    prefs,
};
use block2::RcBlock;
use nook_core::{
    Command, Date, Rect,
    flick::{FlickState, Lines, One, pushed_in},
    on_demand,
};
use objc2::{rc::Retained, runtime::AnyObject};
use objc2_app_kit::{NSEventMask, NSEventType, NSRunningApplication, NSScreen, NSWindow, NSWorkspace};
use objc2_foundation::{NSBundle, NSError, NSString, NSURL};
use serde_json::{Value, json};
use std::{
    cell::{Cell, RefCell},
    env,
    io::{Read, Write},
    net::Shutdown,
    os::{fd::AsRawFd, unix::net::UnixStream},
    path::{Path, PathBuf},
    sync::mpsc,
    thread,
    time::Duration,
};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Stage {
    Missing,
    #[default]
    Off,
    Opening,
    /// One from before it could be shown here.
    Old,
    /// Waiting for you to allow Nook in Flick.
    Asking,
    Refused,
    On,
}

#[derive(Default)]
struct Link {
    stage: Stage,
    state: FlickState,
    /// How loud it hears you, 0 to 1.
    level: f64,
    /// What is in the box. It stays if the pill goes away.
    text: String,
    /// Which version of the words Flick last had from here.
    number: i64,
    line: Option<UnixStream>,
    out: Option<mpsc::Sender<Vec<u8>>>,
    tries: usize,
    /// Which attempt this is, so a word from an earlier one isn't heard.
    round: u64,
    /// What you press and type now is meant for Flick, not for the app it is working in.
    showing: bool,
    /// Its voice level is only sent while there are bars to show it.
    hearing: bool,
    /// Shown in the notch, when last looked.
    wanted: bool,
    /// Closed only to be opened again.
    again: Option<PathBuf>,
    rest: Option<app::Alarm>,
}
thread_local! {
    static L: RefCell<Link> = RefCell::default();
}
fn with<R>(f: impl FnOnce(&mut Link) -> R) -> R {
    L.with_borrow_mut(f)
}

const IDS: [&str; 2] = ["local.srihari.Flick", "dev.flickpreview.Flick"];
/// As much as Flick takes at once.
const LONGEST: usize = 20_000;
pub const GUIDE: &str = "https://github.com/SrihariPHS/Flick";

/// Checks use a stand-in, and leave the Flick you have open alone.
fn pretend() -> bool {
    cfg!(feature = "check") || env::var_os("FLICK_NOTCH_SOCKET").is_some()
}
fn socket() -> Option<PathBuf> {
    let real = || crate::home().join("Library/Application Support/Flick/notch.sock");
    env::var_os("FLICK_NOTCH_SOCKET").map(PathBuf::from).or_else(|| (!cfg!(feature = "check")).then(real))
}
pub fn running() -> Option<Retained<NSRunningApplication>> {
    if pretend() {
        return None;
    }
    IDS.iter().find_map(|id| {
        let all = NSRunningApplication::runningApplicationsWithBundleIdentifier(&NSString::from_str(id));
        all.iter().find(|a| !a.isTerminated() && !belongs_elsewhere(a))
    })
}
/// Inside another app, such as the Nook you have: that one looks after it, and it isn't ours to use or to quit.
fn belongs_elsewhere(a: &NSRunningApplication) -> bool {
    let at = a.bundleURL().and_then(|u| u.path()).map(|p| PathBuf::from(p.to_string()));
    at.is_some_and(|p| within(&p) && Some(&p) != inside().as_ref())
}
fn taken() -> bool {
    !pretend()
        && IDS.iter().any(|id| {
            let all = NSRunningApplication::runningApplicationsWithBundleIdentifier(&NSString::from_str(id));
            all.iter().any(|a| !a.isTerminated() && belongs_elsewhere(&a))
        })
}
fn within(app: &Path) -> bool {
    app.to_string_lossy().contains(".app/Contents/Helpers/")
}
/// Comes with Nook and is updated with it.
fn inside() -> Option<PathBuf> {
    let app = env::current_exe().ok()?.parent()?.parent()?.join("Helpers/Flick.app");
    (!pretend() && app.is_dir()).then_some(app)
}
pub fn comes_with_nook() -> bool {
    inside().is_some()
}
/// One you installed yourself. It keeps itself up to date.
fn installed() -> Option<PathBuf> {
    if pretend() {
        return None;
    }
    let known = IDS.iter().filter_map(|id| {
        let url = NSWorkspace::sharedWorkspace().URLForApplicationWithBundleIdentifier(&NSString::from_str(id))?;
        Some(PathBuf::from(url.path()?.to_string()))
    });
    let places = [PathBuf::from("/Applications"), crate::home().join("Applications")].map(|p| p.join("Flick.app"));
    known.chain(places).find(|p| {
        let bundle = NSBundle::bundleWithPath(&NSString::from_str(&p.to_string_lossy()));
        !within(p) && bundle.and_then(|b| b.bundleIdentifier()).is_some_and(|i| IDS.contains(&i.to_string().as_str()))
    })
}
/// The one that is open, or the one that comes with Nook, or one you installed yourself.
pub fn path() -> Option<PathBuf> {
    let open = running().and_then(|a| a.bundleURL()).and_then(|u| u.path()).map(|p| PathBuf::from(p.to_string()));
    open.or_else(inside).or_else(installed)
}

pub fn wanted() -> bool {
    prefs::bool("flick.show")
}
pub fn stage() -> Stage {
    with(|l| l.stage)
}
pub fn state() -> FlickState {
    with(|l| l.state.clone())
}
pub fn level() -> f64 {
    with(|l| l.level)
}
pub fn text() -> String {
    with(|l| l.text.clone())
}
pub fn set_text(words: String) {
    with(|l| {
        if l.text != words {
            l.text = words;
            l.number += 1;
        }
    });
}
pub fn title() -> &'static str {
    match stage() {
        Stage::Missing => "Flick isn’t on this Mac",
        Stage::Off => "Flick is closed",
        Stage::Opening => "Opening Flick…",
        Stage::Old => "Flick needs an update",
        Stage::Asking => "Allow Nook in Flick",
        Stage::Refused => "Nook isn’t allowed in Flick",
        Stage::On => "Flick is open",
    }
}
fn enter(new: Stage) {
    if with(|l| std::mem::replace(&mut l.stage, new)) != new {
        changed();
    }
}
fn changed() {
    pill::changed();
    live::changed();
}

// On and off.

pub fn start() {
    // SAFETY: constants that live as long as AppKit.
    let (opened, closed) = unsafe {
        use objc2_app_kit::{
            NSWorkspaceDidLaunchApplicationNotification as opened,
            NSWorkspaceDidTerminateApplicationNotification as closed,
        };
        (opened, closed)
    };
    app::on_apps(opened, |id| {
        if IDS.contains(&id) {
            dock::update();
            find();
        }
    });
    app::on_apps(closed, |id| {
        if IDS.contains(&id) {
            dock::update();
            if let Some(app) = with(|l| l.again.take()) {
                return open(&app);
            }
            if wanted() {
                drop_to(Stage::Off);
            }
        }
    });
    settings_changed();
}
pub fn settings_changed() {
    dock::update();
    let now = wanted();
    if with(|l| std::mem::replace(&mut l.wanted, now)) == now {
        return;
    }
    // Off, Flick goes back to its own look.
    if now { find() } else { drop_to(Stage::Off) }
}

/// Looks for Flick, a few times over while it starts.
pub fn find() {
    if !wanted() || with(|l| l.line.is_some()) {
        return;
    }
    // They all answer at the same place, so with someone else's open there is no telling whose it would be.
    if !pretend() && running().is_none() || taken() || socket().is_none() {
        return enter(if path().is_some() { Stage::Off } else { Stage::Missing });
    }
    let round = with(|l| {
        l.tries = 0;
        l.round += 1;
        l.round
    });
    enter(Stage::Opening);
    reach(round);
}
fn reach(round: u64) {
    if with(|l| l.round != round || l.line.is_some()) || !wanted() || connect() {
        return;
    }
    let tries = with(|l| {
        l.tries += 1;
        l.tries
    });
    match [0.3, 0.6, 1.2, 2.4].get(tries - 1) {
        Some(wait) => app::after(*wait, move || reach(round)),
        None => enter(Stage::Old),
    }
}

pub fn turn_on() {
    match path().filter(|_| running().is_none() && !taken()) {
        Some(app) => open(&app),
        None => find(),
    }
}
fn open(app: &Path) {
    if wanted() {
        enter(Stage::Opening);
    }
    let how = objc2_app_kit::NSWorkspaceOpenConfiguration::configuration();
    how.setActivates(false);
    let done = RcBlock::new(|_: *mut NSRunningApplication, e: *mut NSError| {
        if !e.is_null() {
            app::on_main(|| drop_to(Stage::Off));
        }
    });
    let url = NSURL::fileURLWithPath(&NSString::from_str(&app.to_string_lossy()));
    NSWorkspace::sharedWorkspace().openApplicationAtURL_configuration_completionHandler(&url, &how, Some(&done));
}
/// Flick asks once each time it opens, so to be asked again it has to open again.
pub fn ask_again() {
    let Some(app) = running() else { return turn_on() };
    with(|l| l.again = path());
    enter(Stage::Opening);
    app.terminate();
}
pub fn turn_off() {
    if stage() == Stage::On {
        send(json!({"do": "quit"}));
    } else if let Some(a) = running() {
        a.terminate();
    }
}
/// It is doing something for you, on a call or waiting for an answer.
pub fn busy() -> bool {
    with(|l| l.stage == Stage::On && (l.state.underway() || l.state.row.iter().any(|o| o.working || o.call || o.asks)))
}

// The line.

fn connect() -> bool {
    unsafe extern "C" {
        fn getpeereid(socket: i32, user: *mut u32, group: *mut u32) -> i32;
        fn getuid() -> u32;
    }
    let Some(Ok(line)) = socket().map(UnixStream::connect) else { return false };
    let (mut user, mut group) = (0, 0);
    // SAFETY: an open socket, and room for both answers.
    let known = unsafe { getpeereid(line.as_raw_fd(), &raw mut user, &raw mut group) == 0 && user == getuid() };
    let (Ok(mut from), Ok(mut to)) = (line.try_clone(), line.try_clone()) else { return false };
    if !known {
        return false;
    }
    let round = with(|l| l.round);
    let (send, receive) = mpsc::channel::<Vec<u8>>();
    // Something long can fill the line, and nothing on screen may wait for that.
    let _ = to.set_write_timeout(Some(Duration::from_secs(2)));
    thread::spawn(move || {
        for words in receive {
            if to.write_all(&words).is_err() {
                let _ = to.shutdown(Shutdown::Both);
                break;
            }
        }
    });
    // Asleep until Flick has something to say.
    thread::spawn(move || {
        let mut lines = Lines::default();
        let mut some = vec![0; 1 << 16];
        while let Ok(n @ 1..) = from.read(&mut some) {
            let Some(whole) = lines.add(&some[..n]) else { break };
            for l in whole {
                app::on_main(move || hear(&l, round));
            }
        }
        app::on_main(move || hung_up(round));
    });
    with(|l| (l.line, l.out) = (Some(line), Some(send)));
    enter(Stage::Asking);
    true
}
fn hung_up(round: u64) {
    if with(|l| l.round == round && l.line.is_some()) {
        // Before saying hello: you didn't allow it.
        drop_to(if stage() == Stage::Asking { Stage::Refused } else { Stage::Off });
    }
}
fn drop_to(new: Stage) {
    let new = if new == Stage::Off && !pretend() && path().is_none() { Stage::Missing } else { new };
    with(|l| {
        if let Some(line) = l.line.take() {
            let _ = line.shutdown(Shutdown::Both);
        }
        l.round += 1;
        (l.out, l.rest, l.level, l.hearing) = (None, None, 0.0, false);
        (l.state, l.stage) = (FlickState::default(), new);
    });
    changed();
}
pub fn send(what: Value) {
    let mut words = what.to_string().into_bytes();
    words.push(b'\n');
    with(|l| {
        if let Some(out) = &l.out {
            // It has gone, and `hung_up` says so.
            let _ = out.send(words);
        }
    });
}

// What Flick says.

fn hear(line: &[u8], round: u64) {
    if with(|l| l.round) != round {
        return;
    }
    let Ok(d) = serde_json::from_slice::<Value>(line) else { return };
    if d["hello"] == "flick" {
        enter(Stage::On);
        // An older Flick has only one to show, and doesn't know this word.
        send(json!({"do": "hello", "version": 2}));
        keep_words();
        send(json!({"do": "front", "on": with(|l| l.showing)}));
    }
    if stage() != Stage::On {
        return;
    }
    if let Some(loud) = d["level"].as_f64()
        && with(|l| std::mem::replace(&mut l.level, loud)) != loud
    {
        pill::refresh(false);
    }
    if let Some(how) = d["show"].as_str() {
        pill::open(how == "toggle");
    }
    if d["state"].is_object() {
        took(FlickState::from_json(&d["state"]));
    }
}
fn took(new: FlickState) {
    let (new_words, differs) = with(|l| {
        let words = new.box_text(&l.text, l.number).map(str::to_owned);
        if let Some(w) = &words {
            l.text.clone_from(w);
        }
        let differs = l.state != new;
        if !new.call {
            l.level = 0.0;
        }
        l.state = new;
        (words.is_some(), differs)
    });
    if differs {
        changed();
        doze();
    } else if new_words {
        pill::refresh(false);
    }
}

// What you do.

/// Tells Flick whether your clicks and keys are for it, so it doesn't take them for you wanting the Mac back.
pub fn front() {
    let on = pill::front();
    if with(|l| std::mem::replace(&mut l.showing, on)) == on {
        return;
    }
    send(json!({"do": "front", "on": on}));
    if !on {
        keep_words();
    }
    doze();
}
pub fn watch_level(on: bool) {
    if with(|l| std::mem::replace(&mut l.hearing, on)) != on {
        send(json!({"do": "watch", "on": on}));
    }
}
fn sent() -> (String, i64) {
    with(|l| (l.text.chars().take(LONGEST).collect(), l.number))
}
fn keep_words() {
    let (words, number) = sent();
    if !words.is_empty() {
        send(json!({"do": "draft", "text": words, "number": number}));
    }
}
/// To another Flick, or a new one. The words in the box stay with the one they were for.
pub fn turn(to: Option<&str>) {
    let (words, number) = sent();
    send(json!({"do": "draft", "text": words, "number": number}));
    send(to.map_or_else(|| json!({"do": "add"}), |id| json!({"do": "turn", "id": id})));
}
pub fn act(what: &str) {
    send(json!({"do": what}));
}
pub fn act_on(what: &str, one: &One) {
    send(json!({"do": what, "id": one.id}));
}
/// You have seen what it said.
pub fn seen() {
    if with(|l| l.stage == Stage::On && l.state.unread) {
        act("seen");
    }
}
pub fn can_send() -> bool {
    with(|l| l.stage == Stage::On && l.state.takes() && (!l.text.trim().is_empty() || !l.state.attachment.is_empty()))
}
pub fn submit() {
    if !can_send() {
        return;
    }
    let (words, number) = sent();
    send(json!({"do": "submit", "text": words, "number": number}));
    // Empty at once, or putting the line away would hand Flick the same words again. If it can't take them, it sends
    // them back.
    with(|l| l.text.clear());
}
pub fn answer(allow: bool, key: &str) {
    send(json!({"do": "answer", "key": key, "allow": allow}));
}

/// Quits Flick once it has sat unused for as long as you chose. Never, unless you ask.
pub fn doze() {
    let used = with(|l| l.showing) || busy();
    let ends = (stage() == Stage::On).then(|| on_demand::ends(prefs::int("flick.unused"), used, Date::now()));
    let rest = ends.flatten().map(|at| app::Alarm::at(at, 20.0, turn_off));
    with(|l| l.rest = rest);
}

/// Web pages can open `nook://` links, so nothing here may send a request, use the microphone or answer for you.
pub fn perform(c: &Command) {
    let words = c.args.join(" ");
    let on = strip::is_on("flick");
    match c.action.to_lowercase().as_str() {
        "on" => {
            strip::turn("flick", true);
            settings_changed();
            turn_on();
            pill::open(false);
        }
        "off" => {
            strip::turn("flick", false);
            settings_changed();
        }
        "open" | "" if on => pill::open(false),
        "ask" if on && !words.is_empty() => {
            set_text(words.chars().take(2000).collect());
            pill::open(false);
        }
        "stop" if state().working() => act("stop"),
        "quit" => turn_off(),
        "unused" => {
            if let Some(m) = on_demand::minutes(&words) {
                prefs::set_double("flick.unused", m as f64);
                doze();
            }
        }
        _ => {}
    }
}

/// Flick's own pill, pushed up into the notch, comes into Nook; Nook's, pulled down out of it, goes back to Flick.
///
/// It listens only for the mouse button, only while Flick is open in its own window, and looks at a window only when the
/// button goes down near the top of a screen. Nothing runs while you aren't clicking.
pub mod dock {
    use super::*;
    type Held = (isize, Rect);
    thread_local! {
        static EARS: RefCell<Vec<Retained<AnyObject>>> = RefCell::default();
        /// Flick's window under the pointer when the button went down, and where it was.
        static HELD: Cell<Option<Held>> = const { Cell::new(None) };
    }

    pub fn update() {
        let want = !wanted() && running().is_some();
        if want != EARS.with_borrow(Vec::is_empty) {
            return;
        }
        HELD.set(None);
        if !want {
            return app::unwatch(EARS.take());
        }
        EARS.set(app::watch(NSEventMask::LeftMouseDown | NSEventMask::LeftMouseUp, |e, ours| {
            if ours {
            } else if e.r#type() == NSEventType::LeftMouseDown {
                down();
            } else {
                up();
            }
        }));
    }
    fn down() {
        let p = app::pointer();
        // Flick's pill sits under the menu bar; anything lower can't be on its way into the notch in one drag.
        let near = app::screen_at(p).is_some_and(|s| p.y > rect(s.visibleFrame()).max_y() - 260.0);
        let id = near.then(|| {
            NSWindow::windowNumberAtPoint_belowWindowWithWindowNumber(
                objc2_core_foundation::CGPoint::new(p.x, p.y),
                0,
                app::mtm(),
            )
        });
        HELD.set(id.and_then(|id| Some((id, frame(id)?))));
    }
    fn up() {
        let Some((id, before)) = HELD.take() else { return };
        let p = app::pointer();
        let Some(screen) = app::screen_at(p).or_else(|| NSScreen::mainScreen(app::mtm())) else { return };
        let visible = rect(screen.visibleFrame());
        if let Some(after) = frame(id).filter(|a| pushed_in(before, *a, p, visible, camera(&screen))) {
            // Into the notch, growing out of where Flick's pill was let go.
            pill::arrive(after);
            strip::turn("flick", true);
            settings_changed();
            find();
        }
    }
    /// Back to Flick's own window.
    pub fn give_back() {
        pill::hand_back();
        strip::turn("flick", false);
        settings_changed();
    }
    fn camera(s: &NSScreen) -> Rect {
        let (f, v) = (rect(s.frame()), rect(s.visibleFrame()));
        crate::notch::cutout(s).unwrap_or(Rect::new(f.mid_x() - 90.0, v.max_y(), 180.0, f.max_y() - v.max_y()))
    }
    /// The window's frame, if it is one of Flick's and big enough to be its pill or box.
    fn frame(id: isize) -> Option<Rect> {
        let b = app::window_of(id, running()?.processIdentifier()).filter(|b| b.width >= 200.0)?;
        let top = rect(NSScreen::screens(app::mtm()).firstObject()?.frame()).max_y();
        Some(Rect::new(b.x, top - b.max_y(), b.width, b.height))
    }
}
