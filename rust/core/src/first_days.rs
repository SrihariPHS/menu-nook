//! When Nook reminds you about something that isn't set up yet, in the first few days: a couple of hours in, again that
//! evening, then once a day. Never at night, and never for long.

use crate::{Calendar, Date};

pub const MOST: i32 = 6;

/// The next reminder once `shown` have come, or nothing when that was the last.
pub fn next(shown: i32, now: Date, cal: &Calendar) -> Option<Date> {
    let hours = match shown {
        0 => 2.0,
        1 => 4.0,
        2..MOST => 24.0,
        _ => return None,
    };
    Some(daytime(now + hours * 3600.0, cal))
}

/// The same time, or ten the next morning if that is late or early.
pub fn daytime(d: Date, cal: &Calendar) -> Date {
    match cal.parts(d).hour {
        9..21 => d,
        h => cal.at_day(d, i64::from(h >= 21), 10, 0),
    }
}
