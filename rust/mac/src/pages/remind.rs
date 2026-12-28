//! One question: when? Asked by "Remind me about this".

use super::parts::{HoodButton, hood_text, well_field};
use crate::{
    notch::notch,
    tools::remind,
    ui::{Kind, Node, ORANGE, QUIET, Weight, col, field, icon, over, row},
    when,
};
use nook_core::{
    Calendar, Date,
    plan::{PlanAbout, RemindWhen},
};
use std::cell::RefCell;

#[derive(Default)]
struct Asked {
    this: Option<PlanAbout>,
    /// What it will be called. Yours to change.
    title: String,
    typed: String,
    problem: bool,
}
thread_local! {
    static ASKED: RefCell<Asked> = RefCell::default();
}
pub fn take(this: PlanAbout) {
    let title = this.title.clone();
    ASKED.set(Asked { this: Some(this), title, ..Asked::default() });
}

fn save(at: Option<Date>, in_app: bool) {
    let Some((this, title)) = ASKED.with_borrow(|a| Some((a.this.clone()?, a.title.clone()))) else { return };
    remind::keep(&this, &title, at, in_app);
}
pub fn typed(id: &str, words: String, enter: bool) {
    if id == "remind title" {
        ASKED.with_borrow_mut(|a| a.title = words);
        return if enter { notch().focus("remind when") } else { notch().refresh(true) };
    }
    if !enter {
        ASKED.with_borrow_mut(|a| (a.typed, a.problem) = (words, false));
    } else if let Some(at) = remind::at(&words) {
        return save(Some(at), false);
    } else {
        ASKED.with_borrow_mut(|a| a.problem = !words.trim().is_empty());
    }
    notch().refresh(true);
}

fn symbol(w: RemindWhen) -> &'static str {
    match w {
        RemindWhen::Hour => "clock",
        RemindWhen::Evening => "moon.fill",
        RemindWhen::Tomorrow => "sun.max.fill",
        RemindWhen::Monday => "calendar",
    }
}

pub fn page() -> Node {
    let (this, title, typed, problem) =
        ASKED.with_borrow(|a| (a.this.clone().unwrap_or_default(), a.title.clone(), a.typed.clone(), a.problem));
    let mark = match this.bundle.as_deref().and_then(crate::apps::path_of) {
        Some(p) => Node::new(Kind::App(p)).size(34.0, 34.0),
        None => over(vec![icon("bell.fill", 20.0, Weight::Semibold)]).size(34.0, 34.0),
    };
    let words = vec![hood_text("Remind me about", 11.5).ink(QUIET), field("remind title", "What is it?", title, 16.0)];
    let offered = RemindWhen::offered(Date::now(), &Calendar::here()).into_iter().map(|w| {
        let b = HoodButton::new(w.label(), symbol(w)).labelled();
        b.node(move || save(Some(w.date(Date::now(), &Calendar::here())), false))
    });
    let at = remind::at(&typed);
    let last = if let Some(at) = at {
        HoodButton::new(when::due(at), "checkmark").labelled().filled(true).node(move || save(Some(at), false))
    } else if let (Some(app), Some(_)) = (&this.app, &this.bundle) {
        let words = format!("When I’m next in {app}");
        HoodButton::new(words, "arrow.uturn.backward").labelled().node(|| save(None, true))
    } else {
        HoodButton::new("No time", "checklist").labelled().node(|| save(None, false))
    };
    let mut out = vec![
        row(12.0, vec![mark.firm(), col(2.0, words).grow()]).grow(),
        row(7.0, offered.collect()),
        row(8.0, vec![well_field("remind when", "Or type a time: friday 4pm", "clock", &typed, vec![]), last]).grow(),
    ];
    if problem {
        let words = "Nook couldn’t read that time. Try “tomorrow 9am” or “in 20m”.";
        out.push(hood_text(words, 11.5).ink(ORANGE).key("problem"));
    }
    col(12.0, out).w(560.0)
}
