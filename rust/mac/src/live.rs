//! The one thing worth showing while the notch is closed.

use crate::{
    app,
    notch::{notch, pill},
    prefs,
    tools::{flick, plan, sync, timer, tray},
    ui::{Kind, Node, ORANGE, Weight, icon, over, row, space, text},
};
use nook_core::{
    Date, Uuid, arrange, fmt,
    plan::Kind as Sort,
    timer::{NookTimer, State},
};
use std::cell::RefCell;

pub struct Live {
    /// What VoiceOver says.
    pub label: String,
    pub symbol: &'static str,
    pub words: String,
    /// How much of its time is left, for a ring in place of the symbol.
    pub ring: Option<f64>,
    /// The words at their widest, so it keeps its size while they change.
    pub widest: String,
}

fn kinds() -> Vec<String> {
    arrange::list(&prefs::string("live.kinds"))
}
fn listed(key: &str) -> Vec<String> {
    arrange::list(&prefs::string(key))
}
fn is_in(all: &[String], id: Uuid) -> bool {
    all.contains(&id.to_string())
}

/// The timer that shows, if one does.
fn timer_shown() -> Option<NookTimer> {
    if !prefs::bool("notch.activity") || !kinds().iter().any(|k| k == "timer") {
        return None;
    }
    let (skips, picks) = (listed("live.skips"), listed("live.timerPicks"));
    let all: Vec<_> = timer::going().into_iter().filter(|t| !is_in(&skips, t.id)).collect();
    let only = prefs::string("live.timers") == "picked";
    all.into_iter().find(|t| !only || is_in(&picks, t.id))
}
pub fn shows(id: Uuid) -> bool {
    timer_shown().is_some_and(|t| t.id == id) || is_in(&listed("live.timerPicks"), id)
}
/// Showing or hiding one by hand is about that one. What other timers do stays as it was set.
pub fn pick(id: Uuid, on: bool) {
    let known: Vec<String> = timer::all().iter().map(|t| t.id.to_string()).collect();
    for (key, holds) in [("live.timerPicks", on), ("live.skips", !on)] {
        let mut l = listed(key);
        l.retain(|x| *x != id.to_string() && known.contains(x));
        if holds {
            l.push(id.to_string());
        }
        prefs::set_string(key, &l.join(","));
    }
    if on && !kinds().iter().any(|k| k == "timer") {
        prefs::set_string(
            "live.kinds",
            &std::iter::once("timer".to_owned()).chain(kinds()).collect::<Vec<_>>().join(","),
        );
    }
    changed();
    notch().refresh(true);
}

fn seconds() -> bool {
    prefs::string("timer.menuBar") == "seconds"
}

/// What matters most now, if anything does.
pub fn now() -> Option<Live> {
    look().0
}

/// The first kind, in the order you gave them, that has something to show; and when any of them next changes by itself.
fn look() -> (Option<Live>, Option<Date>) {
    if !prefs::bool("notch.activity") {
        return (None, None);
    }
    let mut shown = None;
    let mut next: Vec<Date> = Vec::new();
    for k in kinds() {
        let made = match k.as_str() {
            "timer" => timer_shown().map(|t| counting(&t, &mut next)),
            "reminder" => reminder(&mut next),
            "word" => word(&mut next),
            "sharing" => sync::anyone_here().then(|| Live {
                label: "Sharing the clipboard".into(),
                symbol: "arrow.triangle.2.circlepath",
                words: "Sharing".into(),
                widest: "Sharing".into(),
                ring: None,
            }),
            "files" => files(),
            "flick" => flicking(),
            "copied" => copied(&mut next),
            _ => None,
        };
        shown = shown.or(made);
    }
    (shown, next.into_iter().min_by(|a, b| a.0.total_cmp(&b.0)))
}

fn counting(t: &NookTimer, next: &mut Vec<Date>) -> Live {
    let now = Date::now();
    let left = t.remaining(now);
    if t.state() == State::Running {
        let every = if seconds() { 1.0 } else { 60.0 };
        let words = left - ((left / every).ceil() - 1.0) * every;
        next.push(now + words.min((t.duration / 120.0).max(1.0)).max(0.025));
    }
    // Minutes, unless seconds were chosen: each change is a wakeup.
    let words = if seconds() { fmt::clock(left) } else { fmt::minutes(left) };
    let paused = if t.state() == State::Paused { "Paused, " } else { "" };
    let name = if t.name.is_empty() { "Timer" } else { &t.name };
    let widest = fmt::clock(t.duration.max(left)).chars().map(|c| if c.is_numeric() { '0' } else { c }).collect();
    Live {
        label: format!("{name}, {paused}{} left", fmt::minutes(left)),
        symbol: "timer",
        words,
        ring: Some(1.0 - t.progress(now)),
        widest,
    }
}

/// A to-do that is nearly due, or has been for less than an hour.
fn reminder(next: &mut Vec<Date>) -> Option<Live> {
    let now = Date::now();
    let lead = prefs::string("live.lead").parse().unwrap_or(30.0) * 60.0;
    let mut soonest: Option<(Date, String)> = None;
    for i in plan::all() {
        let Some(at) = i.live().filter(|d| i.kind == Sort::Todo && d.0 > now.0 - 3600.0) else { continue };
        if at.0 - lead > now.0 {
            next.push(Date(at.0 - lead));
            continue;
        }
        let left = at.since(now);
        next.push(if left > 0.0 { Date(at.0 - ((left / 60.0).ceil() - 1.0) * 60.0) } else { at + 3600.0 });
        if soonest.as_ref().is_none_or(|s| at < s.0) {
            soonest = Some((at, i.title));
        }
    }
    let (at, title) = soonest?;
    let left = at.since(now);
    let words = if left > 0.0 { format!("{} min", (left / 60.0).ceil()) } else { "Now".into() };
    Some(Live {
        label: format!("{title}, {}", if left > 0.0 { format!("in {words}") } else { "now".into() }),
        symbol: if left > 0.0 { "bell.fill" } else { "bell.badge.fill" },
        widest: words.clone(),
        words,
        ring: None,
    })
}

/// A note being remembered that is due to be gone over.
fn word(next: &mut Vec<Date>) -> Option<Live> {
    let now = Date::now();
    let mut due: Option<(Date, String)> = None;
    for i in plan::all().into_iter().filter(|i| i.kind == Sort::Note) {
        let Some(at) = i.live() else { continue };
        if at > now {
            next.push(at);
        } else if due.as_ref().is_none_or(|d| at < d.0) {
            due = Some((at, i.title));
        }
    }
    let title = due?.1;
    let first = title.split([':', '-']).next().unwrap_or(&title).trim();
    let mut words: String = first.chars().take(18).collect();
    if words.len() < first.len() {
        words.push('…');
    }
    Some(Live {
        label: format!("{title}, to go over"),
        symbol: "textformat.abc",
        widest: words.clone(),
        words,
        ring: None,
    })
}

/// What was just copied, for a moment.
fn copied(next: &mut Vec<Date>) -> Option<Live> {
    let (until, title) = COPIED.with_borrow(Clone::clone)?;
    if Date::now() >= until {
        return None;
    }
    next.push(until);
    Some(Live { label: title, symbol: "doc.on.clipboard", words: "Copied".into(), widest: "Copied".into(), ring: None })
}
pub fn just_copied(title: String) {
    if kinds().iter().any(|k| k == "copied") {
        COPIED.set(Some((Date::now() + 3.0, title)));
        changed();
    }
}
/// What Flick is doing, while its pill is in the camera.
fn flicking() -> Option<Live> {
    let s = flick::state();
    if flick::stage() != flick::Stage::On || !s.active() || pill::is_out() {
        return None;
    }
    let waits = !s.access.is_empty();
    let going = s.working() || s.call;
    let label = if waits {
        s.access.clone()
    } else if going {
        format!("Flick: {}", s.phase)
    } else if s.paused {
        "Flick is paused".into()
    } else if s.failed {
        "Flick couldn’t finish".into()
    } else {
        "Flick has finished".into()
    };
    let (words, symbol) = match () {
        () if waits => ("Allow?", "hand.raised.fill"),
        () if s.working() => ("Working", "cursorarrow.rays"),
        () if s.call && s.muted => ("Muted", "mic.slash.fill"),
        () if s.call => ("Listening", "mic.fill"),
        () if s.paused => ("Paused", "pause.fill"),
        () if s.failed => ("Done", "exclamationmark.triangle.fill"),
        () => ("Done", "checkmark"),
    };
    Some(Live { label, symbol, words: words.into(), widest: words.into(), ring: None })
}
fn files() -> Option<Live> {
    let n = tray::files().len();
    let words = if n == 1 { "1 file".into() } else { format!("{n} files") };
    (n > 0).then(|| Live {
        label: format!("{words} in the tray"),
        symbol: "tray.fill",
        widest: words.clone(),
        words,
        ring: None,
    })
}

thread_local! {
    static COPIED: RefCell<Option<(Date, String)>> = RefCell::default();
    static NEXT: RefCell<Option<app::Alarm>> = RefCell::default();
}
/// Something it shows may be different. It is looked at again when the next minute (or second) turns, and never between.
pub fn changed() {
    notch().show_live();
    NEXT.set(look().1.map(|at| app::Alarm::at(Date(at.0.max(Date::now().0 + 0.025)), 0.05, changed)));
}

impl Live {
    fn lead(&self, tall: f64) -> Node {
        let (mark, words) = self.parts(tall);
        row(7.0, vec![over(vec![mark]).w(13.0), words])
    }
    fn parts(&self, tall: f64) -> (Node, Node) {
        let size = if tall < 26.0 { 12.0 } else { 13.0 };
        let face = |w: &str| text(w, size, Weight::Semibold).font(|f| f.design = crate::ui::Design::Rounded).digits();
        let mark = match self.ring {
            Some(part) => Node::new(Kind::Ring(part, ORANGE, 2.0)).size(12.0, 12.0),
            None => icon(self.symbol, size - 1.0, Weight::Semibold),
        };
        let wide = face(&self.widest).measure(f64::INFINITY).width;
        let words = face(&self.words);
        let wide = wide.max(words.measure(f64::INFINITY).width);
        (mark, words.w(wide))
    }
    /// Either side of a camera: the symbol, and the words. How wide each is comes first.
    pub fn wings(&self, tall: f64) -> (f64, f64) {
        let words = self.lead(tall).measure(f64::INFINITY).width - 20.0;
        ((tall + 4.0).round(), (words + 22.0).ceil())
    }
    pub fn around(&self, tall: f64, camera: f64) -> Node {
        let (left, right) = self.wings(tall);
        let (mark, words) = self.parts(tall);
        let in_middle = |n: Node, w: f64| over(vec![n]).size(w, tall);
        row(0.0, vec![in_middle(mark, left), space(camera), in_middle(words, right)])
    }
    /// How wide the island has to be for it.
    pub fn width(&self, tall: f64) -> f64 {
        let edge = (tall * 0.5).round();
        (self.lead(tall).measure(f64::INFINITY).width + 2.0 * edge + 6.0).ceil()
    }
    pub fn node(&self, tall: f64) -> Node {
        self.lead(tall).pads(0.0, 0.0, 0.0, (tall * 0.5).round())
    }
}
