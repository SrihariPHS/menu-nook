//! How times read on the island and in lists.

/// `45s`, `25m`, `1m 30s`, `1h 30m`, `2h`.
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

/// Countdown: `12:05`, `1:02:03`. Rounds up so it never shows 0:00 while time is left.
pub fn clock(t: f64) -> String {
    let s = t.max(0.0).ceil() as i64;
    let (h, m, sec) = (s / 3600, s % 3600 / 60, s % 60);
    if h > 0 { format!("{h}:{m:02}:{sec:02}") } else { format!("{m}:{sec:02}") }
}

/// Minutes, rounded up: `1m`, `10m`, `1h`, `1h 5m`.
pub fn minutes(t: f64) -> String {
    let m = (t.max(0.0) / 60.0).ceil() as i64;
    if m < 60 {
        return format!("{}m", m.max(1));
    }
    if m % 60 == 0 { format!("{}h", m / 60) } else { format!("{}h {}m", m / 60, m % 60) }
}

/// `3:42 pm`, or `15:42` where the clock is 24-hour.
pub fn time_of_day(hour: u32, minute: u32, twenty_four: bool) -> String {
    if twenty_four {
        return format!("{hour:02}:{minute:02}");
    }
    let h = if hour % 12 == 0 { 12 } else { hour % 12 };
    format!("{h}:{minute:02} {}", if hour < 12 { "am" } else { "pm" })
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn reads() {
        assert_eq!(short(45.0), "45s");
        assert_eq!(short(90.0), "1m 30s");
        assert_eq!(short(1500.0), "25m");
        assert_eq!(short(5400.0), "1h 30m");
        assert_eq!(clock(0.2), "0:01");
        assert_eq!(clock(3723.0), "1:02:03");
        assert_eq!(minutes(3900.0), "1h 5m");
        assert_eq!(time_of_day(15, 5, false), "3:05 pm");
    }
}
