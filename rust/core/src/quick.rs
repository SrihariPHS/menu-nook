//! What a line typed into the open notch means. Typing needs no mode: a length starts a timer, a link floats, a tool's
//! name opens it, and anything else is a to-do.

use crate::{
    Calendar, Date, Uuid,
    link::{self, Link},
    people::{self, Person},
    plan,
    time::TimeInput,
};

#[derive(Clone, Debug, PartialEq)]
pub enum Quick {
    Timer(TimeInput, String),
    Link(Link),
    Tool(String),
    Note(String),
    /// A note that comes back until it sticks.
    Remember(String),
    Todo(String, Option<Date>),
    /// Remind me about what is in front of me; the rest says when, if it does.
    About(String),
    Study(String),
    Message(Uuid, String),
}

/// The rest of `text` when it starts with one of these, whatever its capitals.
fn after<'a>(text: &'a str, prefixes: &[&str]) -> Option<&'a str> {
    prefixes.iter().find_map(|p| text.get(..p.len()).filter(|t| t.eq_ignore_ascii_case(p)).map(|_| &text[p.len()..]))
}

/// `tools`: names and other names (in small letters) with their ids, best match first.
pub fn parse(raw: &str, tools: &[(String, String)], people: &[Person], now: Date, cal: &Calendar) -> Option<Quick> {
    let text = raw.trim();
    if text.is_empty() {
        return None;
    }
    if let Some(l) = link::pasted(text) {
        return Some(Quick::Link(l));
    }
    let lower = text.to_lowercase();
    let filled = |s: &str| Some(s.trim().to_owned()).filter(|s| !s.is_empty());
    if let Some(body) = after(text, &["note ", "note: "]).and_then(filled) {
        return Some(Quick::Note(body));
    }
    if let Some(rest) = after(text, &["remind me about this", "remind me of this", "remind this"])
        && (rest.is_empty() || rest.starts_with(' '))
    {
        return Some(Quick::About(rest.trim().into()));
    }
    if let Some(rest) = after(text, &["study ", "study: "]) {
        // "study for the test tomorrow" is something to do, not something to start.
        if plan::parse_line(rest.trim(), now, cal).1.is_none() {
            return Some(Quick::Study(rest.trim().into()));
        }
    }
    if let Some(rest) = after(text, &["message ", "text ", "msg ", "tell "])
        && let Some((person, words)) = people::find(rest, people)
    {
        return Some(Quick::Message(person.id, words));
    }
    if !lower.starts_with("remember to ")
        && let Some(body) = after(text, &["remember ", "remember: "]).and_then(filled)
    {
        return Some(Quick::Remember(body));
    }
    if let Some(rest) = after(text, &["todo ", "task ", "todo: ", "task: "]) {
        return todo(rest, now, cal);
    }
    // "25m tea", "timer 25m", "3:30pm call". A bare number is a count in a sentence, not a length.
    let asked = after(text, &["timer "]);
    let timed = asked.unwrap_or(text);
    if (asked.is_some() || timed.starts_with(char::is_numeric))
        && let Some((input, name)) = TimeInput::parse_leading(timed)
        && (asked.is_some() || !bare_number(timed, &name))
    {
        return Some(Quick::Timer(input, name));
    }
    if let Some((_, id)) = tools.iter().find(|(name, _)| *name == lower) {
        return Some(Quick::Tool(id.clone()));
    }
    if lower.chars().count() >= 2
        && !lower.contains(' ')
        && let Some((_, id)) = tools.iter().find(|(name, _)| name.starts_with(&lower))
    {
        return Some(Quick::Tool(id.clone()));
    }
    todo(text, now, cal)
}

fn todo(text: &str, now: Date, cal: &Calendar) -> Option<Quick> {
    let (title, at) = plan::parse_line(text, now, cal);
    (!title.is_empty()).then_some(Quick::Todo(title, at))
}

/// "3 eggs" is a to-do; "3" and "3m eggs" are timers.
fn bare_number(text: &str, name: &str) -> bool {
    !name.is_empty() && text.split(' ').next().is_some_and(|w| w.chars().all(char::is_numeric))
}
