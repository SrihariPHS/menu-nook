//! ClipSync, run by Nook: copies and the files in the tray pass between this Mac, your phone and your other computers.
//! Nook starts ClipSync's own program while it is wanted and they talk over a pipe, one JSON object a line, so nothing
//! else listens and ClipSync's pairings stay its own. Nook watches the clipboard already, so ClipSync doesn't.

use super::{alerts, clipboard, tray};
use crate::{app, live, notch::notch, prefs};
use nook_core::{
    Date,
    flick::Lines,
    json::Store,
    on_demand,
    share::{ShelfFile, TrayShare},
};
use objc2_core_foundation::{CFRetained, CFString};
use objc2_foundation::{NSData, NSDataBase64DecodingOptions, NSDataBase64EncodingOptions, NSString};
use serde_json::{Value, json};
use std::{
    cell::RefCell,
    collections::HashSet,
    env,
    ffi::c_void,
    io::{Read, Write},
    os::unix::fs::PermissionsExt,
    path::PathBuf,
    process::{self, Stdio},
    ptr::NonNull,
    sync::mpsc,
    thread,
};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Stage {
    Missing,
    #[default]
    Off,
    Starting,
    On,
    /// ClipSync is already running by itself.
    Busy,
    /// One from before it could do this.
    Old,
}
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Device {
    pub id: String,
    pub name: String,
    pub phone: bool,
    pub here: bool,
    pub on: bool,
    /// Files may go to it, and it takes them now: its tray is shared too.
    pub files: bool,
    pub shares: bool,
}
impl Device {
    pub fn symbol(&self) -> &'static str {
        if self.phone {
            "iphone"
        } else if self.name.to_lowercase().contains("book") {
            "laptopcomputer"
        } else {
            "desktopcomputer"
        }
    }
}
/// `away` is the same thing over Tailscale, which works from anywhere.
#[derive(Clone, Debug, PartialEq)]
pub struct Invite {
    pub url: String,
    pub away: String,
    pub code: String,
    pub address: String,
    pub until: Date,
}
/// A computer that is showing a code now, on this network or your Tailscale.
#[derive(Clone, Debug, PartialEq)]
pub struct Found {
    pub name: String,
    pub address: String,
    pub away: bool,
}

/// What the pages show.
#[derive(Clone, Default)]
pub struct Look {
    pub stage: Stage,
    pub devices: Vec<Device>,
    /// The tray is shared: the same files here, on your phone and on your other computers.
    pub files_on: bool,
    /// What is on the shared shelf, newest first.
    pub shelf: Vec<ShelfFile>,
    pub found: Vec<Found>,
    pub looking: bool,
    /// This Mac joined another computer's ClipSync rather than passing copies on itself.
    pub joined: bool,
    pub phone: Option<Invite>,
    pub computer: Option<Invite>,
    pub problem: Option<String>,
    /// Someone new is connected, to say so where the code was.
    pub welcomed: Option<String>,
}

/// What goes down the pipe. A picture is turned into words on the way, off the main thread.
enum Out {
    Line(Vec<u8>),
    Picture(Vec<u8>),
}
enum Copied {
    Words(String),
    Picture(Vec<u8>),
}

struct Host {
    look: Look,
    phone_on: bool,
    wants_phone: bool,
    /// Closing this is how it is told to go; it saves and leaves by itself.
    input: Option<mpsc::Sender<Out>>,
    /// The program itself, by its number and its round. It stays here until it has really gone, so there are never two.
    process: Option<(i32, u64)>,
    /// It has been told to go.
    going: bool,
    /// Wanted again before the last one had gone, and whether to take over. Only the newest wish counts.
    next: Option<bool>,
    /// How often it has stopped by itself lately, and when it last started.
    tries: usize,
    began: Date,
    /// Copied while it was resting or starting: the newest is sent once it is up.
    held: Option<Copied>,
    /// Which start this is, so a word from an earlier one isn't heard.
    round: u64,
    share: TrayShare,
    kept: Store<TrayShare>,
    me: String,
    /// Files seen on the shelf since it started, so only ones that arrive after that are announced.
    known: Option<HashSet<String>>,
    /// The list has been read once. Before that, an empty one would look like everything was taken off.
    heard_shelf: bool,
    settling: bool,
    rest: Option<app::Alarm>,
    network: Option<app::Network>,
}
thread_local! {
    static H: RefCell<Host> = RefCell::new(Host {
        look: Look::default(),
        phone_on: false,
        wants_phone: false,
        input: None,
        process: None,
        going: false,
        next: None,
        tries: 0,
        began: Date::DISTANT_PAST,
        held: None,
        round: 0,
        share: TrayShare::default(),
        kept: Store::named(&crate::folder(), "tray-share"),
        me: String::new(),
        known: None,
        heard_shelf: false,
        settling: false,
        rest: None,
        network: None,
    });
}
fn with<R>(f: impl FnOnce(&mut Host) -> R) -> R {
    H.with_borrow_mut(f)
}
pub fn look() -> Look {
    with(|h| h.look.clone())
}
fn stage() -> Stage {
    with(|h| h.look.stage)
}
fn changed() {
    live::changed();
    notch().refresh(true);
}

pub fn wanted() -> bool {
    prefs::bool("clipsync.on")
}
/// The one that comes with Nook, or one you installed yourself. They share their pairings.
pub fn binary() -> Option<PathBuf> {
    // Checks use a stand-in, and never anyone's own.
    if let Some(test) = env::var_os("NOOK_CLIPSYNC") {
        return Some(PathBuf::from(test)).filter(|t| !t.as_os_str().is_empty());
    }
    if cfg!(feature = "check") {
        return None;
    }
    let inside = env::current_exe().ok().and_then(|e| Some(e.parent()?.parent()?.join("Helpers/clipsync")));
    let home = env::home_dir().unwrap_or_default().join(".local/bin/clipsync");
    let all = inside.into_iter().chain([home, "/opt/homebrew/bin/clipsync".into(), "/usr/local/bin/clipsync".into()]);
    all.into_iter().find(|p| p.metadata().is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0))
}
/// There is a ClipSync here to use.
pub fn there() -> bool {
    binary().is_some()
}
pub fn anyone_here() -> bool {
    with(|h| h.look.devices.iter().any(|d| d.here && d.on))
}
fn active() -> bool {
    matches!(stage(), Stage::On | Stage::Starting)
}

// On and off.

/// With Nook, if you left it on.
pub fn resume() {
    if wanted() {
        start(false);
    } else if matches!(stage(), Stage::Off | Stage::Missing) {
        with(|h| h.look.stage = if there() { Stage::Off } else { Stage::Missing });
    }
}

pub fn start(take_over: bool) {
    if with(|h| h.process.is_some()) {
        // Turned off a moment ago, and that one is still letting go of its port and its files.
        if with(|h| h.going) {
            with(|h| (h.next, h.look.problem, h.look.stage) = (Some(take_over), None, Stage::Starting));
            changed();
        }
        return;
    }
    let Some(program) = binary() else {
        with(|h| h.look.stage = Stage::Missing);
        return changed();
    };
    let round = with(|h| {
        // When the tray itself was lost, so is what was shared from it: the shelf puts the files back. Kept, it would read
        // as everything having been taken out here, and take it off every other device.
        if h.share == TrayShare::default() && !tray::lost() {
            h.share = h.kept.load().value().unwrap_or_default();
        }
        (h.look.problem, h.look.stage) = (None, Stage::Starting);
        h.round += 1;
        h.began = Date::now();
        h.round
    });
    let mut run = process::Command::new(program);
    run.arg("host").args(take_over.then_some("--take-over"));
    let made = run.stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::null()).spawn();
    let mut child = match made {
        Ok(c) => c,
        Err(e) => {
            let why = format!("ClipSync couldn’t start. {e}");
            with(|h| (h.look.stage, h.look.problem) = (Stage::Off, Some(why)));
            return changed();
        }
    };
    let id = child.id() as i32;
    let (send, receive) = mpsc::channel::<Out>();
    if let Some(mut to) = child.stdin.take() {
        // A picture can fill the pipe, and nothing on the page may wait for that.
        thread::spawn(move || {
            for what in receive {
                let line = match what {
                    Out::Line(l) => l,
                    Out::Picture(p) => picture_line(&p),
                };
                if to.write_all(&line).is_err() {
                    break;
                }
            }
        });
    }
    // Asleep until ClipSync has something to say.
    thread::spawn(move || {
        let mut lines = Lines::new(14_000_000);
        let mut some = vec![0; 1 << 16];
        if let Some(mut from) = child.stdout.take() {
            while let Ok(n @ 1..) = from.read(&mut some) {
                let Some(whole) = lines.add(&some[..n]) else { break };
                for line in whole {
                    app::on_main(move || hear(&line, round));
                }
            }
        }
        // Nothing more will come, or nothing that makes sense. It may not know that yet.
        app::on_main(move || leave(round));
        let code = child.wait().ok().and_then(|s| s.code()).unwrap_or(-1);
        app::on_main(move || ended(code, round));
    });
    with(|h| {
        h.input = Some(send);
        (h.process, h.going) = (Some((id, round)), false);
        // At home, out, and back: it tries again as soon as there is a new way through, and rarely otherwise.
        h.network = app::Network::watch(|| app::soon("clipsync wake", 1.0, || tell(json!({"do": "wake"}))));
    });
    changed();
}

/// Closing its input tells it to go. One that doesn't listen is ended.
fn leave(round: u64) {
    if !with(|h| h.process.is_some_and(|p| p.1 == round) && !std::mem::replace(&mut h.going, true)) {
        return;
    }
    with(|h| h.input = None);
    unsafe extern "C" {
        safe fn kill(pid: i32, signal: i32) -> i32;
    }
    for (wait, signal) in [(3.0, 15), (5.0, 9)] {
        app::after(wait, move || {
            // Its number is only its own for as long as it is here.
            if let Some((id, _)) = with(|h| h.process).filter(|p| p.1 == round) {
                kill(id, signal);
            }
        });
    }
}
fn clear(h: &mut Host) {
    (h.input, h.network, h.rest) = (None, None, None);
    (h.look.phone, h.look.computer) = (None, None);
    (h.known, h.heard_shelf) = (None, false);
    (h.look.found, h.look.looking) = (Vec::new(), false);
    h.look.shelf.clear();
    h.look.devices.iter_mut().for_each(|d| d.here = false);
    h.share.rest();
}
pub fn stop() {
    if let Some((_, round)) = with(|h| h.process) {
        leave(round);
    }
    let any = with(|h| {
        let any = h.process.is_some() && !h.going || h.next.is_some();
        (h.next, h.held) = (None, None);
        clear(h);
        h.round += 1;
        h.look.welcomed = None;
        h.look.stage = if there() { Stage::Off } else { Stage::Missing };
        any
    });
    if any {
        changed();
    }
}
pub fn turn(on: bool) {
    prefs::set_bool("clipsync.on", on);
    if on {
        // The clipboard history is what notices a copy.
        if !clipboard::on() {
            prefs::set_bool("clipboard.show", true);
            prefs::set_bool("clipsync.clipboard", true);
            clipboard::rearm();
        }
        start(false);
    } else {
        prefs::set_bool("tray.share", false);
        with(|h| h.tries = 0);
        stop();
        // A history that was only on for this goes too.
        if prefs::bool("clipsync.clipboard") {
            prefs::set_bool("clipsync.clipboard", false);
            prefs::set_bool("clipboard.show", false);
            clipboard::rearm();
        }
    }
}
fn ended(code: i32, round: u64) {
    let next = with(|h| {
        if h.process.is_some_and(|p| p.1 == round) {
            (h.process, h.going) = (None, false);
        }
        if h.process.is_none() { h.next.take() } else { None }
    });
    if let Some(take_over) = next {
        return start(take_over);
    }
    if with(|h| h.round) != round {
        return;
    }
    with(|h| {
        let before = h.look.stage;
        clear(h);
        if code == 3 || before == Stage::Busy {
            h.look.stage = Stage::Busy;
        } else if before == Stage::Starting {
            // It left without a word: one that doesn't know how to be hosted.
            h.look.stage = Stage::Old;
        } else {
            h.look.stage = Stage::Off;
            if Date::now().since(h.began) > 600.0 {
                h.tries = 0;
            }
            // It comes back by itself. Only when that keeps failing is it yours to deal with.
            if let Some(wait) = [2.0, 15.0, 60.0].get(h.tries).filter(|_| wanted()) {
                h.tries += 1;
                app::soon("clipsync again", *wait, || {
                    if wanted() && stage() == Stage::Off {
                        start(false);
                    }
                });
            } else {
                h.look.problem = Some("ClipSync stopped. Turn it on again to carry on sharing.".into());
            }
        }
    });
    changed();
}

// Talking to it.

fn tell(what: Value) {
    let mut line = what.to_string().into_bytes();
    line.push(b'\n');
    with(|h| {
        if let Some(i) = &h.input {
            // It has gone, and `ended` says so.
            let _ = i.send(Out::Line(line));
        }
    });
}
fn hear(line: &[u8], round: u64) {
    if with(|h| h.round) == round
        && let Ok(d) = serde_json::from_slice::<Value>(line)
    {
        took(&d);
    }
}

fn device(v: &Value) -> Option<Device> {
    let on = |k: &str, usual: bool| v[k].as_bool().unwrap_or(usual);
    Some(Device {
        id: v["id"].as_str()?.into(),
        name: v["name"].as_str().unwrap_or("A device").into(),
        phone: v["kind"] == "phone",
        here: on("online", false),
        on: on("on", true),
        files: on("files", true),
        shares: on("shelf", false),
    })
}
fn took(d: &Value) {
    let text = |k: &str| d[k].as_str().unwrap_or_default().to_owned();
    let on = |k: &str| d[k].as_bool().unwrap_or(false);
    let until = || Date::parse(&text("expires")).unwrap_or(Date::now() + 300.0);
    match d["event"].as_str().unwrap_or_default() {
        "status" => {
            if !on("configured") {
                with(|h| h.me.clear());
                return tell(json!({"do": "setup", "name": name()}));
            }
            let invites = with(|h| {
                h.me = text("id");
                h.look.stage = Stage::On;
                h.look.joined = d["role"] == "client";
                h.look.files_on = on("shelf");
                h.phone_on = on("phoneOn");
                h.look.devices = d["devices"].as_array().into_iter().flatten().filter_map(device).collect();
                h.phone_on && std::mem::take(&mut h.wants_phone)
            });
            // Changed while ClipSync was away, or before it was up.
            if prefs::bool("tray.share") != on("shelf") {
                tell(json!({"do": "set", "id": "local", "what": "files", "on": !on("shelf")}));
            }
            if let Some(copied) = with(|h| if h.look.devices.is_empty() { None } else { h.held.take() }) {
                share(copied);
            }
            if invites {
                tell(json!({"do": "phone-invite"}));
            }
            used();
        }
        "phone-invite" => {
            let (url, away) = (text("url"), text("awayURL"));
            let (url, away) = if url.is_empty() { (away, String::new()) } else { (url, away) };
            let i = Invite { url, away, code: String::new(), address: String::new(), until: until() };
            with(|h| (h.look.welcomed, h.look.phone) = (None, Some(i)));
            used();
        }
        "invite" => {
            let (away, code, address) = (text("awayAddress"), text("code"), text("address"));
            let i = Invite { url: String::new(), away, code, address, until: until() };
            with(|h| (h.look.welcomed, h.look.computer) = (None, Some(i)));
            used();
        }
        "paired" => {
            with(|h| (h.look.phone, h.look.computer, h.look.welcomed) = (None, None, Some(text("name"))));
            app::tick(true);
        }
        "joined" => {
            with(|h| (h.look.welcomed, h.look.problem) = (Some(text("name")), None));
            app::tick(true);
        }
        "clip" => {
            used();
            if d["kind"] == "text" {
                clipboard::from_away(clipboard::Sent::Text(text("text")), &text("from"));
            } else if let Some(png) = unpack(&text("png")) {
                clipboard::from_away(clipboard::Sent::Png(png), &text("from"));
            }
            return;
        }
        "missed" => {
            used();
            let one = |v: &Value| {
                let what = match v["text"].as_str() {
                    Some(t) => clipboard::Sent::Text(t.into()),
                    None => clipboard::Sent::Png(unpack(v["png"].as_str()?)?),
                };
                let from = v["from"].as_str().unwrap_or_default().into();
                Some(clipboard::Missed {
                    what,
                    from,
                    at: Date(v["at"].as_f64()? / 1000.0),
                    now: v["now"].as_bool().unwrap_or(false),
                })
            };
            return clipboard::catch_up(d["clips"].as_array().into_iter().flatten().filter_map(one).collect());
        }
        "nearby" => {
            let one = |v: &Value| {
                let (name, address) = (v["name"].as_str()?.into(), v["address"].as_str()?.into());
                Some(Found { name, address, away: v["via"] == "tailscale" })
            };
            let found: Vec<Found> = d["computers"].as_array().into_iter().flatten().filter_map(one).collect();
            // Only one there: it is the one you mean.
            if let [only] = &found[..] {
                crate::pages::sync::found(&only.address);
            }
            with(|h| (h.look.found, h.look.looking) = (found, false));
        }
        "shelf" => {
            if !on("on") {
                with(|h| (h.known, h.heard_shelf) = (None, false));
                with(|h| h.look.shelf.clear());
                return changed();
            }
            let list = d["items"].as_array().into_iter().flatten().filter_map(ShelfFile::from_json).collect();
            with(|h| (h.look.shelf, h.heard_shelf) = (list, true));
            reconcile();
            announce();
            used();
        }
        "shelf-problem" => with(|h| h.share.refuse(&text("path"), &text("message"))),
        "error" => with(|h| (h.wants_phone, h.look.problem) = (false, Some(text("message")))),
        "busy" => with(|h| h.look.stage = Stage::Busy),
        _ => return,
    }
    changed();
}
/// What this Mac is called in System Settings, in as many bytes as ClipSync takes.
fn name() -> String {
    #[link(name = "SystemConfiguration", kind = "framework")]
    unsafe extern "C" {
        fn SCDynamicStoreCopyComputerName(store: *const c_void, encoding: *mut u32) -> Option<NonNull<CFString>>;
    }
    // SAFETY: both may be left out, and what comes back is ours to let go of.
    let n = unsafe {
        SCDynamicStoreCopyComputerName(std::ptr::null(), std::ptr::null_mut()).map(|n| CFRetained::from_raw(n))
    };
    let mut n = n.map(|n| n.to_string()).unwrap_or_default().replace(['\r', '\n', '\t'], " ");
    n.truncate(n.floor_char_boundary(60));
    if n.trim().is_empty() { "This Mac".into() } else { n }
}
fn unpack(words: &str) -> Option<Vec<u8>> {
    use objc2::AnyThread;
    let words = NSString::from_str(words);
    let none = NSDataBase64DecodingOptions::empty();
    NSData::initWithBase64EncodedString_options(NSData::alloc(), &words, none).map(|d| d.to_vec())
}

// What you do.

fn share(what: Copied) {
    if !wanted() {
        return;
    }
    // Resting, or on its way: it is woken, and gets the newest of these once it is up.
    let now = stage();
    if now != Stage::On {
        if matches!(now, Stage::Off | Stage::Starting) {
            with(|h| h.held = Some(what));
        }
        if now == Stage::Off {
            start(false);
        }
        return;
    }
    if with(|h| h.look.devices.is_empty()) {
        return;
    }
    match what {
        Copied::Words(w) => tell(json!({"do": "clip", "text": w})),
        Copied::Picture(p) => with(|h| {
            if let Some(i) = &h.input {
                // It has gone, and `ended` says so.
                let _ = i.send(Out::Picture(p));
            }
        }),
    }
    used();
}
fn picture_line(png: &[u8]) -> Vec<u8> {
    let data = NSData::with_bytes(png).base64EncodedStringWithOptions(NSDataBase64EncodingOptions::empty());
    let mut line = json!({"do": "clip", "png": data.to_string()}).to_string().into_bytes();
    line.push(b'\n');
    line
}
pub fn share_text(words: &str) {
    share(Copied::Words(words.into()));
}
pub fn share_picture(png: Vec<u8>) {
    share(Copied::Picture(png));
}
pub fn add_phone() {
    let on = with(|h| {
        h.look.problem = None;
        h.wants_phone = !h.phone_on;
        h.phone_on
    });
    tell(if on { json!({"do": "phone-invite"}) } else { json!({"do": "phone", "on": true}) });
}
/// Looks for a computer that is showing a code, for a second or two.
pub fn look_around() {
    with(|h| (h.look.looking, h.look.problem) = (true, None));
    tell(json!({"do": "nearby"}));
    changed();
}
pub fn add_computer() {
    with(|h| h.look.problem = None);
    tell(json!({"do": "invite"}));
}
/// This Mac stops passing copies on and uses another computer's ClipSync instead. What it is paired with now stays until
/// the other computer has said yes.
pub fn join(address: &str, code: &str) {
    with(|h| h.look.problem = None);
    tell(json!({"do": "join", "replace": true, "name": name(), "address": address.trim(), "code": code}));
}
pub fn set(id: &str, on: bool) {
    tell(json!({"do": "set", "id": id, "what": "sync", "on": on}));
}
pub fn set_files(id: &str, on: bool) {
    tell(json!({"do": "set", "id": id, "what": "files", "on": on}));
}
pub fn forget(d: &Device) {
    tell(json!({"do": "forget", "id": d.id}));
    // The last phone gone, so there's no page to keep open for one.
    if d.phone && !with(|h| h.look.devices.iter().any(|o| o.phone && o.id != d.id)) {
        tell(json!({"do": "phone", "on": false}));
    }
}
pub fn close_invite() {
    with(|h| (h.look.phone, h.look.computer, h.look.welcomed, h.look.problem) = (None, None, None, None));
    used();
    changed();
}

// The shared tray.

pub fn sharing() -> bool {
    prefs::bool("tray.share") && with(|h| h.look.files_on && h.look.stage == Stage::On)
}
/// On brings ClipSync up too, since nothing can be shared without it.
pub fn share_tray(on: bool) {
    prefs::set_bool("tray.share", on);
    with(|h| {
        h.look.problem = None;
        h.share.rest();
        if !on {
            (h.known, h.heard_shelf) = (None, false);
            h.look.shelf.clear();
        }
    });
    if on && !active() {
        turn(true);
    } else {
        tell(json!({"do": "set", "id": "local", "what": "files", "on": on}));
    }
    changed();
}
/// The tray changed here.
pub fn tray_changed() {
    if !prefs::bool("tray.share") {
        return;
    }
    // Resting, or another ClipSync has it: what changed is caught up when it is back.
    if stage() == Stage::Off && wanted() {
        return start(false);
    }
    reconcile();
}
fn reconcile() {
    let ready = with(|h| h.heard_shelf && !h.me.is_empty() && !h.settling);
    if !ready || !sharing() {
        return;
    }
    let files = tray::files();
    let steps = with(|h| {
        h.settling = true;
        let before = h.share.clone();
        let steps = h.share.sync(&files, &h.look.shelf, &h.me, &copies());
        if h.share != before {
            // Worked out again from what is there if it can't be kept.
            let _ = h.kept.save(&h.share);
        }
        steps
    });
    if !steps.drop.is_empty() || !steps.show.is_empty() {
        tray::change(|t| {
            steps.drop.iter().for_each(|f| t.lose(f));
            if !steps.show.is_empty() {
                t.add(steps.show.clone());
            }
        });
    }
    if !steps.put.is_empty() {
        tell(json!({"do": "shelf-add", "paths": steps.put}));
    }
    steps.take_off.iter().for_each(|i| tell(json!({"do": "shelf-remove", "id": i})));
    steps.bring_back.iter().for_each(|i| tell(json!({"do": "shelf-restore", "id": i})));
    with(|h| h.settling = false);
}
/// Where ClipSync keeps the files it was sent.
fn copies() -> String {
    let own = || env::home_dir().unwrap_or_default().join("Library/Application Support/ClipSync-v2");
    env::var_os("CLIPSYNC_DIR").map_or_else(own, PathBuf::from).join("shelf").to_string_lossy().into_owned()
}
/// Says when a file has come from another device, once it is all here. Not for what was there already.
fn announce() {
    let (new, before) = with(|h| {
        let here: Vec<ShelfFile> = h.look.shelf.iter().filter(|f| f.here).cloned().collect();
        let known = h.known.replace(here.iter().map(|f| f.id.clone()).collect());
        let had = known.is_some();
        let known = known.unwrap_or_default();
        (here.into_iter().filter(|f| !f.mine && !known.contains(&f.id)).collect::<Vec<_>>(), had)
    });
    let Some(first) = new.first().filter(|_| before && prefs::bool("tray.tell")) else { return };
    let title = if new.len() == 1 { first.name.clone() } else { format!("{} files", new.len()) };
    let n = notch();
    if n.is_open() {
        if n.page() != "tray" {
            n.confirm(format!("{title} from {}", first.from), "tray.and.arrow.down.fill");
        }
        return;
    }
    // One card, about the newest, and it goes by itself: the file is in the tray either way.
    alerts::clear("tray");
    app::soon("tray told", 8.0, || alerts::clear("tray"));
    alerts::show(alerts::Card {
        symbol: "tray.and.arrow.down.fill".into(),
        title,
        detail: format!("From {}, in your tray.", first.from),
        actions: vec![("no", "OK".into()), ("show", "Show".into())],
        ink: crate::ui::white(1.0),
        act: std::rc::Rc::new(|a| {
            if a == "show" {
                notch().select("tray", false);
            }
        }),
        at: crate::ui::motion::now(),
        tag: "tray",
    });
}
/// Why a file is only on this computer, or nothing if it is shared or on its way.
pub fn alone(file: &str) -> Option<String> {
    let shares = sharing();
    with(|h| h.share.refused().get(&nook_core::tray::standard(file)).filter(|_| shares).cloned())
}
/// Who a file came from, or nothing if it was put in here.
pub fn sender(file: &str) -> Option<String> {
    if !sharing() {
        return None;
    }
    with(|h| {
        let id = h.share.item(file)?;
        h.look.shelf.iter().find(|f| f.id == id && !f.mine).map(|f| f.from.clone())
    })
}
pub fn coming() -> Vec<ShelfFile> {
    if sharing() { with(|h| h.look.shelf.iter().filter(|f| !f.here).cloned().collect()) } else { Vec::new() }
}

// When it isn't used.

fn used() {
    let ends = with(|h| {
        let l = &h.look;
        let busy = l.files_on || l.devices.iter().any(|d| d.here && d.on) || l.phone.is_some() || l.computer.is_some();
        let on = l.stage == Stage::On;
        on.then(|| on_demand::ends(prefs::int("clipboard.syncUnused"), busy, Date::now())).flatten()
    });
    with(|h| h.rest = ends.map(|at| app::Alarm::at(at, 60.0, stop)));
}
