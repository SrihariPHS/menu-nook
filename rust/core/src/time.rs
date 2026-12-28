//! What someone typed into a timer box: a length (`25m`, `1h30`) or a clock time (`3:30pm`).
//!
//! - lengths: number + unit, units descending and combinable (`2h5m10s`); a trailing bare number takes the next
//!   smaller unit (`1h30` = 1h 30m); a lone number means minutes.
//! - clock times: `3pm`, `3:30pm`, `15:30`, `09:30`, or any bare hour after `at `. `h:mm` with hour 1–12 and no
//!   am/pm is ambiguous: the sooner of morning and afternoon wins.
//! - `at `, `in ` and `every ` are accepted in front (`at ` makes it a clock time).

use crate::{Calendar, Date};

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Clock {
    pub hour: i32,
    pub minute: i32,
    pub ambiguous: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum TimeInput {
    /// Seconds.
    Duration(f64),
    Clock(Clock),
}

pub const MAX_DURATION: f64 = 7.0 * 86_400.0;

impl TimeInput {
    pub fn parse(raw: &str) -> Option<TimeInput> {
        let mut s = raw.trim().to_lowercase();
        let mut at = false;
        for prefix in ["at ", "in ", "every "] {
            if let Some(rest) = s.strip_prefix(prefix) {
                at = prefix == "at ";
                s = rest.trim().to_owned();
            }
        }
        if s.is_empty() {
            return None;
        }
        match clock(&s, at) {
            Some(c) => Some(TimeInput::Clock(c)),
            None if at => None,
            None => duration(&s).map(TimeInput::Duration),
        }
    }

    /// `25m tea` → (25m, "tea"); `3:30 pm call mum` → (15:30, "call mum"). Takes the longest leading run of words that
    /// reads as a time; the rest is the name.
    pub fn parse_leading(raw: &str) -> Option<(TimeInput, String)> {
        let words: Vec<&str> = raw.split_whitespace().collect();
        // No time takes more words than this, and a pasted page has thousands.
        (1..=words.len().min(16)).rev().find_map(|k| Some((Self::parse(&words[..k].join(" "))?, words[k..].join(" "))))
    }

    /// The moment this points at, seen from `now`.
    pub fn end(&self, now: Date, cal: &Calendar) -> Date {
        match *self {
            TimeInput::Duration(t) => now + t,
            TimeInput::Clock(c) if c.ambiguous => {
                let (a, b) = (c.hour % 12, c.hour % 12 + 12);
                let (a, b) = (cal.next_clock(now, a, c.minute), cal.next_clock(now, b, c.minute));
                if a < b { a } else { b }
            }
            TimeInput::Clock(c) => cal.next_clock(now, c.hour, c.minute),
        }
    }
}

/// `(\d{1,2})(:\d{2})?\s*(am|pm|a|p)?`, whole.
fn clock(s: &str, force: bool) -> Option<Clock> {
    let digits = s.bytes().take_while(u8::is_ascii_digit).count();
    if !(1..=2).contains(&digits) {
        return None;
    }
    let (hour_text, mut rest) = s.split_at(digits);
    let hour: i32 = hour_text.parse().ok()?;
    let mut minute = None;
    if let Some(r) = rest.strip_prefix(':') {
        let m = r.get(..2).filter(|m| m.bytes().all(|b| b.is_ascii_digit()))?;
        minute = Some(m.parse::<i32>().ok()?);
        rest = &r[2..];
    }
    let meridiem = match rest.trim_start() {
        "" => None,
        "am" | "a" => Some(0),
        "pm" | "p" => Some(12),
        _ => return None,
    };
    // Nothing but spaces after it was already trimmed away.
    if minute.is_none() && meridiem.is_none() && !force {
        return None;
    }
    let minute = minute.unwrap_or(0);
    if minute > 59 {
        return None;
    }
    if let Some(half) = meridiem {
        return (1..=12).contains(&hour).then_some(Clock { hour: hour % 12 + half, minute, ambiguous: false });
    }
    let whole_day = hour == 0 || hour >= 13 || hour_text.starts_with('0');
    (hour <= 23).then_some(Clock { hour, minute, ambiguous: !whole_day })
}

fn unit(name: &str) -> Option<f64> {
    Some(match name {
        "h" | "hr" | "hrs" | "hour" | "hours" => 3600.0,
        "m" | "min" | "mins" | "minute" | "minutes" => 60.0,
        "s" | "sec" | "secs" | "second" | "seconds" => 1.0,
        _ => return None,
    })
}

/// Only figures and one point. Rust would also take "inf" and "1e3".
fn number(s: &str) -> Option<f64> {
    if s.is_empty() || !s.bytes().all(|b| b.is_ascii_digit() || b == b'.') { None } else { s.parse().ok() }
}

fn duration(s: &str) -> Option<f64> {
    let compact: String = s.chars().filter(|c| !c.is_whitespace()).collect();
    if let Some(n) = number(&compact) {
        return valid(n * 60.0);
    }
    let (mut rest, mut total, mut last) = (compact.as_str(), 0.0, None::<f64>);
    while !rest.is_empty() {
        let n = rest.find(|c: char| !c.is_ascii_digit() && c != '.').unwrap_or(rest.len());
        let value = number(&rest[..n])?;
        rest = &rest[n..];
        let n = rest.find(|c: char| !c.is_alphabetic()).unwrap_or(rest.len());
        let size = if n == 0 {
            // `1h30`: a trailing bare number takes the next smaller unit.
            last.filter(|l| rest.is_empty() && *l > 1.0)? / 60.0
        } else {
            unit(&rest[..n])?
        };
        rest = &rest[n..];
        if last.is_some_and(|l| size >= l) {
            return None;
        }
        total += value * size;
        last = Some(size);
    }
    valid(total)
}

fn valid(t: f64) -> Option<f64> {
    (1.0..=MAX_DURATION).contains(&t).then(|| t.round())
}
