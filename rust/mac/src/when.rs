//! Dates in the words of your Mac's language and clock.

use nook_core::{Calendar, Date};
use objc2::rc::Retained;
use objc2_foundation::{NSDate, NSDateFormatter, NSDateFormatterStyle, NSLocale, NSString, NSTimeZone};

fn with(d: Date, f: impl FnOnce(&NSDateFormatter)) -> String {
    let to = NSDateFormatter::new();
    f(&to);
    to.stringFromDate(&NSDate::dateWithTimeIntervalSince1970(d.0)).to_string()
}

/// "3:42 pm", or "15:42".
pub fn time(d: Date) -> String {
    with(d, |f| f.setTimeStyle(NSDateFormatterStyle::ShortStyle))
}

/// "2 minutes ago", "yesterday".
pub fn ago(d: Date) -> String {
    use objc2_foundation::{NSRelativeDateTimeFormatter, NSRelativeDateTimeFormatterStyle};
    let to = NSRelativeDateTimeFormatter::new();
    to.setDateTimeStyle(NSRelativeDateTimeFormatterStyle::Named);
    let date = |d: Date| NSDate::dateWithTimeIntervalSince1970(d.0);
    to.localizedStringForDate_relativeToDate(&date(d), &date(Date::now())).to_string()
}

/// "4 Dec 2026 at 3:42 pm"
pub fn full(d: Date) -> String {
    with(d, |f| {
        f.setDateStyle(NSDateFormatterStyle::MediumStyle);
        f.setTimeStyle(NSDateFormatterStyle::ShortStyle);
    })
}

/// The parts named in `template`, put in the order your language has them.
pub fn parts(d: Date, template: &str, offset: Option<i32>) -> String {
    with(d, |f| {
        if let Some(zone) = offset.map(|s| NSTimeZone::timeZoneForSecondsFromGMT(s as isize)) {
            f.setTimeZone(Some(&zone));
        }
        f.setLocalizedDateFormatFromTemplate(&NSString::from_str(template));
    })
}

/// When a to-do is due: the time today, "tomorrow 4:00 pm", a weekday this week, else the date.
pub fn due(d: Date) -> String {
    let (now, cal) = (Date::now(), Calendar::here());
    if cal.same_day(d, now) {
        time(d)
    } else if cal.same_day(d, cal.day_after(now, 1)) {
        format!("tomorrow {}", time(d))
    } else if d.since(now) < 6.0 * 86_400.0 {
        parts(d, "EEEjmm", None)
    } else {
        parts(d, "dMMMjmm", None)
    }
}

fn locale() -> Retained<NSLocale> {
    NSLocale::currentLocale()
}
/// "AU", for reading phone numbers.
pub fn region() -> Option<String> {
    locale().regionCode().map(|c| c.to_string())
}
/// Whether this Mac counts in Fahrenheit.
pub fn american() -> bool {
    region().as_deref() == Some("US")
}
