//! Helpers that run only while they are wanted: when they should stop, and who else is using them.

use crate::{Date, Size};

/// How long something may sit unused, in minutes. 0 is until you turn it off.
pub const CHOICES: [(i64, &str); 5] =
    [(5, "5 minutes"), (15, "15 minutes"), (60, "1 hour"), (240, "4 hours"), (0, "Never")];

/// When it stops, or nothing while it is in use or meant to stay on.
pub fn ends(minutes: i64, in_use: bool, now: Date) -> Option<Date> {
    (!in_use && minutes > 0).then(|| now + minutes as f64 * 60.0)
}

/// "20m", "2h", "90", "never" or "keep" as minutes.
pub fn minutes(text: &str) -> Option<i64> {
    let t = text.trim().to_lowercase();
    if ["never", "off", "keep", "0"].contains(&t.as_str()) {
        return Some(0);
    }
    let digits = t.chars().take_while(char::is_ascii_digit).count();
    let n: i64 = t[..digits].parse().ok().filter(|n| *n > 0)?;
    let total = match t[digits..].trim() {
        "" | "m" | "min" | "mins" | "minute" | "minutes" => n,
        "h" | "hr" | "hrs" | "hour" | "hours" => n.checked_mul(60)?,
        _ => return None,
    };
    (1..=1440).contains(&total).then_some(total)
}

/// Whether another device is connected to `port` here, from `lsof -Fn` lines like "nHOST:PORT->HOST:PORT".
pub fn others_connected(lsof: &str, port: u16) -> bool {
    lsof.lines().filter_map(|l| l.strip_prefix('n')?.split_once("->")).any(|(here, there)| {
        here.ends_with(&format!(":{port}")) && !["127.", "[::1]", "localhost"].iter().any(|l| there.starts_with(l))
    })
}

/// Whether macOS starts a login job by itself, from `launchctl print-disabled`.
pub fn starts_at_login(label: &str, disabled: &str) -> bool {
    let named = format!("\"{label}\"");
    !disabled.lines().any(|l| l.contains(&named) && (l.ends_with("disabled") || l.ends_with("true")))
}

/// The size of a window that shows a screen of another shape: it keeps `shape`, stays inside `room`, and keeps its long
/// side close to what it was.
pub fn screen_fit(shape: Size, room: Size, now: Size) -> Size {
    if shape.width <= 0.0 || shape.height <= 0.0 {
        return now;
    }
    let k = (now.width.max(now.height) / shape.width.max(shape.height))
        .min(room.width / shape.width)
        .min(room.height / shape.height);
    Size::new((shape.width * k).round(), (shape.height * k).round())
}
