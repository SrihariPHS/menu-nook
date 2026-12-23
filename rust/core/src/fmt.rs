//! Lengths of time in words and figures. Times of day depend on where you are, so the app gives those.

/// `45s`, `25m`, `1m 30s`, `1h 30m`, `2h`
pub fn short(t: f64) -> String {
    let s = t.round() as i64;
    if s < 60 {
        return format!("{s}s");
    }
    let (h, m, sec) = (s / 3600, s % 3600 / 60, s % 60);
    if h > 0 {
        return if m > 0 { format!("{h}h {m}m") } else { format!("{h}h") };
    }
    if sec > 0 && m < 10 { format!("{m}m {sec}s") } else { format!("{m}m") }
}

/// A countdown: `12:05`, `1:02:03`. Rounds up, so it never shows 0:00 while time is left.
pub fn clock(t: f64) -> String {
    hms(t.max(0.0).ceil() as i64)
}

/// `0:05`, `3:07`, `1:02:03`, from whole seconds.
pub fn hms(s: i64) -> String {
    let (h, m, sec) = (s / 3600, s % 3600 / 60, s % 60);
    if h > 0 { format!("{h}:{m:02}:{sec:02}") } else { format!("{m}:{sec:02}") }
}

/// Whole minutes, rounded up: `1m`, `10m`, `1h`, `1h 5m`.
pub fn minutes(t: f64) -> String {
    let m = (t.max(0.0) / 60.0).ceil() as i64;
    if m < 60 {
        format!("{}m", m.max(1))
    } else if m % 60 == 0 {
        format!("{}h", m / 60)
    } else {
        format!("{}h {}m", m / 60, m % 60)
    }
}

/// "timer" with a capital, as Swift's `capitalized` has it for one word.
pub fn capital(s: &str) -> String {
    let mut c = s.chars();
    c.next().map_or_else(String::new, |f| f.to_uppercase().chain(c.flat_map(char::to_lowercase)).collect())
}
