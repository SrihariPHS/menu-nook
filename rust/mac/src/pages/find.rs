//! One place to type: an app, a sum, a tool, a timer, a to-do. What you typed decides, never what loaded first.

use super::{
    line,
    parts::{heading, well_field},
};
use crate::{
    app, apps,
    notch::{notch, strip},
    tools::{remind, timer, words},
    ui::{Act, Kind, Node, Weight, col, icon, over, row, space, text, white},
};
use nook_core::{
    json::Store,
    quick::Quick,
    search::{self, Habits},
    sum,
};
use objc2_foundation::{NSArray, NSString, NSURL, NSURLComponents, NSURLQueryItem};
use std::{cell::RefCell, rc::Rc};

const WIDE: f64 = 640.0;
const ROWS: usize = 5;
const ROW: f64 = 46.0;

/// In the order they win a tie.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
#[allow(dead_code)]
pub enum Sort {
    Line,
    Sum,
    Tool,
    App,
    Site,
    Action,
    Setting,
    Todo,
    Web,
}

#[derive(Clone)]
pub struct Finding {
    pub sort: Sort,
    pub title: String,
    pub detail: String,
    pub symbol: &'static str,
    pub also: Vec<&'static str>,
    /// An app's own icon, by its path.
    pub art: Option<String>,
    pub act: Act,
}

impl Finding {
    fn id(&self) -> String {
        let more = if self.sort == Sort::Setting { &self.detail } else { "" };
        format!("{}{}{more}", self.sort as u8, self.title)
    }
    /// Whether picking it is remembered, to come first next time.
    fn learns(&self) -> bool {
        matches!(self.sort, Sort::Tool | Sort::App | Sort::Site | Sort::Action | Sort::Setting)
    }
    fn new(
        sort: Sort,
        title: impl Into<String>,
        detail: impl Into<String>,
        symbol: &'static str,
        act: impl Fn() + 'static,
    ) -> Self {
        Self {
            sort,
            title: title.into(),
            detail: detail.into(),
            symbol,
            also: Vec::new(),
            art: None,
            act: Rc::new(act),
        }
    }
}

struct Picks {
    store: Store<Habits>,
    habits: Habits,
}
thread_local! {
    static PICKS: RefCell<Picks> = RefCell::new({
        let store: Store<Habits> = Store::named(&crate::folder(), "typed");
        Picks { habits: store.load().value().unwrap_or_default(), store }
    });
}

pub fn find(raw: &str) -> Vec<Finding> {
    let typed = raw.trim().to_owned();
    if typed.is_empty() {
        return Vec::new();
    }
    let (mut first, mut last) = (Vec::new(), Vec::new());
    if let Some(answer) = sum::answer(&typed) {
        let words = sum::text(answer);
        let copied = words.clone();
        first.push(Finding::new(Sort::Sum, words, "Return copies it", "equal.circle", move || {
            crate::clip::put(&copied);
            notch().end_line();
            notch().confirm(format!("Copied {copied}"), "checkmark");
        }));
    }
    let said = line::read(&typed);
    if let Some((symbol, words)) = said.as_ref().and_then(line::meaning) {
        if matches!(said, Some(Quick::Todo(..))) {
            last.push(Finding::new(Sort::Todo, words, typed.clone(), symbol, line::commit));
        } else {
            first.push(Finding::new(Sort::Line, words, "", symbol, line::commit));
        }
    }
    let ask = typed.clone();
    last.push(Finding::new(Sort::Web, "Search the web", typed.clone(), "globe", move || search_web(&ask)));

    let chosen = PICKS.with_borrow(|p| p.habits.choice(&typed).map(str::to_owned));
    let mut named: Vec<(Finding, i32)> = Vec::new();
    let mut offer = |f: Finding| {
        if let Some(score) = search::score(&typed, &f.title, &f.also) {
            let score = if chosen.as_deref() == Some(&f.id()) { 1000 } else { score };
            named.push((f, score));
        }
    };
    for id in strip::ALL {
        if let Some(p) = strip::made(id).filter(|_| strip::is_on(id)) {
            let mut f = Finding::new(Sort::Tool, p.name, blurb(id), p.symbol, move || notch().activate(id, true));
            f.also = also(id).to_vec();
            offer(f);
        }
    }
    for a in apps::all().iter() {
        if search::score(&typed, &a.name, &[]).is_some() {
            let path = a.path.clone();
            let mut f = Finding::new(Sort::App, a.name.clone(), "App", "app", move || apps::open(&path));
            f.art = Some(a.path.clone());
            offer(f);
        }
    }
    // One or two letters would match half of these.
    if typed.chars().count() > 2 {
        actions().into_iter().for_each(&mut offer);
    }
    // The order things loaded in decides nothing: apps are in order of name, tools in a fixed one.
    named.sort_by(|(a, x), (b, y)| y.cmp(x).then(a.sort.cmp(&b.sort)));
    // A guess (a slip of a key, letters in order) may come first for one word, which is usually a name. After a sentence
    // it comes after the to-do, so Return still writes it down.
    let one = typed.split_whitespace().count() == 1;
    let (lead, after): (Vec<_>, Vec<_>) = named.into_iter().partition(|(_, s)| one || *s >= search::SURE);
    let room = ROWS.saturating_sub(first.len() + last.len());
    let lead: Vec<Finding> = lead.into_iter().map(|f| f.0).take(room).collect();
    let more = room - lead.len();
    first.into_iter().chain(lead).chain(last).chain(after.into_iter().map(|f| f.0).take(more)).collect()
}

/// What can be done without opening its tool first.
fn actions() -> Vec<Finding> {
    type Do = (&'static str, &'static str, &'static str, &'static [&'static str], &'static str, fn());
    let all: [Do; 7] = [
        ("New to-do", "⌘T", "plus.circle", &["task", "add", "reminder"], "plan", || notch().activate("task", true)),
        ("New note", "⌘N", "note.text.badge.plus", &["write"], "plan", || notch().activate("note", true)),
        ("Today", "What’s late or due today", "sun.horizon.fill", &["agenda", "due", "calendar"], "plan", || {
            notch().activate("today", true);
        }),
        (
            "Remind me about this",
            "The page, file or words in front of you",
            "bell.badge",
            &["later", "reminder"],
            "plan",
            || remind::about(remind::in_front(), ""),
        ),
        (
            "Copy words from the screen",
            "Drag around them",
            "text.viewfinder",
            &["ocr", "text", "picture", "screenshot"],
            "clipboard",
            words::from_screen,
        ),
        (
            "Copy a colour from the screen",
            "Click anywhere",
            "eyedropper.halffull",
            &["color", "picker", "hex"],
            "clipboard",
            words::colour,
        ),
        (
            "Study",
            "Focus and breaks in rounds",
            "graduationcap.fill",
            &["pomodoro", "focus", "session"],
            "timer",
            || {
                timer::set_mode(timer::Mode::Study);
                notch().reveal("timer", true);
            },
        ),
    ];
    let on = all.into_iter().filter(|a| strip::is_on(a.4));
    on.map(|(title, detail, symbol, also, _, act)| {
        let mut f = Finding::new(Sort::Action, title, detail, symbol, act);
        f.also = also.to_vec();
        f
    })
    .collect()
}

fn search_web(words: &str) {
    let Some(c) = NSURLComponents::componentsWithString(&NSString::from_str("https://www.google.com/search")) else {
        return;
    };
    let q = NSURLQueryItem::queryItemWithName_value(&NSString::from_str("q"), Some(&NSString::from_str(words)));
    c.setQueryItems(Some(&NSArray::from_retained_slice(&[q])));
    if let Some(url) = c.URL() {
        notch().hide(true);
        app::open(&url);
    }
}
#[allow(dead_code)]
type Url = NSURL;

/// What a tool is for, in a few words.
fn blurb(id: &str) -> &'static str {
    match id {
        "timer" => "Countdowns, alarms and study rounds",
        "plan" => "To-dos and notes",
        "book" => "Reads PDFs and keeps your page",
        "clipboard" => "What you copied",
        "tray" => "Files kept for later",
        "flick" => "Control this Mac by talking or typing",
        _ => "",
    }
}
/// Other words for it.
pub fn also(id: &str) -> &'static [&'static str] {
    match id {
        "clipboard" => &["copied", "paste"],
        "book" => &["read", "pdf"],
        "plan" => &["todos", "tasks", "notes", "calendar"],
        _ => &[],
    }
}

fn take(f: &Finding) {
    if f.learns() {
        let typed = notch().state.borrow().query.clone();
        PICKS.with_borrow_mut(|p| {
            if p.habits.choice(&typed) != Some(&f.id()) {
                p.habits.chose(&f.id(), &typed);
                // Forgetting which one was picked costs nothing worth stopping for.
                let _ = p.store.save(&p.habits);
            }
        });
    }
    (f.act)();
}

pub fn typed(words: String) {
    {
        let n = notch();
        let mut s = n.state.borrow_mut();
        (s.query, s.picked, s.failed) = (words, None, None);
    }
    notch().refresh(false);
}

/// The arrows, through what was found.
pub fn step(by: i32) {
    let (query, picked) = {
        let s = notch().state.borrow();
        (s.query.clone(), s.picked.clone())
    };
    let ids: Vec<String> = if query.is_empty() {
        strip::ALL.iter().filter(|i| strip::is_on(i)).map(ToString::to_string).collect()
    } else {
        find(&query).iter().take(ROWS).map(Finding::id).collect()
    };
    if ids.is_empty() {
        return;
    }
    // The first result is already the one Return takes.
    let at = picked
        .and_then(|p| ids.iter().position(|i| *i == p))
        .map_or(if query.is_empty() { -1 } else { 0 }, |i| i as i32);
    let to = (at + by).clamp(0, ids.len() as i32 - 1) as usize;
    notch().state.borrow_mut().picked = Some(ids[to].clone());
    notch().refresh(false);
}
pub fn enter() -> bool {
    let (query, picked) = {
        let s = notch().state.borrow();
        (s.query.clone(), s.picked.clone())
    };
    if query.is_empty() {
        let Some(p) = picked else { return false };
        notch().activate(&p, true);
        return true;
    }
    let found = find(&query);
    if let Some(f) = found.iter().find(|f| Some(f.id()) == picked).or(found.first()) {
        take(f);
    }
    true
}

pub fn page() -> Node {
    let (query, picked, failed) = {
        let s = notch().state.borrow();
        (s.query.clone(), s.picked.clone(), s.failed.clone())
    };
    let below = if query.trim().is_empty() { browse(picked.as_deref()) } else { results(&query, picked, failed) };
    col(
        14.0,
        vec![
            well_field("find", "Type an app, a timer, a to-do, a question…", "magnifyingglass", &query, vec![]),
            // One height, so nothing moves while you type.
            below.w(WIDE).h(ROWS as f64 * (ROW + 4.0) + 16.0),
        ],
    )
    .w(WIDE)
}

const EXAMPLES: [&str; 4] = ["25m tea", "call mum tomorrow 4pm", "20% of 85", "study maths 25/5x4"];

fn browse(picked: Option<&str>) -> Node {
    let groups: [(&str, &[&'static str]); 5] = [
        ("Every day", &["timer", "plan", "clipboard", "book", "media", "tray"]),
        ("Web and people", &["feeds", "inbox", "float"]),
        ("This Mac", &["awake", "stats", "mirror", "clean", "menubar"]),
        ("For you", &["speak", "wisdom"]),
        ("Other apps", &["flick", "minicast"]),
    ];
    let mut out: Vec<Node> = Vec::new();
    for (name, ids) in groups {
        let chips: Vec<Node> =
            ids.iter().filter(|i| strip::is_on(i)).filter_map(|i| chip(i, picked == Some(*i))).collect();
        if !chips.is_empty() {
            out.push(titled(name, chips));
        }
    }
    out.push(space(0.0));
    let recent = recent(4);
    let one = |words: String, inside: Vec<Node>, act: Act| {
        row(7.0, inside)
            .pad(11.0, 0.0)
            .h(28.0)
            .round(14.0)
            .fill(white(0.09))
            .hot(white(0.16))
            .press(0.95, move || act())
            .label(words)
            .firm()
    };
    if recent.len() > 1 {
        let chips = recent.into_iter().map(|f| {
            let act = f.act.clone();
            one(f.title.clone(), vec![mark(&f, 18.0, 12.0), text(f.title.clone(), 12.0, Weight::Semibold)], act)
        });
        out.push(titled("Recents", chips.collect()));
    } else {
        let chips = EXAMPLES.iter().map(|t| {
            one(
                t.to_string(),
                vec![text(*t, 12.0, Weight::Medium).ink(white(0.86))],
                Rc::new(move || notch().begin_line(t)),
            )
        });
        out.push(titled("Try typing", chips.collect()));
    }
    col(10.0, out)
}
fn titled(name: &str, chips: Vec<Node>) -> Node {
    row(10.0, vec![heading(name).w(96.0), row(6.0, chips)]).pads(0.0, 0.0, 0.0, 4.0)
}
fn chip(id: &'static str, lit: bool) -> Option<Node> {
    let p = strip::made(id)?;
    let light = if lit { 0.24 } else { 0.12 };
    let mut inside =
        vec![over(vec![icon(p.symbol, 13.0, Weight::Medium)]).w(18.0), text(p.name, 12.5, Weight::Semibold)];
    if crate::tools::badge(id).is_some() {
        inside.push(over(vec![]).fill(white(1.0)).round(2.5).size(5.0, 5.0));
    }
    let chip = row(7.0, inside).pad(10.0, 0.0).h(34.0).round(12.0).fill(white(light)).hot(white(0.24));
    Some(chip.press(0.95, move || notch().activate(id, false)).label(p.name).help(blurb(id)).firm().key(id))
}

fn recent(most: usize) -> Vec<Finding> {
    let picks = PICKS.with_borrow(|p| p.habits.recent(most));
    picks.into_iter().filter_map(|(id, typed)| find(&typed).into_iter().find(|f| f.id() == id)).collect()
}

/// An app's icon, or a symbol.
fn mark(f: &Finding, size: f64, symbol: f64) -> Node {
    match &f.art {
        Some(p) => Node::new(Kind::App(p.clone())).size(size, size).firm(),
        None => icon(f.symbol, symbol, Weight::Medium),
    }
}

fn results(query: &str, picked: Option<String>, failed: Option<String>) -> Node {
    let found = find(query);
    let first = picked.or_else(|| found.first().map(Finding::id));
    let mut out: Vec<Node> = Vec::new();
    for f in found.into_iter().take(ROWS) {
        let (id, lit) = (f.id(), Some(f.id()) == first);
        let mut inside = vec![
            over(vec![mark(&f, 26.0, 15.0)]).w(28.0),
            text(f.title.clone(), 14.0, Weight::Semibold).firm(),
            text(f.detail.clone(), 12.0, Weight::Medium).ink(white(0.78)),
            space(8.0),
        ];
        if lit {
            let key = row(0.0, vec![text("Return", 11.0, Weight::Semibold).ink(white(0.8))]);
            inside.push(key.pad(8.0, 0.0).h(20.0).round(10.0).fill(white(0.14)).firm());
        }
        let label = if f.detail.is_empty() { f.title.clone() } else { format!("{}, {}", f.title, f.detail) };
        let over_id = id.clone();
        let line = row(12.0, inside).pad(12.0, 0.0).h(ROW).grow().round(14.0).fill(white(if lit { 0.16 } else { 0.0 }));
        out.push(
            line.press(0.985, move || take(&f))
                .over(move |on| {
                    let n = notch();
                    if on && n.pointer_chose() && n.state.borrow().picked.as_ref() != Some(&over_id) {
                        n.state.borrow_mut().picked = Some(over_id.clone());
                        n.refresh(false);
                    }
                })
                .label(label)
                .chosen(lit)
                .key(id),
        );
    }
    out.push(space(0.0));
    if let Some(f) = failed {
        let ink = crate::ui::ORANGE;
        let said = vec![
            icon("exclamationmark.triangle.fill", 12.0, Weight::Semibold).ink(ink),
            text(f, 12.0, Weight::Semibold).ink(ink),
        ];
        out.push(row(6.0, said).pads(0.0, 0.0, 0.0, 14.0));
    }
    col(4.0, out)
}
