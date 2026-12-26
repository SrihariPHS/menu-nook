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

/// A second line, or any words that aren't bold.
pub fn hood_text(words: impl Into<String>, size: f64) -> Node {
    text(words, size, Weight::Medium)
}

/// A small capsule to press, for what can be done with one thing in a list.
pub fn chip(words: &str, symbol: &'static str, act: impl Fn() + 'static) -> Node {
    let mut inside = vec![text(words, 12.0, Weight::Medium)];
    if !symbol.is_empty() {
        inside.insert(0, icon(symbol, 10.5, Weight::Medium));
    }
    let n = row(4.0, inside).pad(10.0, 0.0).h(24.0).round(12.0).fill(white(0.12)).hot(white(0.22));
    n.press(0.94, act).label(words).firm()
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
    let mut inside = vec![icon(symbol, 13.0, Weight::Semibold).ink(white(0.9)), field(id, prompt, words, 14.0)];
    inside.extend(after);
    if !words.is_empty() {
        let clear = over(vec![icon("xmark.circle.fill", 13.0, Weight::Regular).ink(white(0.6))]).size(20.0, 24.0);
        inside
            .push(clear.press(0.8, move || super::typed(id, String::new(), false)).label("Clear").firm().key("clear"));
    }
    row(8.0, inside).pad(13.0, 0.0).h(36.0).grow().well(18.0, false).key(format!("field {id}"))
}

/// A row of choices. The white lens slides to whichever is chosen.
pub fn lens_picker(
    name: &str,
    width: f64,
    all: &[(String, String)],
    chosen: &str,
    act: impl Fn(&str) + Clone + 'static,
) -> Node {
    let n = all.len().max(1) as f64;
    let each = (width - 6.0 - 2.0 * (n - 1.0)) / n;
    let mut inside = Vec::new();
    if let Some(i) = all.iter().position(|(id, _)| id == chosen) {
        let lens = over(vec![]).size(each, 30.0).round(15.0).fill(white(0.92)).at(Align::Start, Align::Middle);
        inside.push(lens.shift(i as f64 * (each + 2.0), 0.0).key("lens"));
    }
    let options = all.iter().map(|(id, words)| {
        let (on, act, key) = (id == chosen, act.clone(), id.clone());
        over(vec![text(words.clone(), 12.5, Weight::Semibold).digits().ink(if on { black(1.0) } else { white(0.82) })])
            .size(each, 30.0)
            .press(0.94, move || act(&key))
            .label(format!("{name}, {words}"))
            .chosen(on)
            .key(id)
    });
    inside.push(row(2.0, options.collect()));
    over(inside).pad(3.0, 3.0).size(width, 36.0).well(18.0, false)
}

/// Lines that fill from the left, tallest where the filling is.
pub fn level_lines(value: f64, count: usize, width: f64, tall: f64) -> Node {
    let n = count as f64;
    let (pitch, at) = (width / n, value * n - 0.5);
    let wide = pitch * 0.5;
    let bars = (0..count).map(|i| {
        let d = i as f64 - at;
        let crest = if value <= 0.0 { 0.0 } else { (-d * d / 3.2).exp() };
        let full = (0.5 - d).clamp(0.0, 1.0);
        let h = tall * (0.30 + 0.10 * full + 0.60 * crest);
        (
            nook_core::Rect::new((i as f64 + 0.5) * pitch - wide / 2.0, (tall - h) / 2.0, wide, h),
            white(0.26 + 0.70 * full),
        )
    });
    crate::ui::bars(bars.collect()).size(width, tall).firm()
}

/// One of Home's small tiles: a press anywhere on it that isn't a button opens its page.
pub fn small_tile(inside: Node, page: &'static str, label: &str, size: nook_core::Size) -> Node {
    let edge = if size.width < 80.0 { 4.0 } else { 12.0 };
    let across = if size.width < 110.0 { Align::Middle } else { Align::Start };
    over(vec![inside.grow().at(across, Align::Middle)])
        .pad(edge, 4.0)
        .well((size.height * 0.3).min(18.0), false)
        .hot(white(well_light() + 0.07))
        .press(0.98, move || crate::notch::notch().select(page, false))
        .label(label)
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
