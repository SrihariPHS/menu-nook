//! The timer: a ruler of minutes to turn, a place to type a time, and everything that is running.

use super::parts::{HoodButton, Well, lens_picker, lettered, level_lines, well_field};
use crate::{
    app,
    notch::notch,
    prefs,
    tools::timer::{self, Mode},
    ui::{
        Align, Grab, Kind, Node, QUIET, Weight, black, col, field, intern,
        motion::{self, Playing, Spring},
        node::Painter,
        over, row, space, text, white,
    },
    when,
};
use nook_core::{
    Date, Point, Size, Uuid, fmt,
    gesture::Phase,
    hood::{MINUTES, index_of, labelled, landing, rubber},
    lens::{Lens, Mark},
    timer::{NookTimer, State, StudyPlan},
};
use std::{cell::RefCell, rc::Rc};

const PITCH: f64 = 17.0;
/// The ruler, and the numbers under it.
const RULER: f64 = 66.0;
const TALL: f64 = 84.0;
const LAST: usize = MINUTES.len() - 1;

#[derive(Default)]
struct Dial {
    set: bool,
    position: f64,
    /// Where it was taken hold of.
    held: Option<f64>,
    /// How fast it was going, in stops a second, and when that was.
    speed: (f64, f64),
    felt: Option<usize>,
    settling: Option<Playing>,
    /// Setting another while one runs.
    another: bool,
    words: String,
    hint: Option<String>,
    fresh: Option<Uuid>,
}
thread_local! {
    static DIAL: RefCell<Dial> = RefCell::default();
}
fn dial<R>(f: impl FnOnce(&mut Dial) -> R) -> R {
    DIAL.with_borrow_mut(|d| {
        if !d.set {
            d.set = true;
            d.position = index_of(timer::last_minutes().max(1)) as f64;
        }
        f(d)
    })
}
fn stop_at(p: f64) -> usize {
    p.round().clamp(0.0, LAST as f64) as usize
}
fn minutes() -> i32 {
    MINUTES[dial(|d| stop_at(d.position))]
}

// Turning it.

fn turn(p: f64) {
    let (new, was) = dial(|d| {
        d.position = p;
        (stop_at(p), d.felt)
    });
    // Resting on the line between two marks must not tick back and forth.
    if was != Some(new) && was.is_none_or(|w| (p - w as f64).abs() > 0.64) {
        if was.is_some() {
            app::tick(labelled(MINUTES[new]));
        }
        dial(|d| d.felt = Some(new));
    }
    notch().refresh(false);
}
fn settle(to: usize) {
    let (from, felt) = dial(|d| (d.position, d.felt.replace(to)));
    if felt != Some(to) {
        app::tick(labelled(MINUTES[to]));
    }
    let far = to as f64 - from;
    let spring: Spring = motion::tuned(0.44, 0.16);
    if !motion::moves() || far == 0.0 {
        dial(|d| (d.position, d.settling) = (to as f64, None));
        return notch().refresh(false);
    }
    let length = spring.settles().min(0.9);
    let playing = motion::play(length, move |t| {
        let at = if t >= length { to as f64 } else { from + spring.value(far, 0.0, t) };
        dial(|d| d.position = at);
        notch().refresh(false);
    });
    dial(|d| d.settling = Some(playing));
}

pub fn scrolled(dx: f64, dy: f64, phase: Phase) {
    match phase {
        Phase::Began => dial(|d| d.settling = None),
        Phase::Changed if dx.abs() >= dy.abs() && dx != 0.0 => {
            dial(|d| d.settling = None);
            turn(rubber(dial(|d| d.position) - dx / PITCH, MINUTES.len()));
        }
        _ => {}
    }
    // Comes to rest on a mark once the fingers, and what is left of their push, have stopped.
    app::soon("dial", 0.09, || {
        if dial(|d| d.held.is_none() && d.settling.is_none()) {
            settle(stop_at(dial(|d| d.position)));
        }
    });
}
pub fn hold() {
    dial(|d| {
        d.settling = None;
        d.held = Some(d.position);
        d.speed = (0.0, motion::now());
    });
}
pub fn drag(x: f64) {
    let now = motion::now();
    let to = dial(|d| {
        let to = rubber(d.held.unwrap_or(d.position) - x / PITCH, MINUTES.len());
        let dt = (now - d.speed.1).max(0.004);
        // Mostly what it did just now, smoothed a little.
        d.speed = (d.speed.0 * 0.4 + (to - d.position) / dt * 0.6, now);
        to
    });
    turn(to);
}
pub fn let_go() {
    let (at, speed) = dial(|d| {
        d.held = None;
        // Stopped before letting go: it isn't a flick.
        (d.position, if motion::now() - d.speed.1 > 0.08 { 0.0 } else { d.speed.0 })
    });
    settle(landing(at, speed, MINUTES.len()));
}

// Keys.

fn shown(sets: bool) -> Option<NookTimer> {
    if sets || dial(|d| d.another) { None } else { timer::soonest() }
}
/// ↑ and ↓: more or less, of what is running or of what is being set.
pub fn step(sets: bool, by: i32) {
    if let Some(t) = shown(sets) {
        if !t.repeats() && (by < 0 || t.remaining(Date::now()) > 60.0) {
            timer::extend(t.id, f64::from(-by) * 60.0);
        }
    } else {
        settle((dial(|d| stop_at(d.position)) as i32 - by).clamp(0, LAST as i32) as usize);
    }
}
pub fn enter(sets: bool) -> bool {
    match shown(sets) {
        Some(t) => timer::toggle(t.id),
        None => begin(sets),
    }
    true
}
fn begin(sets: bool) {
    if sets && timer::mode() == Mode::Study {
        return study();
    }
    timer::add(f64::from(minutes()) * 60.0, "", None, None);
    dial(|d| d.another = false);
}
fn study() {
    // Lengths typed with the subject win over the dial.
    let words = dial(|d| std::mem::take(&mut d.words));
    let (rest, rounds) = (prefs::double("timer.studyRest"), prefs::int("timer.studyRounds") as i32);
    let (plan, subject) = StudyPlan::parse_from(&words, f64::from(minutes()) * 60.0, rest, rounds);
    timer::study(&subject, plan, None);
}

pub fn typed(words: String, enter: bool) {
    if !enter {
        dial(|d| (d.words, d.hint) = (words, None));
        return notch().refresh(true);
    }
    let mode = timer::mode();
    if mode == Mode::Study {
        return study();
    }
    if words.trim().is_empty() {
        return;
    }
    match timer::submit(&words, mode) {
        Ok(()) => {
            timer::set_mode(Mode::Once);
            dial(|d| d.words.clear());
        }
        Err(why) => {
            app::announce(why);
            dial(|d| d.hint = Some(why.into()));
        }
    }
    notch().refresh(true);
}

/// One has just begun: it says when it ends, and is lit for a moment.
pub fn added(id: Uuid) {
    let Some(t) = timer::get(id) else { return };
    let hint = t.end_date.filter(|_| t.study.is_none()).map(|end| {
        let name = if t.name.is_empty() { fmt::short(t.duration) } else { t.name.clone() };
        format!("Started {name}. It ends at {}.", when::time(end))
    });
    dial(|d| (d.fresh, d.hint) = (Some(id), hint));
    app::soon("fresh timer", 2.4, || {
        dial(|d| {
            d.fresh = None;
            d.hint = d.hint.take().filter(|h| !h.starts_with("Started"));
        });
        notch().refresh(true);
    });
}
pub fn rest() {
    app::never("dial");
    dial(|d| (d.another, d.settling, d.held) = (false, None, None));
}

/// Seconds until something here reads differently.
pub fn next_tick() -> Option<f64> {
    let now = Date::now();
    let left = timer::all().into_iter().filter(|t| t.state() == State::Running).map(|t| t.remaining(now));
    left.map(|l| (l - (l.ceil() - 1.0)).clamp(0.02, 1.0) + 0.005).min_by(f64::total_cmp)
}

// The ruler.

struct Ruler {
    marks: Vec<Mark>,
    /// Half the glass's size.
    pill: (f32, f32),
}
impl Painter for Ruler {
    fn sign(&self) -> u64 {
        let all = self.marks.iter().flat_map(|m| [m.x, m.half.1, m.colour[2], m.colour[3]]);
        all.chain([self.pill.0]).fold(7, |s, v| s.rotate_left(5).wrapping_mul(31) ^ u64::from(v.to_bits()))
    }
    fn paint(&self, out: &mut [u8], width: usize, height: usize, stride: usize, scale: f64) {
        let middle = (width as f32 / scale as f32 / 2.0, 32.0);
        Lens::new(self.marks.clone(), middle, self.pill).draw(out, width, height, stride, scale as f32);
    }
}

/// Where so many minutes are on it.
fn place_of(m: f64) -> f64 {
    if m <= 1.0 {
        return m - 1.0;
    }
    let i = MINUTES.iter().rposition(|x| f64::from(*x) <= m).unwrap_or(0);
    let Some(next) = MINUTES.get(i + 1) else { return LAST as f64 };
    i as f64 + (m - f64::from(MINUTES[i])) / f64::from(next - MINUTES[i])
}

/// Marks passing under the glass are bent by it: pushed apart, taller and brighter.
fn ruler(width: f64, position: f64, lit: bool, countdown: bool) -> Node {
    let held = if countdown {
        0.0
    } else if dial(|d| d.held.is_some()) {
        1.0
    } else {
        0.0
    };
    let mid = width / 2.0;
    let mut marks = Vec::new();
    let mut inside = Vec::new();
    for (i, m) in MINUTES.iter().enumerate() {
        let flat = (i as f64 - position) * PITCH;
        if flat.abs() > mid + 3.0 * PITCH {
            continue;
        }
        // A swell that travels with your hand: the line under it stands tallest, its neighbours rise and step aside.
        let swell = (-(flat / 25.0).powi(2)).exp();
        let d = flat + flat * swell * 0.22;
        let (major, edge) = (labelled(*m), ((mid - d.abs()) / 40.0).clamp(0.0, 1.0));
        let passed = countdown && (i as f64) < position + 0.02;
        let warm = (swell * 1.5).min(1.0).max(if passed { 0.85 } else { 0.0 });
        let strong = 0.32 + if major { 0.18 } else { 0.0 } + 0.68 * swell.max(if passed { 0.5 } else { 0.0 });
        let alpha = (strong * edge * if lit { 1.0 } else { 0.88 }).min(1.0);
        let ink = |v: f64| (1.0 - warm + v * warm) as f32;
        let tall = if major { 18.0 } else { 11.0 } * (1.0 - swell) + 36.0 * swell;
        marks.push(Mark {
            x: (mid + d) as f32,
            half: ((1.7 + 0.7 * swell) as f32, (tall / 2.0) as f32),
            colour: [1.0, ink(0.645), ink(0.30), alpha as f32],
        });
        if major {
            let words = match m {
                m if *m < 60 => m.to_string(),
                m if m % 60 == 0 => format!("{}h", m / 60),
                m => format!("{}½h", m / 60),
            };
            // To half a point, so turning it doesn't ask for a new size of letter each time.
            let size = ((11.0 + swell * 2.0) * 2.0).round() / 2.0;
            let word = over(vec![text(words, size, Weight::Semibold)]).size(44.0, 18.0).at(Align::Start, Align::Start);
            inside.push(
                word.shift(mid + d - 22.0, 66.0).opacity((0.62 + swell * 0.4).min(1.0) * edge).key(format!("m{m}")),
            );
        }
    }
    let pill = ((40.0 + 4.0 * held) as f32, (23.0 + 2.0 * held) as f32);
    let glass =
        Node::new(Kind::Paint(Rc::new(Ruler { marks, pill }))).size(width, RULER).at(Align::Start, Align::Start);
    inside.insert(0, glass);
    over(inside).size(width, TALL).key("ruler")
}

// The dial, on Home and on its own page.

pub fn zone(size: Size, sets: bool) -> Node {
    let going = timer::going();
    let inner = match shown(sets) {
        Some(_) if going.len() > 1 => several(&going),
        Some(t) => running(&t, size.width),
        None => setting(size.width, sets, !going.is_empty()),
    };
    inner.size(size.width, size.height)
}

fn setting(width: f64, sets: bool, some: bool) -> Node {
    let m = minutes();
    let mut head = vec![
        lettered(m.to_string(), 48.0, "notch.numbers").digits().firm(),
        text("min", 15.0, Weight::Medium).ink(QUIET).shift(0.0, 9.0),
        space(4.0),
    ];
    if !sets && some {
        let back = HoodButton::new("Back to the timers running", "xmark");
        head.push(back.node(|| {
            dial(|d| d.another = false);
            notch().refresh(true);
        }));
    }
    let name = if sets && timer::mode() == Mode::Study {
        format!("Start studying for {m} minutes")
    } else {
        format!("Start {m} minute timer")
    };
    let play =
        over(vec![crate::ui::icon("play.fill", 15.0, Weight::Bold).ink(black(1.0))]).size(42.0, 42.0).round(21.0);
    head.push(
        play.fill(white(0.92))
            .hot(white(1.0))
            .press(0.86, move || begin(sets))
            .label(name)
            .help("Start  Return")
            .firm()
            .key("play"),
    );
    let ruler =
        ruler(width, dial(|d| d.position), true, false).grab(Grab::Dial).label(format!("Timer length, {m} minutes"));
    col(0.0, vec![row(5.0, head).pad(4.0, 0.0).grow().h(50.0), space(0.0), ruler]).key("setting")
}

fn pause_button(t: &NookTimer) -> HoodButton {
    let paused = t.state() == State::Paused;
    HoodButton::new(
        if paused { "Resume timer" } else { "Pause timer" },
        if paused { "play.fill" } else { "pause.fill" },
    )
}

fn running(t: &NookTimer, width: f64) -> Node {
    let (paused, left, id) = (t.state() == State::Paused, t.remaining(Date::now()), t.id);
    let name = match (&t.name, paused) {
        (n, _) if !n.is_empty() => n.clone(),
        (_, true) => "Paused".into(),
        _ => "Running".into(),
    };
    let clock = fmt::clock(left);
    let size = if clock.len() > 5 { 32.0 } else { 42.0 };
    let words = col(
        0.0,
        vec![
            lettered(clock, size, "notch.numbers").digits().opacity(if paused { 0.6 } else { 1.0 }),
            text(name, 11.5, Weight::Medium).ink(QUIET),
        ],
    );
    let head = vec![
        words,
        space(0.0),
        HoodButton::new("Set another timer", "plus").node(|| {
            dial(|d| d.another = true);
            notch().refresh(true);
        }),
        pause_button(t).filled(true).node(move || timer::toggle(id)),
        HoodButton::new("End timer", "stop.fill").node(move || timer::stop(id)),
    ];
    // What's left runs down the same ruler it was set on.
    let ruler = ruler(width, place_of(left / 60.0), !paused, true);
    col(0.0, vec![row(6.0, head).pad(4.0, 0.0).grow(), space(6.0), ruler]).key("running")
}

fn several(all: &[NookTimer]) -> Node {
    let new = HoodButton::new("New timer", "plus").labelled().node(|| {
        dial(|d| d.another = true);
        notch().refresh(true);
    });
    let count = text(format!("{} timers", all.len()), 12.0, Weight::Semibold).ink(QUIET);
    let head = row(0.0, vec![count, space(4.0), new]).pads(0.0, 0.0, 0.0, 4.0).grow();
    let rows = all.iter().map(|t| {
        let (id, paused) = (t.id, t.state() == State::Paused);
        let clock = lettered(fmt::clock(t.remaining(Date::now())), 23.0, "notch.numbers").digits().firm();
        let inside = vec![
            clock.opacity(if paused { 0.6 } else { 1.0 }),
            text(t.name.clone(), 12.0, Weight::Medium).ink(QUIET),
            space(0.0),
            pause_button(t).node(move || timer::toggle(id)),
            HoodButton::new("End timer", "xmark").node(move || timer::stop(id)),
        ];
        row(6.0, inside).pads(0.0, 5.0, 0.0, 11.0).h(38.0).grow().fill(white(0.07)).round(13.0).key(id)
    });
    col(6.0, vec![head, col(4.0, rows.collect()).scroll("going").grow().tall()]).key("several")
}

/// Home's, when it is made small.
pub fn small(size: Size) -> Node {
    let tall = size.height > size.width;
    let tiny = size.width < 86.0 && size.height < 86.0;
    let number = (size.width * 0.34).min(size.height * 0.5).clamp(20.0, 28.0);
    let mut inside = Vec::new();
    if let Some(t) = timer::soonest() {
        let id = t.id;
        let clock = lettered(fmt::clock(t.remaining(Date::now())), if tiny { 16.0 } else { number }, "notch.numbers");
        inside.push(clock.digits());
        if !tiny {
            inside.push(space(0.0));
            inside.push(pause_button(&t).filled(true).node(move || timer::toggle(id)));
        }
    } else {
        let m = minutes();
        inside.push(lettered(m.to_string(), number, "notch.numbers").digits());
        if size.width >= 130.0 {
            inside.push(text("min", 12.0, Weight::Medium).ink(QUIET));
        }
        if !tiny {
            inside.push(space(0.0));
            inside.push(
                HoodButton::new(format!("Start {m} minute timer"), "play.fill").filled(true).node(|| begin(false)),
            );
        }
    }
    let n = if tall { col(8.0, inside).align(Align::Middle) } else { row(6.0, inside) };
    super::parts::small_tile(n, "timer", "Timer", size)
}

// Its page.

pub fn page() -> Node {
    let mode = timer::mode();
    let (words, hint, fresh) = dial(|d| (d.words.clone(), d.hint.clone(), d.fresh));
    let dial_box =
        over(vec![zone(Size::new(272.0, 148.0), true)]).size(300.0, 176.0).well(22.0, false).grab(Grab::Swipe("dial"));
    let modes: Vec<(String, String)> = Mode::ALL.iter().map(|m| (m.1.into(), m.1.into())).collect();
    let (_, name, prompt) = Mode::ALL[mode as usize];
    let pick = lens_picker("Kind of timer", 320.0, &modes, name, |id| {
        if let Some(m) = Mode::ALL.iter().find(|m| m.1 == id) {
            timer::set_mode(m.0);
            dial(|d| d.hint = None);
            notch().refresh(true);
            notch().focus("timer");
        }
    });
    let mut side = vec![pick, well_field("timer", prompt, "timer", &words, vec![])];
    if mode == Mode::Study {
        side.extend(rounds());
    } else {
        let told = hint.is_some();
        let hint = hint.unwrap_or_else(|| "Type a time, and a name if you like: “45m stretch”.".into());
        side.push(
            text(hint, 12.0, Weight::Medium).ink(white(if told { 1.0 } else { 0.78 })).pad(4.0, 0.0).lines(2).grow(),
        );
        side.push(space(0.0));
        let recent = timer::recent().into_iter().take(4).map(|s| {
            let b = HoodButton::new(fmt::short(s), "arrow.counterclockwise").labelled();
            b.node(move || {
                timer::add(s, "", None, None);
            })
        });
        side.push(row(6.0, recent.collect()));
    }
    let mut out = vec![row(10.0, vec![dial_box, col(10.0, side).size(320.0, 176.0)])];
    let all = timer::all();
    if !all.is_empty() {
        let rows = all.iter().map(|t| line(t, fresh == Some(t.id)));
        out.push(col(8.0, rows.collect()).max_h(250.0).scroll("timers").grow().rounded(18.0).key("timers"));
    }
    out.extend(super::plan::next_to_start());
    col(10.0, out).w(630.0)
}

fn rounds() -> Vec<Node> {
    let one = |title: &'static str, key: &'static str, all: &[(f64, String)], now: f64| {
        let all: Vec<_> = all.iter().map(|(v, l)| (v.to_string(), l.clone())).collect();
        let pick = lens_picker(title, 258.0, &all, &now.to_string(), move |v| {
            prefs::set_double(key, v.parse().unwrap_or(now));
            notch().refresh(true);
        });
        row(8.0, vec![text(title, 12.0, Weight::Semibold).w(50.0), pick]).pads(0.0, 0.0, 0.0, 4.0)
    };
    let count = prefs::double("timer.studyRounds");
    let rounds = [1, 2, 3, 4, 6].map(|n| (f64::from(n), n.to_string()));
    let rests = [3, 5, 10, 15].map(|n| (f64::from(n) * 60.0, format!("{n} min")));
    let mut out = vec![one("Rounds", "timer.studyRounds", &rounds, count)];
    // One round has no break in it.
    if count > 1.0 {
        out.push(one("Break", "timer.studyRest", &rests, prefs::double("timer.studyRest")));
    }
    let today = timer::studied_today();
    if today >= 60.0 {
        out.push(text(format!("{} studied today", fmt::short(today)), 11.5, Weight::Medium).ink(QUIET).pad(4.0, 0.0));
    }
    out
}

fn line(t: &NookTimer, fresh: bool) -> Node {
    let (id, now) = (t.id, Date::now());
    let (paused, done) = (t.state() == State::Paused, t.state() == State::Finished);
    let mut detail = Vec::new();
    detail.extend(t.study.as_ref().map(StudyPlan::label));
    match t.state() {
        State::Running => {
            let at = t.end_date.map(when::time).unwrap_or_default();
            detail.push(format!("{} {at}", if t.study.is_none() { "Ends" } else { "ends" }));
        }
        State::Paused => detail.push("Paused".into()),
        State::Finished => detail.extend(t.finished_at.map(|f| format!("Finished {}", when::time(f)))),
    }
    detail.extend(t.repeat_every.map(|s| format!("every {}", fmt::short(s))));
    detail.extend(t.daily.as_ref().map(|d| format!("daily at {}:{:02}", d.hour, d.minute)));
    let clock = if done { "Done".into() } else { fmt::clock(t.remaining(now)) };
    let name = field(intern(&format!("name {id}")), "Add a name", t.name.clone(), 13.5);
    let mut buttons = Vec::new();
    if done {
        buttons.push(
            HoodButton::new("Start again", "arrow.counterclockwise").filled(true).node(move || timer::restart(id)),
        );
    } else {
        buttons.push(match &t.study {
            Some(s) => {
                let words = if s.resting { "Skip the break" } else { "Finish this round now" };
                HoodButton::new(words, "forward.end.fill").node(move || timer::skip(id))
            }
            None => HoodButton::new("Add a minute", "plus").node(move || timer::extend(id, 60.0)),
        });
        buttons.push(pause_button(t).filled(true).node(move || timer::toggle(id)));
    }
    if !done && t.owner.is_none() && prefs::bool("notch.activity") {
        let on = crate::live::shows(id);
        let (words, symbol) = if on {
            ("Hide when the notch is closed", "eye.fill")
        } else {
            ("Show when the notch is closed", "eye.slash")
        };
        buttons.push(HoodButton::new(words, symbol).node(move || crate::live::pick(id, !on)));
    }
    buttons.push(HoodButton::new(if done { "Dismiss" } else { "Stop" }, "xmark").node(move || timer::stop(id)));
    let progress = if done { 1.0 } else { t.progress(now) };
    let inside = vec![
        lettered(clock, 28.0, "notch.numbers").digits().opacity(if paused { 0.6 } else { 1.0 }).w(122.0),
        col(2.0, vec![name, text(detail.join(", "), 11.5, Weight::Medium).ink(QUIET)]).grow(),
        level_lines(progress, 13, 110.0, 24.0),
        row(6.0, buttons).firm(),
    ];
    row(14.0, inside).pads(0.0, 12.0, 0.0, 16.0).h(60.0).grow().well(18.0, fresh).key(id)
}

/// Pulled mostly down, a timer comes off the dial instead of the dial turning.
pub fn comes_off(by: Point) -> bool {
    -by.y > 3.0 && -by.y > by.x.abs() * 1.3
}
