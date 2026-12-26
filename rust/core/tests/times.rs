//! Ported from TimeInputTests, SupportTests, DragScaleTests, NookTimerTests, AwakeTests, FirstDaysTests and OnDemandTests.
use nook_core::{
    Calendar, Command, Date, Loaded, Size, Store,
    awake::{self, Around, AwakeState, Reason, Schedule, Session},
    drag::{DragScale, DragScaleMode, STEPS},
    first_days, fmt, launcher, on_demand,
    time::{Clock, TimeInput},
    timer::{ClockTime, NookTimer, State, StudyLog, StudyPlan},
};

/// 2026-12-03 14:00:00 UTC, a Thursday
const NOW: Date = Date(1_796_306_400.0);

fn clock(hour: i32, minute: i32, ambiguous: bool) -> Option<TimeInput> {
    Some(TimeInput::Clock(Clock { hour, minute, ambiguous }))
}

#[test]
fn lengths() {
    for (text, seconds) in [
        ("90s", 90.0),
        ("25m", 1500.0),
        ("1h", 3600.0),
        ("1h30", 5400.0),
        ("1h30m", 5400.0),
        ("2h5m10s", 7510.0),
        ("25", 1500.0),
        ("1.5h", 5400.0),
        ("in 10 min", 600.0),
        (" 45 MIN ", 2700.0),
        ("1 hour 15 minutes", 4500.0),
        ("every 2h", 7200.0),
    ] {
        assert_eq!(TimeInput::parse(text), Some(TimeInput::Duration(seconds)), "{text}");
    }
    for no in
        ["", "abc", "0", "-5", "25x", "1h30x", "99:99", "13pm", "5m1h", "8d", "24:00", "3:75", "inf", "nan", "1e3"]
    {
        assert_eq!(TimeInput::parse(no), None, "{no}");
    }
}

#[test]
fn clocks() {
    for (text, want) in [
        ("3pm", clock(15, 0, false)),
        ("3:30pm", clock(15, 30, false)),
        ("15:30", clock(15, 30, false)),
        ("12am", clock(0, 0, false)),
        ("12pm", clock(12, 0, false)),
        ("at 9", clock(9, 0, true)),
        ("3:30", clock(3, 30, true)),
        ("09:30", clock(9, 30, false)),
        ("0:15", clock(0, 15, false)),
        ("at 7:05 am", clock(7, 5, false)),
    ] {
        assert_eq!(TimeInput::parse(text), want, "{text}");
    }
    let end = |s: &str| TimeInput::parse(s).unwrap().end(NOW, &Calendar::utc());
    // 3:30 at 14:00 is 15:30 today, not 03:30 tomorrow.
    assert_eq!(end("3:30"), NOW + 5400.0);
    assert_eq!(end("1pm"), NOW + 23.0 * 3600.0);
    assert_eq!(end("at 9"), NOW + 7.0 * 3600.0);
    assert_eq!(end("25m"), NOW + 1500.0);
}

#[test]
fn a_time_then_a_name() {
    let lead = |s: &str| TimeInput::parse_leading(s);
    assert_eq!(lead("25m tea"), Some((TimeInput::Duration(1500.0), "tea".into())));
    assert_eq!(lead("3:30 pm call mum"), Some((clock(15, 30, false).unwrap(), "call mum".into())));
    assert_eq!(lead("1 hour 15 minutes"), Some((TimeInput::Duration(4500.0), String::new())));
    assert_eq!(lead("tea 25m"), None);
}

#[test]
fn words_for_lengths() {
    for (t, s) in
        [(45.0, "45s"), (1500.0, "25m"), (5400.0, "1h 30m"), (7200.0, "2h"), (90.0, "1m 30s"), (4500.0, "1h 15m")]
    {
        assert_eq!(fmt::short(t), s);
    }
    for (t, s) in [(725.0, "12:05"), (3723.0, "1:02:03"), (59.2, "1:00"), (0.0, "0:00")] {
        assert_eq!(fmt::clock(t), s);
    }
    for (t, s) in [(30.0, "1m"), (3600.0, "1h"), (3900.0, "1h 5m"), (600.0, "10m")] {
        assert_eq!(fmt::minutes(t), s);
    }
}

#[test]
fn commands() {
    let args = |a: &[&str]| Command::from_args(&a.iter().map(ToString::to_string).collect::<Vec<_>>());
    let want = Command { json: true, ..Command::new("timer", "25m", ["tea"]) };
    assert_eq!(args(&["timer", "25m", "tea", "--json"]), Some(want));
    assert_eq!(args(&[]), None);
    assert_eq!(args(&["Book"]), Some(Command::plain("book", "")));

    let c = Command::new("timer", "3:30pm", ["tea time", "a&b=c+d", "née/✓"]);
    assert_eq!(Command::from_url(&c.url()), Some(c));
    assert_eq!(Command::from_url("https://example.com/timer"), None);
    assert_eq!(Command::from_url("nook:///nohost"), None);
}

#[test]
fn pulling_down() {
    assert_eq!(
        (STEPS[0], STEPS[10], STEPS[11], STEPS[20], STEPS[21], STEPS[38]),
        (5.0, 55.0, 60.0, 600.0, 900.0, 10_800.0)
    );
    assert!(STEPS.is_sorted());
    let mut s = DragScale::new(DragScaleMode::Progressive, 9.0, 3600.0);
    for cancel in [0.0, 7.9, -40.0] {
        assert_eq!(s.value(cancel, 0.0), None);
    }
    let minute = s.value(8.0 + 9.0 * 11.0, 0.0).unwrap();
    assert_eq!((minute.seconds, minute.step, minute.major), (60.0, 11, true));
    assert!(!s.value(8.0 + 9.0 * 12.0, 0.0).unwrap().major);
    assert_eq!(s.value(10_000.0, 0.0).unwrap().seconds, 10_800.0);

    let mut s = DragScale::new(DragScaleMode::Linear, 9.0, 3600.0);
    assert_eq!(s.value(8.0, 0.0).unwrap().seconds, 60.0);
    assert_eq!(s.value(10_000.0, 0.0).unwrap().seconds, 3600.0);

    let mut s = DragScale::new(DragScaleMode::Sideways, 9.0, 3600.0);
    assert_eq!(s.value(98.0, 0.0).unwrap().seconds, 600.0);
    // Out to the left is fine: two more steps add 2 × 5 s.
    assert_eq!(s.value(116.0, -100.0).unwrap().seconds, 660.0);
    assert_eq!(s.value(2.0, 0.0), None);
    assert_eq!(s.value(20.0, 0.0).unwrap().seconds, 120.0);
}

#[test]
fn a_timer_keeps_when_it_ends() {
    let utc = Calendar::utc();
    let mut t = NookTimer::new("", 1500.0, NOW);
    assert_eq!((t.state(), t.remaining(NOW), t.progress(NOW + 750.0)), (State::Running, 1500.0, 0.5));
    assert_eq!(t.remaining(NOW + 9999.0), 0.0);
    t.pause(NOW + 10.0);
    assert_eq!((t.state(), t.remaining(NOW + 500.0)), (State::Paused, 1490.0));
    t.resume(NOW + 100.0);
    assert_eq!(t.end_date, Some(NOW + 1590.0));
    t.extend(60.0, NOW);
    assert_eq!((t.end_date, t.duration), (Some(NOW + 1650.0), 1560.0));

    let mut t = NookTimer::new("", 60.0, NOW);
    assert!(!t.finish(NOW + 60.0, &utc));
    assert_eq!((t.state(), t.finished_at), (State::Finished, Some(NOW + 60.0)));
}

#[test]
fn repeats_skip_what_was_missed() {
    let utc = Calendar::utc();
    let mut t = NookTimer { repeat_every: Some(3600.0), ..NookTimer::new("", 3600.0, NOW) };
    assert!(t.finish(NOW + 3600.0 + 2.5 * 3600.0, &utc));
    assert_eq!(t.end_date, Some(NOW + 4.0 * 3600.0));
    let mut t = NookTimer { repeat_every: Some(900.0), ..NookTimer::new("", 900.0, NOW) };
    t.finish(NOW + 900.0, &utc);
    assert_eq!(t.end_date, Some(NOW + 1800.0));
}

#[test]
fn daily_keeps_its_time_through_a_clock_change() {
    let cal = Calendar::named("America/New_York").unwrap();
    // The clocks go forward at 2 the next morning.
    let fired = cal.date(2026, 3, 7, 9, 0).unwrap();
    let daily = Some(ClockTime { hour: 9, minute: 0 });
    let mut t = NookTimer { daily, ..NookTimer::ending("", fired, fired - 60.0) };
    assert!(t.finish(fired, &cal));
    let next = t.end_date.unwrap();
    assert_eq!((cal.parts(next).hour, cal.parts(next).day, next.since(fired)), (9, 8, 23.0 * 3600.0));
    // A time the clocks jump over is the moment they jump to.
    assert_eq!(cal.date(2026, 3, 8, 2, 30), cal.date(2026, 3, 8, 3, 0));
}

#[test]
fn study_moves_itself_along() {
    let (plan, subject) = StudyPlan::parse("25/5x2 chemistry 101");
    assert_eq!((plan.focus, plan.rest, plan.rounds, subject.as_str()), (1500.0, 300.0, 2, "chemistry 101"));
    assert_eq!(StudyPlan::parse("45m maths").0.focus, 2700.0);
    assert_eq!(StudyPlan::parse("50/10 x3").0, StudyPlan::new(3000.0, 600.0, 3));
    assert_eq!(StudyPlan::parse("6x history").0.rounds, 6);
    let mut t = NookTimer { study: Some(plan), ..NookTimer::new("", 1500.0, NOW) };
    for label in ["Break", "Round 2 of 2"] {
        assert!(t.finish(t.end_date.unwrap(), &Calendar::utc()));
        assert_eq!(t.study.unwrap().label(), label);
    }
    assert_eq!((t.duration, t.end_date), (1500.0, Some(NOW + 3300.0)));
    assert!(!t.finish(NOW + 3300.0, &Calendar::utc()));
    assert_eq!(t.state(), State::Finished);
    // Away through the end: it waits at the next part.
    let mut t = NookTimer { study: Some(plan), ..NookTimer::new("", 1500.0, NOW) };
    assert!(t.finish(NOW + 5000.0, &Calendar::utc()));
    assert_eq!((t.state(), t.remaining(NOW)), (State::Paused, 300.0));

    let mut log = StudyLog::default();
    log.add(30.0, "skim", NOW);
    log.add(600.0, "maths", NOW);
    log.add(900.0, "art", NOW);
    log.add(600.0, "maths", NOW);
    assert_eq!(log.day(NOW, &Calendar::utc()), [("maths".into(), 1200.0), ("art".into(), 900.0)]);
}

#[test]
fn awake_hours() {
    let utc = Calendar::utc();
    // 2026-12-07 is a Monday.
    let at = |d: i32, h: i32, m: i32| utc.date(2026, 12, d, h, m).unwrap();
    let hours =
        |days: &[i32], from: i32, to: i32| Schedule { on: true, days: days.iter().copied().collect(), from, to };
    let work = hours(&[2, 3, 4, 5, 6], 540, 1020);
    assert!(work.is_active(at(7, 9, 0), &utc) && !work.is_active(at(7, 17, 0), &utc));
    assert!(!work.is_active(at(7, 8, 59), &utc) && !work.is_active(at(6, 12, 0), &utc));
    assert_eq!(work.next_change(at(7, 10, 0), &utc), Some(at(7, 17, 0)));
    assert_eq!(work.next_change(at(7, 18, 0), &utc), Some(at(8, 9, 0)));
    // Friday night, 22:00 to 02:00.
    let late = hours(&[6], 1320, 120);
    assert!(late.is_active(at(11, 23, 0), &utc) && late.is_active(at(12, 1, 30), &utc));
    assert!(!late.is_active(at(12, 23, 0), &utc) && !late.is_active(at(11, 1, 0), &utc));
    assert_eq!(late.next_change(at(11, 22, 0), &utc), Some(at(12, 2, 0)));
    assert_eq!(late.next_change(at(12, 2, 0), &utc), Some(at(18, 22, 0)));
    assert_eq!(hours(&[2], 540, 1020).next_change(at(7, 17, 0), &utc), Some(at(14, 9, 0)));
    assert_eq!(hours(&[], 540, 1020).next_change(at(7, 9, 0), &utc), None);

    // Clocks going back can start the hours again.
    let sydney = Calendar::named("Australia/Sydney").unwrap();
    let (now, change) =
        (Date::parse("2026-04-05T02:30:00+11:00").unwrap(), Date::parse("2026-04-05T02:00:00+10:00").unwrap());
    let s = hours(&[1], 90, 140);
    assert!(!s.is_active(now, &sydney) && s.is_active(change, &sydney));
    assert_eq!(s.next_change(now, &sydney), Some(change));
}

#[test]
fn awake_reasons_and_words() {
    let utc = Calendar::utc();
    let session = Session { started: NOW, until: Some(NOW + 60.0) };
    let mut state = AwakeState { manual: Some(session), apps: vec!["a.b".into()], ..AwakeState::default() };
    let around = Around { while_charging: true, while_display: true, ..Around::default() };
    let closed = |_: &str| None;
    let open = |a: &str| (a == "a.b").then(|| "Keynote".to_owned());
    assert_eq!(awake::reason(&state, NOW, closed, around, &utc), Some(Reason::Manual(Some(NOW + 60.0))));
    assert_eq!(awake::reason(&state, NOW + 61.0, open, around, &utc), Some(Reason::App("Keynote".into())));
    state.manual = None;
    assert_eq!(awake::reason(&state, NOW, closed, around, &utc), None);
    let charging = Around { charging: true, ..around };
    assert_eq!(awake::reason(&state, NOW, closed, charging, &utc), Some(Reason::Charging));

    assert!(awake::battery_too_low(Some(15), true, 20) && !awake::battery_too_low(Some(15), false, 20));
    assert!(!awake::battery_too_low(Some(15), true, 0) && !awake::battery_too_low(None, true, 20));
    assert!(awake::is_partial_download("movie.mp4.crdownload") && !awake::is_partial_download("notes.txt"));
    assert_eq!(awake::badge(None, NOW, &utc), "∞");
    assert_eq!(awake::badge(Some(NOW + 44.0 * 60.0 + 5.0), NOW, &utc), "45m");
    assert_eq!(awake::badge(Some(NOW + 7200.0), NOW, &utc), "2h");
    assert_eq!(awake::badge(Some(NOW + 7.5 * 3600.0), NOW, &utc), "→21:30");
    assert_eq!(awake::pull(3.0, 12.0), None);
    assert_eq!(awake::pull(80.0, 12.0).unwrap().seconds, 3600.0);
    assert!(awake::pull(5000.0, 12.0).unwrap().seconds.is_infinite());
    assert_eq!([5400.0, f64::INFINITY, 900.0].map(awake::pull_label), ["1.5 h", "∞", "15 min"]);
}

#[test]
fn first_days() {
    let cal = Calendar::named("Australia/Sydney").unwrap();
    let at = |d: i32, h: i32, m: i32| cal.date(2026, 3, d, h, m).unwrap();
    for (shown, from, want) in [
        (0, at(2, 9, 0), at(2, 11, 0)),
        (1, at(2, 11, 0), at(2, 15, 0)),
        (2, at(2, 15, 0), at(3, 15, 0)),
        // Never at night.
        (0, at(2, 19, 30), at(3, 10, 0)),
        (0, at(2, 23, 30), at(3, 10, 0)),
        (0, at(2, 18, 59), at(2, 20, 59)),
    ] {
        assert_eq!(first_days::next(shown, from, &cal), Some(want));
    }
    assert_eq!(first_days::next(first_days::MOST, at(2, 9, 0), &cal), None);
    assert_eq!(first_days::next(-1, at(2, 9, 0), &cal), None);
}

#[test]
fn helpers_stop_by_themselves() {
    assert_eq!(on_demand::ends(15, false, NOW), Some(NOW + 900.0));
    assert_eq!((on_demand::ends(15, true, NOW), on_demand::ends(0, false, NOW)), (None, None));
    for (t, m) in [("15m", 15), ("1h", 60), ("2 hours", 120), ("90", 90), ("Never", 0)] {
        assert_eq!(on_demand::minutes(t), Some(m));
    }
    for t in ["soon", "99h", "", "5 days", "9999999999999999999h", "999999999999999999h"] {
        assert_eq!(on_demand::minutes(t), None, "{t}");
    }
    assert!(on_demand::others_connected("p679\nf5\nn10.0.0.2:48480->10.0.0.9:60132\n", 48480));
    let own = "n127.0.0.1:48480->127.0.0.1:5000\nn[::1]:48480->[::1]:5001\nn10.0.0.2:57721->10.0.0.9:48480\nn*:48480\n";
    assert!(!on_demand::others_connected(own, 48480));
    let list = "disabled services = {\n\t\t\"com.a.node\" => disabled\n\t\t\"com.b.node\" => enabled\n\t\t\"com.old\" => true\n\t}";
    let starts = |l: &str| on_demand::starts_at_login(l, list);
    assert!(!starts("com.a.node") && starts("com.b.node") && starts("com.new") && !starts("com.old"));
    let fit = |w, h, a, b| on_demand::screen_fit(Size::new(w, h), Size::new(1400.0, 800.0), Size::new(a, b));
    assert_eq!(fit(1920.0, 1080.0, 960.0, 600.0), Size::new(960.0, 540.0));
    assert_eq!(fit(1080.0, 2400.0, 900.0, 900.0), Size::new(360.0, 800.0));
}

#[test]
fn versions() {
    assert!(launcher::is_newer("v1.2.0", "1.1.9") && launcher::is_newer("1.10", "1.9"));
    assert!(!launcher::is_newer("1.2", "1.2.0") && !launcher::is_newer("1.0", "1.1"));
}

#[test]
fn a_file_that_cannot_be_read_is_moved_aside() {
    let dir = std::env::temp_dir().join(format!("nook-core-{}", nook_core::Uuid::new()));
    let store: Store<Vec<NookTimer>> = Store::named(&dir, "timer");
    assert!(matches!(store.load(), Loaded::Missing));
    let timers = vec![NookTimer { repeat_every: Some(300.0), ..NookTimer::new("Tea", 300.0, Date(1_796_306_400.125)) }];
    store.save(&timers).unwrap();
    assert_eq!(store.load().value(), Some(timers));
    std::fs::write(&store.path, "{not json").unwrap();
    let Loaded::Corrupt(moved) = store.load() else { panic!("expected it to be moved") };
    assert!(!store.path.exists() && moved.exists());
    assert_eq!(std::fs::read_dir(&dir).unwrap().count(), 1);
    std::fs::remove_dir_all(dir).unwrap();
}

#[test]
fn dealt_with_a_moment_early_a_daily_timer_rings_once() {
    let cal = Calendar::utc();
    let nine = cal.next_clock(NOW, 9, 0);
    let daily = ClockTime { hour: 9, minute: 0 };
    for early in [0.0, 0.03, 0.05] {
        let mut t = NookTimer { daily: Some(daily), end_date: Some(nine), ..NookTimer::new("", 60.0, NOW) };
        assert!(t.finish(nine + -early, &cal));
        assert_eq!(t.end_date, Some(nine + 86_400.0));
    }
}

#[test]
fn a_damaged_repeat_rings_once() {
    for every in [1e-12, 0.0, -5.0, 0.5] {
        let mut t = NookTimer { repeat_every: Some(every), ..NookTimer::new("", 60.0, NOW) };
        assert!(!t.finish(NOW + 60.0, &Calendar::utc()));
        assert_eq!(t.state(), State::Finished);
    }
}

#[cfg(unix)]
#[test]
fn a_file_that_cannot_be_opened_is_not_saved_over() {
    use std::os::unix::fs::PermissionsExt;
    let dir = std::env::temp_dir().join(format!("nook-{}", nook_core::Uuid::new()));
    let store: Store<Vec<NookTimer>> = Store::named(&dir, "timer");
    store.save(&vec![NookTimer::new("tea", 60.0, NOW)]).unwrap();
    let was = std::fs::read(&store.path).unwrap();
    std::fs::set_permissions(&store.path, std::fs::Permissions::from_mode(0o0)).unwrap();
    // Whoever may read everything (root, in some containers) simply reads it.
    if std::fs::read(&store.path).is_err() {
        let Loaded::Corrupt(aside) = store.load() else { panic!("expected it to be moved") };
        store.save(&vec![]).unwrap();
        std::fs::set_permissions(&aside, std::fs::Permissions::from_mode(0o600)).unwrap();
        assert_eq!(std::fs::read(&aside).unwrap(), was);
    }
    std::fs::remove_dir_all(&dir).unwrap();
}

#[test]
fn only_dates_lose_their_fractions() {
    let clip = nook_core::clip::Clip::text("2026-12-26T10:15:30.987Z", NOW + 0.5);
    let out = nook_core::json::text_with_seconds(&clip);
    assert!(out.contains("\"2026-12-26T10:15:30.987Z\""), "{out}");
    assert!(out.contains(&format!("\"{}\"", NOW.iso_seconds())), "{out}");
    assert!(nook_core::json::text(&clip).contains(".500Z"));
}

#[test]
fn numbers_come_back_exactly() {
    for n in ["1.0000000000000007", "0.1", "123456.78900000001", "5e-324"] {
        assert_eq!(serde_json::from_str::<f64>(n).unwrap().to_bits(), n.parse::<f64>().unwrap().to_bits());
    }
}

/// As Swift 6.2's `JSONEncoder` writes them.
#[test]
fn small_and_large_numbers_are_written_as_swift_does() {
    let as_text = |v: f64| nook_core::json::text(&v);
    let all = [0.0, 0.5, 0.0001, 0.00001, 1.25e-7, -3e-10, 1e15, 1.5e20].map(as_text);
    assert_eq!(all, ["0", "0.5", "0.0001", "1e-05", "1.25e-07", "-3e-10", "1000000000000000", "1.5e+20"]);
}
