//! What is on Flick's pill, laid out as it is in Flick's own window: what it is doing, what it says, what it asks and
//! where you type; and the other Flicks beside it. Doing something never changes its shape; only what there is to read or
//! answer does.

use crate::{
    app,
    notch::pill::{self, Look, surface},
    tools::{
        flick::{self, Stage, act, act_on, send},
        remind,
    },
    ui::{
        Act, Align, Ink, Kind, Node, Weight, accent, col, dark, field, icon,
        menu::{self, Line, line},
        over, primary, row, space, text,
    },
};
use nook_core::{
    Date, Rect, Size,
    flick::{FlickState, One},
    fmt,
    plan::PlanAbout,
};
use serde_json::json;
use std::rc::Rc;

pub const WIDE: f64 = 408.0;
pub const WAITING: f64 = 90.0;
pub const GAP: f64 = 8.0;
pub const PLUS: f64 = 36.0;
const RED: Ink = Ink(0.89, 0.13, 0.19, 1.0);
const AMBER: Ink = Ink(1.0, 0.64, 0.15, 1.0);
const ORANGE: Ink = Ink(1.0, 0.58, 0.0, 1.0);

fn quiet() -> Ink {
    primary(0.7)
}
/// Flick's own five. Orange and red stay for “muted”, “needs you” and hanging up.
fn colour(hue: usize) -> Ink {
    const DARK: [(f64, f64, f64); 5] =
        [(0.39, 0.90, 0.84), (0.46, 0.77, 1.0), (0.77, 0.68, 1.0), (1.0, 0.63, 0.80), (0.86, 0.89, 0.47)];
    const LIGHT: [(f64, f64, f64); 5] =
        [(0.0, 0.42, 0.39), (0.03, 0.36, 0.70), (0.42, 0.28, 0.78), (0.72, 0.15, 0.43), (0.40, 0.39, 0.02)];
    let c = (if dark() { DARK } else { LIGHT })[hue.min(4)];
    Ink(c.0, c.1, c.2, 1.0)
}

struct Page {
    s: FlickState,
    look: Look,
    words: String,
    /// “Opened Safari.” fits where you type, so it needs no box of its own.
    brief: bool,
}

pub fn page(look: &Look) -> Node {
    let s = flick::state();
    let brief = !s.underway()
        && !s.attention
        && s.outcome != "ask"
        && !s.words.is_empty()
        && !s.words.contains('\n')
        && text(s.words.clone(), 15.0, Weight::Medium).measure(f64::INFINITY).width <= WIDE - 152.0;
    let on = flick::stage() == Stage::On;
    let p = Page { s, look: *look, words: flick::text(), brief };
    let (fill, edge) = surface();
    let edge = if look.dropping { (colour(p.s.hue()), 1.5) } else { (edge, 0.75) };
    let inside = if on { p.all() } else { vec![p.closed()] };
    let whole = col(0.0, inside).w(WIDE).round(24.0).fill(fill).edge(edge.0, edge.1).clip().key("pill");
    let whole = whole.over(pill::hovered);
    if on { whole.menu(others) } else { whole }
}

impl Page {
    fn headed(&self) -> bool {
        self.s.underway() || !self.s.words.is_empty() && !self.brief
    }
    fn all(&self) -> Vec<Node> {
        let s = &self.s;
        let mut out = Vec::new();
        if self.headed() {
            out.push(self.header().key("header"));
        }
        if !s.access.is_empty() {
            out.push(self.asking().key("asking"));
        } else if s.collecting {
            out.push(self.collecting().key("collecting"));
        } else if !s.words.is_empty() && !self.brief && !self.look.folded {
            out.push(self.said().key("said"));
        }
        if s.shows_steps && s.working() {
            out.push(self.steps().key("steps"));
        }
        // Under a task or a call, the line opens when you ask for it. Otherwise it is always there.
        if s.access.is_empty() && (!s.underway() || self.look.typing) {
            if self.headed() {
                let rule = over(vec![]).fill(primary(0.12)).h(1.0).grow().key("rule");
                out.push(row(0.0, vec![rule]).pad(14.0, 0.0).grow());
            }
            let extras = self.extras();
            if !extras.is_empty() {
                let extras = col(6.0, extras).pads(10.0, 12.0, 0.0, 12.0).grow();
                out.push(extras.key("extras"));
            }
            out.push(self.line().key("line"));
        }
        out
    }

    // What it is doing.

    fn header(&self) -> Node {
        let s = &self.s;
        let one = One {
            open: true,
            working: s.working(),
            call: s.call,
            asks: !s.access.is_empty(),
            sign: s.sign.clone(),
            attention: s.attention,
            ..One::default()
        };
        let me = s.row.iter().find(|o| o.open).unwrap_or(&one);
        let mut words = vec![text(s.title.clone(), 14.0, Weight::Semibold).ink(primary(1.0))];
        if !s.note.is_empty() && self.look.row > 40.0 {
            let note = s.note.replace('\n', " ");
            // The newest words stay in view as it hears them.
            let note = if s.call { tail(&note, 12.0, 190.0) } else { note };
            words.push(text(note, 12.0, Weight::Regular).ink(quiet()));
        }
        let mut lead = vec![mark(me, flick::level(), s.muted), col(1.0, words).grow()];
        if let Some(since) = s.call_started.filter(|_| s.call) {
            let gone = Date::now().since(since).max(0.0).floor();
            lead.push(text(fmt::clock(gone), 12.0, Weight::Medium).digits().ink(quiet()).firm());
        }
        let lead = row(10.0, lead).h(self.look.row).grow().label(s.title.clone()).key("me");
        let lead = if s.access.is_empty() { lead.press(1.0, || pill::open(false)).help("Type to Flick") } else { lead };
        row(10.0, vec![lead, self.controls()]).pads(0.0, 8.0, 0.0, 14.0).h(self.look.row).grow()
    }

    fn controls(&self) -> Node {
        let (s, side) = (&self.s, side(self.look.row));
        let key = |symbol, name, act: fn()| Key::new(symbol, name, act).side(side);
        let mut out = Vec::new();
        if s.underway() && s.access.is_empty() {
            let symbol = if self.look.typing { "keyboard.fill" } else { "keyboard" };
            out.push(key(
                symbol,
                "Type to Flick",
                if self.look.typing { || pill::stop_typing(false) } else { || pill::open(false) },
            ));
        }
        if !s.words.is_empty() && !self.brief && s.access.is_empty() {
            out.push(if self.look.folded {
                key("chevron.down", "Show reply", || pill::fold(false))
            } else {
                key("chevron.up", "Hide reply", || pill::fold(true))
            });
        }
        if s.paused {
            out.push(key("play.fill", "Carry on", || act("resume")).when(s.ready));
            let what = if s.knows_row() { || act("dropped") } else { || act("discard") };
            out.push(key("stop.fill", "Discard this task", what));
        }
        if s.busy && s.knows_row() {
            out.push(if s.behind {
                key("rectangle.on.rectangle.fill", "Working in the background", || {}).when(false)
            } else {
                key("rectangle.on.rectangle", "Move to the background", || act("behind"))
            });
        }
        if s.busy {
            out.push(key("pause.fill", "Pause", || act("pause")));
        }
        if s.working() {
            out.push(key("stop.fill", "Stop", || act("stop")));
        }
        if s.call {
            out.push(if s.muted {
                key("mic.slash.fill", "Unmute", || act("mute")).fill(AMBER, Ink(0.0, 0.0, 0.0, 1.0))
            } else {
                key("mic.fill", "Mute", || act("mute")).fill(primary(0.1), primary(1.0))
            });
            let end = key("phone.down.fill", "End the conversation", || act("hangup"));
            out.push(end.fill(RED, Ink(1.0, 1.0, 1.0, 1.0)).wide(40.0));
        }
        row(4.0, out.into_iter().map(Key::node).collect()).firm()
    }

    // What needs reading, or an answer.

    /// Return doesn't answer it: it may have been meant for something else.
    fn asking(&self) -> Node {
        let s = &self.s;
        let yes = if s.lasting { "Always allow" } else { "Allow" };
        let answer = |on: bool| {
            let key = s.access_key.clone();
            move || flick::answer(on, &key)
        };
        let words = text(s.access.clone(), 15.0, Weight::Medium).font(|f| f.gap = 2.0).lines(6).ink(primary(1.0));
        let row = row(
            8.0,
            vec![
                space(0.0),
                self.choice("Deny", false, true, answer(false)),
                self.choice(yes, true, true, answer(true)),
            ],
        );
        let mut all = vec![words.grow().help(s.access.clone())];
        if !s.access_lines.is_empty() {
            let one = |w: &String| text(w.clone(), 13.0, Weight::Regular).lines(0).ink(quiet()).grow();
            let list = col(5.0, s.access_lines.iter().map(one).collect()).grow();
            let tall = list.measure(WIDE - 32.0).height;
            all.push(list.max_h(240.0).scroll("flick touches"));
            // What you are allowing is never cut off without saying there is more.
            if tall > 240.0 {
                let more = format!("{} in all. Scroll to see the rest.", s.access_lines.len());
                all.push(text(more, 12.0, Weight::Semibold).ink(primary(1.0)));
            }
        }
        all.push(row.grow());
        col(12.0, all).pads(2.0, 16.0, 14.0, 16.0).grow()
    }
    fn collecting(&self) -> Node {
        let held = &self.s.held;
        let (words, ink) = if held.is_empty() {
            ("I’m listening. Nothing is sent until you say “go”.", quiet())
        } else {
            (held.as_str(), primary(1.0))
        };
        let words = text(words, 14.0, Weight::Regular).lines(3).ink(ink).grow();
        let go = self.choice("Go", true, !held.is_empty(), || act("go"));
        row(10.0, vec![words, go]).align(Align::Start).pads(0.0, 16.0, 12.0, 16.0).grow()
    }
    fn said(&self) -> Node {
        let s = &self.s;
        if s.veiled {
            let words = text("This reply has private details.", 14.0, Weight::Regular).ink(quiet());
            let show = self.choice("Show", false, true, || act("unveil"));
            return row(8.0, vec![words, space(0.0), show]).pads(0.0, 16.0, 12.0, 16.0).grow();
        }
        let words = text(s.words.clone(), if s.call { 17.0 } else { 15.0 }, Weight::Regular);
        let words = words.font(|f| (f.gap, f.marks) = (3.5, true)).lines(0).ink(primary(1.0)).grow();
        col(0.0, vec![words]).pads(2.0, 16.0, 13.0, 16.0).max_h(380.0).grow().scroll("flick said")
    }
    /// Off until you ask for it. It keeps its height as steps come and go.
    fn steps(&self) -> Node {
        let line = |w: &String| text(w.clone(), 12.0, Weight::Regular).ink(quiet());
        col(4.0, self.s.steps.iter().map(line).collect()).pads(0.0, 16.0, 8.0, 16.0).h(84.0).grow().clip()
    }

    // Where you type.

    fn prompt(&self) -> &'static str {
        let s = &self.s;
        if s.behind_next {
            "Name the app and task…"
        } else if s.working() {
            "Add to this task…"
        } else if s.call {
            "Type a message…"
        } else if s.words.is_empty() {
            "Ask Flick…"
        } else {
            "Ask a follow-up…"
        }
    }
    fn line(&self) -> Node {
        let (s, side) = (&self.s, side(self.look.row));
        // A short answer shows where you type, and gives way as soon as you go to use it.
        let confirming = self.brief && self.words.is_empty() && !self.look.typing;
        let (symbol, ink) = match (confirming, s.outcome == "stopped") {
            (true, true) => (s.sign.as_str(), quiet()),
            (true, false) => (s.sign.as_str(), colour(s.hue())),
            _ => ("paperclip", primary(1.0)),
        };
        let clip = over(vec![icon(symbol, 15.0, Weight::Semibold).ink(ink)]).size(side, side).round(side / 2.0);
        let clip = clip.label("Add to request").help("Add a file, screenshot or selection").key("add").firm();
        let clip = if s.pending { clip } else { clip.hot(primary(0.12)).press(0.88, || menu::pop(adding())) };
        let shown = if self.look.typing {
            field("flick", self.prompt(), self.words.clone(), 15.0).lines(8).ink(primary(1.0))
        } else {
            let (words, ink) = if confirming {
                (s.words.clone(), primary(1.0))
            } else if self.words.is_empty() {
                (self.prompt().into(), primary(0.5))
            } else {
                (self.words.clone(), primary(1.0))
            };
            text(words, 15.0, Weight::Medium).font(|f| f.marks = confirming).lines(8).ink(ink).grow()
        };
        let tall = ((side - 20.0) / 2.0).max(0.0);
        let shown = col(0.0, vec![shown]).pad(4.0, tall).grow().key("words");
        let shown = if self.look.typing {
            shown
        } else {
            let name = if confirming { s.words.clone() } else { self.prompt().into() };
            shown.press(1.0, || pill::open(false)).label(name)
        };
        let last = if !self.words.is_empty() || !s.attachment.is_empty() || s.underway() {
            let send = Key::new("arrow.up", "Send", submit).side(side).fill(accent(), Ink(1.0, 1.0, 1.0, 1.0));
            send.when(flick::can_send())
        } else {
            let talk = Key::new("mic.fill", "Talk to Flick", || {
                act("talk");
                pill::stop_typing(true);
            });
            talk.side(side).when(s.ready)
        };
        let name = match (s.underway(), s.row.len() > 1) {
            (true, _) => "Close typing",
            (false, true) => "Close this Flick",
            _ => "Close",
        };
        let away = Key::new("xmark", name, dismiss).side(side);
        let up = ((self.look.row - side) / 2.0).max(1.0);
        row(4.0, vec![clip, shown, last.node(), away.node()]).align(Align::End).pad(8.0, up).grow()
    }

    fn extras(&self) -> Vec<Node> {
        let s = &self.s;
        let mut chips = Vec::new();
        if !s.attachment.is_empty() {
            chips.push(chip(&s.attachment, "paperclip", &s.image, || act("detach")));
        }
        if s.pinned {
            let words = if s.pinned_text.is_empty() { "Selected text" } else { &s.pinned_text };
            chips.push(chip(words, "pin.fill", "", || act("pin")));
        }
        if s.behind_next {
            let off = || send(json!({"do": "behindNext", "on": false}));
            chips.push(chip("In the background", "rectangle.on.rectangle", "", off));
        }
        let mut out = Vec::new();
        if !chips.is_empty() {
            out.push(row(6.0, chips).grow());
        }
        let words = if s.hint.is_empty() { &s.learned } else { &s.hint };
        if !words.is_empty() {
            let mut line = vec![text(words.clone(), 12.0, Weight::Medium).lines(2).ink(quiet()).grow()];
            if s.hint.is_empty() {
                let undo = text("Undo", 12.0, Weight::Semibold).ink(colour(s.hue()));
                line.push(row(0.0, vec![undo]).h(22.0).press(0.93, || act("forget")).label("Undo").firm());
            }
            if s.knows_row() {
                line.push(cross("Clear message", || act("clearHint")));
            }
            out.push(row(8.0, line).pads(0.0, 0.0, 0.0, 6.0).grow());
        }
        out
    }

    /// Allow, Deny, Go: text that answers a question.
    fn choice(&self, words: &str, main: bool, on: bool, act: impl Fn() + 'static) -> Node {
        let tall = side(self.look.row);
        let ink = if main { Ink(1.0, 1.0, 1.0, 1.0) } else { primary(1.0) };
        let (fill, hot) = if main { (accent(), lighter(accent())) } else { (primary(0.11), primary(0.17)) };
        let wide = (text(words, 14.0, Weight::Semibold).measure(f64::INFINITY).width + 32.0).max(64.0);
        let n = over(vec![text(words, 14.0, Weight::Semibold).ink(ink)]).size(wide, tall).round(tall / 2.0).fill(fill);
        let n = n.label(words).opacity(if on { 1.0 } else { 0.4 }).firm().key(words);
        if on { n.hot(hot).press(0.95, act) } else { n }
    }

    // When it isn't there.

    fn closed(&self) -> Node {
        let mark = match flick::path() {
            Some(p) => Node::new(Kind::App(p.to_string_lossy().into())).size(26.0, 26.0).firm(),
            None => over(vec![icon("cursorarrow.rays", 16.0, Weight::Medium).ink(primary(1.0))]).w(24.0).firm(),
        };
        let what = match flick::stage() {
            Stage::Off => self.choice("Open Flick", true, true, flick::turn_on),
            Stage::Missing | Stage::Old => self.choice("Get Flick", true, true, || {
                pill::close();
                app::open_link(flick::GUIDE);
            }),
            Stage::Refused => self.choice("Ask again", true, true, flick::ask_again),
            _ => Node::new(Kind::Beats(primary(0.8))).size(28.0, 24.0).key("waits"),
        };
        let words = text(flick::title(), 14.0, Weight::Semibold).ink(primary(1.0));
        let away = Key::new("xmark", "Close", pill::close).side(side(self.look.row));
        let all = vec![mark, words, space(10.0), what, away.node()];
        row(10.0, all).pads(0.0, 8.0, 0.0, 14.0).h(self.look.row).grow()
    }
}

/// The end of a line that is too long, for words that are still coming.
fn tail(words: &str, size: f64, room: f64) -> String {
    let fits = |w: &str| text(w, size, Weight::Regular).measure(f64::INFINITY).width <= room;
    if fits(words) {
        return words.into();
    }
    let starts: Vec<usize> = words.char_indices().map(|c| c.0).collect();
    let cut = |n: usize| format!("…{}", words[starts[n.min(starts.len() - 1)]..].trim_start());
    let (mut low, mut high) = (0, starts.len());
    while low + 1 < high {
        let mid = usize::midpoint(low, high);
        if fits(&cut(mid)) { high = mid } else { low = mid }
    }
    cut(high)
}
fn lighter(i: Ink) -> Ink {
    let up = |v: f64| v + (1.0 - v) * 0.12;
    Ink(up(i.0), up(i.1), up(i.2), i.3)
}
fn side(row: f64) -> f64 {
    (row - 6.0).min(32.0)
}

/// Every control is the same size, lit where it can be pressed, and answers when it is.
struct Key {
    symbol: &'static str,
    name: &'static str,
    act: Act,
    side: f64,
    wide: Option<f64>,
    fill: Option<(Ink, Ink)>,
    on: bool,
}
impl Key {
    fn new(symbol: &'static str, name: &'static str, act: impl Fn() + 'static) -> Self {
        Self { symbol, name, act: Rc::new(act), side: 32.0, wide: None, fill: None, on: true }
    }
    fn side(mut self, side: f64) -> Self {
        self.side = side;
        self
    }
    fn wide(mut self, w: f64) -> Self {
        self.wide = Some(w);
        self
    }
    fn fill(mut self, fill: Ink, ink: Ink) -> Self {
        self.fill = Some((fill, ink));
        self
    }
    fn when(mut self, on: bool) -> Self {
        self.on = on;
        self
    }
    fn node(self) -> Node {
        let (ink, act) = (self.fill.map_or_else(|| primary(1.0), |f| f.1), self.act);
        let n = over(vec![icon(self.symbol, 13.0, Weight::Semibold).ink(ink)]);
        let n = n.size(self.wide.unwrap_or(self.side), self.side).round(self.side / 2.0);
        let n = n.label(self.name).help(self.name).firm().key(self.name);
        let n = match self.fill {
            Some((f, _)) => n.fill(f).hot(lighter(f)),
            None => n.hot(primary(0.12)),
        };
        if self.on { n.press(0.88, move || act()) } else { Node { hot: None, ..n }.opacity(0.38) }
    }
}
fn cross(name: impl Into<String>, act: impl Fn() + 'static) -> Node {
    let name = name.into();
    let x = icon("xmark", 9.0, Weight::Bold).ink(quiet());
    over(vec![x]).size(22.0, 24.0).press(0.8, act).label(name.clone()).firm().key(name)
}
fn chip(words: &str, symbol: &'static str, picture: &str, remove: impl Fn() + 'static) -> Node {
    let seen = (!picture.is_empty()).then(|| crate::ui::text::picture_file(picture, Size::new(44.0, 44.0))).flatten();
    let (lead, left) = match seen {
        Some((p, s)) => {
            let k = 22.0 / s.width.max(s.height).max(1.0);
            let p = Node::new(Kind::Picture(p)).size(s.width * k, s.height * k);
            (over(vec![p]).size(22.0, 22.0).firm(), 4.0)
        }
        None => (icon(symbol, 11.0, Weight::Semibold).ink(quiet()), 10.0),
    };
    let shown = crate::ui::text::middle(words, 12.0, Weight::Medium, 210.0);
    let shown = text(shown, 12.0, Weight::Medium).ink(primary(1.0));
    let inside = vec![lead, shown, cross(format!("Remove {words}"), remove)];
    row(6.0, inside).pads(0.0, 3.0, 0.0, left).h(30.0).round(9.0).fill(primary(0.08)).key(words)
}

/// What a Flick is doing, in its own colour: beats while it works, bars while it listens, a sign when it is done.
fn mark(one: &One, level: f64, muted: bool) -> Node {
    let tint = colour(one.hue);
    let inside = if one.working && !one.asks {
        Node::new(Kind::Beats(Ink(tint.0, tint.1, tint.2, 0.85))).size(24.0, 24.0)
    } else if one.call && !one.asks && (one.open || !one.unread) {
        let ink = if muted { quiet() } else { Ink(tint.0, tint.1, tint.2, if one.open { 1.0 } else { 0.75 }) };
        let moves = crate::ui::motion::moves();
        let bar = |(i, most): (usize, &f64)| {
            let tall = match (muted || !one.open, moves) {
                (true, _) => 3.0,
                (false, true) => 4.0 + level.clamp(0.0, 1.0) * most,
                (false, false) => 12.0,
            };
            (Rect::new(0.75 + i as f64 * 5.0, 12.0 - tall / 2.0, 2.5, tall), ink)
        };
        crate::ui::bars([8.0, 14.0, 18.0, 13.0, 8.0].iter().enumerate().map(bar).collect()).size(24.0, 24.0)
    } else if !one.open && one.quiet && !one.asks {
        over(vec![]).fill(tint).round(4.0).size(8.0, 8.0)
    } else {
        let ink = if one.asks && !one.open || one.attention && !one.asks {
            ORANGE
        } else if one.stopped {
            quiet()
        } else {
            tint
        };
        icon(one.sign.clone(), 16.0, Weight::Semibold).ink(ink)
    };
    over(vec![inside]).size(24.0, 24.0).firm()
}

// The others.

/// The Flicks beside the open one, and the + that adds another: each by name, where it goes, and what is in it.
pub fn beside(look: &Look, rest: Rect, left: bool, near: bool) -> Vec<(String, Rect, Node)> {
    let s = flick::state();
    if flick::stage() != Stage::On || !s.knows_row() {
        return Vec::new();
    }
    let step = WAITING + GAP;
    let mut out = Vec::new();
    // Left of the camera there is only room further left.
    let (one, two): (Vec<&One>, Vec<&One>) = if left {
        (s.before().iter().chain(s.after()).collect(), vec![])
    } else {
        (s.before().iter().collect(), s.after().iter().collect())
    };
    for (i, f) in one.iter().rev().enumerate() {
        out.push((f.id.clone(), rest.x - (i + 1) as f64 * step, waiting(f, look.row)));
    }
    for (i, f) in two.iter().enumerate() {
        out.push((f.id.clone(), rest.max_x() + GAP + i as f64 * step, waiting(f, look.row)));
    }
    let mut out: Vec<_> = out.into_iter().map(|(id, x, n)| (id, Rect::new(x, rest.y, WAITING, look.row), n)).collect();
    if !s.full && (s.row.len() > 1 || s.underway() || look.typing || near) {
        let past = (if left { one.len() } else { two.len() }) as f64 * step + GAP;
        let x = if left { rest.x - past - PLUS } else { rest.max_x() + past };
        let (fill, edge) = surface();
        let hot = Ink(
            fill.0 * 0.9 + 0.1 * primary(1.0).0,
            fill.1 * 0.9 + 0.1 * primary(1.0).1,
            fill.2 * 0.9 + 0.1 * primary(1.0).2,
            fill.3,
        );
        let n = over(vec![icon("plus", 14.0, Weight::Semibold).ink(primary(1.0))]).size(PLUS, PLUS).round(PLUS / 2.0);
        let n = n.fill(fill).hot(hot).edge(edge, 0.75).label("New Flick").help("New Flick  ⌥⌘.");
        let n = n.press(0.84, || flick::turn(None)).over(pill::hovered);
        out.push(("add".into(), Rect::new(x, rest.y + (look.row - PLUS) / 2.0, PLUS, PLUS), n));
    }
    out
}
/// One that is waiting: its mark, which opens it, and the one thing to do about it from here.
fn waiting(one: &One, tall: f64) -> Node {
    let side = side(tall);
    let on = |what: &'static str| {
        let one = one.clone();
        move || act_on(what, &one)
    };
    let key = if one.call {
        Key::new("phone.down.fill", "End this call", on("endCall")).fill(RED, Ink(1.0, 1.0, 1.0, 1.0))
    } else if one.working {
        Key::new("stop.fill", "Stop this Flick", on("halt"))
    } else {
        Key::new("xmark", "Close this Flick", on("close"))
    };
    let id = one.id.clone();
    let mark = row(0.0, vec![mark(one, 0.0, false)]).pads(0.0, 0.0, 0.0, 14.0).h(tall).grow();
    let mark = mark.label(format!("Open {}", one.title)).key("open").press(0.96, move || {
        flick::turn(Some(&id));
        pill::turned();
    });
    let (fill, edge) = surface();
    let all = row(0.0, vec![mark, key.side(side).node()]).pads(0.0, (tall - side) / 2.0, 0.0, 0.0);
    all.size(WAITING, tall).round(24.0_f64.min(tall / 2.0)).fill(fill).edge(edge, 0.75).over(pill::hovered)
}

// What it does.

pub fn typed(_id: &'static str, words: String, enter: bool) {
    flick::set_text(words);
    if enter {
        submit();
    }
    pill::refresh(false);
}
fn submit() {
    if flick::can_send() {
        flick::submit();
        pill::stop_typing(true);
    }
}
fn dismiss() {
    let s = flick::state();
    if s.underway() {
        pill::stop_typing(false);
    } else if let Some(open) = s.row.iter().find(|o| o.open).filter(|_| s.row.len() > 1) {
        act_on("close", open);
    } else {
        pill::close();
    }
}
pub fn attach(file: &str) {
    send(json!({"do": "attach", "path": file}));
    pill::open(false);
}

/// Everything there is to put with a request.
fn adding() -> Vec<Line> {
    let s = flick::state();
    let mut out = vec![line("Attach file…", "paperclip", choose)];
    if s.knows_row() {
        out.push(line("Capture screen…", "camera.viewfinder", || act("capture")).when(!s.claude));
    }
    let what = if s.knows_row() { "selection" } else { "pin" };
    out.push(line("Use selected text", "text.cursor", move || act(what)));
    out.push(line("Paste from clipboard", "doc.on.clipboard", || act("clipboard")));
    if !s.focus.is_empty() && !s.private {
        let app = s.focus.clone();
        out.push(line(format!("Include {app}"), "macwindow", move || {
            let had = flick::text();
            flick::set_text(format!("{had}{}[App: {app}]", if had.is_empty() { "" } else { " " }));
            pill::open(false);
        }));
    }
    if s.knows_row() && !s.working() {
        let on = s.behind_next;
        out.push(Line::Rule);
        let act = move || send(json!({"do": "behindNext", "on": !on}));
        out.push(Line::Tick("Run in the background".into(), on, Rc::new(act)));
    }
    out
}
fn choose() {
    let picker = objc2_app_kit::NSOpenPanel::openPanel(app::mtm());
    picker.setPrompt(Some(objc2_foundation::ns_string!("Add")));
    app::come_forward();
    let chosen = picker.clone();
    let done = block2::RcBlock::new(move |answer: objc2_app_kit::NSModalResponse| {
        if answer == objc2_app_kit::NSModalResponseOK
            && let Some(path) = chosen.URL().and_then(|u| u.path())
        {
            attach(&path.to_string());
        }
    });
    picker.beginWithCompletionHandler(&done);
}

/// Everything used less often, one right-click away.
fn others() -> Vec<Line> {
    let s = flick::state();
    let kept = pill::kept();
    let tick = |words: &str, on: bool, act: Act| Line::Tick(words.into(), on, act);
    let tell = |key: &'static str, on: bool| -> Act { Rc::new(move || send(json!({"do": key, "on": !on}))) };
    let mut out = Vec::new();
    if !s.words.is_empty() && !s.veiled {
        let (words, about) = (s.words.clone(), s.words.replace('\n', " ").chars().take(120).collect::<String>());
        out.push(line("Copy reply", "document.on.document", move || crate::clip::put(&words)));
        out.push(line("Remind me about this…", "bell", move || {
            remind::about(PlanAbout { title: about.clone(), ..PlanAbout::default() }, "");
        }));
        out.push(tick("Keep this open", kept, Rc::new(move || pill::keep(!kept))));
        out.push(Line::Rule);
    }
    if s.knows_row() && s.working() {
        out.push(tick("Show steps", s.shows_steps, Rc::new(|| act("steps"))));
    }
    let new = line("New chat", "square.and.pencil", || {
        act("new");
        pill::open(false);
    });
    out.push(new.when(!s.busy));
    if s.knows_row() {
        out.push(line("New Flick", "plus.circle", || flick::turn(None)).when(!s.full));
        if !s.past.is_empty() {
            let old = s.past.iter().cloned();
            let old = old.map(|(id, title)| line(title, "", move || send(json!({"do": "review", "id": id}))));
            out.push(Line::More("Recent".into(), "clock", old.collect()).when(!s.underway()));
        }
        out.push(if s.watching.is_empty() {
            line("Tell me when a file changes…", "eye", || act("watchFile"))
        } else {
            line(format!("Stop watching {}", s.watching), "eye.slash", || act("unwatch"))
        });
    }
    out.push(line(if s.pinned { "Unpin selection" } else { "Pin selected text" }, "pin", || act("pin")));
    if s.queue > 0 {
        let next = line(format!("Next draft ({})", s.queue), "tray.and.arrow.up", || {
            act("next");
            pill::open(false);
        });
        out.push(next.when(!s.busy && flick::text().is_empty()));
    }
    let rooms = [("Quiet room", "quiet"), ("Everyday", "normal"), ("Noisy", "noisy")];
    let room = |(words, id): (&str, &'static str)| {
        tick(words, s.room == id, Rc::new(move || send(json!({"do": "room", "text": id}))))
    };
    let mut call: Vec<Line> = rooms.map(room).into();
    call.push(Line::Rule);
    call.push(tick("Only answer to “Flick”", s.only_named, tell("onlyNamed", s.only_named)));
    call.push(tick("Ignore videos on this Mac", s.video_mode, tell("videoMode", s.video_mode)));
    call.push(tick("Say “unmute” to unmute", s.voice_unmute, tell("voiceUnmute", s.voice_unmute)));
    out.push(Line::More("Call options".into(), "phone", call));

    let still = !s.busy && !s.call;
    let agent = |(words, claude): (&str, bool)| {
        tick(words, s.claude == claude, Rc::new(move || send(json!({"do": "engine", "claude": claude}))))
            .when(still && s.attachment.is_empty())
    };
    let mut mind: Vec<Line> = [("Codex", false), ("Claude", true)].map(agent).into();
    if !s.models.is_empty() {
        let one = |(id, name): (String, String)| {
            let on = s.model == id;
            tick(&name, on, Rc::new(move || send(json!({"do": "engine", "model": id})))).when(still)
        };
        mind.push(Line::More("Model".into(), "", s.models.iter().cloned().map(one).collect()));
    }
    let efforts = ["Low", "Medium", "High", "Extra high", "Max"];
    let effort = |(i, words): (usize, &&str)| {
        tick(words, s.effort == i as i64, Rc::new(move || send(json!({"do": "engine", "effort": i})))).when(still)
    };
    mind.push(Line::More("Thinking".into(), "", efforts.iter().enumerate().map(effort).collect()));
    out.push(Line::More("Intelligence".into(), "brain.head.profile", mind));
    out.push(Line::Rule);
    out.push(line("Memory and activity…", "bookmark", || {
        pill::stop_typing(false);
        act("library");
    }));
    let hide = if s.call {
        "Hide · call continues"
    } else if s.working() {
        "Hide · task continues"
    } else {
        "Hide Flick"
    };
    out.push(line(hide, "xmark", pill::close));
    out.push(line("Quit Flick", "power", || {
        pill::stop_typing(false);
        flick::turn_off();
    }));
    out
}
