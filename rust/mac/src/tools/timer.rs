//! Timers: what is running, what happens when one ends, and what has been studied.
//!
//! One wall-clock alarm for the next one to end, and nothing else. Each is a system notification too, so it arrives even
//! if Nook isn't running.

use super::{alerts, notices};
use crate::{app, notch::notch, prefs, when};
use nook_core::{
    Calendar, Command, Date, Uuid, fmt,
    json::{Loaded, Store},
    time::TimeInput,
    timer::{ClockTime, NookTimer, State, StudyLog, StudyPlan},
};
use std::{cell::RefCell, rc::Rc};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Mode {
    #[default]
    Once,
    Every,
    Daily,
    Study,
}
impl Mode {
    pub const ALL: [(Mode, &str, &str); 4] = [
        (Mode::Once, "Once", "25m, 1h30, 3:30pm"),
        (Mode::Every, "Every", "Repeat every… 45m"),
        (Mode::Daily, "Daily", "Every day at… 9:00"),
        (Mode::Study, "Study", "What are you studying?"),
    ];
}

struct Timers {
    all: Vec<NookTimer>,
    log: StudyLog,
    store: Store<Vec<NookTimer>>,
    logs: Store<StudyLog>,
    mode: Mode,
    next: Option<app::Alarm>,
}
thread_local! {
    static T: RefCell<Timers> = RefCell::new(Timers {
        all: Vec::new(),
        log: StudyLog::default(),
        store: Store::named(&crate::folder(), "timer"),
        logs: Store::named(&crate::folder(), "study"),
        mode: Mode::Once,
        next: None,
    });
}
fn with<R>(f: impl FnOnce(&mut Timers) -> R) -> R {
    T.with_borrow_mut(f)
}

pub fn start() {
    let moved = with(|t| {
        t.log = t.logs.load().value().unwrap_or_default();
        match t.store.load() {
            Loaded::Value(all) => t.all = all,
            Loaded::Corrupt(moved) => return Some(moved),
            Loaded::Missing => {}
        }
        None
    });
    if let Some(m) = moved {
        let place = m.display();
        notices::say(&format!("Nook couldn't read its timers file, so it started fresh. The old file is at {place}."));
    }
    reschedule();
    sync();
}
pub fn save() {
    if let Err(e) = with(|t| t.store.save(&t.all)) {
        notices::say(&format!("Couldn't save timers: {e}"));
    }
}

// What there is.

pub fn all() -> Vec<NookTimer> {
    with(|t| t.all.clone())
}
pub fn get(id: Uuid) -> Option<NookTimer> {
    with(|t| t.all.iter().find(|x| x.id == id).cloned())
}
/// Your own, the soonest to end first, then the paused ones.
pub fn going() -> Vec<NookTimer> {
    let mine = with(|t| t.all.iter().filter(|x| x.owner.is_none()).cloned().collect::<Vec<_>>());
    let of = |s: State| mine.iter().filter(move |x| x.state() == s).cloned();
    let mut out: Vec<_> = of(State::Running).collect();
    out.sort_by(|a, b| ends(a).total_cmp(&ends(b)));
    out.extend(of(State::Paused));
    out
}
fn ends(t: &NookTimer) -> f64 {
    t.end_date.map_or(f64::MAX, |d| d.0)
}
pub fn soonest() -> Option<NookTimer> {
    let going = going();
    let paused = going.iter().rfind(|t| t.state() == State::Paused).cloned();
    going.into_iter().next().filter(|t| t.state() == State::Running).or(paused)
}
pub fn badge() -> Option<String> {
    let n = with(|t| t.all.iter().filter(|x| x.state() != State::Finished).count());
    (n > 0).then(|| n.to_string())
}
pub fn linked(to: Uuid) -> Option<NookTimer> {
    with(|t| t.all.iter().find(|x| x.link == Some(to) && x.state() != State::Finished).cloned())
}
pub fn mode() -> Mode {
    with(|t| t.mode)
}
pub fn set_mode(m: Mode) {
    with(|t| t.mode = m);
}
pub fn studied_today() -> f64 {
    with(|t| t.log.total(Date::now(), &Calendar::here()))
}

/// Lengths used lately, newest first.
pub fn recent() -> Vec<f64> {
    prefs::doubles("timer.recent")
}
/// The last length that makes sense on the dial, in minutes.
pub fn last_minutes() -> i32 {
    recent().into_iter().find(|s| *s >= 60.0).unwrap_or(1500.0) as i32 / 60
}

// Changes.

pub fn add(seconds: f64, name: &str, repeat: Option<f64>, link: Option<Uuid>) -> Uuid {
    let mut t = NookTimer::new(name, seconds, Date::now());
    (t.repeat_every, t.link) = (repeat, link);
    if repeat.is_none() && link.is_none() {
        let mut r = recent();
        r.retain(|x| *x != seconds);
        r.insert(0, seconds);
        r.truncate(6);
        prefs::set_doubles("timer.recent", &r);
    }
    insert(t)
}
pub fn add_until(end: Date, name: &str, daily: Option<ClockTime>) -> Uuid {
    let mut t = NookTimer::ending(name, end, Date::now());
    t.daily = daily;
    insert(t)
}
fn insert(new: NookTimer) -> Uuid {
    let id = new.id;
    with(|t| {
        let one = !prefs::bool("timer.multiple");
        t.all.retain(|x| x.state() != State::Finished && !(one && x.owner.is_none()));
        t.all.push(new);
    });
    changed();
    crate::pages::timer::added(id);
    id
}

pub fn study_words(words: &str) {
    let (plan, subject) = StudyPlan::parse_from(
        words,
        prefs::double("timer.studyFocus"),
        prefs::double("timer.studyRest"),
        prefs::int("timer.studyRounds") as i32,
    );
    study(&subject, plan, None);
}
pub fn study(subject: &str, plan: StudyPlan, link: Option<Uuid>) {
    prefs::set_double("timer.studyFocus", plan.focus);
    prefs::set_double("timer.studyRest", plan.rest);
    prefs::set_double("timer.studyRounds", f64::from(plan.rounds));
    // One session at a time: starting another ends the last and keeps what it counted.
    for old in all().iter().filter(|t| t.study.is_some()) {
        stop(old.id);
    }
    let mut t = NookTimer::new(subject, plan.focus, Date::now());
    (t.study, t.link) = (Some(plan), link);
    insert(t);
    let said = if subject.is_empty() { "Study session started".into() } else { format!("Studying {subject}") };
    notch().confirm(said, "graduationcap.fill");
}
/// With the lengths used last.
pub fn study_for(subject: &str, link: Uuid) {
    let (focus, rest) = (prefs::double("timer.studyFocus"), prefs::double("timer.studyRest"));
    study(subject, StudyPlan::new(focus, rest, prefs::int("timer.studyRounds") as i32), Some(link));
}
/// Goes on to the break, or the next round, before it is time.
pub fn skip(id: Uuid) {
    let Some(t) = get(id).filter(|t| t.study.is_some()) else { return };
    count(&t, t.focused(Date::now()));
    update(id, |t| {
        let now = Date::now();
        let Some(next) = t.study.as_ref().and_then(StudyPlan::next) else {
            (t.end_date, t.paused_remaining, t.finished_at) = (None, None, Some(now));
            return;
        };
        t.duration = next.length();
        t.study = Some(next);
        t.restart(now);
    });
}
fn count(t: &NookTimer, seconds: f64) {
    if t.study.as_ref().is_some_and(|s| !s.resting) && seconds >= 60.0 {
        with(|x| {
            x.log.add(seconds, &t.name, Date::now());
            // Losing a line of the study log isn't worth stopping a timer for.
            let _ = x.logs.save(&x.log);
        });
    }
}

pub fn update(id: Uuid, change: impl FnOnce(&mut NookTimer)) {
    if with(|t| t.all.iter_mut().find(|x| x.id == id).map(change)).is_some() {
        changed();
    }
}
pub fn toggle(id: Uuid) {
    let now = Date::now();
    update(id, |t| if t.state() == State::Paused { t.resume(now) } else { t.pause(now) });
}
pub fn restart(id: Uuid) {
    update(id, |t| t.restart(Date::now()));
}
pub fn extend(id: Uuid, by: f64) {
    update(id, |t| t.extend(by, Date::now()));
}
/// Typing a name, which is saved once the typing stops.
pub fn rename(id: Uuid, name: String) {
    with(|t| {
        if let Some(x) = t.all.iter_mut().find(|x| x.id == id) {
            x.name = name;
        }
    });
    app::soon("timer names", 0.6, changed);
}

pub fn stop(id: Uuid) {
    let Some(was) = get(id) else { return };
    count(&was, was.focused(Date::now()));
    with(|t| t.all.retain(|x| x.id != id));
    changed();
    // Its end is a time of day, so one put back is still right. Study time is already counted.
    if was.study.is_none() && was.owner.is_none() {
        let said = if was.name.is_empty() { "Timer stopped".into() } else { format!("{} stopped", was.name) };
        notch().removed(
            &said,
            None,
            Rc::new(move || {
                if get(was.id).is_none() {
                    with(|t| t.all.push(was.clone()));
                    changed();
                }
            }),
        );
    }
}
fn snooze(id: Uuid) {
    let seconds = prefs::double("timer.snoozeMinutes").max(1.0) * 60.0;
    match get(id) {
        Some(t) if !t.repeats() => update(id, |t| {
            t.duration = seconds;
            t.restart(Date::now());
        }),
        t => {
            add(seconds, &t.map(|t| t.name).unwrap_or_default(), None, None);
        }
    }
}

fn changed() {
    save();
    reschedule();
    sync();
    crate::live::changed();
    notch().refresh(true);
}

// Ending.

fn reschedule() {
    let now = Date::now();
    let cal = Calendar::here();
    let fired: Vec<NookTimer> = with(|t| {
        t.next = None;
        let due = t.all.iter_mut().filter(|x| x.end_date.is_some_and(|e| e.0 <= now.0 + 0.05));
        due.map(|x| {
            let was = x.clone();
            x.finish(now, &cal);
            was
        })
        .collect()
    });
    if !fired.is_empty() {
        for t in &fired {
            count(t, t.duration);
        }
        save();
        sync();
        crate::live::changed();
        notch().refresh(true);
        for t in &fired {
            fire(t, t.end_date.is_some_and(|e| now.since(e) > 5.0));
        }
    }
    let next = all().iter().filter_map(|t| t.end_date).min_by(|a, b| a.0.total_cmp(&b.0));
    with(|t| t.next = next.map(|d| app::Alarm::at(d, 0.15, reschedule)));
}

fn fire(t: &NookTimer, late: bool) {
    if t.owner.is_some() {
        return;
    }
    if prefs::bool("timer.alert.sound") && !late {
        alerts::sound();
    }
    if prefs::bool("timer.alert.glow") {
        alerts::glow(alerts::accent("timer.glowColor"));
    }
    if t.study.is_some() {
        round_ended(t);
    } else if prefs::bool("timer.alert.overlay") || t.link.is_some() && prefs::bool("plan.alert.card") {
        let snooze = format!("Snooze {}m", prefs::int("timer.snoozeMinutes").max(1));
        let actions = if t.link.is_none() {
            vec![("snooze", snooze), ("restart", "Restart".into()), ("done", "Done".into())]
        } else {
            vec![("snooze", snooze), ("done", "Not yet".into()), ("markdone", "Mark done".into())]
        };
        let title = if t.name.is_empty() { "Time’s up" } else { &t.name };
        let id = t.id;
        alerts::card("timer", title, &format!("{} timer finished", fmt::short(t.duration)), actions, move |a| {
            handle(a, id)
        });
    }
}
/// `t` is the part that just ended; the timer itself has already moved on.
fn round_ended(t: &NookTimer) {
    let Some(study) = t.study else { return };
    let name = if t.name.is_empty() { "studying" } else { &t.name };
    let now = get(t.id).filter(|n| n.state() != State::Finished).and_then(|n| n.study);
    let (symbol, title, detail, actions) = match now {
        Some(next) if next.resting => (
            "cup.and.saucer.fill",
            "Time for a break".to_owned(),
            format!("{}, then round {} of {}", fmt::short(next.rest), next.round + 1, next.rounds),
            vec![("skip", "Skip the break".into()), ("done", "OK".into())],
        ),
        Some(next) => (
            "graduationcap.fill",
            format!("Back to {name}"),
            format!("Round {} of {}, {}", next.round, next.rounds, fmt::short(next.focus)),
            vec![("end", "Stop here".into()), ("done", "OK".into())],
        ),
        None => (
            "checkmark.seal.fill",
            format!("Finished: {} of {name}", fmt::short(f64::from(study.rounds) * study.focus)),
            "Every round done".into(),
            if t.link.is_none() {
                vec![("again", "Go again".into()), ("done", "Done".into())]
            } else {
                vec![("again", "Go again".into()), ("done", "Not yet".into()), ("markdone", "Mark done".into())]
            },
        ),
    };
    let was = t.clone();
    alerts::card(symbol, &title, &detail, actions, move |a| match a {
        "skip" => skip(was.id),
        "end" => stop(was.id),
        "again" => {
            stop(was.id);
            self::study(&was.name, StudyPlan::new(study.focus, study.rest, study.rounds), was.link);
        }
        a => handle(a, was.id),
    });
}
/// A button on a card, or on a notification.
pub fn handle(action: &str, id: Uuid) {
    match action {
        "snooze" => snooze(id),
        "restart" => restart(id),
        "open" => notch().reveal("timer", false),
        _ => {
            if action == "markdone"
                && let Some(l) = get(id).and_then(|t| t.link)
            {
                super::perform(&Command::new("plan", "done", [l.to_string()]));
            }
            if get(id).is_some_and(|t| t.state() == State::Finished) {
                stop(id);
            }
        }
    }
}

/// Every running timer is a notification waiting in macOS as well.
fn sync() {
    let wanted = if prefs::bool("timer.alert.banner") { all() } else { Vec::new() };
    let now = Date::now();
    let one = |t: &NookTimer| {
        let title = match (&t.study, t.study.as_ref().map(StudyPlan::next)) {
            (Some(_), Some(Some(n))) if n.resting => "Time for a break".to_owned(),
            (Some(_), Some(Some(_))) if t.name.is_empty() => "Back to studying".into(),
            (Some(_), Some(Some(_))) => format!("Back to {}", t.name),
            (Some(_), _) => "Study session finished".into(),
            _ if t.name.is_empty() => "Timer done".into(),
            _ => t.name.clone(),
        };
        let body = if let Some(s) = &t.study {
            s.label()
        } else if let Some(r) = t.repeat_every {
            format!("Every {} · next one starts now", fmt::short(r))
        } else if t.daily.is_some() {
            "Daily reminder".into()
        } else {
            format!("{} timer · {}", fmt::short(t.duration), t.end_date.map(when::time).unwrap_or_default())
        };
        let kind = if t.link.is_none() { "timer" } else { "timer-linked" };
        notices::Notice { tool: "timer", id: t.id.to_string(), kind, title, body, wait: t.remaining(now).max(1.0) }
    };
    let list = wanted.iter().filter(|t| t.state() == State::Running && t.owner.is_none()).map(one).collect();
    notices::replace("timer", list);
}

// Words.

/// What was typed into the timer's box. The words back say what was wrong with it.
pub fn submit(words: &str, mode: Mode) -> Result<(), &'static str> {
    if mode == Mode::Study {
        study_words(words);
        return Ok(());
    }
    let Some((input, name)) = TimeInput::parse_leading(words) else {
        return Err(if mode == Mode::Daily { "Try 9:00, 7:30am or 18:15" } else { "Try 25m, 1h30, 90s or 3:30pm" });
    };
    match (mode, input) {
        (Mode::Once, TimeInput::Duration(s)) => add(s, &name, None, None),
        (Mode::Once, _) => add_until(input.end(Date::now(), &Calendar::here()), &name, None),
        (Mode::Every, TimeInput::Duration(s)) => add(s, &name, Some(s), None),
        (Mode::Every, _) => return Err("Repeat needs a length, like 45m or 2h"),
        (_, TimeInput::Duration(_)) => return Err("Daily needs a time of day, like 9:00 or 7:30am"),
        _ => add_daily(input, &name),
    };
    Ok(())
}
fn add_daily(input: TimeInput, name: &str) -> Uuid {
    let cal = Calendar::here();
    let end = input.end(Date::now(), &cal);
    let p = cal.parts(end);
    add_until(end, name, Some(ClockTime { hour: p.hour, minute: p.minute }))
}

pub fn perform(c: &Command) {
    use crate::cli::tools::{Timing, matching, timing};
    match timing(c) {
        Ok(Timing::Open) => notch().reveal("timer", false),
        Ok(Timing::Start(t, name)) => match t {
            TimeInput::Duration(s) => {
                add(s, &name, None, None);
            }
            TimeInput::Clock(_) => {
                add_until(t.end(Date::now(), &Calendar::here()), &name, None);
            }
        },
        Ok(Timing::Every(s, name)) => {
            add(s, &name, Some(s), None);
        }
        Ok(Timing::Daily(t, name)) => {
            add_daily(t, &name);
        }
        Ok(Timing::Study(words)) => study_words(&words),
        Ok(Timing::Control(verb, target)) => {
            let now = Date::now();
            for id in matching(&target, &all()) {
                match verb.as_str() {
                    "pause" => update(id, |t| t.pause(now)),
                    "resume" => update(id, |t| t.resume(now)),
                    "restart" => restart(id),
                    "skip" => skip(id),
                    _ => stop(id),
                }
            }
        }
        _ => {}
    }
}
