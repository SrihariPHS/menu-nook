//! Timers keep their absolute end, never a countdown, so sleep, quitting and relaunching can't make them drift.

use crate::time::next_clock;
use chrono::{DateTime, Duration, Local, Utc};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ClockTime {
    pub hour: u32,
    pub minute: u32,
}

/// Rounds of focus with breaks between them, carried by one timer that moves itself along.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Study {
    pub focus: f64,
    pub rest: f64,
    pub rounds: u32,
    /// The round you are on, from 1.
    pub round: u32,
    pub resting: bool,
}

impl Study {
    pub fn new(focus: f64, rest: f64, rounds: u32) -> Study {
        Study { focus: focus.max(60.0), rest: rest.max(0.0), rounds: rounds.clamp(1, 12), round: 1, resting: false }
    }
    pub fn next(&self) -> Option<Study> {
        let mut n = *self;
        if self.resting {
            n.resting = false;
            n.round += 1;
            return Some(n);
        }
        if self.round >= self.rounds {
            return None;
        }
        if self.rest > 0.0 { n.resting = true } else { n.round += 1 }
        Some(n)
    }
    pub fn length(&self) -> f64 {
        if self.resting { self.rest } else { self.focus }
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

    /// "25/5x4 chemistry", "45m maths", "50/10 x3", "chemistry". A number on its own is part of the name.
    pub fn parse(raw: &str) -> (Study, String) {
        let mut plan = Study::new(1500.0, 300.0, 4);
        let mut subject = Vec::new();
        let rounds = |p: &mut Study, s: &str| {
            if let Ok(n) = s.parse::<u32>() {
                p.rounds = n.clamp(1, 12);
            }
        };
        for word in raw.split_whitespace() {
            let w = word.to_lowercase().replace('×', "x");
            let (body, times) = match w.rfind('x') {
                Some(i) if i > 0 && w[i + 1..].chars().all(|c| c.is_ascii_digit()) && !w[i + 1..].is_empty() => {
                    (&w[..i], Some(&w[i + 1..]))
                }
                _ => (w.as_str(), None),
            };
            if let Some((f, r)) = body.split_once('/') {
                let r = r.trim_end_matches('m');
                if let (Ok(f), Ok(r)) = (f.parse::<f64>(), r.parse::<f64>()) {
                    plan.focus = (f * 60.0).max(60.0);
                    plan.rest = r * 60.0;
                    if let Some(t) = times {
                        rounds(&mut plan, t);
                    }
                    continue;
                }
            }
            if body.starts_with(|c: char| c.is_ascii_digit()) && body.ends_with(['m', 'h', 'n']) {
                if let Some(crate::time::TimeInput::Duration(len)) = crate::time::TimeInput::parse(body) {
                    plan.focus = len.max(60.0);
                    if let Some(t) = times {
                        rounds(&mut plan, t);
                    }
                    continue;
                }
            }
            if let Some(n) = w.strip_prefix('x') {
                if !n.is_empty() && n.len() <= 2 && n.chars().all(|c| c.is_ascii_digit()) {
                    rounds(&mut plan, n);
                    continue;
                }
            }
            if let Some(n) = w.strip_suffix('x') {
                if !n.is_empty() && n.len() <= 2 && n.chars().all(|c| c.is_ascii_digit()) {
                    rounds(&mut plan, n);
                    continue;
                }
            }
            subject.push(word);
        }
        (plan, subject.join(" "))
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum State {
    Running,
    Paused,
    Finished,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Timer {
    pub id: Uuid,
    #[serde(default)]
    pub name: String,
    /// Full length of the current run.
    pub duration: f64,
    #[serde(default)]
    pub end: Option<DateTime<Utc>>,
    #[serde(default)]
    pub paused_left: Option<f64>,
    #[serde(default)]
    pub repeat_every: Option<f64>,
    #[serde(default)]
    pub daily: Option<ClockTime>,
    #[serde(default)]
    pub finished_at: Option<DateTime<Utc>>,
    #[serde(default)]
    pub study: Option<Study>,
}

fn secs(t: f64) -> Duration {
    Duration::milliseconds((t * 1000.0) as i64)
}

impl Timer {
    pub fn new(name: &str, duration: f64, start: DateTime<Utc>) -> Timer {
        Timer {
            id: Uuid::new_v4(),
            name: name.to_owned(),
            duration,
            end: Some(start + secs(duration)),
            paused_left: None,
            repeat_every: None,
            daily: None,
            finished_at: None,
            study: None,
        }
    }
    pub fn ending_at(name: &str, end: DateTime<Utc>, now: DateTime<Utc>) -> Timer {
        let mut t = Timer::new(name, ((end - now).num_milliseconds() as f64 / 1000.0).max(1.0), now);
        t.end = Some(end);
        t
    }
    pub fn state(&self) -> State {
        if self.end.is_some() {
            State::Running
        } else if self.paused_left.is_some() {
            State::Paused
        } else {
            State::Finished
        }
    }
    pub fn repeats(&self) -> bool {
        self.repeat_every.is_some() || self.daily.is_some()
    }
    pub fn left(&self, now: DateTime<Utc>) -> f64 {
        match self.end {
            Some(e) => ((e - now).num_milliseconds() as f64 / 1000.0).max(0.0),
            None => self.paused_left.unwrap_or(0.0),
        }
    }
    /// 0 at the start, 1 when done.
    pub fn progress(&self, now: DateTime<Utc>) -> f64 {
        if self.duration <= 0.0 {
            return 1.0;
        }
        (1.0 - self.left(now) / self.duration).clamp(0.0, 1.0)
    }
    pub fn pause(&mut self, now: DateTime<Utc>) {
        if let Some(_) = self.end {
            self.paused_left = Some(self.left(now));
            self.end = None;
        }
    }
    pub fn resume(&mut self, now: DateTime<Utc>) {
        if let Some(left) = self.paused_left.take() {
            self.end = Some(now + secs(left));
        }
    }
    pub fn restart(&mut self, now: DateTime<Utc>) {
        self.end = Some(now + secs(self.duration));
        self.paused_left = None;
        self.finished_at = None;
    }
    pub fn extend(&mut self, t: f64, now: DateTime<Utc>) {
        match self.state() {
            State::Running => {
                self.end = self.end.map(|e| e + secs(t));
                self.duration += t;
            }
            State::Paused => {
                self.paused_left = self.paused_left.map(|l| l + t);
                self.duration += t;
            }
            State::Finished => {
                self.duration = t;
                self.restart(now);
            }
        }
    }
    /// Call when the end passes. Returns true if the timer rescheduled itself. Repeats keep their rhythm from the
    /// original fire time and skip runs missed while Nook wasn't running; daily timers keep their wall-clock time.
    pub fn finish(&mut self, now: DateTime<Utc>) -> bool {
        let fired = self.end.unwrap_or(now);
        self.finished_at = Some(fired);
        self.paused_left = None;
        if let Some(every) = self.repeat_every.filter(|e| *e > 0.0) {
            let missed = (((now - fired).num_milliseconds() as f64 / 1000.0) / every).floor().max(0.0);
            self.end = Some(fired + secs((missed + 1.0) * every));
            self.duration = every;
            return true;
        }
        if let Some(d) = self.daily {
            let next = next_clock(d.hour, d.minute, &now.with_timezone(&Local)).with_timezone(&Utc);
            self.end = Some(next);
            self.duration = (next - fired).num_seconds() as f64;
            return true;
        }
        if let Some(next) = self.study.and_then(|s| s.next()) {
            self.study = Some(next);
            self.duration = next.length();
            // Away through all of it: wait at the next part instead of running on without you.
            if (now - fired).num_seconds() > 120 {
                self.end = None;
                self.paused_left = Some(self.duration);
            } else {
                self.end = Some(now + secs(self.duration));
            }
            return true;
        }
        self.end = None;
        false
    }
    /// What it is called on the island: its name, a study label, or nothing.
    pub fn title(&self) -> String {
        match (&self.study, self.name.is_empty()) {
            (Some(s), true) => s.label(),
            (Some(s), false) => format!("{}, {}", self.name, s.label().to_lowercase()),
            (None, _) => self.name.clone(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn study_parse() {
        let (p, s) = Study::parse("25/5x4 chemistry");
        assert_eq!((p.focus, p.rest, p.rounds, s.as_str()), (1500.0, 300.0, 4, "chemistry"));
        let (p, s) = Study::parse("45m maths");
        assert_eq!((p.focus, s.as_str()), (2700.0, "maths"));
        let (p, _) = Study::parse("50/10 x3");
        assert_eq!((p.focus, p.rest, p.rounds), (3000.0, 600.0, 3));
    }
    #[test]
    fn repeats_keep_rhythm() {
        let start = Utc::now();
        let mut t = Timer::new("stretch", 60.0, start);
        t.repeat_every = Some(60.0);
        assert!(t.finish(start + Duration::seconds(185)));
        assert_eq!(t.end, Some(start + Duration::seconds(240)));
    }
    #[test]
    fn pause_resume() {
        let now = Utc::now();
        let mut t = Timer::new("", 100.0, now);
        t.pause(now + Duration::seconds(40));
        assert_eq!(t.state(), State::Paused);
        assert_eq!(t.left(now + Duration::seconds(500)), 60.0);
        t.resume(now + Duration::seconds(500));
        assert_eq!(t.left(now + Duration::seconds(530)), 30.0);
    }
}
