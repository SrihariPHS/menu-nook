//! What every page is built from: white on glass, and nothing brighter than what matters most.

use crate::{
    prefs,
    ui::{Align, Design, Node, Weight, black, col, field, icon, over, row, space, text, white},
};
use objc2_app_kit::NSWorkspace;

/// A soft panel a group of things sits in.
pub trait Well {
    fn well(self, radius: f64, lit: bool) -> Self;
    fn rounded(self, radius: f64) -> Self;
}
fn corners(radius: f64) -> f64 {
    radius * prefs::double("notch.corners")
}
pub fn well_light() -> f64 {
    prefs::double("notch.tiles")
}
impl Well for Node {
    fn well(self, radius: f64, lit: bool) -> Self {
        let n = self.fill(white(well_light() + if lit { 0.07 } else { 0.0 })).round(corners(radius));
        if NSWorkspace::sharedWorkspace().accessibilityDisplayShouldIncreaseContrast() {
            return n.edge(white(0.6), 1.0);
        }
        n
    }
    fn rounded(self, radius: f64) -> Self {
        self.round(corners(radius)).clip()
    }
}

/// Large numbers and dates, in the lettering chosen for them.
pub fn lettered(words: impl Into<String>, size: f64, key: &str) -> Node {
    let style = prefs::string(key);
    let wide = style == "wide";
    let weight = match prefs::string("notch.weight").as_str() {
        "light" => Weight::Light,
        "bold" => Weight::Bold,
        _ => Weight::Medium,
    };
    text(words, size * if wide { 0.92 } else { 1.0 }, weight).font(|f| {
        f.track = if wide { 0.0 } else { -size * 0.022 };
        f.design = match style.as_str() {
            "wide" => Design::Wide,
            "rounded" => Design::Rounded,
            "serif" => Design::Serif,
            _ => Design::Plain,
        };
    })
}

/// A round button with a symbol, or a capsule with its name too.
pub struct HoodButton {
    title: String,
    symbol: &'static str,
    filled: bool,
    label: bool,
}
impl HoodButton {
    pub fn new(title: impl Into<String>, symbol: &'static str) -> Self {
        Self { title: title.into(), symbol, filled: false, label: false }
    }
    pub fn filled(mut self, on: bool) -> Self {
        self.filled = on;
        self
    }
    pub fn labelled(mut self) -> Self {
        self.label = true;
        self
    }
    pub fn node(self, act: impl Fn() + 'static) -> Node {
        let ink = if self.filled { black(1.0) } else { white(1.0) };
        let mut inside = vec![icon(self.symbol, 12.0, Weight::Semibold).ink(ink)];
        if self.label {
            inside.push(text(self.title.clone(), 12.0, Weight::Semibold).ink(ink));
        }
        let n = if self.label { row(6.0, inside).pad(12.0, 0.0).h(30.0) } else { over(inside).size(30.0, 30.0) };
        n.round(15.0)
            .fill(white(if self.filled { 0.92 } else { 0.12 }))
            .hot(white(if self.filled { 1.0 } else { 0.22 }))
            .press(0.88, act)
            .label(self.title.clone())
            .help(self.title)
            .firm()
    }
}

/// A small symbol that only lights up with the pointer on it.
pub struct SoftIcon {
    symbol: &'static str,
    help: String,
    lit: bool,
}
impl SoftIcon {
    pub fn new(symbol: &'static str, help: impl Into<String>) -> Self {
        Self { symbol, help: help.into(), lit: false }
    }
    pub fn lit(mut self, on: bool) -> Self {
        self.lit = on;
        self
    }
    pub fn node(self, act: impl Fn() + 'static) -> Node {
        over(vec![icon(self.symbol, 11.5, Weight::Semibold).ink(white(if self.lit { 1.0 } else { 0.7 }))])
            .size(28.0, 24.0)
            .round(12.0)
            .hot(white(0.14))
            .press(0.86, act)
            .label(self.help.clone())
            .help(self.help)
            .firm()
    }
}

/// The white one beside words about what just happened.
pub fn notice_button(title: &str, help: &str, act: impl Fn() + 'static) -> Node {
    row(0.0, vec![text(title, 11.5, Weight::Semibold).ink(black(1.0))])
        .pad(9.0, 0.0)
        .h(20.0)
        .round(10.0)
        .fill(white(0.92))
        .press(0.92, act)
        .label(title)
        .help(help)
        .firm()
}

/// A place to type, in a well.
pub fn well_field(id: &'static str, prompt: &str, symbol: &'static str, words: &str, after: Vec<Node>) -> Node {
    let mut inside = vec![icon(symbol, 13.0, Weight::Semibold).ink(white(0.78)), field(id, prompt, words, 14.0)];
    inside.extend(after);
    row(10.0, inside).pad(14.0, 0.0).h(40.0).grow().well(14.0, false).key(format!("field {id}"))
}

/// A row of choices with the chosen one lit.
#[allow(dead_code)]
pub fn picker(
    name: &str,
    all: &[(&'static str, &str)],
    chosen: &str,
    act: impl Fn(&'static str) + Clone + 'static,
) -> Node {
    let one = |(id, words): &(&'static str, &str)| {
        let (on, id, act) = (*id == chosen, *id, act.clone());
        row(0.0, vec![text(*words, 12.0, Weight::Semibold).ink(white(if on { 1.0 } else { 0.78 }))])
            .pad(11.0, 0.0)
            .h(26.0)
            .round(13.0)
            .press(0.95, move || act(id))
            .label(*words)
            .chosen(on)
            .firm()
            .key(id)
    };
    let mut inside: Vec<Node> = all.iter().map(one).collect();
    // The light moves to whichever is chosen.
    for n in &mut inside {
        if n.chosen {
            *n = n.clone().fill(white(0.2));
        }
    }
    row(0.0, inside).pad(2.0, 2.0).round(15.0).fill(white(0.08)).label(name).firm()
}

pub fn heading(words: &str) -> Node {
    text(words, 12.0, Weight::Semibold).ink(white(0.78))
}

/// Said when there is nothing: what would be here, and how to get it.
#[allow(dead_code)]
pub fn nothing(symbol: &'static str, words: &str, more: &str) -> Node {
    let mut inside = vec![icon(symbol, 22.0, Weight::Medium).ink(white(0.7)), text(words, 14.0, Weight::Semibold)];
    if !more.is_empty() {
        inside.push(text(more, 12.0, Weight::Medium).ink(crate::ui::QUIET).lines(3).centred());
    }
    col(6.0, inside).align(Align::Middle)
}

/// Holds something to the left of a line, the rest of it empty.
#[allow(dead_code)]
pub fn left(n: Node) -> Node {
    row(0.0, vec![n, space(0.0)]).grow()
}
