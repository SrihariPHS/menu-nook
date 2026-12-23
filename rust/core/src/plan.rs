//! To-dos and notes, and the line that adds them.

use crate::{
    Calendar, Date, Uuid,
    time::{Clock, TimeInput},
};
use serde::{Deserialize, Deserializer, Serialize};

fn yes_no_default<'de, D: Deserializer<'de>, T: Deserialize<'de> + Default>(d: D) -> Result<T, D::Error> {
    Ok(Option::<T>::deserialize(d)?.unwrap_or_default())
}

/// A field that can't be read is left out instead of losing the whole file.
fn if_readable<'de, D: Deserializer<'de>>(d: D) -> Result<Option<PlanAbout>, D::Error> {
    Ok(serde_json::Value::deserialize(d).ok().and_then(|v| serde_json::from_value(v).ok()))
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct PlanStep {
    pub id: Uuid,
    pub text: String,
    pub done: bool,
}

/// What a to-do is about, so its reminder can take you back there.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct PlanAbout {
    /// What it was called: a page's title, a file's name, someone's name.
    pub title: String,
    /// A web page, a file, or one of Nook's own links. Nothing when only the app is known.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub url: Option<String>,
    /// The app it was in, by bundle id and name.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub bundle: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub app: Option<String>,
}

/// When to be reminded, without typing a time.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RemindWhen {
    Hour,
    Evening,
    Tomorrow,
    Monday,
}

impl RemindWhen {
    pub const ALL: [RemindWhen; 4] = [Self::Hour, Self::Evening, Self::Tomorrow, Self::Monday];

    /// Only the ones that still make sense now.
    pub fn offered(now: Date, cal: &Calendar) -> Vec<RemindWhen> {
        Self::ALL.into_iter().filter(|w| *w != Self::Evening || cal.parts(now).hour < 17).collect()
    }
    pub fn label(self) -> &'static str {
        match self {
            Self::Hour => "In an hour",
            Self::Evening => "This evening",
            Self::Tomorrow => "Tomorrow morning",
            Self::Monday => "Next Monday",
        }
    }
    pub fn date(self, now: Date, cal: &Calendar) -> Date {
        match self {
            Self::Hour => now + 3600.0,
            Self::Evening => cal.at_day(now, 0, 18, 0),
            Self::Tomorrow => cal.at_day(now, 1, 9, 0),
            Self::Monday => cal.at_day(now, i64::from((8 - cal.parts(now).weekday) % 7 + 1), 9, 0),
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Kind {
    #[default]
    Todo,
    Note,
}

/// A to-do or a note. Both can hold free text, steps and a reminder; they differ in how they sort and what finished
/// means (a to-do is ticked off, a note is revised).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", from = "RawItem")]
pub struct PlanItem {
    pub id: Uuid,
    pub kind: Kind,
    pub title: String,
    pub body: String,
    pub steps: Vec<PlanStep>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub remind_at: Option<Date>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub done_at: Option<Date>,
    pub pinned: bool,
    /// Notes only: which of [`REMEMBER_DAYS`] is running; nothing when not remembering.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub remember: Option<usize>,
    /// The `remind_at` that has already been announced, so a reminder comes once.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub notified: Option<Date>,
    pub created: Date,
    pub edited: Date,
    /// The linked one in Apple Reminders, when they are kept together.
    #[serde(rename = "reminderID", skip_serializing_if = "Option::is_none")]
    pub reminder_id: Option<String>,
    /// The linked event in Apple Calendar, when a timed to-do goes on the calendar.
    #[serde(rename = "eventID", skip_serializing_if = "Option::is_none")]
    pub event_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub about: Option<PlanAbout>,
    /// Remind when this app (a bundle id) is next opened or returned to, rather than at a time.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub when_app: Option<String>,
}

/// As it may be in a file from an older Nook, or one written by hand.
#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawItem {
    id: Uuid,
    #[serde(default, deserialize_with = "yes_no_default")]
    kind: Kind,
    #[serde(default, deserialize_with = "yes_no_default")]
    title: String,
    #[serde(default, deserialize_with = "yes_no_default")]
    body: String,
    #[serde(default, deserialize_with = "yes_no_default")]
    steps: Vec<PlanStep>,
    remind_at: Option<Date>,
    done_at: Option<Date>,
    #[serde(default, deserialize_with = "yes_no_default")]
    pinned: bool,
    remember: Option<usize>,
    notified: Option<Date>,
    created: Option<Date>,
    edited: Option<Date>,
    #[serde(rename = "reminderID")]
    reminder_id: Option<String>,
    #[serde(rename = "eventID")]
    event_id: Option<String>,
    #[serde(default, deserialize_with = "if_readable")]
    about: Option<PlanAbout>,
    when_app: Option<String>,
}

impl From<RawItem> for PlanItem {
    fn from(r: RawItem) -> Self {
        let created = r.created.unwrap_or_else(Date::now);
        Self {
            id: r.id,
            kind: r.kind,
            title: r.title,
            body: r.body,
            steps: r.steps,
            remind_at: r.remind_at,
            done_at: r.done_at,
            pinned: r.pinned,
            remember: r.remember,
            notified: r.notified,
            created,
            edited: r.edited.unwrap_or(created),
            reminder_id: r.reminder_id,
            event_id: r.event_id,
            about: r.about,
            when_app: r.when_app,
        }
    }
}

impl PlanItem {
    pub fn new(kind: Kind, title: &str, remind_at: Option<Date>, now: Date) -> Self {
        Self {
            id: Uuid::new(),
            kind,
            title: title.into(),
            body: String::new(),
            steps: vec![],
            remind_at,
            done_at: None,
            pinned: false,
            remember: None,
            notified: None,
            created: now,
            edited: now,
            reminder_id: None,
            event_id: None,
            about: None,
            when_app: None,
        }
    }
    pub fn is_done(&self) -> bool {
        self.done_at.is_some()
    }
    /// The reminder, if it still means something: an open to-do, or a note being remembered.
    pub fn live(&self) -> Option<Date> {
        let open = if self.kind == Kind::Todo { self.done_at.is_none() } else { self.remember.is_some() };
        self.remind_at.filter(|_| open)
    }
    /// Its time has come, whether or not it was announced yet.
    pub fn is_due(&self, now: Date) -> bool {
        self.live().is_some_and(|d| d <= now)
    }
    /// Live and not yet announced.
    pub fn pending(&self) -> Option<Date> {
        self.live().filter(|_| self.notified != self.remind_at)
    }
    pub fn set_remind(&mut self, at: Option<Date>) {
        self.remind_at = at;
        self.notified = None;
    }
    pub fn toggle_done(&mut self, now: Date) {
        self.done_at = if self.done_at.is_none() { Some(now) } else { None };
        self.edited = now;
    }
    pub fn snooze(&mut self, t: f64, now: Date) {
        self.set_remind(Some(now + t));
    }
    /// Notes: start coming back at 1, 3, 7, 14 and 30 days.
    pub fn start_remembering(&mut self, now: Date, cal: &Calendar) {
        self.remember = Some(0);
        self.set_remind(Some(revise_date(REMEMBER_DAYS[0], now, cal)));
    }
    pub fn stop_remembering(&mut self) {
        self.remember = None;
        self.set_remind(None);
    }
    /// Notes: "Revised" moves to the next gap; after the last it stops.
    pub fn revised(&mut self, now: Date, cal: &Calendar) {
        let next = self.remember.map_or(0, |r| r + 1);
        match REMEMBER_DAYS.get(next) {
            Some(days) => {
                self.remember = Some(next);
                self.set_remind(Some(revise_date(*days, now, cal)));
            }
            None => self.stop_remembering(),
        }
    }
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct PlanState {
    #[serde(default, deserialize_with = "yes_no_default")]
    pub items: Vec<PlanItem>,
}

/// Help me remember: days between revisions.
pub const REMEMBER_DAYS: [i64; 5] = [1, 3, 7, 14, 30];

/// Revisions land at 9:00, so a note made late at night doesn't come back at midnight.
pub fn revise_date(days: i64, now: Date, cal: &Calendar) -> Date {
    cal.at_day(now, days, 9, 0)
}

fn soonest(a: &Option<Date>, b: &Option<Date>) -> std::cmp::Ordering {
    a.map_or(f64::INFINITY, |d| d.0).total_cmp(&b.map_or(f64::INFINITY, |d| d.0))
}

/// Timed first (soonest first), then untimed (newest first), then finished ones (today's only, unless `keep_done`).
pub fn todos(items: &[PlanItem], now: Date, keep_done: bool, cal: &Calendar) -> Vec<PlanItem> {
    let of = |f: &dyn Fn(&PlanItem) -> bool| -> Vec<PlanItem> {
        items.iter().filter(|i| i.kind == Kind::Todo && f(i)).cloned().collect()
    };
    let mut timed = of(&|i| !i.is_done() && i.remind_at.is_some());
    timed.sort_by(|a, b| soonest(&a.remind_at, &b.remind_at));
    let mut untimed = of(&|i| !i.is_done() && i.remind_at.is_none());
    untimed.sort_by(|a, b| b.created.0.total_cmp(&a.created.0));
    let mut done = of(&|i| i.done_at.is_some_and(|d| keep_done || cal.same_day(d, now)));
    done.sort_by(|a, b| soonest(&b.done_at, &a.done_at));
    timed.into_iter().chain(untimed).chain(done).collect()
}

/// Pinned first, then the most recently edited.
pub fn notes(items: &[PlanItem]) -> Vec<PlanItem> {
    let mut out: Vec<PlanItem> = items.iter().filter(|i| i.kind == Kind::Note).cloned().collect();
    out.sort_by(|a, b| b.pinned.cmp(&a.pinned).then_with(|| b.edited.0.total_cmp(&a.edited.0)));
    out
}

/// To-dos due by the end of today, plus notes due for revising.
pub fn badge_count(items: &[PlanItem], now: Date, cal: &Calendar) -> usize {
    let end = cal.day_after(now, 1);
    items.iter().filter(|i| i.live().is_some_and(|d| d < end && (i.kind == Kind::Todo || d <= now))).count()
}

/// When to wake next: the earliest reminder not yet announced.
pub fn next_fire(items: &[PlanItem]) -> Option<Date> {
    items.iter().filter_map(PlanItem::pending).min_by(|a, b| a.0.total_cmp(&b.0))
}

/// Finished to-dos from before today, for clearing.
pub fn stale(items: &[PlanItem], now: Date, cal: &Calendar) -> Vec<Uuid> {
    let old = |i: &&PlanItem| i.kind == Kind::Todo && i.done_at.is_some_and(|d| !cal.same_day(d, now));
    items.iter().filter(old).map(|i| i.id).collect()
}

/// To-dos waiting for you to come back to an app. One made in that app a moment ago doesn't count as coming back.
pub fn waiting(items: &[PlanItem], app: &str, now: Date) -> Vec<PlanItem> {
    let is = |i: &&PlanItem| {
        i.kind == Kind::Todo && !i.is_done() && i.when_app.as_deref() == Some(app) && now.since(i.edited) >= 60.0
    };
    items.iter().filter(is).cloned().collect()
}

/// Today in order: what is late or due today, soonest first. Anything without a time is left to To-dos.
pub fn today(items: &[PlanItem], now: Date, cal: &Calendar) -> Vec<PlanItem> {
    let end = cal.day_after(now, 1);
    let mut out: Vec<PlanItem> = items.iter().filter(|i| i.live().is_some_and(|d| d < end)).cloned().collect();
    out.sort_by(|a, b| soonest(&a.remind_at, &b.remind_at));
    out
}

/// By id prefix (4 or more characters), or by title whatever its capitals (exact, then how it starts).
pub fn find<'a>(query: &str, items: &'a [PlanItem]) -> Option<&'a PlanItem> {
    let q = query.trim().to_lowercase();
    if q.is_empty() {
        return None;
    }
    let by_id = || items.iter().find(|i| i.id.to_string().to_lowercase().starts_with(&q));
    let named = |exact: bool| {
        items.iter().find(|i| {
            let t = i.title.to_lowercase();
            if exact { t == q } else { t.starts_with(&q) }
        })
    };
    (q.chars().count() >= 4).then(by_id).flatten().or_else(|| named(true)).or_else(|| named(false))
}

// The add line

/// Pulls a reminder out of a line like `call mum tomorrow 4pm` → ("call mum", tomorrow 16:00).
///
/// Anywhere in the line: `today`, `tonight`, `tomorrow`/`tmrw`, weekdays (`fri`, `on friday`), clock times (`4pm`, `4:30`,
/// `16:00`, or any hour after `at`/`by`), and lengths after `in` with a unit (`in 20m`, `in 2 hours`). A bare number is
/// never a time, so `read 20 pages` stays a title. A day alone means 9:00 (tonight: 20:00); if that has passed, an hour
/// from now.
pub fn parse_line(line: &str, now: Date, cal: &Calendar) -> (String, Option<Date>) {
    let words: Vec<&str> = line.split_whitespace().collect();
    let keys: Vec<String> = words
        .iter()
        .map(|w| w.to_lowercase().trim_matches(|c| [',', '.', ';', '!', '?'].contains(&c)).to_owned())
        .collect();
    for i in 0..keys.len() {
        let Some(m) = match_at(&keys, i) else { continue };
        let Some(date) = resolve(&m, now, cal) else { continue };
        let rest = [&words[..i], &words[m.end..]].concat().join(" ");
        let title = rest.trim_matches(|c| [' ', ',', ';', '-', '–', '—'].contains(&c));
        return (if title.is_empty() { line.trim() } else { title }.to_owned(), Some(date));
    }
    (line.trim().to_owned(), None)
}

#[derive(Clone, Copy, PartialEq)]
enum Day {
    Today,
    Tonight,
    Tomorrow,
    Weekday(i32),
}

#[derive(Clone, Copy, Default)]
struct Match {
    end: usize,
    day: Option<Day>,
    clock: Option<Clock>,
    duration: Option<f64>,
}

fn match_at(w: &[String], i: usize) -> Option<Match> {
    // in 20m, in 2 hours, in 1h30
    if w[i] == "in" {
        return (i + 2..=w.len().min(i + 4)).rev().find_map(|k| {
            let text = w[i + 1..k].join(" ");
            match TimeInput::parse(&text) {
                Some(TimeInput::Duration(t)) if text.contains(char::is_alphabetic) => {
                    Some(Match { end: k, duration: Some(t), ..Match::default() })
                }
                _ => None,
            }
        });
    }
    if let Some((day, j, weak)) = day_at(w, i) {
        let mut m = Match { end: j, day: Some(day), ..Match::default() };
        if let Some((c, k)) = clock_at(w, j) {
            (m.clock, m.end) = (Some(c), k);
        }
        return (!weak || m.clock.is_some()).then_some(m);
    }
    let (c, j) = clock_at(w, i)?;
    let mut m = Match { end: j, clock: Some(c), ..Match::default() };
    if let Some((day, k, _)) = day_at(w, j) {
        (m.day, m.end) = (Some(day), k);
    }
    Some(m)
}

/// The last is true for a weak one: "sat" and "sun" are ordinary words too ("SAT prep", "sun cream"), so on their own
/// they count only with "on" before them or a time after them.
fn day_at(w: &[String], i: usize) -> Option<(Day, usize, bool)> {
    let word = |j: usize| w.get(j).map(String::as_str);
    let j = if matches!(word(i), Some("on" | "this" | "by")) { i + 1 } else { i };
    let day = match word(j)? {
        "today" => Day::Today,
        "tonight" => Day::Tonight,
        "tomorrow" | "tmrw" | "tmr" | "tomorow" => Day::Tomorrow,
        "sun" | "sunday" => Day::Weekday(1),
        "mon" | "monday" => Day::Weekday(2),
        "tue" | "tues" | "tuesday" => Day::Weekday(3),
        "wed" | "weds" | "wednesday" => Day::Weekday(4),
        "thu" | "thur" | "thurs" | "thursday" => Day::Weekday(5),
        "fri" | "friday" => Day::Weekday(6),
        "sat" | "saturday" => Day::Weekday(7),
        _ => return None,
    };
    Some((day, j + 1, j == i && matches!(word(j), Some("sat" | "sun"))))
}

fn clock_at(w: &[String], i: usize) -> Option<(Clock, usize)> {
    let connector = matches!(w.get(i)?.as_str(), "at" | "by" | "@");
    let j = i + usize::from(connector);
    let mut text = w.get(j)?.clone();
    let mut end = j + 1;
    // `4 pm` as two words
    if let Some(half) = w.get(end).filter(|h| ["am", "pm", "a.m.", "p.m.", "a.m", "p.m"].contains(&h.as_str())) {
        text += &half.replace('.', "");
        end += 1;
    }
    if !text.starts_with(char::is_numeric) {
        return None;
    }
    match TimeInput::parse(&if connector { format!("at {text}") } else { text })? {
        TimeInput::Clock(c) => Some((c, end)),
        TimeInput::Duration(_) => None,
    }
}

fn resolve(m: &Match, now: Date, cal: &Calendar) -> Option<Date> {
    if let Some(t) = m.duration {
        return Some(now + t);
    }
    let Some(day) = m.day else { return m.clock.map(|c| TimeInput::Clock(c).end(now, cal)) };
    // An ambiguous hour on a named day: evenings for "tonight", afternoons for 1–6.
    let hour = |c: Clock, evening: bool| {
        let pm = c.ambiguous && c.hour < 12 && (evening || (1..=6).contains(&c.hour));
        if pm { c.hour + 12 } else { c.hour }
    };
    let on = |days: i64| match m.clock {
        Some(c) => cal.at_day(now, days, hour(c, false), c.minute),
        None => cal.at_day(now, days, 9, 0),
    };
    let later = |d: Date| if d > now { d } else { now + 3600.0 };
    match day {
        Day::Today | Day::Tonight => {
            let evening = day == Day::Tonight;
            Some(match m.clock {
                Some(c) if c.ambiguous && !evening => TimeInput::Clock(c).end(now, cal),
                Some(c) => later(cal.at_day(now, 0, hour(c, evening), c.minute)),
                None => later(cal.at_day(now, 0, if evening { 20 } else { 9 }, 0)),
            })
        }
        Day::Tomorrow => Some(on(1)),
        Day::Weekday(wd) => (0..=7).map(on).find(|d| *d > now && cal.parts(*d).weekday == wd),
    }
}
