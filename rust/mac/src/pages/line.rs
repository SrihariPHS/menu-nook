//! What a line typed into the notch will do, said before it does it, and then done.

use crate::{
    notch::{notch, strip},
    tools::timer::{self, Mode},
    when,
};
use nook_core::{
    Calendar, Date, fmt,
    quick::{self, Quick},
    time::TimeInput,
    timer::StudyPlan,
};

/// Every name a tool goes by, in small letters, with its id.
fn names() -> Vec<(String, String)> {
    let places = strip::ALL.iter().filter(|i| strip::is_on(i)).filter_map(|i| strip::made(i));
    places
        .flat_map(|p| {
            std::iter::once(p.name.to_lowercase())
                .chain(super::find::also(p.id).iter().map(|a| a.to_string()))
                .map(|n| (n, p.id.to_owned()))
        })
        .collect()
}
pub fn read(line: &str) -> Option<Quick> {
    quick::parse(line, &names(), &[], Date::now(), &Calendar::here())
}

/// A symbol and the words for it. Nothing for what isn't here yet, or is found by name instead.
pub fn meaning(q: &Quick) -> Option<(&'static str, String)> {
    Some(match q {
        Quick::Timer(input, name) => {
            let what = match input {
                TimeInput::Duration(s) => fmt::short(*s),
                _ => format!("until {}", when::time(input.end(Date::now(), &Calendar::here()))),
            };
            let name = if name.is_empty() { String::new() } else { format!(", {name}") };
            ("timer", format!("Start a timer, {what}{name}"))
        }
        Quick::Study(words) => {
            let plan = StudyPlan::parse(words).0;
            ("graduationcap.fill", format!("Study, {} × {}", plan.rounds, fmt::short(plan.focus)))
        }
        _ => return None,
    })
}

/// Does what the line says.
pub fn commit() {
    let line = notch().state.borrow().query.clone();
    let Some(q) = read(&line) else { return notch().end_line() };
    match q {
        Quick::Timer(_, name) => {
            let words = line.trim();
            let words = words.get(..6).filter(|w| w.eq_ignore_ascii_case("timer ")).map_or(words, |_| &words[6..]);
            if let Err(why) = timer::submit(words, Mode::Once) {
                notch().state.borrow_mut().failed = Some(why.into());
                return notch().refresh(true);
            }
            notch().end_line();
            notch().confirm(if name.is_empty() { "Timer started".into() } else { format!("{name} started") }, "timer");
        }
        Quick::Study(words) => {
            notch().end_line();
            timer::study_words(&words);
        }
        Quick::Tool(id) => {
            notch().end_line();
            notch().activate(&id, false);
        }
        _ => {}
    }
}
