//! What a line typed into the open island means. Typing needs no mode: a length starts a timer, a link opens, a
//! tool's name opens it, and anything else is a to-do. A port of `QuickCommand`.

use crate::link::pasted_link;
use crate::plan::parse_line;
use crate::time::TimeInput;
use chrono::{DateTime, TimeZone, Utc};

#[derive(Clone, Debug, PartialEq)]
pub enum Command {
    Timer(TimeInput, String),
    Repeat(f64, String),
    Daily(u32, u32, String),
    Link(String),
    Tool(String),
    Note(String),
    /// A note that comes back until it sticks.
    Remember(String),
    Todo(String, Option<DateTime<Utc>>),
    Study(String),
}

/// `tools`: names and other names (lowercase) with their ids, best first.
pub fn parse<Tz: TimeZone>(raw: &str, tools: &[(String, String)], now: &DateTime<Tz>) -> Option<Command> {
    let text = raw.trim();
    if text.is_empty() {
        return None;
    }
    if let Some(url) = pasted_link(text) {
        return Some(Command::Link(url));
    }
    let lower = text.to_lowercase();
    let rest = |n: usize| text[n..].trim().to_owned();
    for p in ["note: ", "note "] {
        if lower.starts_with(p) && !rest(p.len()).is_empty() {
            return Some(Command::Note(rest(p.len())));
        }
    }
    for p in ["study: ", "study "] {
        if lower.starts_with(p) {
            let r = rest(p.len());
            // "study for the test tomorrow" is something to do, not something to start.
            if parse_line(&r, now).1.is_none() {
                return Some(Command::Study(r));
            }
        }
    }
    for p in ["remember: ", "remember "] {
        if lower.starts_with(p) && !lower.starts_with("remember to ") && !rest(p.len()).is_empty() {
            return Some(Command::Remember(rest(p.len())));
        }
    }
    for p in ["todo: ", "task: ", "todo ", "task "] {
        if lower.starts_with(p) {
            return todo(&rest(p.len()), now);
        }
    }
    // "25m tea", "timer 25m", "3:30pm call". A bare number is a count in a sentence, not a length.
    for prefix in ["timer repeat ", "every ", "timer daily ", "daily "] {
        if lower.starts_with(prefix) {
            match TimeInput::parse_leading(&text[prefix.len()..]) {
                Some((TimeInput::Duration(seconds), name)) if !prefix.contains("daily") && seconds >= 1. => {
                    return Some(Command::Repeat(seconds, name))
                }
                Some((TimeInput::Clock {hour,minute,..},name)) if prefix.contains("daily") => {
                    return Some(Command::Daily(hour,minute,name))
                }
                _ => {}
            }
        }
    }
    let named_timer = lower.starts_with("timer ");
    let timed = if named_timer { text[6..].trim() } else { text };
    if let Some((input, name)) = TimeInput::parse_leading(timed) {
        let bare = !name.is_empty() && timed.split(' ').next().is_some_and(|w| w.chars().all(|c| c.is_ascii_digit()));
        if named_timer || (timed.starts_with(|c: char| c.is_ascii_digit()) && !bare) {
            return Some(Command::Timer(input, name));
        }
    }
    if let Some((_, id)) = tools.iter().find(|(n, _)| *n == lower) {
        return Some(Command::Tool(id.clone()));
    }
    if lower.chars().count() >= 2 && !lower.contains(' ') {
        if let Some((_, id)) = tools.iter().find(|(n, _)| n.starts_with(&lower)) {
            return Some(Command::Tool(id.clone()));
        }
    }
    todo(text, now)
}

fn todo<Tz: TimeZone>(text: &str, now: &DateTime<Tz>) -> Option<Command> {
    let (title, at) = parse_line(text, now);
    (!title.is_empty()).then_some(Command::Todo(title, at))
}

/// Sentences become to-dos; a word or two is probably a name.
pub fn looks_like_a_task(text: &str) -> bool {
    text.split_whitespace().count() >= 3
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::Local;
    fn p(s: &str) -> Option<Command> {
        parse(s, &[("timer".into(), "timer".into()), ("plan".into(), "plan".into())], &Local::now())
    }
    #[test]
    fn meanings() {
        assert_eq!(p("25m tea"), Some(Command::Timer(TimeInput::Duration(1500.0), "tea".into())));
        assert_eq!(p("timer 5"), Some(Command::Timer(TimeInput::Duration(300.0), "".into())));
        assert!(matches!(p("3 eggs"), Some(Command::Todo(t, None)) if t == "3 eggs"));
        assert_eq!(p("tim"), Some(Command::Tool("timer".into())));
        assert_eq!(p("note Spanish verbs"), Some(Command::Note("Spanish verbs".into())));
        assert_eq!(p("youtube.com"), Some(Command::Link("https://youtube.com".into())));
        assert!(matches!(p("call mum tomorrow 4pm"), Some(Command::Todo(t, Some(_))) if t == "call mum"));
        assert_eq!(p("study 25/5x4 maths"), Some(Command::Study("25/5x4 maths".into())));
    }
}
