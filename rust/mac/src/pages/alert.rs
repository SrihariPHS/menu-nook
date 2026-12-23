//! Something that needs an answer: a timer that ended, or a to-do that is due.

use super::parts::HoodButton;
use crate::{
    tools::alerts,
    ui::{Node, QUIET, Weight, col, icon, over, row, text, white},
};

fn symbol(id: &str, main: bool) -> &'static str {
    match id {
        "snooze" | "later" => "clock",
        "restart" | "again" => "arrow.counterclockwise",
        "start" => "play.fill",
        "open" => "arrow.up.right",
        _ if main => "checkmark",
        _ => "xmark",
    }
}

pub fn page() -> Node {
    let all = alerts::waiting();
    let Some(c) = all.first() else { return over(vec![]).size(560.0, 46.0) };
    let more = if all.len() > 1 { format!(", {} more after this", all.len() - 1) } else { String::new() };
    let last = c.actions.len().saturating_sub(1);
    let buttons = c.actions.iter().enumerate().map(|(i, (id, words))| {
        let id = *id;
        HoodButton::new(words.clone(), symbol(id, i == last))
            .labelled()
            .filled(i == last)
            .node(move || alerts::answer(id))
    });
    let mark = over(vec![icon(c.symbol.clone(), 25.0, Weight::Semibold).ink(c.ink)])
        .size(46.0, 46.0)
        .round(23.0)
        .fill(white(0.1));
    let words = vec![
        text(c.title.clone(), 17.0, Weight::Semibold).lines(2).grow(),
        text(format!("{}{more}", c.detail), 12.0, Weight::Medium).ink(QUIET).lines(3).grow(),
    ];
    let buttons = row(7.0, buttons.collect()).firm();
    row(14.0, vec![mark.firm(), col(2.0, words).grow(), buttons]).w(560.0).key(format!("card {}", c.at))
}

/// Return may have been on its way to whatever you were typing when this arrived.
pub fn enter() -> bool {
    let all = alerts::waiting();
    let main = all.first().filter(|c| crate::ui::motion::now() - c.at > 1.0).and_then(|c| c.actions.last());
    main.is_some_and(|(id, _)| {
        alerts::answer(id);
        true
    })
}
