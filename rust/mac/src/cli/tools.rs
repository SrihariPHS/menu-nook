//! Every tool's commands, in the Swift app's words (`cli(_:)` in each `Sources/Nook/Tools/*/*Tool.swift`).

use super::{Reply, Reply::*, done, fixed, wrong};
use crate::{prefs, when};
use nook_core::{
    Calendar, Command, Date, Uuid,
    awake::AwakeState,
    book::{BookRecord, BookState, SHELF},
    clip::ClipHistory,
    float as fl, fmt, json,
    json::Store,
    layout::IslandForm,
    link::{self, Place},
    people::{self, PeopleState, Service},
    plan as pl,
    sky::{self, Saved},
    speak::SpeakState,
    time::TimeInput,
    timer::{NookTimer, State, StudyLog, StudyPlan},
    tray::{self as tr, FileTray},
    wisdom::{self as wi, WisdomState},
};
use serde::{Serialize, de::DeserializeOwned};
use serde_json::{Value, json};
use std::path::Path;

fn load<T: Serialize + DeserializeOwned>(name: &str) -> Option<T> {
    Store::<T>::named(&crate::folder(), name).load().value()
}
fn first(s: &str, n: usize) -> String {
    s.chars().take(n).collect()
}
/// "3fa2c1", what a row starts with.
fn short(id: Uuid) -> String {
    first(&id.to_string().to_lowercase(), 6)
}
fn plural(n: usize) -> &'static str {
    if n == 1 { "" } else { "s" }
}
fn on_off(s: Option<&str>) -> Option<bool> {
    match s {
        Some("on") => Some(true),
        Some("off") => Some(false),
        _ => None,
    }
}

/// A file named in a shell, as a whole path: the app starts somewhere else.
fn whole(raw: &str) -> String {
    let path = match raw.strip_prefix('~') {
        Some(rest) if rest.is_empty() || rest.starts_with('/') => format!("{}{rest}", crate::home().display()),
        _ if raw.starts_with('/') => raw.into(),
        _ => format!("{}/{raw}", std::env::current_dir().unwrap_or_default().display()),
    };
    tr::standard(&path)
}
fn ending(path: &str) -> String {
    Path::new(path).extension().map(|e| e.to_string_lossy().to_lowercase()).unwrap_or_default()
}
use nook_core::clip::last_part as name_of;

// Timer

pub enum Timing {
    List,
    Open,
    Start(TimeInput, String),
    Every(f64, String),
    Daily(TimeInput, String),
    Study(String),
    Studied,
    Control(String, String),
}

pub fn timing(cmd: &Command) -> Result<Timing, String> {
    let rest = cmd.rest();
    let hint = |s: &str| format!("Couldn't read '{s}'. Try 25m, 1h30, 90s or 3:30pm.");
    let start = |text: &str, shown: &str| {
        TimeInput::parse_leading(text).map(|(t, name)| Timing::Start(t, name)).ok_or_else(|| hint(shown))
    };
    let action = cmd.action.to_lowercase();
    match action.as_str() {
        "" | "list" | "ls" => Ok(Timing::List),
        "open" => Ok(Timing::Open),
        "study" => Ok(Timing::Study(rest)),
        "studied" => Ok(Timing::Studied),
        "pause" | "resume" | "stop" | "restart" | "skip" => {
            Ok(Timing::Control(action, cmd.first().unwrap_or("all").into()))
        }
        "repeat" | "every" => match TimeInput::parse_leading(&rest) {
            Some((TimeInput::Duration(s), name)) => Ok(Timing::Every(s, name)),
            _ => Err("Repeat needs a length: nook timer repeat 45m [name]".into()),
        },
        "daily" => match TimeInput::parse_leading(&format!("at {rest}")) {
            Some((t @ TimeInput::Clock(_), name)) => Ok(Timing::Daily(t, name)),
            _ => Err("Daily needs a time: nook timer daily 9:00 [name]".into()),
        },
        "start" => start(&rest, &rest),
        _ => start(&format!("{} {rest}", cmd.action), &cmd.action),
    }
}

pub fn matching(target: &str, timers: &[NookTimer]) -> Vec<Uuid> {
    let t = target.to_lowercase();
    let hit =
        |x: &&NookTimer| t == "all" || x.id.to_string().to_lowercase().starts_with(&t) || x.name.to_lowercase() == t;
    timers.iter().filter(hit).map(|x| x.id).collect()
}

pub fn timer(cmd: &Command) -> Reply {
    let (now, cal) = (Date::now(), Calendar::here());
    let named = |n: &str| if n.is_empty() { String::new() } else { format!(" · {n}") };
    let action = match timing(cmd) {
        Ok(a) => a,
        Err(e) => return Failure(e),
    };
    let saved = || load::<Vec<NookTimer>>("timer").unwrap_or_default();
    match action {
        Timing::List => {
            let live: Vec<NookTimer> = saved().into_iter().filter(|t| t.state() != State::Finished).collect();
            Output(if cmd.json { timers_json(&live, now) } else { timers_table(&live, now) })
        }
        Timing::Open => done(""),
        Timing::Study(words) => {
            let (p, subject) = StudyPlan::parse(&words);
            let subject = if subject.is_empty() { subject } else { format!(" {subject}") };
            let rest = if p.rounds > 1 { format!(", {} breaks", fmt::short(p.rest)) } else { String::new() };
            done(format!("Studying{subject}: {} × {}{rest}", p.rounds, fmt::short(p.focus)))
        }
        Timing::Studied => {
            let day = load::<StudyLog>("study").unwrap_or_default().day(now, &cal);
            if cmd.json {
                let rows: Vec<Value> = day.iter().map(|(s, t)| json!({ "subject": s, "seconds": *t as i64 })).collect();
                return Output(json::text(&rows));
            }
            if day.is_empty() {
                return Output("No studying yet today.".into());
            }
            let row =
                |(s, t): &(String, f64)| format!("{}  {}", fmt::short(*t), if s.is_empty() { "Studying" } else { s });
            Output(day.iter().map(row).collect::<Vec<_>>().join("\n"))
        }
        Timing::Start(t, name) => {
            let end = when::time(t.end(now, &cal));
            let label = match t {
                TimeInput::Duration(s) => fmt::short(s),
                TimeInput::Clock(_) => format!("until {end}"),
            };
            done(format!("Timer set: {label}{} (ends {end})", named(&name)))
        }
        Timing::Every(s, name) => done(format!("Repeating every {}{}", fmt::short(s), named(&name))),
        Timing::Daily(t, _) => done(format!("Daily at {}", when::time(t.end(now, &cal)))),
        Timing::Control(verb, target) => {
            let hits = matching(&target, &saved()).len();
            if hits == 0 {
                return Failure(format!("No timer matches '{target}'. See: nook timer list"));
            }
            done(format!("{}: {hits} timer{}", fmt::capital(&verb), plural(hits)))
        }
    }
}

fn timers_table(live: &[NookTimer], now: Date) -> String {
    if live.is_empty() {
        return "No timers running.".into();
    }
    let row = |t: &NookTimer| {
        let state = match t.end_date {
            Some(e) if t.state() != State::Paused => format!("ends {}", when::time(e)),
            _ => "paused".into(),
        };
        let again = match (t.repeat_every, t.daily) {
            (Some(s), _) => format!(" ↻ every {}", fmt::short(s)),
            (_, Some(d)) => format!(" ↻ daily {}:{:02}", d.hour, d.minute),
            _ => String::new(),
        };
        let name = if t.name.is_empty() { String::new() } else { format!("  {}", t.name) };
        format!("{}  {} left  {state}{again}{name}", short(t.id), fmt::clock(t.remaining(now)))
    };
    live.iter().map(row).collect::<Vec<_>>().join("\n")
}

fn timers_json(live: &[NookTimer], now: Date) -> String {
    let row = |t: &NookTimer| {
        let mut r = json!({
            "id": t.id, "name": t.name, "state": if t.state() == State::Paused { "paused" } else { "running" },
            "remainingSeconds": t.remaining(now).round() as i64, "durationSeconds": t.duration as i64,
        });
        if let Some(e) = t.end_date {
            r["endsAt"] = e.iso_seconds().into();
        }
        if let Some(s) = &t.study {
            r["study"] = json!({ "round": s.round, "rounds": s.rounds, "resting": s.resting });
        }
        if let Some(s) = t.repeat_every {
            r["repeatEverySeconds"] = (s as i64).into();
        }
        if let Some(d) = t.daily {
            r["dailyAt"] = format!("{:02}:{:02}", d.hour, d.minute).into();
        }
        r
    };
    json::text(&live.iter().map(row).collect::<Vec<_>>())
}

// Book

fn book_json(r: &BookRecord, locked: bool) -> String {
    let mut d = json!({
        "id": r.id, "title": r.title, "path": r.path, "page": r.page_index + 1, "pageCount": r.page_count,
        "progress": (r.progress() * 1000.0).round() / 1000.0, "locked": locked,
        "bookmarks": r.bookmarks.iter().map(|b| b + 1).collect::<Vec<_>>(), "lastOpened": r.last_opened.iso_seconds(),
    });
    if let Some(t) = r.time_left() {
        d["timeLeftSeconds"] = (t as i64).into();
    }
    json::text(&d)
}

pub fn book(cmd: &Command) -> Reply {
    let saved: BookState = load("book").unwrap_or_default();
    let all = |of: &[&BookRecord]| {
        Output(format!("[{}]", of.iter().map(|r| book_json(r, false)).collect::<Vec<_>>().join(",\n")))
    };
    let mark = |r: &BookRecord| if saved.current_id == Some(r.id) { "▸" } else { " " };
    let action = cmd.action.to_lowercase();
    match action.as_str() {
        "" | "status" => {
            let Some(r) = saved.current() else {
                return Output(
                    if cmd.json { "null" } else { "No book yet. Try: nook book open ~/Books/book.pdf" }.into(),
                );
            };
            if cmd.json {
                return Output(book_json(r, saved.locked));
            }
            let left = r.time_left().map_or(String::new(), |t| format!(" · ~{} left", fmt::minutes(t)));
            let part = (r.progress() * 100.0).round();
            let locked = if saved.locked { " · locked" } else { "" };
            Output(format!("{} — page {} of {} ({part}%){left}{locked}", r.title, r.page_index + 1, r.page_count))
        }
        "list" => {
            let recent = saved.recent();
            if cmd.json {
                return all(&recent);
            }
            if recent.is_empty() {
                return Output("No books yet.".into());
            }
            let row = |r: &&BookRecord| {
                format!("{} {} — p.{}/{}  {}", mark(r), r.title, r.page_index + 1, r.page_count, r.path)
            };
            Output(recent.iter().map(row).collect::<Vec<_>>().join("\n"))
        }
        "open" | "add" => {
            let usage = if action == "add" { "nook book add <file.pdf> [page]" } else { "nook book open <file.pdf>" };
            let Some(raw) = cmd.first() else { return Failure(format!("Usage: {usage}")) };
            let path = whole(raw);
            if !Path::new(&path).exists() {
                return Failure(format!("No file at {path}"));
            }
            if ending(&path) != "pdf" {
                return wrong("Nook reads PDFs only.");
            }
            let mut args = vec![path.clone()];
            if let (true, Some(page)) = (action == "add", cmd.args.get(1)) {
                match page.parse::<i64>() {
                    Ok(n) if n > 0 => args.push(n.to_string()),
                    _ => return Failure(format!("Usage: {usage}")),
                }
            }
            let verb = if action == "add" { "Added" } else { "Opening" };
            fixed(format!("{verb} {}", name_of(&path)), cmd, &action, args)
        }
        "page" => match cmd.first().and_then(|n| n.parse::<i64>().ok()) {
            Some(n) if n > 0 => done(format!("Going to page {n}")),
            _ => wrong("Usage: nook book page <number>"),
        },
        "toggle" | "show" | "close" => done(""),
        "next" | "prev" | "previous" => {
            if saved.shelf_ids().len() > 1 {
                return done("");
            }
            wrong("The shelf needs two books to switch between. Add one: nook book add <file.pdf>")
        }
        "shelf" => shelf(cmd, &saved, all, mark),
        _ => Failure(format!("Unknown book command '{}'. Run `nook help`.", cmd.action)),
    }
}

fn shelf(
    cmd: &Command,
    saved: &BookState,
    all: impl Fn(&[&BookRecord]) -> Reply,
    mark: impl Fn(&BookRecord) -> &'static str,
) -> Reply {
    let verb = cmd.first().unwrap_or("list");
    if verb == "list" {
        let shelf: Vec<&BookRecord> = saved.shelf_ids().iter().filter_map(|id| saved.record(*id)).collect();
        if cmd.json {
            return all(&shelf);
        }
        if shelf.is_empty() {
            return Output("The shelf is empty.".into());
        }
        let rows = shelf.iter().enumerate().map(|(i, r)| format!("{}. {} {}", i + 1, mark(r), r.title));
        return Output(rows.collect::<Vec<_>>().join("\n"));
    }
    let usage = || wrong("Usage: nook book shelf [list] | add|remove <title> | move <title> <position 1-6>");
    let mut words = cmd.args[1..].to_vec();
    if !["add", "remove", "move"].contains(&verb) || words.is_empty() {
        return usage();
    }
    let mut position = None;
    if verb == "move" {
        let last = words.pop().filter(|l| l.parse().is_ok_and(|n: usize| (1..=SHELF).contains(&n)));
        if last.is_none() || words.is_empty() {
            return usage();
        }
        position = last;
    }
    let query = words.join(" ").to_lowercase();
    let hit = |r: &&&BookRecord| {
        r.title.to_lowercase().contains(&query) || r.id.to_string().to_lowercase().starts_with(&query)
    };
    let recent = saved.recent();
    let Some(r) = recent.iter().find(hit) else {
        return Failure(format!("No book matches '{query}'. See: nook book list"));
    };
    let args = [verb.to_owned(), r.id.to_string()].into_iter().chain(position);
    fixed(format!("{}: {}", fmt::capital(verb), r.title), cmd, "shelf", args)
}

// Plan

fn plan_rows(rows: &[pl::PlanItem], todos: bool) -> String {
    if rows.is_empty() {
        return if todos { "No to-dos." } else { "No notes." }.into();
    }
    let row = |i: &pl::PlanItem| {
        let mark = match (todos, i.is_done(), i.pinned) {
            (true, true, _) => "✓",
            (true, ..) => "○",
            (_, _, true) => "★",
            _ => "·",
        };
        let at = i.remind_at.map_or(String::new(), |d| format!("  ⏰ {}", when::due(d)));
        let did = i.steps.iter().filter(|s| s.done).count();
        let steps = if i.steps.is_empty() { String::new() } else { format!("  {did}/{}", i.steps.len()) };
        format!("{}  {mark} {}{at}{steps}", short(i.id), i.title)
    };
    rows.iter().map(row).collect::<Vec<_>>().join("\n")
}

pub fn plan(cmd: &Command) -> Reply {
    let saved = load::<pl::PlanState>("plan").unwrap_or_default().items;
    let (now, cal) = (Date::now(), Calendar::here());
    let action = cmd.action.to_lowercase();
    match action.as_str() {
        "" | "list" | "ls" | "todos" | "notes" => {
            let todos = action != "notes" && cmd.first() != Some("notes");
            let rows = if todos { pl::todos(&saved, now, true, &cal) } else { pl::notes(&saved) };
            Output(if cmd.json { json::text_with_seconds(&rows) } else { plan_rows(&rows, todos) })
        }
        "today" => {
            let rows = pl::today(&saved, now, &cal);
            Output(if cmd.json {
                json::text_with_seconds(&rows)
            } else if rows.is_empty() {
                "Nothing due today.".into()
            } else {
                plan_rows(&rows, true)
            })
        }
        "open" => done(""),
        "about" => done("Remind me about what’s in front."),
        "clear" => done("Cleared finished to-dos"),
        "add" | "todo" | "note" => {
            let text = cmd.rest();
            let (title, at) = pl::parse_line(&text, now, &cal);
            if title.is_empty() {
                return wrong("Nothing to add. Try: nook plan add call mum tomorrow 4pm");
            }
            let at = at.map_or(String::new(), |d| format!(" · {}", when::due(d)));
            let (what, action) = if action == "note" { ("note", "note") } else { ("to-do", "add") };
            fixed(format!("Added {what}: {title}{at}"), cmd, action, [text])
        }
        "remind" => {
            // The title can be several words: the longest start that names an item and leaves a time that can be read.
            for k in (1..cmd.args.len()).rev() {
                let (query, at) = (cmd.args[..k].join(" "), cmd.args[k..].join(" "));
                let Some(hit) = pl::find(&query, &saved) else { continue };
                if at == "off" {
                    return fixed(format!("Reminder removed: {}", hit.title), cmd, "remind", [hit.id.to_string(), at]);
                }
                if let (_, Some(d)) = pl::parse_line(&format!("x {at}"), now, &cal) {
                    let said = format!("Reminder: {} · {}", hit.title, when::due(d));
                    return fixed(said, cmd, "remind", [hit.id.to_string(), at]);
                }
            }
            wrong("Usage: nook plan remind <id or title> <tomorrow 4pm|in 20m|off>")
        }
        "done" | "undone" | "start" | "snooze" | "later" | "revised" | "remove" | "delete" | "pin" | "remember" => {
            let query = cmd.rest();
            match pl::find(&query, &saved) {
                Some(hit) => {
                    fixed(format!("{}: {}", fmt::capital(&action), hit.title), cmd, &action, [hit.id.to_string()])
                }
                None => Failure(format!("Nothing matches '{query}'. See: nook plan list")),
            }
        }
        _ => Failure(format!("Unknown: nook plan {}. See: nook help", cmd.action)),
    }
}

// Speak and Quotes

/// How often something comes, from "45m" or "off", in minutes.
fn every(cmd: &Command, least: f64) -> Option<Option<f64>> {
    let arg = cmd.rest();
    if arg.to_lowercase() == "off" {
        return Some(None);
    }
    match TimeInput::parse(&arg) {
        Some(TimeInput::Duration(s)) if s >= least => Some(Some(s)),
        _ => None,
    }
}

pub fn speak(cmd: &Command) -> Reply {
    let saved: SpeakState = load("speak").unwrap_or_default();
    match cmd.action.to_lowercase().as_str() {
        "" | "status" => {
            let (on, minutes) = (prefs::bool("speak.schedule"), prefs::int("speak.everyMinutes"));
            let clock = |key: &str| {
                let m = prefs::int(key);
                format!("{}:{:02}", m / 60, m % 60)
            };
            let hours = format!("{}–{}", clock("speak.fromMinutes"), clock("speak.toMinutes"));
            let n = saved.history.len();
            if cmd.json {
                let all = json!({ "schedule": on, "everyMinutes": minutes, "hours": hours, "answers": n });
                return Output(json::text(&all));
            }
            let often = fmt::short(minutes as f64 * 60.0);
            let first = if on { format!("Questions every {often}, {hours}.") } else { "Questions are off.".into() };
            Output(format!("{first} {n} answer{} so far.", plural(n)))
        }
        "history" => {
            let rows = &saved.history[..saved.history.len().min(if cmd.json { 200 } else { 10 })];
            if cmd.json {
                return Output(json::text_with_seconds(rows));
            }
            if rows.is_empty() {
                return Output("No answers yet. Try: nook speak now".into());
            }
            let row = |a: &nook_core::speak::Answer| {
                let polished = a.polished.as_ref().map_or(String::new(), |p| format!("\n  polished: {p}"));
                format!("{}  {}\n  you: {}{polished}", when::full(a.date), a.question, a.answer)
            };
            Output(rows.iter().map(row).collect::<Vec<_>>().join("\n\n"))
        }
        "now" | "ask" => done("Asking a question…"),
        "every" => match every(cmd, 300.0) {
            Some(None) => fixed("Questions off".into(), cmd, "every", ["0"]),
            Some(Some(s)) => {
                let minutes = ((s / 60.0) as i64).to_string();
                fixed(format!("Questions every {}", fmt::short(s)), cmd, "every", [minutes])
            }
            None => wrong("Try: nook speak every 45m (5m or more), or nook speak every off"),
        },
        _ => Failure(format!("Unknown: nook speak {}. See: nook help", cmd.action)),
    }
}

pub fn wisdom(cmd: &Command) -> Reply {
    let saved: WisdomState = load("wisdom").unwrap_or_default();
    let hint = "nook wisdom add \"Calm is a decision.\" -- You";
    let shown = |l: &wi::Line| format!("{}\n  — {}", l.text, l.attribution());
    match cmd.action.to_lowercase().as_str() {
        "" | "status" => {
            let (on, minutes) = (prefs::bool("wisdom.schedule"), prefs::int("wisdom.everyMinutes"));
            let (kept, found) = (saved.saved.len(), saved.found.len());
            if cmd.json {
                let all = json!({ "schedule": on, "everyMinutes": minutes, "saved": kept, "fromBooks": found });
                return Output(json::text(&all));
            }
            let often = fmt::short(minutes as f64 * 60.0);
            let first = if on { format!("A line every {often}.") } else { "Lines are off.".into() };
            Output(format!("{first} {kept} kept, {found} found in your books."))
        }
        "today" => {
            let pool = pool(&saved);
            let line = wi::of_the_day(&pool, &saved.hidden, Date::now(), &Calendar::here());
            Output(line.map_or("Nothing to show.".into(), shown))
        }
        "list" => {
            let rows = if cmd.first() == Some("books") { &saved.found } else { &saved.saved };
            if cmd.json {
                return Output(json::text(rows));
            }
            if rows.is_empty() {
                return Output(format!("No lines yet. Try: {hint}"));
            }
            Output(rows.iter().map(shown).collect::<Vec<_>>().join("\n"))
        }
        "now" | "show" => done("Showing a line…"),
        "close" => done("Closed the card."),
        "add" => {
            let cut = cmd.args.iter().position(|a| a == "--").unwrap_or(cmd.args.len());
            let text = cmd.args[..cut].join(" ");
            if text.is_empty() {
                return Failure(format!("Try: {hint}"));
            }
            let source = cmd.args.get(cut + 1..).unwrap_or_default().join(" ");
            fixed("Kept.".into(), cmd, "add", [text, source])
        }
        "every" => match every(cmd, 60.0) {
            Some(None) => fixed("Lines off".into(), cmd, "every", ["0"]),
            Some(Some(s)) => {
                fixed(format!("A line every {}", fmt::short(s)), cmd, "every", [((s / 60.0) as i64).to_string()])
            }
            None => wrong("Try: nook wisdom every 2h (1m or more), or nook wisdom every off"),
        },
        _ => Failure(format!("Unknown: nook wisdom {}. See: nook help", cmd.action)),
    }
}

/// The lines that can come up, by what is switched on in Settings.
pub fn pool(s: &WisdomState) -> Vec<wi::Line> {
    let mut all = if prefs::bool("wisdom.classics") { wi::classics() } else { Vec::new() };
    if prefs::bool("wisdom.books") {
        all.extend(s.found.iter().cloned());
    }
    if prefs::bool("wisdom.saved") {
        all.extend(s.saved.iter().cloned());
    }
    all
}

// Clipboard

pub fn clipboard(cmd: &Command) -> Reply {
    let history: ClipHistory = load("clipboard").unwrap_or_default();
    let clips = history.ordered();
    let row = |i: usize, pin: bool| {
        let c = clips[i];
        format!("{}. {}{}", i + 1, if pin && c.pinned { "📌 " } else { "" }, first(&c.title(), 80))
    };
    match cmd.action.to_lowercase().as_str() {
        "list" if cmd.json => Output(json::text_with_seconds(&clips)),
        "list" => Output((0..clips.len()).map(|i| row(i, true)).collect::<Vec<_>>().join("\n")),
        "search" => {
            let words = cmd.rest();
            let found: Vec<Uuid> = history.matching(&words).iter().map(|c| c.id).collect();
            let hits = (0..clips.len()).filter(|i| found.contains(&clips[*i].id));
            Output(hits.map(|i| row(i, false)).collect::<Vec<_>>().join("\n"))
        }
        "copy" => match cmd.first().and_then(|n| n.parse::<usize>().ok()).and_then(|n| clips.get(n.wrapping_sub(1))) {
            Some(c) => done(format!("Copied: {}", first(&c.title(), 60))),
            None => wrong("Usage: nook clipboard copy <number from list>"),
        },
        "" | "open" | "show" => done("Opened the clipboard."),
        "on" => done("Clipboard history is on."),
        "off" => done("The Clipboard tile is hidden; copies aren't kept."),
        "clear" => done("Cleared (pinned clips stay)."),
        "text" => done("Drag over the words on your screen. They’ll be on the clipboard."),
        "colour" | "color" => done("Click a colour on your screen. Its code will be on the clipboard."),
        _ => wrong("Usage: nook clipboard [open|list|search <words>|copy <n>|text|colour|clear|on|off]"),
    }
}

// Tray

pub fn tray(cmd: &Command) -> Reply {
    let files = load::<FileTray>("tray").unwrap_or_default().files().to_vec();
    let shared = prefs::bool("tray.share");
    let usage = "Usage: nook tray [list [--json] | add <file…> | remove <name> | clear | share [off]]";
    match cmd.action.to_lowercase().as_str() {
        "" | "list" | "status" => {
            if cmd.json {
                let rows: Vec<Value> = files.iter().map(|f| json!({ "name": name_of(f), "path": f })).collect();
                // The one list that has always kept its slashes plain.
                return Output(json::text(&json!({ "shared": shared, "files": rows })).replace("\\/", "/"));
            }
            let names: Vec<&str> = files.iter().map(|f| name_of(f)).collect();
            let list = if names.is_empty() { "Nothing in the tray".into() } else { names.join("\n") };
            Output(format!("{list}{}", if shared { "\nShared with your devices" } else { "" }))
        }
        "add" => {
            let paths: Vec<String> = cmd.args.iter().map(|a| whole(a)).collect();
            if paths.is_empty() {
                return wrong("Say which file: nook tray add ~/Downloads/ticket.pdf");
            }
            if let Some(gone) = paths.iter().find(|p| !Path::new(p).exists()) {
                return Failure(format!("There’s no file at {gone}"));
            }
            let said = match &paths[..] {
                [one] => format!("{} is in the tray.", name_of(one)),
                all => format!("{} files are in the tray.", all.len()),
            };
            fixed(said, cmd, "add", paths)
        }
        "remove" => {
            let name = cmd.rest();
            if name.is_empty() {
                return wrong("Say which one: nook tray remove ticket");
            }
            let part = name.to_lowercase();
            let hit = files
                .iter()
                .find(|f| name_of(f) == name)
                .or_else(|| files.iter().find(|f| name_of(f).to_lowercase().contains(&part)));
            let Some(file) = hit else { return Failure(format!("Nothing in the tray is called “{name}”")) };
            let also = if shared { " It leaves your other devices too." } else { "" };
            fixed(format!("Took out {}.{also}", name_of(file)), cmd, "remove", [file.clone()])
        }
        "clear" => done("The tray is empty."),
        "share" => match cmd.first().map(str::to_lowercase).as_deref() {
            None | Some("on") if shared => done("The tray is shared. Opening its devices."),
            None | Some("on") => done("Turn it on in the notch, and add your phone or a computer there."),
            Some("off") => done("The tray is only on this Mac again."),
            _ => wrong(usage),
        },
        _ => wrong(usage),
    }
}

// Awake

pub fn awake(cmd: &Command) -> Reply {
    let usage = "Usage: nook awake [on [25m|2h|until 5pm]|off|toggle|status|screen on|off]";
    let now = Date::now();
    match cmd.action.to_lowercase().as_str() {
        "status" | "" => {
            let s: AwakeState = load("awake").unwrap_or_default();
            let on = s.manual.as_ref().filter(|m| m.is_active(now));
            if cmd.json {
                let until = s.manual.as_ref().and_then(|m| m.until);
                let until = until.map_or("null".into(), |d| format!("\"{}\"", d.iso_seconds()));
                return Output(format!(
                    "{{\"manual\": {}, \"until\": {until}, \"apps\": {}, \"schedule\": {}}}",
                    on.is_some(),
                    s.apps.len(),
                    s.schedule.on
                ));
            }
            Output(match on.map(|m| m.until) {
                None => "Not keeping the Mac awake by hand.".into(),
                Some(None) => "Awake until you stop it.".into(),
                Some(Some(d)) => format!("Awake until {}.", when::time(d)),
            })
        }
        "on" | "start" => {
            let rest = cmd.rest();
            let text = rest.strip_prefix("until ").unwrap_or(&rest);
            if text.is_empty() {
                return done("Keeping the Mac awake until you stop it.");
            }
            let Some(t) = TimeInput::parse(text) else { return wrong(usage) };
            let end = when::time(t.end(now, &Calendar::here()));
            fixed(format!("Keeping the Mac awake until {end}."), cmd, "on", [text])
        }
        "off" | "stop" => done("Ending the manual Awake session."),
        "toggle" => done("Toggled."),
        "screen" if on_off(cmd.first()).is_some() => done("Done."),
        _ => wrong(usage),
    }
}

// Videos

pub fn float(cmd: &Command) -> Reply {
    match cmd.action.to_lowercase().as_str() {
        "list" | "status" => {
            let s: fl::FloatState = load("float").unwrap_or_default();
            if cmd.json {
                let row = |(i, w): (usize, &fl::FloatWindow)| {
                    json!({
                        "n": (i + 1).to_string(), "kind": if w.kind == fl::FloatKind::Video { "video" } else { "page" },
                        "title": w.title, "url": w.url, "hidden": w.hidden.to_string(), "pinned": w.pinned.to_string(),
                    })
                };
                return Output(json::text(&s.windows.iter().enumerate().map(row).collect::<Vec<_>>()));
            }
            if s.windows.is_empty() {
                return Output("No floating windows.".into());
            }
            let row = |(i, w): (usize, &fl::FloatWindow)| {
                let mark = if w.kind == fl::FloatKind::Video { "▶︎" } else { "◻︎" };
                let name = if w.title.is_empty() { &w.url } else { &w.title };
                let hidden = if w.hidden { " (hidden)" } else { "" };
                format!("{}. {mark} {name}{hidden}{}", i + 1, if w.pinned { " (on top)" } else { "" })
            };
            Output(s.windows.iter().enumerate().map(row).collect::<Vec<_>>().join("\n"))
        }
        "open" | "video" => match link::normalize(&cmd.rest()) {
            Some(Place::Web(l)) => done(format!("Floating {}.", l.host)),
            Some(Place::File(f)) => done(format!("Floating {}.", name_of(&f))),
            None => wrong("Usage: nook float list [--json]"),
        },
        "" | "close" | "hide" | "show" | "toggle" | "corner" | "pin" | "ghost" | "subtitles" => done("Done."),
        _ => wrong("Usage: nook float list [--json]"),
    }
}

// Inbox

pub fn inbox(cmd: &Command) -> Reply {
    let all = load::<PeopleState>("people").unwrap_or_default().people;
    match cmd.action.to_lowercase().as_str() {
        "people" | "list" => {
            let kept: Vec<&people::Person> = all.iter().filter(|p| p.kept).collect();
            if cmd.json {
                // This one list has its dates as Swift counts them, in seconds since 2001.
                let mut rows = json!(kept);
                for (row, p) in rows.as_array_mut().into_iter().flatten().zip(&kept) {
                    if let Some(at) = p.handed_at {
                        row["handedAt"] = (at.0 - 978_307_200.0).into();
                    }
                }
                return Output(json::text(&rows));
            }
            if kept.is_empty() {
                return Output(r#"No people yet. Add one: nook inbox add Mum whatsapp "+61 400 000 000""#.into());
            }
            let row = |p: &&people::Person| {
                let draft = if p.has_draft() { "  (unfinished message)" } else { "" };
                format!("{}  {}  {}{draft}", p.name, p.service.name(), p.handle)
            };
            Output(kept.iter().map(row).collect::<Vec<_>>().join("\n"))
        }
        "" | "open" | "mail" | "chats" => done("Opened Inbox."),
        "write" => match people::find(&cmd.rest(), &all) {
            Some((p, text)) => {
                let args = [p.id.to_string()].into_iter().chain((!text.is_empty()).then_some(text));
                let said = format!("Ready to write to {}. Nothing is sent until you send it.", p.name);
                fixed(said, cmd, "write", args)
            }
            None => wrong("Nobody by that name. See: nook inbox people"),
        },
        "add" => {
            let service = cmd.args.get(1).and_then(|s| Service::from_id(&s.to_lowercase()));
            let (Some(s), true) = (service, cmd.args.len() >= 3) else {
                let names = Service::ALL.map(Service::id).join("|");
                return Failure(format!("Usage: nook inbox add <name> {names} <number, username, email or link>"));
            };
            let raw = cmd.args[2..].join(" ");
            match people::handle(&raw, s, when::region().as_deref()) {
                Some(h) => {
                    let name = cmd.args[0].clone();
                    let said = format!("Added {name}: {}, {h}", s.name());
                    fixed(said, cmd, "add", [name, s.id().into(), h])
                }
                None => Failure(format!("{} needs: {}.", s.name(), s.asks().to_lowercase())),
            }
        }
        _ => wrong("Usage: nook inbox [open|chats|mail|people|write <name> <text>|add <name> <app> <number>]"),
    }
}

// Beside the camera

pub const KINDS: [&str; 16] = [
    "timer", "video", "music", "charging", "reminder", "word", "event", "sound", "sharing", "files", "copied", "awake",
    "question", "unread", "flick", "watched",
];

pub fn live(cmd: &Command) -> Reply {
    let arg = cmd.first().unwrap_or("");
    let one_of = |all: &[&str]| all.contains(&arg);
    if ["", "list", "status"].contains(&cmd.action.as_str()) {
        let on = prefs::bool("notch.activity");
        let mut kinds = nook_core::arrange::list(&prefs::string("live.kinds"));
        let mut seen = Vec::new();
        kinds.retain(|k| {
            let new = KINDS.contains(&k.as_str()) && !seen.contains(k);
            seen.push(k.clone());
            new
        });
        let [side, timers] = ["live.side", "live.timers"].map(prefs::string);
        let shape = Some(prefs::string("live.shape")).filter(|s| ["dot", "pill", "notch"].contains(&s.as_str()));
        let shape = shape.unwrap_or("dot".into());
        if cmd.json {
            let all = json!({ "on": on, "kinds": kinds, "shape": shape, "side": side, "timers": timers });
            return Output(json::text(&all));
        }
        let on = if on { "On" } else { "Off" };
        return Output(format!("{on}: {}\nShape: {shape}  Side: {side}  Timers: {timers}", kinds.join(", ")));
    }
    let island = ["always", "activity", "never", "lock", "unlock", "center", "still", "standard", "quick"];
    let good = match cmd.action.as_str() {
        "on" | "off" => true,
        "show" | "hide" => one_of(&KINDS),
        "shape" => one_of(&["dot", "pill", "notch"]),
        "side" => one_of(&["right", "left", "below"]) && cmd.args.get(1).is_none_or(|k| KINDS.contains(&k.as_str())),
        "timers" => one_of(&["next", "all", "chosen"]),
        "dial" => one_of(&["both", "ring", "number", "fill", "icon"]),
        "morph" => one_of(&["drip", "joined", "pop", "fade"]),
        "island" => {
            one_of(&island)
                || IslandForm::ALL.iter().any(|f| f.id() == arg)
                || arg.parse::<i32>().is_ok_and(|n| (-100..=100).contains(&n))
        }
        _ => false,
    };
    if good { done("Done.") } else { wrong(LIVE_USAGE) }
}

const LIVE_USAGE: &str = "Usage: nook live [list|show <kind>|hide <kind>|shape dot|pill|notch|island notch|dip|pill|dynamic|dot|always|activity|never|lock|unlock|center|still|standard|quick|<-100…100>|side right|left|below [kind]|timers next|all|chosen|dial both|ring|number|fill|icon|morph drip|joined|pop|fade|on|off]\nKinds: timer, video, music, charging, reminder, word, event, sound, sharing, files, copied, awake, question, unread, flick, watched";

// Weather

pub fn degrees(c: f64) -> String {
    format!("{}°", (if when::american() { c * 9.0 / 5.0 + 32.0 } else { c }).round() as i64)
}

pub fn weather(cmd: &Command) -> Reply {
    match cmd.action.as_str() {
        "list" | "status" => {
            let saved: Saved = load("weather").unwrap_or_default();
            let (Some(place), Some(r)) = (&saved.place, &saved.report) else {
                return wrong("No weather yet. Choose a city: nook weather set <city>");
            };
            if cmd.json {
                return Output(json::text_with_seconds(&saved));
            }
            let now = Date::now();
            let (t, sky_now) = (degrees(r.temperature), sky::words(r.code));
            let mut out = format!("{}  {t} {sky_now}  checked {}", place.name, when::time(r.fetched));
            for d in r.week(now) {
                let (rain, code) = r.ahead(&d, now);
                let day = when::parts(d.at, "EEEdMMM", r.offset);
                let (high, low, words) = (degrees(d.high), degrees(d.low), sky::words(code));
                out += &format!("\n{day}  {high} / {low}  {words}  rain {rain}%");
            }
            Output(out)
        }
        "" | "open" => done("Opened the weather."),
        "off" => done("Weather is off."),
        "set" if !cmd.args.is_empty() => done(format!("Looking up {}…", cmd.rest())),
        _ => wrong("Usage: nook weather [open|list|off|set <city>]"),
    }
}

/// Flick, coming out of the notch.
pub fn flick(cmd: &Command) -> Reply {
    use crate::tools::flick as it;
    let words = cmd.args.join(" ");
    let (there, on) = (it::path().is_some(), it::running().is_some());
    let action = cmd.action.to_lowercase();
    match action.as_str() {
        "" | "status" if cmd.json => Output(format!(
            "{{\"installed\":{there},\"running\":{on},\"comesWithNook\":{},\"inNotch\":{},\"unusedMinutes\":{}}}",
            it::comes_with_nook(),
            it::wanted(),
            prefs::int("flick.unused")
        )),
        "" | "status" if !there => Output("Flick isn’t on this Mac.".into()),
        "" | "status" => {
            let open = if on { "Flick is open" } else { "Flick is closed" };
            let place = if it::wanted() { ", and shows in the notch" } else { ", in its own window" };
            Output(format!("{open}{place}"))
        }
        "unused" => match nook_core::on_demand::minutes(&words) {
            None => wrong("Say how long: nook flick unused 1h, or never"),
            Some(0) => done("Flick stays open until you quit it."),
            Some(m) => done(format!("Flick quits after {} without use.", fmt::short(m as f64 * 60.0))),
        },
        "ask" if words.is_empty() => wrong("Say what to ask: nook flick ask open my downloads"),
        "on" | "ask" | "open" if !there => wrong(format!("Flick isn’t on this Mac. Get it at {}", it::GUIDE)),
        "on" => done("Opening Flick in the notch."),
        "ask" => done("It’s in Flick’s box. Press Return there to send it."),
        "open" => done("Opening Flick."),
        "off" => done("Flick goes back to its own window."),
        "quit" => done("Quitting Flick."),
        "stop" => done("Stopping what Flick is doing."),
        _ => wrong(
            "Usage: nook flick [status] [--json] | on | off | open | ask <words> | stop | quit | unused <1h|never>",
        ),
    }
}
