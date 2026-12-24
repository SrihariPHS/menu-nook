//! What someone typed for a time: a length (`25m`, `1h30`) or a clock time (`3:30pm`). A port of `TimeInput`.
//!
//! - durations: number + unit, units descending and combinable (`2h5m10s`); a trailing bare number takes the
//!   next smaller unit (`1h30` = 1h 30m); a lone number means minutes.
//! - clock times: `3pm`, `3:30pm`, `15:30`, `09:30`, or any bare hour after `at `. `h:mm` with hour 1–12 and
//!   no am/pm is ambiguous: the sooner of morning and afternoon wins.
//! - prefixes `at `, `in `, `every ` are accepted (`at ` forces a clock time).

use chrono::{DateTime, Duration, NaiveTime, TimeZone};

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum TimeInput {
    /// Seconds.
    Duration(f64),
    Clock { hour: u32, minute: u32, ambiguous: bool },
}

pub const MAX_DURATION: f64 = 7.0 * 86_400.0;

/// The local wall-clock time `hour:minute` on the day `days` after `now`'s day.
pub fn at_day<Tz: TimeZone>(now: &DateTime<Tz>, days: i64, hour: u32, minute: u32) -> DateTime<Tz> {
    let day = now.date_naive() + Duration::days(days);
    let naive = day.and_time(NaiveTime::from_hms_opt(hour, minute, 0).unwrap());
    let tz = now.timezone();
    tz.from_local_datetime(&naive)
        .earliest()
        // A time skipped by a clock change: an hour later is the same moment people mean.
        .unwrap_or_else(|| tz.from_local_datetime(&(naive + Duration::hours(1))).earliest().unwrap())
}

/// The next `hour:minute` after `now`.
pub fn next_clock<Tz: TimeZone>(hour: u32, minute: u32, now: &DateTime<Tz>) -> DateTime<Tz> {
    let today = at_day(now, 0, hour, minute);
    if today > *now { today } else { at_day(now, 1, hour, minute) }
}

impl TimeInput {
    pub fn parse(raw: &str) -> Option<TimeInput> {
        let mut s = raw.trim().to_lowercase();
        let mut force = false;
        for prefix in ["at ", "in ", "every "] {
            if let Some(rest) = s.strip_prefix(prefix) {
                force = prefix == "at ";
                s = rest.trim().to_owned();
            }
        }
        if s.is_empty() {
            return None;
        }
        if let Some(c) = parse_clock(&s, force) {
            return Some(c);
        }
        if force {
            return None;
        }
        parse_duration(&s).map(TimeInput::Duration)
    }

    /// `25m tea` → (25m, "tea"); `3:30 pm call mum` → (15:30, "call mum"). The longest leading run of words
    /// that parses as a time; the rest is the name.
    pub fn parse_leading(raw: &str) -> Option<(TimeInput, String)> {
        let words: Vec<&str> = raw.split_whitespace().collect();
        for k in (1..=words.len()).rev() {
            if let Some(t) = TimeInput::parse(&words[..k].join(" ")) {
                return Some((t, words[k..].join(" ")));
            }
        }
        None
    }

    /// The moment this points at, seen from `now`.
    pub fn end<Tz: TimeZone>(&self, now: &DateTime<Tz>) -> DateTime<Tz> {
        match *self {
            TimeInput::Duration(t) => now.clone() + Duration::milliseconds((t * 1000.0) as i64),
            TimeInput::Clock { hour, minute, ambiguous } => {
                if ambiguous {
                    let a = next_clock(hour % 12, minute, now);
                    let b = next_clock(hour % 12 + 12, minute, now);
                    if a < b { a } else { b }
                } else {
                    next_clock(hour, minute, now)
                }
            }
        }
    }
}

fn parse_clock(s: &str, force: bool) -> Option<TimeInput> {
    // (\d{1,2})(?::(\d{2}))?\s*(am|pm|a|p)?
    let b = s.as_bytes();
    let mut i = 0;
    while i < b.len() && i < 2 && b[i].is_ascii_digit() {
        i += 1;
    }
    if i == 0 || (i < b.len() && b[i].is_ascii_digit()) {
        return None;
    }
    let hour_text = &s[..i];
    let hour: u32 = hour_text.parse().ok()?;
    let mut minute: Option<u32> = None;
    if i < b.len() && b[i] == b':' {
        let m = s.get(i + 1..i + 3)?;
        if !m.bytes().all(|c| c.is_ascii_digit()) {
            return None;
        }
        minute = Some(m.parse().ok()?);
        i += 3;
    }
    let rest = s[i..].trim_start();
    let meridiem = match rest {
        "" => None,
        "am" | "a" => Some(false),
        "pm" | "p" => Some(true),
        _ => return None,
    };
    if minute.is_none() && meridiem.is_none() && !force {
        return None;
    }
    let minute = minute.unwrap_or(0);
    if minute > 59 {
        return None;
    }
    if let Some(pm) = meridiem {
        if !(1..=12).contains(&hour) {
            return None;
        }
        return Some(TimeInput::Clock { hour: hour % 12 + if pm { 12 } else { 0 }, minute, ambiguous: false });
    }
    if hour > 23 {
        return None;
    }
    let explicit = hour == 0 || hour >= 13 || hour_text.starts_with('0');
    Some(TimeInput::Clock { hour, minute, ambiguous: !explicit })
}

fn unit(name: &str) -> Option<f64> {
    Some(match name {
        "h" | "hr" | "hrs" | "hour" | "hours" => 3600.0,
        "m" | "min" | "mins" | "minute" | "minutes" => 60.0,
        "s" | "sec" | "secs" | "second" | "seconds" => 1.0,
        _ => return None,
    })
}

fn parse_duration(s: &str) -> Option<f64> {
    let compact: String = s.chars().filter(|c| !c.is_whitespace()).collect();
    if let Ok(n) = compact.parse::<f64>() {
        return valid(n * 60.0);
    }
    let c: Vec<char> = compact.chars().collect();
    let (mut total, mut last, mut i) = (0.0, None::<f64>, 0);
    while i < c.len() {
        let start = i;
        while i < c.len() && (c[i].is_ascii_digit() || c[i] == '.') {
            i += 1;
        }
        if start == i {
            return None;
        }
        let n: f64 = c[start..i].iter().collect::<String>().parse().ok()?;
        let ustart = i;
        while i < c.len() && c[i].is_alphabetic() {
            i += 1;
        }
        let u = if ustart == i {
            // `1h30`: a trailing bare number takes the next smaller unit.
            match last {
                Some(l) if i == c.len() && l > 1.0 => l / 60.0,
                _ => return None,
            }
        } else {
            unit(&c[ustart..i].iter().collect::<String>())?
        };
        if let Some(l) = last {
            if u >= l {
                return None;
            }
        }
        total += n * u;
        last = Some(u);
    }
    valid(total)
}

fn valid(t: f64) -> Option<f64> {
    (1.0..=MAX_DURATION).contains(&t).then(|| t.round())
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::{FixedOffset, TimeZone};
    fn d(s: &str) -> Option<f64> {
        match TimeInput::parse(s) {
            Some(TimeInput::Duration(t)) => Some(t),
            _ => None,
        }
    }
    #[test]
    fn lengths() {
        assert_eq!(d("25m"), Some(1500.0));
        assert_eq!(d("1h30"), Some(5400.0));
        assert_eq!(d("2h5m10s"), Some(7510.0));
        assert_eq!(d("90s"), Some(90.0));
        assert_eq!(d("5"), Some(300.0));
        assert_eq!(d("in 20 minutes"), Some(1200.0));
        assert_eq!(d("1 h 30 m"), Some(5400.0));
        assert_eq!(d("30m1h"), None);
        assert_eq!(d("0s"), None);
        assert_eq!(d("tea"), None);
    }
    #[test]
    fn clocks() {
        assert_eq!(TimeInput::parse("3pm"), Some(TimeInput::Clock { hour: 15, minute: 0, ambiguous: false }));
        assert_eq!(TimeInput::parse("3:30 pm"), Some(TimeInput::Clock { hour: 15, minute: 30, ambiguous: false }));
        assert_eq!(TimeInput::parse("15:30"), Some(TimeInput::Clock { hour: 15, minute: 30, ambiguous: false }));
        assert_eq!(TimeInput::parse("3:30"), Some(TimeInput::Clock { hour: 3, minute: 30, ambiguous: true }));
        assert_eq!(TimeInput::parse("at 9"), Some(TimeInput::Clock { hour: 9, minute: 0, ambiguous: true }));
        assert_eq!(TimeInput::parse("13pm"), None);
        let now = FixedOffset::east_opt(0).unwrap().with_ymd_and_hms(2026, 12, 21, 10, 0, 0).unwrap();
        // 3:30 ambiguous at 10:00 → 15:30 today, sooner than 03:30 tomorrow.
        let end = TimeInput::parse("3:30").unwrap().end(&now);
        assert_eq!(end, now.timezone().with_ymd_and_hms(2026, 12, 21, 15, 30, 0).unwrap());
    }
    #[test]
    fn leading() {
        let (t, name) = TimeInput::parse_leading("25m tea break").unwrap();
        assert_eq!((t, name.as_str()), (TimeInput::Duration(1500.0), "tea break"));
        let (t, name) = TimeInput::parse_leading("3:30 pm call mum").unwrap();
        assert_eq!(t, TimeInput::Clock { hour: 15, minute: 30, ambiguous: false });
        assert_eq!(name, "call mum");
    }
}
