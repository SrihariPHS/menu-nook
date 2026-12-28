//! The strip of tools under the hood, and the words and buttons either side of the camera.

use super::{State, notch};
use crate::{
    pages::parts::{SoftIcon, notice_button},
    prefs,
    ui::{Align, Grab, Node, Weight, black, icon, over, row, space, text, white},
};
use nook_core::{Size, arrange};

pub struct Place {
    pub id: &'static str,
    pub name: &'static str,
    pub symbol: &'static str,
}

/// Every tool there will be, in the Swift app's order.
pub const ALL: [&str; 18] = [
    "timer",
    "book",
    "plan",
    "clipboard",
    "tray",
    "float",
    "media",
    "feeds",
    "inbox",
    "awake",
    "stats",
    "mirror",
    "speak",
    "wisdom",
    "flick",
    "minicast",
    "clean",
    "menubar",
];
const USUAL: [&str; 5] = ["timer", "plan", "clipboard", "book", "media"];

/// The ones that are here so far. What isn't is left out everywhere, rather than shown and dead.
const HERE: &[Place] = &[
    Place { id: "timer", name: "Timer", symbol: "timer" },
    Place { id: "book", name: "Book", symbol: "book.closed" },
    Place { id: "plan", name: "Plan", symbol: "checklist" },
    Place { id: "clipboard", name: "Clipboard", symbol: "doc.on.clipboard" },
    Place { id: "tray", name: "Tray", symbol: "tray.fill" },
    Place { id: "flick", name: "Flick", symbol: "cursorarrow.rays" },
];
const PAGES: [Place; 5] = [
    Place { id: "home", name: "Home", symbol: "house.fill" },
    Place { id: "all", name: "All tools", symbol: "magnifyingglass" },
    Place { id: "remind", name: "Remind me", symbol: "bell.fill" },
    Place { id: "alert", name: "Nook", symbol: "bell.fill" },
    Place { id: "drop", name: "Drop it here", symbol: "arrow.down.circle.fill" },
];

pub fn made(id: &str) -> Option<&'static Place> {
    HERE.iter().find(|p| p.id == id)
}
pub fn place(id: &str) -> Option<&'static Place> {
    PAGES.iter().find(|p| p.id == id).or_else(|| made(id))
}

/// Off means off: these stop working as well as leaving.
fn switch(id: &str) -> Option<&'static str> {
    Some(match id {
        "clipboard" => "clipboard.show",
        "speak" => "speak.show",
        "wisdom" => "wisdom.show",
        "float" => "float.show",
        "feeds" => "feeds.show",
        "inbox" => "inbox.show",
        "awake" => "awake.show",
        "stats" => "stats.show",
        "mirror" => "mirror.show",
        "minicast" => "miniCastShow",
        "flick" => "flick.show",
        "clean" => "clean.show",
        "menubar" => "menubar.hide",
        _ => return None,
    })
}
pub fn is_on(id: &str) -> bool {
    made(id).is_some()
        && switch(id)
            .map_or_else(|| !arrange::list(&prefs::string("notch.stripHidden")).iter().any(|h| h == id), prefs::bool)
}

/// Turns a tool on or off. What it does by itself follows.
pub fn turn(id: &str, on: bool) {
    if is_on(id) == on {
        return;
    }
    // You asked for these by connecting them, so they come where you can see them.
    if on && ["flick", "minicast"].contains(&id) {
        let mut l: Vec<String> = picks().into_iter().filter(|p| p != id).collect();
        l.push(id.into());
        save(&l);
    }
    match switch(id) {
        Some(key) => prefs::set_bool(key, on),
        None => {
            let mut hidden = arrange::list(&prefs::string("notch.stripHidden"));
            hidden.retain(|h| h != id);
            if !on {
                hidden.push(id.into());
            }
            prefs::set_string("notch.stripHidden", &hidden.join(","));
        }
    }
    let kinds = arrange::list(&prefs::string("live.kinds"));
    if id == "flick" && on && !kinds.iter().any(|k| k == id) {
        prefs::set_string("live.kinds", &[kinds, vec![id.into()]].concat().join(","));
    }
    crate::live::changed();
    notch().refresh(true);
}

fn picks() -> Vec<String> {
    let saved = prefs::string("notch.stripPicks");
    let known = |l: Vec<String>| l.into_iter().filter(|i| ALL.contains(&i.as_str())).collect::<Vec<_>>();
    if !saved.is_empty() {
        return known(arrange::list(if saved == "none" { "" } else { &saved }));
    }
    let old = known(arrange::list(&prefs::string("notch.strip")));
    if old.is_empty() {
        USUAL.iter().map(ToString::to_string).collect()
    } else {
        old.into_iter().filter(|i| is_on(i)).take(9).collect()
    }
}
pub fn shown() -> Vec<String> {
    picks().into_iter().filter(|i| is_on(i)).collect()
}
fn save(new: &[String]) {
    prefs::set_string("notch.stripPicks", &if new.is_empty() { "none".into() } else { new.join(",") });
}
/// Puts a tool in the strip, at a place among the ones you can see there.
pub fn put(id: &str, slot: usize) {
    let seen: Vec<String> = shown().into_iter().filter(|i| i != id).collect();
    let rest: Vec<String> = picks().into_iter().filter(|i| i != id).collect();
    let find = |x: &String| rest.iter().position(|r| r == x);
    let at = match seen.get(slot) {
        Some(next) => find(next).unwrap_or(0),
        None => seen.last().and_then(find).map_or(0, |i| i + 1),
    };
    save(&arrange::put(id, at, &rest));
}

pub fn side() -> f64 {
    prefs::double("notch.stripSize").clamp(28.0, 46.0)
}
pub fn named() -> bool {
    prefs::bool("notch.stripNames")
}
/// One place in the strip, with its name under it or without.
pub fn spot() -> Size {
    let s = side();
    if named() { Size::new((s + 8.0).max(60.0), s + 13.0) } else { Size::new(s, s) }
}
pub const GAP: f64 = 3.0;
const FINDER: f64 = 148.0;
pub fn dock_height() -> f64 {
    spot().height + 16.0
}

/// Home, what you chose, what you are visiting, and All tools.
pub fn places(page: &str) -> Vec<&'static Place> {
    let mut ids = shown();
    if made(page).is_some() && !ids.iter().any(|i| i == page) {
        ids.push(page.into());
    }
    let tools = ids.iter().filter_map(|i| made(i));
    [&PAGES[0]].into_iter().chain(tools).chain([&PAGES[1]]).collect()
}

/// The strip. Its size is that of the first thing in it.
pub fn dock(s: &State) -> Node {
    let mut out = Vec::new();
    for (i, p) in places(&s.page).into_iter().enumerate() {
        let number = i + 1;
        if p.id == "all" {
            out.push(
                row(
                    0.0,
                    vec![
                        space(0.0).w(4.0),
                        over(vec![]).fill(white(0.16)).round(0.5).size(1.0, 18.0),
                        space(0.0).w(4.0),
                    ],
                )
                .firm(),
            );
            out.push(finder(s, number));
        } else {
            out.push(tile(s, p, number));
        }
    }
    let foot = if super::stage::solid() { 1.0 } else { super::stage::foot() };
    row(GAP, out).pad(8.0, 0.0).h(dock_height()).fill(black(foot)).round(18.0).key("strip")
}

fn finder(s: &State, number: usize) -> Node {
    let here = s.page == "all";
    let words = if s.numbers && number < 10 { format!("All tools  ⌘{number}") } else { "Type anything".into() };
    let ink = white(if here { 1.0 } else { 0.86 });
    row(
        8.0,
        vec![
            icon("magnifyingglass", 13.0, Weight::Semibold).ink(ink),
            text(words, 12.5, Weight::Semibold).ink(ink),
            space(0.0),
        ],
    )
    .pad(13.0, 0.0)
    .size(FINDER, spot().height.min(40.0))
    .round(spot().height.min(40.0) / 2.0)
    .fill(white(if here { 0.22 } else { 0.09 }))
    .hot(white(if here { 0.22 } else { 0.16 }))
    .press(0.96, || notch().activate("all", false))
    .label("All tools")
    .help("Every tool, and whatever you type  ⌘F")
    .chosen(here)
    .firm()
    .key("all")
}

fn tile(s: &State, p: &'static Place, number: usize) -> Node {
    let (here, side, size, named) = (s.page == p.id, side(), spot(), named());
    let held = s.sliding.as_ref().filter(|h| h.id == p.id);
    let shift = s.sliding.as_ref().map_or(0.0, |h| h.shift(p.id));
    let ink = white(if here { 1.0 } else { 0.86 });
    let glyph = icon(p.symbol, side * if named { 0.42 } else { 0.46 }, Weight::Medium).ink(ink);
    let mut face = vec![if named {
        let name = if s.numbers && number < 10 { format!("⌘{number}") } else { p.name.into() };
        crate::ui::col(2.0, vec![over(vec![glyph]).h(side * 0.62), text(name, 10.5, Weight::Semibold).ink(ink)])
            .align(Align::Middle)
    } else {
        glyph
    }];
    // Something is running or waiting there. Home and VoiceOver say what.
    let badge = crate::tools::badge(p.id);
    if badge.is_some() && p.id != "book" {
        let dot = over(vec![]).fill(white(1.0)).round(2.5).size(5.0, 5.0).at(Align::Middle, Align::Start);
        face.push(
            dot.shift(if named { 14.0 } else { size.width / 2.0 - 6.0 }, if named { 6.0 } else { 3.0 }).key("badge"),
        );
    }
    let light = if here {
        0.22
    } else if held.is_some() {
        0.14
    } else {
        0.0
    };
    let trim = if named { 0.0 } else { 4.0 };
    let id = p.id;
    let help = if named { String::new() } else { p.name.into() };
    over(face)
        .size(size.width - trim, size.height - trim)
        .round(if named { 13.0 } else { side * 0.30 })
        .fill(white(light))
        .hot(white(light.max(0.14)))
        .shift(shift, 0.0)
        .press(if named { 0.93 } else { 0.86 }, move || notch().activate(id, false))
        .grab(Grab::Strip(id.into()))
        .label(badge.map_or_else(|| p.name.to_owned(), |b| format!("{}, {b}", p.name)))
        .help(help)
        .chosen(here)
        .firm()
        .key(p.id)
}

fn greeting() -> &'static str {
    let cal = nook_core::Calendar::here();
    match cal.parts(nook_core::Date::now()).hour {
        5..12 => "Good morning",
        12..17 => "Good afternoon",
        17..22 => "Good evening",
        _ => "Good night",
    }
}

/// Where you are, and anything there is to say about what just happened.
pub fn lead(s: &State) -> Node {
    let room = super::stage::LEAD.min(((s.size.width - s.rest.width) / 2.0 - 16.0).max(90.0));
    let mut out = Vec::new();
    if s.page != "home" {
        let back = over(vec![icon("chevron.left", 11.0, Weight::Bold)]).size(22.0, 24.0);
        out.push(back.press(0.93, || notch().back()).label("Back to Home").help("Home  Esc").firm().key("back"));
    }
    let name = if s.page == "home" { greeting() } else { place(&s.page).map_or("Nook", |p| p.name) };
    out.push(text(name, 12.5, Weight::Semibold).ink(white(0.86)).key("where"));
    if let Some((words, symbol)) = &s.notice {
        let said = row(6.0, vec![icon(*symbol, 11.5, Weight::Semibold), text(words.clone(), 11.5, Weight::Semibold)]);
        out.push(said.key(format!("said {words}")));
        if s.restore.is_some() {
            out.push(notice_button("Undo", "Put it back  ⌘Z", || notch().undo_removed()).key("undo"));
        }
    }
    row(7.0, out).pads(0.0, 0.0, 0.0, 8.0).w(room).h(s.strip)
}

pub fn tail(s: &State) -> Node {
    let (symbol, help) = if s.pinned {
        ("pin.fill", "Nook stays open until you click this")
    } else {
        ("pin", "Keep Nook open while you use other apps")
    };
    row(2.0, vec![space(0.0), SoftIcon::new(symbol, help).lit(s.pinned).node(|| notch().toggle_pin())])
        .pads(0.0, 4.0, 0.0, 0.0)
        .size(super::stage::TAIL, s.strip)
}

/// A tool being moved along the strip.
#[derive(Clone)]
pub struct Slide {
    pub id: String,
    row: Vec<String>,
    was: usize,
    to: usize,
    x: f64,
    scale: f64,
}

impl Slide {
    pub fn hold(id: &str, scale: f64) -> Option<Self> {
        let row = shown();
        let at = row.iter().position(|r| r == id)?;
        (row.len() > 1).then(|| Self { id: id.into(), row, was: at, to: at, x: 0.0, scale })
    }
    fn step() -> f64 {
        spot().width + GAP
    }
    /// How far a tool stands from its own place while this one is held.
    fn shift(&self, id: &str) -> f64 {
        if id == self.id {
            return self.x;
        }
        let Some(at) = self.row.iter().position(|r| r == id) else { return 0.0 };
        let (was, to) = (self.was, self.to);
        if was < to && at > was && at <= to {
            -Self::step()
        } else if to < was && at >= to && at < was {
            Self::step()
        } else {
            0.0
        }
    }
    /// Whether it now stands over another place.
    pub fn moved(&mut self, by: f64) -> bool {
        let (far, step, last) = (by / self.scale, Self::step(), self.row.len() - 1);
        let (low, high) = (-(self.was as f64) * step, (last - self.was) as f64 * step);
        // It gives a little past either end.
        self.x = if far < low {
            low - 14.0 * ((low - far) / 40.0).tanh()
        } else if far > high {
            high + 14.0 * ((far - high) / 40.0).tanh()
        } else {
            far
        };
        let slot = (self.was as f64 + (self.x / step).round()).clamp(0.0, last as f64) as usize;
        std::mem::replace(&mut self.to, slot) != slot
    }
    pub fn land(self) {
        if self.to != self.was {
            put(&self.id, self.to);
        }
    }
}
