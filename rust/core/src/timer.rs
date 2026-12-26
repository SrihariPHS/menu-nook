//! Timers and rounds of study. A timer keeps the moment it ends (or what was left when paused), never a countdown, so
//! sleep, quitting and coming back can't make it drift.

use crate::{Calendar, Date, Uuid, time::TimeInput};
use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct ClockTime {
    pub hour: i32,
    pub minute: i32,
}

/// Rounds of focus with breaks between them, carried by one timer that moves itself along.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct StudyPlan {
    pub focus: f64,
    pub rest: f64,
    pub rounds: i32,
    /// The round you are on, from 1.
    pub round: i32,
    pub resting: bool,
}

impl StudyPlan {
    pub fn new(focus: f64, rest: f64, rounds: i32) -> Self {
        Self { focus: focus.max(60.0), rest: rest.max(0.0), rounds: rounds.clamp(1, 12), round: 1, resting: false }
    }

    /// What follows: a break, the next round, or nothing after the last one.
    pub fn next(&self) -> Option<StudyPlan> {
        if self.resting {
            Some(Self { resting: false, round: self.round + 1, ..*self })
        } else if self.round >= self.rounds {
            None
        } else if self.rest > 0.0 {
            Some(Self { resting: true, ..*self })
        } else {
            Some(Self { round: self.round + 1, ..*self })
        }
    }
    pub fn length(&self) -> f64 {
        if self.resting { self.rest } else { self.focus }
    }
    pub fn total(&self) -> f64 {
        f64::from(self.rounds) * self.focus + f64::from(self.rounds - 1) * self.rest
    }
    pub fn label(&self) -> String {
        if self.resting {
            "Break".into()
        } else if self.rounds == 1 {
            "Studying".into()
        } else {
            format!("Round {} of {}", self.round, self.rounds)
        }
    }

    pub fn parse(raw: &str) -> (StudyPlan, String) {
        Self::parse_from(raw, 1500.0, 300.0, 4)
    }

    /// "25/5x4 chemistry", "45m maths", "50/10 x3", "chemistry". A number on its own is part of the name.
    pub fn parse_from(raw: &str, focus: f64, rest: f64, rounds: i32) -> (StudyPlan, String) {
        let mut plan = StudyPlan::new(focus, rest, rounds);
        let mut subject = Vec::new();
        for word in raw.split_whitespace() {
            let w = word.to_lowercase().replace('×', "x");
            if !plan.take(&w) {
                subject.push(word);
            }
        }
        (plan, subject.join(" "))
    }

    /// One word of it, if it is about the plan.
    fn take(&mut self, w: &str) -> bool {
        let rounds = |s: &str| -> Option<i32> {
            let fits = (1..=2).contains(&s.len()) && s.bytes().all(|b| b.is_ascii_digit());
            fits.then(|| s.parse::<i32>().ok()).flatten().map(|n| n.clamp(1, 12))
        };
        let digits = |s: &str, most: usize| -> Option<f64> {
            let fits = (1..=most).contains(&s.len()) && s.bytes().all(|b| b.is_ascii_digit());
            fits.then(|| s.parse::<f64>().ok()).flatten()
        };
        // 25/5, 25/5m, 25/5x4
        if let Some((a, b)) = w.split_once('/') {
            let (b, x) = b.split_once('x').map_or((b, None), |(b, x)| (b, Some(x)));
            let parts = (digits(a, 3), digits(b.strip_suffix('m').unwrap_or(b), 2), x.map(rounds));
            if let (Some(a), Some(b), x @ (None | Some(Some(_)))) = parts {
                (self.focus, self.rest) = ((a * 60.0).max(60.0), b * 60.0);
                if let Some(Some(n)) = x {
                    self.rounds = n;
                }
                return true;
            }
        }
        // 45m, 1h30m, 45mx3
        if w.starts_with(|c: char| c.is_ascii_digit()) {
            let (len, x) = match w.rsplit_once('x') {
                Some((len, x)) if rounds(x).is_some() => (len, rounds(x)),
                _ => (w, None),
            };
            if len.ends_with(['m', 'h', 'n'])
                && let Some(TimeInput::Duration(t)) = TimeInput::parse(len)
            {
                self.focus = t.max(60.0);
                self.rounds = x.unwrap_or(self.rounds);
                return true;
            }
        }
        if let Some(n) = w.strip_prefix('x').or_else(|| w.strip_suffix('x')).and_then(rounds) {
            self.rounds = n;
            return true;
        }
        false
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct StudyEntry {
    pub at: Date,
    pub subject: String,
    pub seconds: f64,
}

/// What you studied, kept by day.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct StudyLog {
    pub entries: Vec<StudyEntry>,
}

impl StudyLog {
    pub fn add(&mut self, seconds: f64, subject: &str, now: Date) {
        if seconds < 60.0 {
            return;
        }
        self.entries.push(StudyEntry { at: now, subject: subject.into(), seconds });
        self.entries.retain(|e| now.since(e.at) <= 400.0 * 86_400.0);
    }
    /// Seconds per subject on one day, most first.
    pub fn day(&self, day: Date, cal: &Calendar) -> Vec<(String, f64)> {
        let mut out: Vec<(String, f64)> = Vec::new();
        for e in self.entries.iter().filter(|e| cal.same_day(e.at, day)) {
            match out.iter_mut().find(|(s, _)| *s == e.subject) {
                Some(hit) => hit.1 += e.seconds,
                None => out.push((e.subject.clone(), e.seconds)),
            }
        }
        out.sort_by(|a, b| b.1.total_cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
        out
    }
    pub fn total(&self, day: Date, cal: &Calendar) -> f64 {
        self.entries.iter().filter(|e| cal.same_day(e.at, day)).map(|e| e.seconds).sum()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum State {
    Running,
    Paused,
    Finished,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NookTimer {
    pub id: Uuid,
    pub name: String,
    /// The full length of this run; the ring and Restart go by it.
    pub duration: f64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub end_date: Option<Date>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub paused_remaining: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub repeat_every: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub daily: Option<ClockTime>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub finished_at: Option<Date>,
    /// The to-do in Plan this timer is working on, if any.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub link: Option<Uuid>,
    /// A tool that deals with this timer's end itself (`speak` asks a question instead of ringing).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub owner: Option<String>,
    /// Rounds of study: when one ends, this timer becomes the break or the next round.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub study: Option<StudyPlan>,
}

impl NookTimer {
    pub fn new(name: &str, duration: f64, start: Date) -> Self {
        Self {
            id: Uuid::new(),
            name: name.into(),
            duration,
            end_date: Some(start + duration),
            paused_remaining: None,
            repeat_every: None,
            daily: None,
            finished_at: None,
            link: None,
            owner: None,
            study: None,
        }
    }
    /// Aimed at a clock time ("at 3:30pm").
    pub fn ending(name: &str, end: Date, now: Date) -> Self {
        Self { end_date: Some(end), ..Self::new(name, end.since(now).max(1.0), now) }
    }

    pub fn state(&self) -> State {
        match (self.end_date, self.paused_remaining) {
            (Some(_), _) => State::Running,
            (None, Some(_)) => State::Paused,
            (None, None) => State::Finished,
        }
    }
    pub fn repeats(&self) -> bool {
        self.repeat_every.is_some() || self.daily.is_some()
    }
    pub fn remaining(&self, now: Date) -> f64 {
        self.end_date.map_or(self.paused_remaining.unwrap_or(0.0), |e| e.since(now).max(0.0))
    }
    /// 0 at the start, 1 when done.
    pub fn progress(&self, now: Date) -> f64 {
        if self.duration <= 0.0 { 1.0 } else { (1.0 - self.remaining(now) / self.duration).clamp(0.0, 1.0) }
    }

    pub fn pause(&mut self, now: Date) {
        if let Some(end) = self.end_date.take() {
            self.paused_remaining = Some(end.since(now).max(0.0));
        }
    }
    pub fn resume(&mut self, now: Date) {
        if let Some(left) = self.paused_remaining.take() {
            self.end_date = Some(now + left);
        }
    }
    pub fn restart(&mut self, now: Date) {
        self.end_date = Some(now + self.duration);
        self.paused_remaining = None;
        self.finished_at = None;
    }
    pub fn extend(&mut self, by: f64, now: Date) {
        match (&mut self.end_date, &mut self.paused_remaining) {
            (Some(end), _) => {
                *end = *end + by;
                self.duration += by;
            }
            (None, Some(left)) => {
                *left += by;
                self.duration += by;
            }
            (None, None) => {
                self.duration = by;
                self.restart(now);
            }
        }
    }

    /// Call when the end passes. True if it set itself going again. Repeats keep their rhythm from when they first fell
    /// due and skip any missed while the app wasn't running; daily ones keep their time of day through clock changes.
    pub fn finish(&mut self, now: Date, cal: &Calendar) -> bool {
        let fired = self.end_date.unwrap_or(now);
        self.finished_at = Some(fired);
        self.paused_remaining = None;
        // Nothing shorter than a second can be typed; from a damaged file it would ring without end.
        if let Some(every) = self.repeat_every.filter(|e| *e >= 1.0) {
            let missed = (now.since(fired) / every).floor().max(0.0);
            self.end_date = Some(fired + (missed + 1.0) * every);
            self.duration = every;
            return true;
        }
        if let Some(daily) = self.daily {
            // It can be dealt with a moment early, along with another timer. That mustn't make it ring twice.
            let from = if (0.0..1.0).contains(&fired.since(now)) { fired } else { now };
            let next = cal.next_clock(from, daily.hour, daily.minute);
            self.end_date = Some(next);
            self.duration = next.since(fired);
            return true;
        }
        if let Some(next) = self.study.and_then(|s| s.next()) {
            self.study = Some(next);
            self.duration = next.length();
            // Asleep or away through all of it: wait at the next part instead of running on without you.
            if now.since(fired) > 120.0 {
                self.end_date = None;
                self.paused_remaining = Some(self.duration);
            } else {
                self.end_date = Some(now + self.duration);
            }
            return true;
        }
        self.end_date = None;
        false
    }

    /// Focus time so far in the part that is running, for when you stop early.
    pub fn focused(&self, now: Date) -> f64 {
        match self.study {
            Some(s) if !s.resting && self.state() != State::Finished => (self.duration - self.remaining(now)).max(0.0),
            _ => 0.0,
        }
    }
}
