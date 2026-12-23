//! The one thing worth showing while the notch is closed.

use crate::{
    app,
    notch::notch,
    prefs,
    tools::timer,
    ui::{Kind, Node, ORANGE, Weight, icon, over, row, text},
};
use nook_core::{
    Date, Uuid, arrange, fmt,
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
    let t = timer_shown()?;
    let left = t.remaining(Date::now());
    // Minutes, unless seconds were chosen: each change is a wakeup.
    let words = if seconds() { fmt::clock(left) } else { fmt::minutes(left) };
    let paused = if t.state() == State::Paused { "Paused, " } else { "" };
    let name = if t.name.is_empty() { "Timer" } else { &t.name };
    let widest = fmt::clock(t.duration.max(left)).chars().map(|c| if c.is_numeric() { '0' } else { c }).collect();
    Some(Live {
        label: format!("{name}, {paused}{} left", fmt::minutes(left)),
        symbol: "timer",
        words,
        ring: Some(1.0 - t.progress(Date::now())),
        widest,
    })
}

thread_local! {
    static NEXT: RefCell<Option<app::Alarm>> = RefCell::default();
}
/// Something it shows may be different. It is looked at again when the next minute (or second) turns, and never between.
pub fn changed() {
    notch().show_live();
    let next = timer_shown().filter(|t| t.state() == State::Running).map(|t| {
        let left = t.remaining(Date::now());
        let every = if seconds() { 1.0 } else { 60.0 };
        let words = left - ((left / every).ceil() - 1.0) * every;
        words.min((t.duration / 120.0).max(1.0)).max(0.025)
    });
    NEXT.set(next.map(|wait| app::Alarm::at(Date::now() + wait, 0.05, changed)));
}

impl Live {
    fn lead(&self, tall: f64) -> Node {
        let size = if tall < 26.0 { 12.0 } else { 13.0 };
        let face = |w: &str| text(w, size, Weight::Semibold).font(|f| f.design = crate::ui::Design::Rounded).digits();
        let mark = match self.ring {
            Some(part) => Node::new(Kind::Ring(part, ORANGE, 2.0)).size(12.0, 12.0),
            None => icon(self.symbol, size - 1.0, Weight::Semibold),
        };
        let wide = face(&self.widest).measure(f64::INFINITY).width;
        let words = face(&self.words);
        let wide = wide.max(words.measure(f64::INFINITY).width);
        row(7.0, vec![over(vec![mark]).w(13.0), words.w(wide)])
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
