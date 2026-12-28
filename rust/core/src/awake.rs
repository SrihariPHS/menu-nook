//! Keeping the Mac awake: a session you start (for a while, until a time, or until you stop it) and things that start
//! one on their own (an app running, a schedule, the charger, an external display, a download).

use crate::{
    Calendar, Date,
    drag::{DEAD_ZONE, DragValue},
};
use serde::{Deserialize, Serialize};
use std::collections::BTreeSet;

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct AwakeState {
    /// A session you started by hand, if any.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub manual: Option<Session>,
    /// Apps that keep the Mac awake while they run (bundle ids).
    pub apps: Vec<String>,
    pub schedule: Schedule,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Session {
    pub started: Date,
    /// Nothing: until you stop it.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub until: Option<Date>,
}

impl Session {
    pub fn is_active(&self, now: Date) -> bool {
        self.until.is_none_or(|u| now < u)
    }
}

/// Days and hours the Mac stays awake on its own (a working day, say).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Schedule {
    pub on: bool,
    /// 1 is Sunday, 7 is Saturday.
    pub days: BTreeSet<i32>,
    /// Minutes after midnight. `to` before `from` runs past midnight.
    pub from: i32,
    pub to: i32,
}

impl Default for Schedule {
    fn default() -> Self {
        Self { on: false, days: (2..=6).collect(), from: 9 * 60, to: 17 * 60 }
    }
}

impl Schedule {
    pub fn is_active(&self, now: Date, cal: &Calendar) -> bool {
        if !self.on || self.from == self.to {
            return false;
        }
        let p = cal.parts(now);
        let (minute, today) = (p.hour * 60 + p.minute, p.weekday);
        if self.from < self.to {
            return self.days.contains(&today) && (self.from..self.to).contains(&minute);
        }
        // Overnight: the evening belongs to today, the early hours to yesterday.
        if minute >= self.from {
            return self.days.contains(&today);
        }
        minute < self.to && self.days.contains(&if today == 1 { 7 } else { today - 1 })
    }

    /// When it next starts, ends, or is changed by the clocks going forward or back.
    pub fn next_change(&self, now: Date, cal: &Calendar) -> Option<Date> {
        let day = 0..1440;
        if !self.on || self.from == self.to || !day.contains(&self.from) || !day.contains(&self.to) {
            return None;
        }
        let overnight = self.to < self.from;
        let next = |wd: i32, m: i32| cal.next_weekday(now, wd, m / 60, m % 60);
        let boundary = self
            .days
            .iter()
            .filter(|d| (1..=7).contains(*d))
            .flat_map(|&d| [next(d, self.from), next(if overnight { d % 7 + 1 } else { d }, self.to)])
            .flatten()
            .min_by(|a, b| a.0.total_cmp(&b.0))?;
        // The clock can enter or leave the hours without passing the start or end shown.
        let change = cal
            .next_transition(now)
            .filter(|t| *t < boundary && self.is_active(*t - 1.0, cal) != self.is_active(*t, cal));
        Some(change.unwrap_or(boundary))
    }
}

/// Why the Mac is being kept awake now, strongest first.
#[derive(Clone, Debug, PartialEq)]
pub enum Reason {
    Manual(Option<Date>),
    App(String),
    Schedule,
    Charging,
    Display,
    Download,
}

/// What is going on, and which of those things you chose to count.
#[derive(Clone, Copy, Debug, Default)]
pub struct Around {
    pub charging: bool,
    pub while_charging: bool,
    pub display: bool,
    pub while_display: bool,
    pub downloading: bool,
    pub while_downloading: bool,
}

/// Whether to stop for the battery: on battery and at or under `floor` percent (0 is never).
pub fn battery_too_low(percent: Option<i32>, on_battery: bool, floor: i32) -> bool {
    on_battery && floor > 0 && percent.is_some_and(|p| p <= floor)
}

/// The first reason that applies. `running` gives an app's name while it is open.
pub fn reason(
    state: &AwakeState,
    now: Date,
    running: impl Fn(&str) -> Option<String>,
    around: Around,
    cal: &Calendar,
) -> Option<Reason> {
    if let Some(m) = state.manual.filter(|m| m.is_active(now)) {
        return Some(Reason::Manual(m.until));
    }
    if let Some(name) = state.apps.iter().find_map(|a| running(a)) {
        return Some(Reason::App(name));
    }
    if state.schedule.is_active(now, cal) {
        return Some(Reason::Schedule);
    }
    [
        (around.while_charging && around.charging, Reason::Charging),
        (around.while_display && around.display, Reason::Display),
        (around.while_downloading && around.downloading, Reason::Download),
    ]
    .into_iter()
    .find_map(|(on, r)| on.then_some(r))
}

/// A file that's still arriving, by the names browsers and tools give them.
pub fn is_partial_download(name: &str) -> bool {
    let n = name.to_lowercase();
    [".download", ".crdownload", ".part", ".partial", ".opdownload"].iter().any(|e| n.ends_with(e))
}

/// Short words for a tile: "∞", "45m", "2h", "→17:30".
pub fn badge(until: Option<Date>, now: Date, cal: &Calendar) -> String {
    let Some(until) = until else { return "∞".into() };
    let left = until.since(now);
    if left <= 0.0 {
        String::new()
    } else if left < 3600.0 {
        format!("{}m", ((left / 60.0).ceil() as i64).max(1))
    } else if left < 6.0 * 3600.0 {
        format!("{}h", (left / 3600.0).round() as i64)
    } else {
        let p = cal.parts(until);
        format!("→{:02}:{:02}", p.hour, p.minute)
    }
}

/// Pulling down from the Awake tile: short lengths near it, longer ones further down, and "until I stop it" at the end.
pub const PULL: [f64; 20] = [
    300.0,
    600.0,
    900.0,
    1200.0,
    1800.0,
    2700.0,
    3600.0,
    5400.0,
    7200.0,
    9000.0,
    10_800.0,
    14_400.0,
    18_000.0,
    21_600.0,
    28_800.0,
    36_000.0,
    43_200.0,
    57_600.0,
    86_400.0,
    f64::INFINITY,
];

pub fn pull(dy: f64, per_step: f64) -> Option<DragValue> {
    if dy < DEAD_ZONE {
        return None;
    }
    let step = (((dy - DEAD_ZONE) / per_step.max(1.0)) as usize).min(PULL.len() - 1);
    let seconds = PULL[step];
    let major = [1800.0, 3600.0, 7200.0, 14_400.0, 28_800.0, 86_400.0, f64::INFINITY].contains(&seconds);
    Some(DragValue { seconds, step, major })
}

pub fn pull_label(seconds: f64) -> String {
    let h = seconds / 3600.0;
    if seconds.is_infinite() {
        "∞".into()
    } else if seconds < 3600.0 {
        format!("{} min", (seconds / 60.0) as i64)
    } else if h == h.round() {
        format!("{h:.0} h")
    } else {
        format!("{h:.1} h")
    }
}
