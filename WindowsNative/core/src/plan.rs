//! To-dos and notes, and the add line that pulls a reminder out of `call mum tomorrow 4pm`. A port of Plan.swift.

use crate::time::{at_day, TimeInput};
use chrono::{DateTime, Datelike, Duration, Local, TimeZone, Utc};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "lowercase")]
pub enum Kind {
    #[default]
    Todo,
    Note,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Item {
    pub id: Uuid,
    #[serde(default)]
    pub kind: Kind,
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub body: String,
    #[serde(default, rename = "remindAt")]
    pub remind_at: Option<DateTime<Utc>>,
    #[serde(default, rename = "doneAt")]
    pub done_at: Option<DateTime<Utc>>,
    #[serde(default)]
    pub pinned: bool,
    /// Notes only: index into `REMEMBER_DAYS` of the gap now running.
    #[serde(default)]
    pub remember: Option<usize>,
    /// The `remind_at` already announced, so a reminder fires once.
    #[serde(default)]
    pub notified: Option<DateTime<Utc>>,
    pub created: DateTime<Utc>,
    pub edited: DateTime<Utc>,
}

pub const REMEMBER_DAYS: [i64; 5] = [1, 3, 7, 14, 30];

impl Item {
    pub fn new(kind: Kind, title: &str, remind_at: Option<DateTime<Utc>>, now: DateTime<Utc>) -> Item {
        Item {
            id: Uuid::new_v4(),
            kind,
            title: title.to_owned(),
            body: String::new(),
            remind_at,
            done_at: None,
            pinned: false,
            remember: None,
            notified: None,
            created: now,
            edited: now,
        }
    }
    pub fn is_done(&self) -> bool {
        self.done_at.is_some()
    }
    /// A reminder that still means something: an open to-do, or a note being remembered.
    pub fn reminder_live(&self) -> bool {
        self.remind_at.is_some() && if self.kind == Kind::Todo { self.done_at.is_none() } else { self.remember.is_some() }
    }
    pub fn is_due(&self, now: DateTime<Utc>) -> bool {
        self.reminder_live() && self.remind_at.unwrap() <= now
    }
    /// Live and not yet announced.
    pub fn pending(&self) -> bool {
        self.reminder_live() && self.notified != self.remind_at
    }
    pub fn set_remind(&mut self, at: Option<DateTime<Utc>>) {
        self.remind_at = at;
        self.notified = None;
    }
    pub fn toggle_done(&mut self, now: DateTime<Utc>) {
        self.done_at = if self.done_at.is_none() { Some(now) } else { None };
        self.edited = now;
    }
    pub fn snooze(&mut self, seconds: i64, now: DateTime<Utc>) {
        self.set_remind(Some(now + Duration::seconds(seconds)));
    }
    pub fn start_remembering(&mut self, now: DateTime<Local>) {
        self.remember = Some(0);
        self.set_remind(Some(revise_date(REMEMBER_DAYS[0], &now)));
    }
    pub fn stop_remembering(&mut self) {
        self.remember = None;
        self.set_remind(None);
    }
    /// Notes: "Revised" moves to the next gap; after the last one it stops.
    pub fn revised(&mut self, now: DateTime<Local>) {
        let next = self.remember.map_or(0, |r| r + 1);
        if next >= REMEMBER_DAYS.len() {
            return self.stop_remembering();
        }
        self.remember = Some(next);
        self.set_remind(Some(revise_date(REMEMBER_DAYS[next], &now)));
    }
}

/// Revisions land at 9:00, so a note made late at night doesn't come back at midnight.
pub fn revise_date<Tz: TimeZone>(days: i64, now: &DateTime<Tz>) -> DateTime<Utc> {
    at_day(now, days, 9, 0).with_timezone(&Utc)
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct PlanState {
    #[serde(default)]
    pub items: Vec<Item>,
}

fn same_day<Tz: TimeZone>(a: DateTime<Utc>, now: &DateTime<Tz>) -> bool {
    a.with_timezone(&now.timezone()).date_naive() == now.date_naive()
}

/// Timed first (soonest first), then untimed (newest first), then finished ones (today's only, unless `keep_done`).
pub fn todos<Tz: TimeZone>(items: &[Item], now: &DateTime<Tz>, keep_done: bool) -> Vec<Item> {
    let todo: Vec<&Item> = items.iter().filter(|i| i.kind == Kind::Todo).collect();
    let mut timed: Vec<Item> = todo.iter().filter(|i| !i.is_done() && i.remind_at.is_some()).map(|i| (*i).clone()).collect();
    timed.sort_by_key(|i| i.remind_at);
    let mut untimed: Vec<Item> = todo.iter().filter(|i| !i.is_done() && i.remind_at.is_none()).map(|i| (*i).clone()).collect();
    untimed.sort_by(|a, b| b.created.cmp(&a.created));
    let mut done: Vec<Item> =
        todo.iter().filter(|i| i.is_done() && (keep_done || same_day(i.done_at.unwrap(), now))).map(|i| (*i).clone()).collect();
    done.sort_by(|a, b| b.done_at.cmp(&a.done_at));
    timed.into_iter().chain(untimed).chain(done).collect()
}

/// Pinned first, then most recently edited.
pub fn notes(items: &[Item]) -> Vec<Item> {
    let mut n: Vec<Item> = items.iter().filter(|i| i.kind == Kind::Note).cloned().collect();
    n.sort_by(|a, b| b.pinned.cmp(&a.pinned).then(b.edited.cmp(&a.edited)));
    n
}

/// To-dos due by the end of today, plus notes due for revising.
pub fn badge_count<Tz: TimeZone>(items: &[Item], now: &DateTime<Tz>) -> usize {
    let end = at_day(now, 1, 0, 0).with_timezone(&Utc);
    let n = now.with_timezone(&Utc);
    items
        .iter()
        .filter(|i| i.reminder_live() && i.remind_at.unwrap() < end && (i.kind == Kind::Todo || i.remind_at.unwrap() <= n))
        .count()
}

/// When to next wake: the earliest unannounced reminder.
pub fn next_fire(items: &[Item]) -> Option<DateTime<Utc>> {
    items.iter().filter(|i| i.pending()).filter_map(|i| i.remind_at).min()
}

/// Late or due today, soonest first.
pub fn today<Tz: TimeZone>(items: &[Item], now: &DateTime<Tz>) -> Vec<Item> {
    let end = at_day(now, 1, 0, 0).with_timezone(&Utc);
    let mut out: Vec<Item> = items
        .iter()
        .filter(|i| i.remind_at.is_some_and(|r| r < end) && if i.kind == Kind::Todo { !i.is_done() } else { i.remember.is_some() })
        .cloned()
        .collect();
    out.sort_by_key(|i| i.remind_at);
    out
}

/// By id prefix (4+ characters) or case-insensitive title (exact, then prefix).
pub fn find<'a>(query: &str, items: &'a [Item]) -> Option<&'a Item> {
    let q = query.trim().to_lowercase();
    if q.is_empty() {
        return None;
    }
    if q.len() >= 4 {
        if let Some(hit) = items.iter().find(|i| i.id.to_string().starts_with(&q)) {
            return Some(hit);
        }
    }
    items.iter().find(|i| i.title.to_lowercase() == q).or_else(|| items.iter().find(|i| i.title.to_lowercase().starts_with(&q)))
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
    pub fn offered<Tz: TimeZone>(now: &DateTime<Tz>) -> Vec<RemindWhen> {
        use chrono::Timelike;
        let late = now.hour() >= 17;
        [RemindWhen::Hour, RemindWhen::Evening, RemindWhen::Tomorrow, RemindWhen::Monday]
            .into_iter()
            .filter(|w| *w != RemindWhen::Evening || !late)
            .collect()
    }
    pub fn label(self) -> &'static str {
        match self {
            RemindWhen::Hour => "In an hour",
            RemindWhen::Evening => "This evening",
            RemindWhen::Tomorrow => "Tomorrow morning",
            RemindWhen::Monday => "Next Monday",
        }
    }
    pub fn date<Tz: TimeZone>(self, now: &DateTime<Tz>) -> DateTime<Utc> {
        match self {
            RemindWhen::Hour => (now.clone() + Duration::hours(1)).with_timezone(&Utc),
            RemindWhen::Evening => at_day(now, 0, 18, 0).with_timezone(&Utc),
            RemindWhen::Tomorrow => at_day(now, 1, 9, 0).with_timezone(&Utc),
            RemindWhen::Monday => {
                let wd = now.weekday().number_from_sunday() as i64; // Sunday = 1
                let days = (9 - wd - 1) % 7 + 1;
                at_day(now, days, 9, 0).with_timezone(&Utc)
            }
        }
    }
}

// MARK: - The add line

#[derive(Clone, Copy, Debug, PartialEq)]
enum Day {
    Today,
    Tonight,
    Tomorrow,
    /// Sunday = 1 … Saturday = 7.
    Weekday(u32),
}

#[derive(Clone, Copy, Debug, PartialEq)]
struct Clock {
    hour: u32,
    minute: u32,
    ambiguous: bool,
}

#[derive(Clone, Copy, Debug)]
struct Match {
    end: usize,
    day: Option<Day>,
    clock: Option<Clock>,
    duration: Option<f64>,
}

/// `call mum tomorrow 4pm` → ("call mum", tomorrow 16:00). Recognised anywhere in the line: `today`, `tonight`,
/// `tomorrow`/`tmrw`, weekdays (`fri`, `on friday`), clock times (`4pm`, `4:30`, `16:00`, or any hour after
/// `at`/`by`), and durations after `in` with a unit. A bare number is never a time, so `read 20 pages` stays a
/// title. A day alone means 9:00 (tonight: 20:00); if that has passed, an hour from now.
pub fn parse_line<Tz: TimeZone>(line: &str, now: &DateTime<Tz>) -> (String, Option<DateTime<Utc>>) {
    let words: Vec<&str> = line.split_whitespace().collect();
    let keys: Vec<String> =
        words.iter().map(|w| w.to_lowercase().trim_matches(|c| ",.;!?".contains(c)).to_owned()).collect();
    for i in 0..keys.len() {
        let Some(m) = matched(&keys, i) else { continue };
        let Some(date) = resolve(&m, now) else { continue };
        let mut rest = words.clone();
        rest.drain(i..m.end);
        let title = rest.join(" ");
        let title = title.trim_matches(|c| " ,;-–—".contains(c));
        return (if title.is_empty() { line.trim().to_owned() } else { title.to_owned() }, Some(date));
    }
    (line.trim().to_owned(), None)
}

fn matched(w: &[String], i: usize) -> Option<Match> {
    if w[i] == "in" {
        let top = w.len().min(i + 4);
        for k in (i + 2..=top).rev() {
            let text = w[i + 1..k].join(" ");
            if text.chars().any(char::is_alphabetic) {
                if let Some(TimeInput::Duration(t)) = TimeInput::parse(&text) {
                    return Some(Match { end: k, day: None, clock: None, duration: Some(t) });
                }
            }
        }
        return None;
    }
    if let Some((d, j, weak)) = day(w, i) {
        let mut m = Match { end: j, day: Some(d), clock: None, duration: None };
        if let Some((c, k)) = clock(w, j) {
            m.clock = Some(c);
            m.end = k;
        }
        return if weak && m.clock.is_none() { None } else { Some(m) };
    }
    if let Some((c, j)) = clock(w, i) {
        let mut m = Match { end: j, day: None, clock: Some(c), duration: None };
        if let Some((d, k, _)) = day(w, j) {
            m.day = Some(d);
            m.end = k;
        }
        return Some(m);
    }
    None
}

fn weekday(w: &str) -> Option<u32> {
    Some(match w {
        "sun" | "sunday" => 1,
        "mon" | "monday" => 2,
        "tue" | "tues" | "tuesday" => 3,
        "wed" | "weds" | "wednesday" => 4,
        "thu" | "thur" | "thurs" | "thursday" => 5,
        "fri" | "friday" => 6,
        "sat" | "saturday" => 7,
        _ => return None,
    })
}

/// `weak`: "sat" and "sun" are ordinary words too, so alone they count only with "on" before or a time after.
fn day(w: &[String], i: usize) -> Option<(Day, usize, bool)> {
    let mut j = i;
    if j < w.len() && ["on", "this", "by"].contains(&w[j].as_str()) {
        j += 1;
    }
    if j >= w.len() {
        return None;
    }
    match w[j].as_str() {
        "today" => Some((Day::Today, j + 1, false)),
        "tonight" => Some((Day::Tonight, j + 1, false)),
        "tomorrow" | "tmrw" | "tmr" | "tomorow" => Some((Day::Tomorrow, j + 1, false)),
        other => {
            let d = weekday(other)?;
            Some((Day::Weekday(d), j + 1, j == i && (other == "sat" || other == "sun")))
        }
    }
}

fn clock(w: &[String], i: usize) -> Option<(Clock, usize)> {
    let mut j = i;
    let connector = j < w.len() && ["at", "by", "@"].contains(&w[j].as_str());
    if connector {
        j += 1;
    }
    if j >= w.len() {
        return None;
    }
    let mut text = w[j].clone();
    let mut end = j + 1;
    if end < w.len() && ["am", "pm", "a.m.", "p.m."].contains(&w[end].as_str()) {
        text += &w[end].replace('.', "");
        end += 1;
    }
    if !text.starts_with(|c: char| c.is_ascii_digit()) {
        return None;
    }
    match TimeInput::parse(&format!("{}{}", if connector { "at " } else { "" }, text))? {
        TimeInput::Clock { hour, minute, ambiguous } => Some((Clock { hour, minute, ambiguous }, end)),
        _ => None,
    }
}

fn resolve<Tz: TimeZone>(m: &Match, now: &DateTime<Tz>) -> Option<DateTime<Utc>> {
    let utc = |d: DateTime<Tz>| d.with_timezone(&Utc);
    if let Some(t) = m.duration {
        return Some(utc(now.clone() + Duration::seconds(t as i64)));
    }
    let fallback = utc(now.clone() + Duration::hours(1));
    let Some(day) = m.day else {
        let c = m.clock?;
        return Some(utc(TimeInput::Clock { hour: c.hour, minute: c.minute, ambiguous: c.ambiguous }.end(now)));
    };
    // An ambiguous hour on a named day: evenings for "tonight", afternoons for 1–6.
    let hour = |c: Clock, evening: bool| {
        if !c.ambiguous || c.hour >= 12 {
            c.hour
        } else if evening || (1..=6).contains(&c.hour) {
            c.hour + 12
        } else {
            c.hour
        }
    };
    match day {
        Day::Today | Day::Tonight => {
            let evening = day == Day::Tonight;
            if let Some(c) = m.clock {
                if c.ambiguous && !evening {
                    return Some(utc(TimeInput::Clock { hour: c.hour, minute: c.minute, ambiguous: true }.end(now)));
                }
                let d = at_day(now, 0, hour(c, evening), c.minute);
                return Some(if d > *now { utc(d) } else { fallback });
            }
            let d = at_day(now, 0, if evening { 20 } else { 9 }, 0);
            Some(if d > *now { utc(d) } else { fallback })
        }
        Day::Tomorrow => Some(utc(match m.clock {
            Some(c) => at_day(now, 1, hour(c, false), c.minute),
            None => at_day(now, 1, 9, 0),
        })),
        Day::Weekday(wd) => {
            for offset in 0..=7 {
                let date = at_day(now, offset, 12, 0);
                if date.weekday().number_from_sunday() != wd {
                    continue;
                }
                let d = match m.clock {
                    Some(c) => at_day(now, offset, hour(c, false), c.minute),
                    None => at_day(now, offset, 9, 0),
                };
                if d > *now {
                    return Some(utc(d));
                }
            }
            None
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::FixedOffset;
    fn now() -> DateTime<FixedOffset> {
        // Monday 21 December 2026, 10:00.
        FixedOffset::east_opt(11 * 3600).unwrap().with_ymd_and_hms(2026, 12, 21, 10, 0, 0).unwrap()
    }
    fn local(d: DateTime<Utc>) -> String {
        d.with_timezone(&now().timezone()).format("%a %H:%M").to_string()
    }
    #[test]
    fn add_line() {
        let (t, at) = parse_line("call mum tomorrow 4pm", &now());
        assert_eq!((t.as_str(), local(at.unwrap()).as_str()), ("call mum", "Tue 16:00"));
        let (t, at) = parse_line("read 20 pages", &now());
        assert_eq!((t.as_str(), at), ("read 20 pages", None));
        let (t, at) = parse_line("dentist on fri at 3", &now());
        assert_eq!((t.as_str(), local(at.unwrap()).as_str()), ("dentist", "Fri 15:00"));
        let (_, at) = parse_line("stretch in 20m", &now());
        assert_eq!(local(at.unwrap()), "Mon 10:20");
        let (t, at) = parse_line("sun cream", &now());
        assert_eq!((t.as_str(), at), ("sun cream", None));
        let (_, at) = parse_line("bins tonight", &now());
        assert_eq!(local(at.unwrap()), "Mon 20:00");
    }
    #[test]
    fn order() {
        let n = now().with_timezone(&Utc);
        let mut a = Item::new(Kind::Todo, "a", None, n);
        let b = Item::new(Kind::Todo, "b", Some(n + Duration::hours(2)), n);
        a.toggle_done(n);
        let c = Item::new(Kind::Todo, "c", None, n + Duration::seconds(1));
        let list = todos(&[a, b, c], &now(), false);
        let titles: Vec<&str> = list.iter().map(|i| i.title.as_str()).collect();
        assert_eq!(titles, ["b", "c", "a"]);
    }
}
