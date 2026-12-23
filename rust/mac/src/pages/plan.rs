//! What to do on the left, what to keep on the right. Both can be typed into at once: nothing to choose first.

use super::parts::{HoodButton, chip, hood_text, well_field};
use crate::{
    app,
    notch::notch,
    prefs,
    tools::{plan, remind, timer},
    ui::{
        Align, Node, ORANGE, QUIET, Weight, col, field, icon,
        menu::{self, Line, line},
        node::Act,
        over, row, space, text, white,
    },
    when,
};
use nook_core::{
    Calendar, Date, Size, Uuid, fmt,
    plan::{Kind, PlanAbout, PlanItem, REMEMBER_DAYS, RemindWhen},
    timer::State,
};
use std::{cell::RefCell, rc::Rc};

const LEFT: f64 = 384.0;
const RIGHT: f64 = 268.0;
const TALL: f64 = 330.0;

#[derive(Default)]
struct Page {
    /// Which of the two boxes typing goes to.
    note: bool,
    /// The one opened in place.
    expanded: Option<Uuid>,
    /// The one the arrows are on.
    picked: Option<Uuid>,
    shows_done: bool,
    step: String,
    /// A time being typed for the one that is open.
    when: Option<String>,
    copied: bool,
}
thread_local! {
    static PAGE: RefCell<Page> = RefCell::default();
}
fn with<R>(f: impl FnOnce(&mut Page) -> R) -> R {
    PAGE.with_borrow_mut(f)
}

pub fn turn(k: Kind) {
    with(|p| p.note = k == Kind::Note);
}
/// Opens one in place.
pub fn show(i: &PlanItem) {
    turn(i.kind);
    with(|p| p.expanded = Some(i.id));
}
pub fn first_field() -> &'static str {
    if with(|p| p.note) { "plan note" } else { "plan todo" }
}
fn expand(id: Uuid) {
    with(|p| {
        p.expanded = (p.expanded != Some(id)).then_some(id);
        (p.step, p.when) = (String::new(), None);
    });
    notch().refresh(true);
}
pub fn rest() {
    with(|p| (p.picked, p.shows_done, p.when) = (None, false, None));
}

// Typing.

pub fn typed(id: &str, words: String, enter: bool) {
    let open = with(|p| p.expanded);
    match (id, open) {
        ("plan todo" | "plan note", _) => {
            let (key, kind) =
                if id == "plan note" { ("plan.noteDraft", Kind::Note) } else { ("plan.draft", Kind::Todo) };
            if !enter {
                prefs::set_string(key, &words);
            } else if plan::add(&words, kind).is_some() {
                prefs::set_string(key, "");
                app::tick(false);
            }
        }
        ("plan title", Some(i)) if !enter => plan::typing(i, |p| p.title = words),
        ("plan body", Some(i)) if !enter => plan::typing(i, |p| p.body = words),
        ("plan title" | "plan body", _) => notch().put_down(),
        ("plan step", Some(i)) => {
            if enter {
                plan::add_step(i, &words);
            }
            with(|p| p.step = if enter { String::new() } else { words });
        }
        ("plan when", Some(i)) => {
            if !enter {
                with(|p| p.when = Some(words));
            } else if let Some(at) = remind::at(&words) {
                with(|p| p.when = None);
                plan::remind(i, Some(at));
            }
        }
        _ => {}
    }
    notch().refresh(true);
}

/// ↑ and ↓ through both columns.
pub fn step(by: i32) {
    let rows: Vec<Uuid> = plan::open().iter().chain(&plan::notes()).map(|i| i.id).collect();
    if rows.is_empty() {
        return;
    }
    let to = with(|p| {
        let at = p.picked.and_then(|p| rows.iter().position(|r| *r == p));
        let to = at.map_or(0, |a| (a as i32 + by).clamp(0, rows.len() as i32 - 1) as usize);
        p.picked = Some(rows[to]);
        rows[to]
    });
    notch().refresh(true);
    app::after(0.02, move || {
        for list in ["todos", "notes"] {
            notch().with(crate::notch::stage::Part::Page, |c| c.reveal(list, &to.to_string()));
        }
    });
}
pub fn enter() -> bool {
    let Some(i) = with(|p| p.picked).and_then(plan::get) else { return false };
    if i.kind == Kind::Todo {
        plan::toggle_done(i.id)
    } else {
        expand(i.id)
    }
    true
}
/// Something here counts down.
pub fn counts() -> bool {
    timer::all().iter().any(|t| t.link.is_some() && t.state() == State::Running)
}

// The page.

pub fn page() -> Node {
    let (open, notes) = (plan::open(), plan::notes());
    let draft = prefs::string("plan.draft");
    let tag = remind::at(&draft).map(|d| hood_text(when::due(d), 12.0).ink(QUIET).firm().key("tag"));
    let left = vec![
        well_field("plan todo", "Add a to-do, like “call mum 4pm”", "plus", &draft, tag.into_iter().collect()),
        column("todos", todo_rows(&open)),
    ];
    let rows = if notes.is_empty() { vec![empty("No notes yet")] } else { notes.iter().map(line_of).collect() };
    let right = vec![
        well_field("plan note", "Write a note", "square.and.pencil", &prefs::string("plan.noteDraft"), vec![]),
        column("notes", rows),
    ];
    row(16.0, vec![col(10.0, left).w(LEFT), col(10.0, right).w(RIGHT)]).align(Align::Start)
}

fn column(id: &'static str, rows: Vec<Node>) -> Node {
    let rows = col(2.0, rows).grow();
    let tall = rows.measure(if id == "todos" { LEFT } else { RIGHT }).height;
    col(0.0, vec![rows]).scroll(id).grow().h(tall.clamp(150.0, TALL))
}
fn empty(words: &str) -> Node {
    text(words, 13.0, Weight::Medium).ink(white(0.7)).pad(10.0, 8.0)
}
fn heading(words: &str) -> Node {
    text(words, 11.5, Weight::Semibold).ink(white(0.7)).pad(10.0, 3.0).key(format!("h {words}"))
}
fn quiet(words: String, act: impl Fn() + 'static) -> Node {
    row(0.0, vec![text(words.clone(), 11.5, Weight::Medium).ink(white(0.7))]).h(24.0).press(0.96, act).label(words)
}

fn todo_rows(open: &[PlanItem]) -> Vec<Node> {
    let end = Calendar::here().day_after(Date::now(), 1);
    let (today, rest): (Vec<_>, Vec<_>) = open.iter().partition(|i| i.remind_at.is_some_and(|d| d < end));
    let done: Vec<PlanItem> = plan::todos().into_iter().filter(|i| i.is_done() && !plan::settles(i.id)).collect();
    let shows_done = with(|p| p.shows_done);
    let mut out = Vec::new();
    if open.is_empty() && !shows_done {
        out.push(empty("Nothing to do"));
    }
    if !today.is_empty() {
        out.push(heading("Today"));
        out.extend(today.into_iter().map(line_of));
        if !rest.is_empty() {
            out.push(heading("To do").pads(8.0, 0.0, 0.0, 10.0));
        }
    }
    out.extend(rest.into_iter().map(line_of));
    if !done.is_empty() {
        let words = if shows_done { "Hide finished".into() } else { format!("{} finished", done.len()) };
        let mut line = vec![quiet(words, || {
            with(|p| p.shows_done = !p.shows_done);
            notch().refresh(true);
        })];
        if shows_done {
            line.push(quiet("Clear".into(), || {
                with(|p| p.shows_done = false);
                plan::clear_finished();
            }));
        }
        out.push(row(16.0, line).pads(8.0, 10.0, 0.0, 10.0).key("finished"));
        if shows_done {
            out.extend(done.iter().map(line_of));
        }
    }
    out
}

fn tight(symbol: &'static str, words: impl Into<String>) -> Node {
    row(3.0, vec![icon(symbol, 9.5, Weight::Medium).ink(white(0.7)), hood_text(words, 11.5).ink(white(0.7))])
}

/// The circle that ticks it off.
fn circle(i: &PlanItem, size: f64) -> Node {
    let (id, done) = (i.id, i.is_done());
    let mark = icon(if done { "checkmark.circle.fill" } else { "circle" }, size, Weight::Medium);
    let name = if done { format!("Mark {} not done", i.title) } else { format!("Mark {} done", i.title) };
    over(vec![mark.ink(white(if done { 1.0 } else { 0.72 }))])
        .size(size + 5.0, size + 5.0)
        .press(0.8, move || plan::toggle_done(id))
        .label(name)
        .firm()
}

fn line_of(i: &PlanItem) -> Node {
    let id = i.id;
    let (open, picked) = with(|p| (p.expanded == Some(id), p.picked == Some(id)));
    let todo = i.kind == Kind::Todo;
    let mut head = Vec::new();
    if todo {
        head.push(circle(i, 17.0));
    } else if i.pinned || i.remember.is_some() {
        let s = if i.pinned { "pin.fill" } else { "brain.head.profile" };
        head.push(over(vec![icon(s, 12.0, Weight::Semibold)]).w(16.0).firm());
    }
    let struck = todo && i.is_done();
    if open {
        head.push(field("plan title", "Title", i.title.clone(), 14.0).lines(4).label("Title"));
        head.push(
            over(vec![icon("chevron.up", 10.0, Weight::Bold).ink(QUIET)])
                .size(22.0, 22.0)
                .press(0.86, move || expand(id))
                .label("Close")
                .firm(),
        );
    } else {
        let name = if i.title.is_empty() { "Untitled" } else { &i.title };
        let words = text(name, 14.0, Weight::Semibold).ink(white(if struck { 0.7 } else { 1.0 }));
        let wide = words.measure(f64::INFINITY).width.min(if todo { 290.0 } else { 220.0 });
        let mut title = vec![words.at(Align::Start, Align::Middle)];
        if struck {
            title.push(over(vec![]).size(wide, 1.3).fill(white(0.7)).at(Align::Start, Align::Middle).key("struck"));
        }
        let mut words = vec![over(title)];
        words.extend(meta(i));
        head.push(col(2.0, words).grow());
        head.extend(trailing(i));
    }
    let mut inside = vec![row(10.0, head).grow().align(if open { Align::Start } else { Align::Middle })];
    if open {
        inside.push(detail(i));
    }
    let lit = if open || picked { 0.12 } else { 0.0 };
    let n = col(10.0, inside)
        .pad(10.0, if open { 11.0 } else { 8.0 })
        .grow()
        .round(if open { 18.0 } else { 12.0 })
        .fill(white(lit))
        .opacity(if struck && !open && !plan::settles(id) { 0.6 } else { 1.0 })
        .menu({
            let i = i.clone();
            move || options(&i)
        })
        .key(id);
    if open { n } else { n.hot(white(lit.max(0.08))).press(0.985, move || expand(id)).label(spoken(i)) }
}
fn spoken(i: &PlanItem) -> String {
    let at = i.live().map(|d| format!(", {}", when::due(d))).unwrap_or_default();
    format!("{}{at}{}", if i.title.is_empty() { "Untitled" } else { &i.title }, if i.is_done() { ", done" } else { "" })
}

fn source(a: &PlanAbout) -> String {
    let Some(url) = &a.url else { return format!("Open {}", a.app.as_deref().unwrap_or("it")) };
    if let Some(path) = url.strip_prefix("file://") {
        let name = path.rsplit('/').find(|p| !p.is_empty()).unwrap_or(path);
        return nook_core::command::decode(name).unwrap_or_else(|| name.into());
    }
    let host = nook_core::link::Link::parse(url).filter(|l| l.is_web()).map(|l| l.host.replace("www.", ""));
    host.unwrap_or_else(|| "Open".into())
}

/// A second line, only when there is something worth saying.
fn meta(i: &PlanItem) -> Option<Node> {
    let mut out = Vec::new();
    if let Some(t) = timer::linked(i.id).filter(|_| i.kind == Kind::Todo) {
        let symbol = if t.state() == State::Paused { "pause.fill" } else { "timer" };
        let left = hood_text(fmt::clock(t.remaining(Date::now())), 11.5).digits().ink(ORANGE).firm();
        out.push(row(3.0, vec![icon(symbol, 9.5, Weight::Medium).ink(ORANGE), left]));
    }
    let about = i.about.as_ref().filter(|a| remind::opens(a));
    if i.when_app.is_some() && !i.is_done() {
        let app = i.about.as_ref().and_then(|a| a.app.as_deref()).unwrap_or("the app");
        out.push(tight("arrow.uturn.backward", format!("Next time in {app}")));
    }
    if let Some(a) = about {
        let to = a.clone();
        let go = tight("arrow.up.right", source(a)).press(0.95, move || {
            remind::open(&to);
        });
        out.push(go.label("Open what this is about").help("Open what this is about"));
    }
    if !i.steps.is_empty() {
        let did = i.steps.iter().filter(|s| s.done).count();
        out.push(tight("list.bullet", format!("{did} of {}", i.steps.len())).firm());
    }
    if !i.body.is_empty() {
        let first: String = i.body.chars().take(160).map(|c| if c == '\n' { ' ' } else { c }).collect();
        out.push(hood_text(first, 11.5).ink(white(0.7)));
    }
    (!out.is_empty()).then(|| row(8.0, out).grow())
}

fn trailing(i: &PlanItem) -> Option<Node> {
    let (id, now) = (i.id, Date::now());
    if i.kind == Kind::Note && i.is_due(now) {
        return Some(chip("Revised", "", move || plan::revised(id)));
    }
    let at = i.live()?;
    let ink = if at <= now { ORANGE } else { white(0.74) };
    Some(hood_text(when::due(at), 12.0).digits().ink(ink).firm())
}

// Opened up: free words, steps, a reminder and what to do with it.

fn detail(i: &PlanItem) -> Node {
    let id = i.id;
    let prompt = if i.kind == Kind::Todo { "Add details…" } else { "Write more…" };
    let mut out = vec![field("plan body", prompt, i.body.clone(), 12.5).lines(8).ink(QUIET)];
    let mut steps: Vec<Node> = i
        .steps
        .iter()
        .map(|s| {
            let (step, done) = (s.id, s.done);
            let tick = icon(if done { "checkmark.circle.fill" } else { "circle" }, 13.0, Weight::Medium);
            let tick = over(vec![tick.ink(white(if done { 1.0 } else { 0.7 }))])
                .size(18.0, 20.0)
                .press(0.85, move || plan::toggle_step(id, step))
                .label(format!("{}, {}", s.text, if done { "done" } else { "not done" }))
                .firm();
            let away = over(vec![icon("xmark", 9.0, Weight::Bold).ink(white(0.5))])
                .size(20.0, 20.0)
                .press(0.85, move || plan::remove_step(id, step))
                .label(format!("Remove step {}", s.text))
                .help("Remove step")
                .firm();
            let words = hood_text(s.text.clone(), 12.5).lines(3).ink(white(if done { 0.6 } else { 1.0 })).grow();
            row(6.0, vec![tick, words, away]).grow().key(step)
        })
        .collect();
    let plus = over(vec![icon("plus", 10.0, Weight::Bold).ink(white(0.55))]).w(18.0).firm();
    steps.push(row(6.0, vec![plus, field("plan step", "Add a step", with(|p| p.step.clone()), 12.5)]).grow());
    out.push(col(5.0, steps).grow());
    match i.remember.filter(|_| i.kind == Kind::Note) {
        Some(step) => out.push(remembering(i, step)),
        None => out.push(reminder(i)),
    }
    out.push(actions(i));
    col(10.0, out).grow().key("detail")
}

/// When the note comes back, and how many times are left.
fn remembering(i: &PlanItem, step: usize) -> Node {
    let id = i.id;
    let later: Vec<String> = REMEMBER_DAYS.iter().skip(step + 1).map(ToString::to_string).collect();
    let back = i.remind_at.map_or_else(|| "Coming back soon".into(), |d| format!("Back {}", when::due(d)));
    let head = vec![
        icon("brain.head.profile", 11.0, Weight::Semibold),
        text(back, 12.0, Weight::Semibold),
        space(6.0),
        row(0.0, vec![text("Stop", 11.5, Weight::Semibold).ink(QUIET)])
            .press(0.94, move || plan::remember(id, false))
            .label("Stop bringing this note back")
            .help("Stop bringing this note back")
            .firm(),
    ];
    let more = match later.split_last() {
        None => "The last time, then you know it.".into(),
        Some((last, [])) => format!("Then after {last} days, so it sticks."),
        Some((last, rest)) => format!("Then after {} and {last} days, so it sticks.", rest.join(", ")),
    };
    let words = vec![row(6.0, head).grow(), hood_text(more, 11.5).ink(QUIET).lines(3).grow()];
    col(3.0, words).pad(10.0, 8.0).grow().round(12.0).fill(white(0.06))
}

fn when_lines(id: Uuid, has: bool) -> Vec<Line> {
    let (now, cal) = (Date::now(), Calendar::here());
    let offered = RemindWhen::offered(now, &cal).into_iter();
    let mut out: Vec<Line> = offered
        .map(|w| line(w.label(), "", move || plan::remind(id, Some(w.date(Date::now(), &Calendar::here())))))
        .collect();
    if has {
        out.extend([Line::Rule, line("No reminder", "", move || plan::remind(id, None))]);
    }
    out
}
fn reminder(i: &PlanItem) -> Node {
    let (id, has) = (i.id, i.remind_at.is_some());
    let words = i.remind_at.map_or_else(|| "Remind me".into(), when::due);
    let mut out = vec![chip(&words, if has { "bell.fill" } else { "bell" }, move || {
        let mut lines = when_lines(id, has);
        let other = line("Other time…", "", move || {
            with(|p| p.when = Some(String::new()));
            notch().refresh(true);
            app::after(0.02, || notch().focus("plan when"));
        });
        let at = lines.iter().position(|l| matches!(l, Line::Rule)).unwrap_or(lines.len());
        lines.insert(at, other);
        menu::pop(lines);
    })];
    if let Some(w) = with(|p| p.when.clone()) {
        out.push(field("plan when", "fri 3pm, in 2h…", w, 12.5));
    } else if i.kind == Kind::Note && !has {
        let help = "Brings this note back tomorrow, then after 3, 7, 14 and 30 days, so it sticks";
        out.push(chip("Help me remember", "brain.head.profile", move || plan::remember(id, true)).help(help));
    }
    row(6.0, out).grow()
}

fn copy(words: &str) {
    crate::clip::put(words);
    with(|p| p.copied = true);
    notch().refresh(true);
    app::soon("plan copied", 1.2, || {
        with(|p| p.copied = false);
        notch().refresh(true);
    });
}
fn whole(i: &PlanItem) -> String {
    [&i.title, &i.body].into_iter().filter(|s| !s.is_empty()).cloned().collect::<Vec<_>>().join("\n\n")
}
fn actions(i: &PlanItem) -> Node {
    let id = i.id;
    let mut out = Vec::new();
    if i.kind == Kind::Todo && !i.is_done() {
        out.push(match timer::linked(id) {
            Some(t) => chip("Stop timer", "stop.fill", move || timer::stop(t.id)),
            None => chip(&format!("Start {}m", plan::start_minutes()), "play.fill", move || plan::start_timer(id))
                .help("Run a timer named after this to-do"),
        });
    }
    if i.kind == Kind::Note {
        let (words, symbol) = if i.pinned { ("Unpin", "pin.slash") } else { ("Pin", "pin") };
        out.push(chip(words, symbol, move || plan::update(id, |i| i.pinned = !i.pinned)));
    }
    if let Some(a) = i.about.clone().filter(remind::opens) {
        out.push(chip(&source(&a), "arrow.up.right", move || {
            remind::open(&a);
        }));
    }
    out.push(space(0.0));
    let small = |symbol: &'static str, name: &str, act: Act| {
        over(vec![icon(symbol, 12.0, Weight::Medium).ink(QUIET)])
            .size(24.0, 24.0)
            .round(12.0)
            .hot(white(0.14))
            .press(0.85, move || act())
            .label(name)
            .help(name)
            .firm()
    };
    let (copied, words) = (with(|p| p.copied), whole(i));
    let mark = if copied { "checkmark" } else { "doc.on.doc" };
    out.push(small(mark, if copied { "Copied" } else { "Copy the title and text" }, Rc::new(move || copy(&words))));
    out.push(small("trash", "Delete", Rc::new(move || plan::delete(id))));
    row(6.0, out).grow()
}

/// Right-click.
fn options(i: &PlanItem) -> Vec<Line> {
    let id = i.id;
    let mut out = Vec::new();
    if let Some(a) = i.about.clone().filter(remind::opens) {
        out.push(line("Open what this is about", "arrow.up.right", move || {
            remind::open(&a);
        }));
    }
    if i.kind == Kind::Todo && !i.is_done() {
        out.push(Line::More("Remind me".into(), "bell", when_lines(id, i.remind_at.is_some())));
        let title = i.title.clone();
        out.push(line("Study this", "graduationcap", move || timer::study_for(&title, id)));
    }
    if i.kind == Kind::Note {
        let (words, symbol) = if i.pinned { ("Unpin", "pin.slash") } else { ("Keep at the top", "pin") };
        out.push(line(words, symbol, move || plan::update(id, |i| i.pinned = !i.pinned)));
    }
    let all = whole(i);
    out.push(line("Copy", "doc.on.doc", move || copy(&all)));
    if !i.body.is_empty() {
        let body = i.body.clone();
        out.push(line("Copy text only", "text.alignleft", move || copy(&body)));
    }
    out.extend([Line::Rule, line("Delete", "trash", move || plan::delete(id))]);
    out
}

// On Home.

/// What to do next, with a circle to tick. Given the height, as many as fit.
pub fn tile(size: Size) -> Node {
    let all = plan::open();
    let first = plan::up_next().or_else(|| all.first().cloned());
    let first_id = first.as_ref().map(|f| f.id);
    let items: Vec<PlanItem> =
        first.into_iter().chain(all.iter().filter(|i| Some(i.id) != first_id).cloned()).collect();
    let open = all.iter().filter(|i| !i.is_done()).count();
    let (small, low) = (size.width < 110.0, size.height < 80.0);
    let count = |s: f64| text(open.to_string(), s, Weight::Bold).digits();
    if small && low {
        let inside = vec![icon("checklist", 15.0, Weight::Medium), count(11.0)];
        return super::parts::small_tile(
            col(1.0, inside).align(Align::Middle),
            "plan",
            &format!("Plan, {open} to do"),
            size,
        );
    }
    let mut out = Vec::new();
    if !low {
        let name = if open == 0 || size.height >= 140.0 { "To-dos" } else { "Next to-do" };
        let mut head = vec![text(name, 11.0, Weight::Semibold).ink(QUIET), space(0.0)];
        if open > 1 {
            head.push(count(11.0).ink(QUIET));
        }
        out.push(row(0.0, head).grow());
    }
    if items.is_empty() {
        out.push(text("No to-dos", 13.0, Weight::Semibold));
        if !low {
            out.push(hood_text("Start typing to add one", 11.0).ink(QUIET));
        }
    }
    let fit = (((size.height - 44.0) / 38.0) as usize).max(1);
    for i in items.iter().take(fit) {
        let mut words = vec![
            text(i.title.clone(), if small { 11.5 } else { 13.0 }, Weight::Semibold)
                .lines(if low || size.height >= 140.0 { 1 } else { 2 })
                .ink(white(if i.is_done() { 0.6 } else { 1.0 }))
                .grow(),
        ];
        if let Some(at) = i.remind_at.filter(|_| !small) {
            words.push(hood_text(when::due(at), 11.0).ink(QUIET));
        }
        let align = if low { Align::Middle } else { Align::Start };
        out.push(row(6.0, vec![circle(i, 16.0), col(2.0, words).grow()]).align(align).grow().key(i.id));
    }
    use super::parts::Well;
    let spot = if low { Align::Middle } else { Align::Start };
    over(vec![col(5.0, out).grow().at(Align::Start, spot)])
        .pad(if small { 9.0 } else { 12.0 }, if low { 0.0 } else { 10.0 })
        .well((size.height * 0.3).min(18.0), false)
        .hot(white(super::parts::well_light() + 0.07))
        .press(0.98, || notch().select("plan", false))
        .label("Open Plan")
}

/// On the timer's page: the next to-do, ready to start.
pub fn next_to_start() -> Option<Node> {
    use super::parts::Well;
    let i = plan::up_next().filter(|_| prefs::bool("plan.upNext"))?;
    let (id, at) = (i.id, i.remind_at?);
    let words = vec![
        hood_text(format!("Next to-do, {}", when::due(at)), 11.5).ink(QUIET),
        text(i.title, 14.0, Weight::Semibold),
    ];
    let start = HoodButton::new("Start", "play.fill").labelled().node(move || plan::start_timer(id));
    let inside = vec![col(2.0, words).grow(), start];
    Some(row(12.0, inside).pads(0.0, 12.0, 0.0, 16.0).h(56.0).grow().well(18.0, false).key("next to-do"))
}
