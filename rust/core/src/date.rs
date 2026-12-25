//! Moments and calendars. A [`Date`] is seconds since 1970, kept to the millisecond in files, as the Swift app does.

use jiff::{Timestamp, ToSpan, civil, tz::TimeZone};
use serde::{Deserialize, Deserializer, Serialize, Serializer, de::Error};
use std::ops::{Add, Sub};

#[derive(Clone, Copy, Debug, PartialEq, PartialOrd)]
pub struct Date(pub f64);

impl Date {
    /// Earlier than anything (Swift's `distantPast`).
    pub const DISTANT_PAST: Date = Date(-62_135_769_600.0);
    pub const DISTANT_FUTURE: Date = Date(64_092_211_200.0);

    pub fn now() -> Date {
        let d = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap_or_default();
        Date(d.as_secs_f64())
    }

    /// Seconds from `other` to here.
    pub fn since(self, other: Date) -> f64 {
        self.0 - other.0
    }

    fn stamp(self) -> Timestamp {
        let ms = (self.0 * 1000.0).round().clamp(-9.0e13, 2.5e14) as i64;
        Timestamp::from_millisecond(ms).unwrap_or(Timestamp::UNIX_EPOCH)
    }

    /// `2026-12-23T11:03:55.493Z`, always with milliseconds, which are cut rather than rounded.
    pub fn iso(self) -> String {
        // A hair is added first, so a time read from a file is written back as it was.
        let ms = (self.0 * 1000.0 + 1e-3).floor().clamp(-9.0e13, 2.5e14) as i64;
        let t = Timestamp::from_millisecond(ms).unwrap_or(Timestamp::UNIX_EPOCH).to_zoned_datetime(TimeZone::UTC);
        let (d, c) = (t.date(), t.time());
        format!(
            "{:04}-{:02}-{:02}T{:02}:{:02}:{:02}.{:03}Z",
            d.year(),
            d.month(),
            d.day(),
            c.hour(),
            c.minute(),
            c.second(),
            c.millisecond()
        )
    }

    /// Without the milliseconds, for `--json` output.
    pub fn iso_seconds(self) -> String {
        let s = Date(self.0.floor()).iso();
        format!("{}Z", &s[..19])
    }

    /// With or without fractions, so a file edited by hand still opens.
    pub fn parse(text: &str) -> Option<Date> {
        let t: Timestamp = text.parse().ok()?;
        Some(Date(t.as_millisecond() as f64 / 1000.0))
    }
}

impl Add<f64> for Date {
    type Output = Date;
    fn add(self, seconds: f64) -> Date {
        Date(self.0 + seconds)
    }
}

impl Sub<f64> for Date {
    type Output = Date;
    fn sub(self, seconds: f64) -> Date {
        Date(self.0 - seconds)
    }
}

thread_local! {
    static SECONDS: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
}
/// Dates written inside `f` leave out the fractions of a second.
pub(crate) fn to_the_second<R>(f: impl FnOnce() -> R) -> R {
    let was = SECONDS.replace(true);
    let out = f();
    SECONDS.set(was);
    out
}

impl Serialize for Date {
    fn serialize<S: Serializer>(&self, s: S) -> Result<S::Ok, S::Error> {
        s.serialize_str(&if SECONDS.get() { self.iso_seconds() } else { self.iso() })
    }
}

impl<'de> Deserialize<'de> for Date {
    fn deserialize<D: Deserializer<'de>>(d: D) -> Result<Self, D::Error> {
        let text = String::deserialize(d)?;
        Date::parse(&text).ok_or_else(|| D::Error::custom("not a date"))
    }
}

/// Days and clocks in one time zone (Gregorian).
#[derive(Clone, Debug)]
pub struct Calendar(TimeZone);

/// What a clock and a calendar on the wall say.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Parts {
    pub year: i32,
    pub month: i32,
    pub day: i32,
    /// 1 is Sunday, 7 is Saturday.
    pub weekday: i32,
    pub hour: i32,
    pub minute: i32,
}

impl Calendar {
    /// Where this Mac is.
    pub fn here() -> Calendar {
        Calendar(TimeZone::system())
    }
    pub fn utc() -> Calendar {
        Calendar(TimeZone::UTC)
    }
    pub fn named(name: &str) -> Option<Calendar> {
        TimeZone::get(name).ok().map(Calendar)
    }
    pub fn offset(seconds: i32) -> Option<Calendar> {
        jiff::tz::Offset::from_seconds(seconds).ok().map(|o| Calendar(TimeZone::fixed(o)))
    }

    pub fn parts(&self, d: Date) -> Parts {
        let z = d.stamp().to_zoned_datetime(self.0.clone());
        Parts {
            year: z.year().into(),
            month: z.month().into(),
            day: z.day().into(),
            weekday: z.weekday().to_sunday_one_offset().into(),
            hour: z.hour().into(),
            minute: z.minute().into(),
        }
    }

    fn day_of(&self, d: Date) -> civil::Date {
        d.stamp().to_zoned_datetime(self.0.clone()).date()
    }

    /// A wall-clock time that day. One skipped by a clock change is the moment the clocks jump to, as macOS has it;
    /// one that comes twice is the first.
    fn at(&self, day: civil::Date, hour: i32, minute: i32) -> Date {
        let time = civil::time(hour.clamp(0, 23) as i8, minute.clamp(0, 59) as i8, 0, 0);
        let zone = self.0.to_ambiguous_timestamp(day.to_datetime(time));
        let gap = matches!(zone.offset(), jiff::tz::AmbiguousOffset::Gap { .. });
        let t = if gap {
            let before =
                self.0.to_ambiguous_timestamp(day.to_datetime(time)).earlier().unwrap_or(Timestamp::UNIX_EPOCH);
            self.0.following(before - 1.second()).next().map_or(before, |n| n.timestamp())
        } else {
            zone.compatible().unwrap_or(Timestamp::UNIX_EPOCH)
        };
        Date(t.as_millisecond() as f64 / 1000.0)
    }

    pub fn start_of_day(&self, d: Date) -> Date {
        self.at(self.day_of(d), 0, 0)
    }
    /// Midnight, `days` later.
    pub fn day_after(&self, d: Date, days: i64) -> Date {
        self.at(self.day_of(d).saturating_add(days.days()), 0, 0)
    }
    /// `hour:minute` on the day `days` after `d`'s.
    pub fn at_day(&self, d: Date, days: i64, hour: i32, minute: i32) -> Date {
        self.at(self.day_of(d).saturating_add(days.days()), hour, minute)
    }
    /// The same time of day, `days` later.
    pub fn same_time(&self, d: Date, days: i64) -> Date {
        let z = d.stamp().to_zoned_datetime(self.0.clone());
        z.checked_add(days.days()).map_or(d, |z| Date(z.timestamp().as_millisecond() as f64 / 1000.0))
    }
    pub fn same_day(&self, a: Date, b: Date) -> bool {
        self.day_of(a) == self.day_of(b)
    }
    /// Days since the start of the era: the same all day, one more tomorrow.
    pub fn day_number(&self, d: Date) -> i64 {
        let day = self.day_of(d);
        i64::from((day - civil::date(1, 1, 1)).get_days()) + 1
    }

    /// The next `hour:minute` strictly after `now`.
    pub fn next_clock(&self, now: Date, hour: i32, minute: i32) -> Date {
        (0..=2).map(|d| self.at_day(now, d, hour, minute)).find(|t| *t > now).unwrap_or(now + 86_400.0)
    }
    /// The next `hour:minute` on `weekday` (1 is Sunday) strictly after `now`.
    pub fn next_weekday(&self, now: Date, weekday: i32, hour: i32, minute: i32) -> Option<Date> {
        (0..=8).map(|d| self.at_day(now, d, hour, minute)).find(|t| *t > now && self.parts(*t).weekday == weekday)
    }
    /// When the clocks next change.
    pub fn next_transition(&self, now: Date) -> Option<Date> {
        self.0.following(now.stamp()).next().map(|t| Date(t.timestamp().as_millisecond() as f64 / 1000.0))
    }
    /// A moment from its wall-clock parts.
    pub fn date(&self, year: i32, month: i32, day: i32, hour: i32, minute: i32) -> Option<Date> {
        let d = civil::Date::new(year.try_into().ok()?, month.try_into().ok()?, day.try_into().ok()?).ok()?;
        Some(self.at(d, hour, minute))
    }
}
