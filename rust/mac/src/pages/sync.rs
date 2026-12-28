//! Your other devices: who copies and files go to, and how to add a phone or a computer.

use super::parts::{HoodButton, Well, hood_text, lens_picker, well_field};
use crate::{
    notch::notch,
    prefs,
    tools::sync::{self, Device, Invite, Look, Stage},
    ui::{
        Align, Design, Kind, Node, ORANGE, Weight, col, icon,
        menu::{Line, line},
        node::Painter,
        over, row, space, text, white,
    },
    when,
};
use std::{cell::RefCell, rc::Rc};

#[derive(Default)]
struct Page {
    joining: bool,
    address: String,
    code: String,
    /// The phone's code is the one for Tailscale.
    away: bool,
}
thread_local! {
    static PAGE: RefCell<Page> = RefCell::default();
}
fn with<R>(f: impl FnOnce(&mut Page) -> R) -> R {
    PAGE.with_borrow_mut(f)
}
pub fn rest() {
    PAGE.take();
}
pub fn found(address: &str) {
    with(|p| {
        if p.address.is_empty() {
            p.address = address.into();
        }
    });
}
pub fn typed(id: &str, words: String, enter: bool) {
    if enter {
        return join();
    }
    with(|p| if id == "sync code" { p.code = words } else { p.address = words });
    notch().refresh(true);
}
fn join() {
    let (address, code) = with(|p| (p.address.clone(), p.code.clone()));
    if !address.trim().is_empty() && !code.trim().is_empty() {
        with(|p| *p = Page::default());
        sync::join(&address, &code);
        notch().refresh(true);
    }
}

/// On is white with the dot to the right.
pub fn switch(on: bool, label: &str, act: impl Fn(bool) + 'static) -> Node {
    let dot = over(vec![]).size(16.0, 16.0).round(8.0).fill(if on { crate::ui::black(1.0) } else { white(1.0) });
    let dot = dot.at(if on { Align::End } else { Align::Start }, Align::Middle).key("dot");
    let n = over(vec![dot]).pad(3.5, 3.5).size(38.0, 23.0).round(11.5).fill(white(if on { 0.92 } else { 0.2 }));
    let said = format!("{label}, {}", if on { "On" } else { "Off" });
    n.press(0.97, move || {
        crate::app::tick(false);
        act(!on);
    })
    .label(said)
    .firm()
}
fn told(words: &str, size: f64, wide: f64) -> Node {
    hood_text(words, size).ink(white(0.8)).lines(4).w(wide)
}

/// On the Clipboard page: your devices, or the way to get them here.
pub fn pane(wide: f64) -> Node {
    let l = sync::look();
    let inner = wide - 28.0;
    let asks = |words: &str, title: &str, act: fn()| {
        let button = HoodButton::new(title, "link").labelled().filled(true).node(act);
        row(12.0, vec![text(words, 13.0, Weight::Semibold).lines(2).grow(), button]).w(inner)
    };
    let inside = match l.stage {
        Stage::On | Stage::Starting => devices(&l, inner),
        Stage::Busy => asks("ClipSync is already running by itself", "Use it here instead", || sync::start(true)),
        Stage::Old => {
            told("This ClipSync is from before it could do this. Update it, then open this again.", 13.0, inner)
        }
        _ if sync::wanted() => {
            asks(l.problem.as_deref().unwrap_or("Sharing is resting"), "Start again", || sync::start(false))
        }
        _ => asks("Connect ClipSync to copy here and paste on your phone", "Connect", || sync::turn(true)),
    };
    inside.pad(14.0, 14.0).w(wide).well(18.0, false).key("devices")
}

/// Under the tray: one switch, then the devices it goes to and how to add one.
pub fn tray(wide: f64) -> Node {
    let l = sync::look();
    let (on, inner) = (prefs::bool("tray.share"), wide - 28.0);
    let words = match l.stage {
        _ if !on => {
            "Put a file in here and it is on your phone and other computers as well. Encrypted, and straight between them."
        }
        Stage::Busy => {
            "ClipSync is already running by itself on this Mac. Only one can look after your devices at a time."
        }
        Stage::Off => l.problem.as_deref().unwrap_or("Sharing is resting."),
        Stage::Missing | Stage::Old => "This ClipSync is from before it could do this. Update it, then try again.",
        Stage::Starting => "Starting…",
        Stage::On if l.devices.is_empty() => "Files go to every device you add here.",
        Stage::On => "Taking a file out takes it out everywhere. The original stays where it was.",
    };
    let title = text("Same tray on all your devices", 14.0, Weight::Semibold);
    let head = vec![
        col(2.0, vec![title, told(words, 12.0, inner - 60.0)]).align(Align::Start),
        space(0.0),
        switch(on, "Share the tray", sync::share_tray),
    ];
    let mut all = vec![row(12.0, head).w(inner)];
    if on {
        match l.stage {
            Stage::On => all.push(devices(&l, inner)),
            Stage::Busy => {
                let b =
                    HoodButton::new("Use it here instead", "arrow.trianglehead.2.clockwise").filled(true).labelled();
                all.push(b.node(|| sync::start(true)));
            }
            Stage::Off => {
                let b = HoodButton::new("Start again", "arrow.clockwise").filled(true).labelled();
                all.push(b.node(|| sync::turn(true)));
            }
            _ => {}
        }
    }
    col(12.0, all).align(Align::Start).pad(14.0, 14.0).w(wide).well(22.0, false).key("sharing")
}

pub fn devices(l: &Look, wide: f64) -> Node {
    let mut all = Vec::new();
    if let Some(i) = &l.phone {
        all.push(phone(i, wide));
    } else if let Some(i) = &l.computer {
        all.push(computer(i, wide));
    } else if with(|p| p.joining) {
        all.push(joining(l, wide));
    } else {
        if let Some(n) = &l.welcomed {
            let words = format!("{n} is connected. Copy something here to see it there.");
            let mark = icon("checkmark.circle.fill", 13.0, Weight::Semibold);
            all.push(row(7.0, vec![mark, text(words, 13.0, Weight::Semibold)]).key("welcome"));
        }
        all.extend(l.devices.iter().map(|d| device(d, wide)));
        if l.devices.is_empty() {
            all.push(told("Nothing to share with yet. Add your phone or another computer.", 13.0, wide));
        }
        let mut buttons = Vec::new();
        if !l.joined {
            buttons.push(HoodButton::new("Add a phone", "qrcode").filled(true).labelled().node(sync::add_phone));
            buttons.push(HoodButton::new("Add a computer", "plus").labelled().node(sync::add_computer));
        }
        if l.devices.is_empty() || l.joined {
            let title = if l.joined { "Join a different one" } else { "Join another computer" };
            buttons.push(HoodButton::new(title, "arrow.right.circle").labelled().node(|| {
                with(|p| p.joining = true);
                sync::look_around();
            }));
        }
        // Phones pair with the computer that passes things on.
        if let Some(hub) = l.devices.iter().find(|d| l.joined && !d.phone) {
            buttons.push(hood_text(format!("Add phones on {}", hub.name), 12.0).ink(white(0.74)));
        }
        buttons.push(HoodButton::new("Turn ClipSync off", "power").node(|| sync::turn(false)));
        all.push(row(8.0, buttons).key("add"));
    }
    if let Some(p) = &l.problem {
        let mark = icon("exclamationmark.triangle.fill", 12.0, Weight::Semibold).ink(ORANGE);
        let words = text(p.clone(), 12.5, Weight::Semibold).ink(ORANGE).lines(3).w(wide - 24.0);
        all.push(row(7.0, vec![mark, words]).key("problem"));
    }
    col(12.0, all).align(Align::Start).w(wide)
}

fn device(d: &Device, wide: f64) -> Node {
    let sharing = sync::sharing();
    let words = if !d.on {
        "Paused"
    } else if !d.here {
        if d.phone { "Open the page on your phone to connect" } else { "Not connected right now" }
    } else if !sharing || !d.files {
        "Connected"
    } else if d.phone || d.shares {
        "Connected, with the same tray"
    } else {
        "Connected. Turn on sharing in its tray too"
    };
    let (one, other, id) = (d.clone(), d.clone(), d.id.clone());
    let named =
        vec![text(d.name.clone(), 13.5, Weight::Semibold).grow(), hood_text(words, 11.5).ink(white(0.74)).grow()];
    let inside = vec![
        over(vec![icon(d.symbol(), 17.0, Weight::Medium)]).w(26.0).firm(),
        col(1.0, named).align(Align::Start).grow(),
        HoodButton::new(format!("Forget {}", d.name), "xmark").node(move || sync::forget(&one)),
        switch(d.on, &format!("Share with {}", d.name), move |on| sync::set(&id, on)),
    ];
    row(12.0, inside).pad(12.0, 0.0).size(wide, 50.0).round(15.0).fill(white(0.07)).key(&d.id).menu(move || {
        let d = other.clone();
        let mut out = Vec::new();
        if sharing {
            let (id, on) = (d.id.clone(), d.files);
            let act = Rc::new(move || sync::set_files(&id, !on));
            out.push(Line::Tick(format!("Share the tray with {}", d.name), on, act));
        }
        out.push(line(format!("Forget {}", d.name), "xmark", move || sync::forget(&d)));
        out
    })
}

fn fact(name: &str, value: &str, wide: f64) -> Node {
    let value_of = text(value, 14.0, Weight::Semibold).font(|f| f.design = Design::Mono);
    let inside = vec![hood_text(name, 11.5).ink(white(0.72)), value_of];
    let n = col(3.0, inside).align(Align::Start).pad(12.0, 12.0).w(wide).round(14.0).fill(white(0.08));
    // Read out as one thing.
    n.key(name)
}
fn works_until(i: &Invite) -> Node {
    hood_text(format!("Works once, until {}.", when::time(i.until)), 12.0).ink(white(0.72))
}
fn computer(i: &Invite, wide: f64) -> Node {
    let half = (wide - 10.0) / 2.0;
    let mut addresses = vec![fact(
        if i.away.is_empty() { "Address" } else { "On this network" },
        &i.address,
        if i.away.is_empty() { wide } else { half },
    )];
    if !i.away.is_empty() {
        addresses.push(fact("With Tailscale", &i.away, half));
    }
    let how = "In Nook, open Clipboard, your devices, and choose “Join another computer”. This computer shows up there by itself; type in the code. Without Nook, run “clipsync join NAME ADDRESS”.";
    let done = HoodButton::new("Done", "checkmark").labelled().node(sync::close_invite);
    let all = vec![
        text("On the other computer", 15.0, Weight::Semibold),
        told(how, 12.5, wide),
        fact("Code", &i.code, wide),
        row(10.0, addresses),
        row(8.0, vec![works_until(i), space(0.0), done]).w(wide),
    ];
    col(12.0, all).align(Align::Start).key("invite")
}

/// The dark squares of a code, drawn once.
struct Squares(Vec<Vec<bool>>);
impl Painter for Squares {
    fn sign(&self) -> u64 {
        self.0.iter().flatten().fold(11, |s: u64, on| s.rotate_left(1).wrapping_mul(31) ^ u64::from(*on))
    }
    fn paint(&self, out: &mut [u8], width: usize, height: usize, stride: usize, _scale: f64) {
        let n = self.0.len();
        for y in 0..height {
            for x in 0..width {
                if self.0[y * n / height][x * n / width] {
                    out[y * stride + x * 4 + 3] = 255;
                }
            }
        }
    }
}
fn phone(i: &Invite, wide: f64) -> Node {
    let away = with(|p| p.away) && !i.away.is_empty();
    let mut all = Vec::new();
    if let Some(rows) = nook_core::qr::make(if away { &i.away } else { &i.url }) {
        // Whole dots for each square, so it stays sharp.
        let side = rows.len() as f64 * (148.0 * 2.0 / rows.len() as f64).floor() / 2.0;
        let code = Node::new(Kind::Paint(Rc::new(Squares(rows)))).size(side, side);
        let code = over(vec![code]).size(170.0, 170.0).round(20.0).fill(white(1.0)).firm().key("code");
        all.push(code.press(1.0, || {}).label("Code to scan with your phone"));
    }
    let room = wide - 188.0;
    let mut words = vec![text("Point your phone’s camera at this", 16.0, Weight::Semibold)];
    if !i.away.is_empty() {
        let ways = [("here".to_owned(), "On this Wi-Fi".to_owned()), ("away".into(), "Anywhere".into())];
        words.push(lens_picker("Works", room.min(280.0), &ways, if away { "away" } else { "here" }, |id| {
            with(|p| p.away = id == "away");
            notch().refresh(true);
        }));
    }
    let how = if away {
        "Your phone needs Tailscale, signed in as you are here. This works at home and away. Open the link, then add the page to your home screen to keep it."
    } else {
        "Open the link it finds. Your phone has to be on the same Wi-Fi as this Mac. Then add the page to your home screen to keep it."
    };
    words.push(told(how, 12.5, room));
    words.push(works_until(i));
    words.push(row(
        8.0,
        vec![
            HoodButton::new("Done", "checkmark").labelled().node(sync::close_invite),
            HoodButton::new("Make a new code", "arrow.clockwise").node(sync::add_phone),
        ],
    ));
    all.push(col(8.0, words).align(Align::Start).w(room));
    row(18.0, all).w(wide).key("phone")
}

fn joining(l: &Look, wide: f64) -> Node {
    let (address, code) = with(|p| (p.address.clone(), p.code.clone()));
    let how = "On that one, open your devices in Nook’s Clipboard and choose “Add a computer”. It shows a code.";
    let mut all = vec![text("Join another computer", 15.0, Weight::Semibold), told(how, 12.5, wide)];
    for f in &l.found {
        let (on, to) = (f.address == address, f.address.clone());
        let mut inside = vec![
            over(vec![icon("desktopcomputer", 15.0, Weight::Medium)]).w(24.0).firm(),
            text(f.name.clone(), 13.5, Weight::Semibold),
            hood_text(if f.away { "Tailscale" } else { "On this network" }, 11.5).ink(white(0.74)),
            space(0.0),
        ];
        if on {
            inside.push(icon("checkmark", 12.0, Weight::Bold));
        }
        let n = row(10.0, inside).pad(12.0, 0.0).size(wide, 44.0).round(14.0).fill(white(if on { 0.16 } else { 0.07 }));
        let n = n.press(0.98, move || {
            with(|p| p.address.clone_from(&to));
            notch().refresh(true);
        });
        all.push(n.label(f.name.clone()).chosen(on).key(&f.address));
    }
    if l.found.is_empty() {
        let mut line = vec![told(
            if l.looking {
                "Looking for it…"
            } else {
                "It isn’t showing a code yet, or this network keeps devices apart."
            },
            12.5,
            wide - 120.0,
        )];
        if !l.looking {
            line.push(HoodButton::new("Look again", "arrow.clockwise").labelled().node(sync::look_around));
        }
        all.push(row(8.0, line).h(30.0));
        all.push(well_field("sync address", "Or type its address", "desktopcomputer", &address, vec![]).w(wide));
    }
    all.push(well_field("sync code", "Code", "key.fill", &code, vec![]).w(wide));
    let ready = !address.trim().is_empty() && !code.trim().is_empty();
    let go = HoodButton::new("Join", "checkmark").filled(true).labelled().node(join);
    let cancel = HoodButton::new("Cancel", "xmark").labelled().node(|| {
        with(|p| *p = Page::default());
        notch().refresh(true);
    });
    all.push(row(8.0, vec![go.opacity(if ready { 1.0 } else { 0.5 }), cancel]));
    col(10.0, all).align(Align::Start).key("join")
}
