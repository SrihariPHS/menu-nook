//! What Flick says it is doing. Flick is a separate app that controls the Mac by talking or typing. It sends this
//! whenever something changes, as one line of JSON; anything missing keeps its plain default.

use crate::{Date, Point, Rect};
use serde_json::Value;

/// One Flick in the row: several can work at once, and one of them is open.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct One {
    pub id: String,
    pub title: String,
    pub sign: String,
    /// Which of its five colours, so you can tell them apart.
    pub hue: usize,
    pub open: bool,
    pub working: bool,
    pub call: bool,
    pub unread: bool,
    pub stopped: bool,
    /// Waiting for you to allow something, or something went wrong.
    pub asks: bool,
    pub attention: bool,
    /// Nothing to show for itself yet.
    pub quiet: bool,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct FlickState {
    /// In Flick's words: “Ready”, “Opening Mail”.
    pub phase: String,
    pub mark: String,
    pub engine: String,
    pub model: String,
    pub focus: String,
    pub room: String,
    pub question: String,
    pub answer: String,
    pub reply: String,
    pub caption: String,
    pub hint: String,
    pub attachment: String,
    pub outcome: String,
    pub busy: bool,
    pub quick: bool,
    pub call: bool,
    pub paused: bool,
    pub failed: bool,
    pub muted: bool,
    pub hearing: bool,
    pub listening: bool,
    pub ready: bool,
    pub pending: bool,
    pub can_submit: bool,
    pub unread: bool,
    pub pinned: bool,
    pub claude: bool,
    pub fast: bool,
    pub preparing: bool,
    pub only_named: bool,
    pub video_mode: bool,
    pub voice_unmute: bool,
    pub tuck: bool,
    pub private: bool,
    pub queue: i64,
    pub effort: i64,
    pub started: Option<Date>,
    pub call_started: Option<Date>,
    /// A permission Flick is waiting for, and which one it is. An answer has to name it, so it can't land on a later one.
    pub access: String,
    pub access_key: String,
    /// What it would touch, such as the files it would move, under the question.
    pub access_lines: Vec<String>,
    /// What Flick has in its box, and the number Nook gave the words it last had from here.
    pub draft: String,
    pub draft_number: i64,
    /// id and name
    pub models: Vec<(String, String)>,
    /// What its pill says, in its own words. A Flick from before it sent these leaves them to be worked out here.
    pub title: String,
    pub note: String,
    pub sign: String,
    pub words: String,
    pub attention: bool,
    pub lasting: bool,
    pub behind: bool,
    pub behind_next: bool,
    pub veiled: bool,
    pub full: bool,
    pub shows_steps: bool,
    pub image: String,
    pub pinned_text: String,
    pub learned: String,
    pub watching: String,
    pub steps: Vec<String>,
    /// Only listening until you say go, and this is what it has so far.
    pub collecting: bool,
    pub held: String,
    /// Every Flick, in order. Empty for one that can't have several.
    pub row: Vec<One>,
    /// Requests you made before: id and title.
    pub past: Vec<(String, String)>,
}

impl FlickState {
    pub fn from_json(d: &Value) -> Self {
        let or = |k: &str, was: &str| d[k].as_str().unwrap_or(was).to_owned();
        let text = |k: &str| or(k, "");
        let on = |k: &str| d[k].as_bool().unwrap_or(false);
        let date = |k: &str| d[k].as_f64().filter(|v| *v > 0.0).map(Date);
        let pairs = |k: &str, a: &str, b: &str| -> Vec<(String, String)> {
            let one = |v: &Value| Some((v[a].as_str()?.to_owned(), v[b].as_str()?.to_owned()));
            d[k].as_array().into_iter().flatten().filter_map(one).collect()
        };
        let mut s = Self {
            phase: text("phase"),
            mark: or("mark", "sparkle"),
            engine: text("engine"),
            model: text("model"),
            focus: text("focus"),
            room: or("room", "normal"),
            question: text("question"),
            answer: text("answer"),
            reply: text("reply"),
            caption: text("caption"),
            hint: text("hint"),
            attachment: text("attachment"),
            outcome: text("outcome"),
            busy: on("busy"),
            quick: on("quick"),
            call: on("call"),
            paused: on("paused"),
            failed: on("failed"),
            muted: on("muted"),
            hearing: on("hearing"),
            listening: on("listening"),
            ready: on("ready"),
            pending: on("pending"),
            can_submit: on("canSubmit"),
            unread: on("unread"),
            pinned: on("pinned"),
            claude: on("claude"),
            fast: on("fast"),
            preparing: on("preparing"),
            only_named: on("onlyNamed"),
            video_mode: on("videoMode"),
            voice_unmute: d["voiceUnmute"].as_bool().unwrap_or(true),
            tuck: d["tuck"].as_bool().unwrap_or(true),
            private: on("private"),
            queue: d["queue"].as_i64().unwrap_or(0),
            effort: d["effort"].as_i64().unwrap_or(1),
            started: date("started"),
            call_started: date("callStarted"),
            access: text("access"),
            access_key: text("accessKey"),
            draft: text("draft"),
            draft_number: d["draftNumber"].as_i64().unwrap_or(0),
            models: pairs("models", "id", "name"),
            title: "Ready".into(),
            sign: "checkmark.circle.fill".into(),
            ..Self::default()
        };
        if s.access_key.is_empty() {
            s.access.clear();
        }
        // All of them or none, as Swift reads a list of words.
        let words = |k: &str| -> Vec<String> {
            let all = d[k].as_array().map(|a| a.iter().map(|v| v.as_str().map(Into::into)).collect());
            all.unwrap_or(Some(vec![])).unwrap_or_default()
        };
        if !s.access.is_empty() {
            s.access_lines = words("accessLines");
        }
        let Some(said) = d["title"].as_str() else {
            s.work_out();
            return s;
        };
        s.title = said.into();
        s.sign = or("sign", &s.sign);
        (s.note, s.words, s.held) = (text("note"), text("words"), text("held"));
        (s.attention, s.lasting, s.behind, s.behind_next) =
            (on("attention"), on("lasting"), on("behind"), on("behindNext"));
        (s.veiled, s.full, s.shows_steps, s.collecting) = (on("veiled"), on("full"), on("showSteps"), on("collecting"));
        (s.image, s.pinned_text, s.learned, s.watching) =
            (text("image"), text("pinnedText"), text("learned"), text("watching"));
        s.steps = words("steps");
        s.row = d["row"].as_array().into_iter().flatten().filter_map(One::from_json).collect();
        s.past = pairs("past", "id", "title");
        s
    }

    /// The words for a Flick too old to send its own.
    fn work_out(&mut self) {
        let asks = !self.access.is_empty();
        self.title = if asks {
            "Needs approval"
        } else if self.paused {
            "Paused"
        } else if self.working() {
            "Working…"
        } else if self.call {
            if self.muted { "Muted" } else { "Listening" }
        } else if self.failed {
            "Needs attention"
        } else if self.answer.is_empty() {
            "Ready"
        } else {
            "Done"
        }
        .into();
        self.note = if !self.caption.is_empty() {
            self.caption.clone()
        } else if self.working() {
            String::new()
        } else {
            self.question.clone()
        };
        if asks {
            self.sign = "hand.raised.fill".into();
        } else if self.paused {
            self.sign = "pause.fill".into();
        } else if self.failed {
            self.sign = "exclamationmark.circle.fill".into();
        }
        self.words = if self.call {
            self.reply.clone()
        } else if self.working() {
            String::new()
        } else {
            self.answer.clone()
        };
        self.attention = self.failed;
    }

    /// It knows about the row, and takes words while it is busy.
    pub fn knows_row(&self) -> bool {
        !self.row.is_empty()
    }
    /// The ones beside the open one, on each side of it.
    pub fn before(&self) -> &[One] {
        &self.row[..self.open().unwrap_or(self.row.len())]
    }
    pub fn after(&self) -> &[One] {
        self.open().map_or(&[], |i| &self.row[i + 1..])
    }
    fn open(&self) -> Option<usize> {
        self.row.iter().position(|o| o.open)
    }
    pub fn hue(&self) -> usize {
        self.open().map_or(0, |i| self.row[i].hue)
    }
    /// Doing something for you now.
    pub fn working(&self) -> bool {
        self.busy || self.quick
    }
    /// The open one is at something, so typing is a row under what it is doing.
    pub fn underway(&self) -> bool {
        self.working() || self.call || self.paused || !self.access.is_empty()
    }
    /// Worth showing by the camera.
    pub fn active(&self) -> bool {
        self.underway() || self.unread || self.row.iter().any(|o| o.working || o.call || o.asks || o.unread)
    }
    /// It takes what you send now. While it works, it holds your words until it can use them.
    pub fn takes(&self) -> bool {
        if self.knows_row() { !self.pending && (self.ready || self.working()) } else { self.can_submit }
    }
    /// What the box should hold once Flick has spoken, or nothing to leave it. Words typed since aren't touched.
    pub fn box_text(&self, holding: &str, number: i64) -> Option<&str> {
        (self.draft_number == number && self.draft != holding).then_some(&self.draft)
    }
}

impl One {
    fn from_json(d: &Value) -> Option<One> {
        let on = |k: &str| d[k].as_bool().unwrap_or(false);
        let or = |k: &str, was: &str| d[k].as_str().unwrap_or(was).to_owned();
        Some(One {
            id: Some(or("id", "")).filter(|i| !i.is_empty())?,
            title: or("title", "Flick"),
            sign: or("sign", "checkmark.circle.fill"),
            hue: d["hue"].as_i64().unwrap_or(0).clamp(0, 4) as usize,
            open: on("open"),
            working: on("working"),
            call: on("call"),
            unread: on("unread"),
            stopped: on("stopped"),
            asks: on("alert"),
            attention: on("attention"),
            quiet: on("quiet"),
        })
    }
}

/// Whole lines out of bytes that arrive in pieces.
#[derive(Debug)]
pub struct Lines {
    waiting: Vec<u8>,
    limit: usize,
}

impl Default for Lines {
    fn default() -> Self {
        Self::new(1_000_000)
    }
}

impl Lines {
    pub fn new(limit: usize) -> Self {
        Self { waiting: vec![], limit }
    }
    /// Nothing once a line is longer than anything real.
    pub fn add(&mut self, bytes: &[u8]) -> Option<Vec<Vec<u8>>> {
        let mut out = Vec::new();
        // Only what is new is looked through: a picture comes in thousands of pieces.
        let mut rest = bytes;
        while let Some(n) = rest.iter().position(|b| *b == b'\n') {
            self.waiting.extend_from_slice(&rest[..n]);
            if !self.waiting.is_empty() {
                out.push(std::mem::take(&mut self.waiting));
            }
            rest = &rest[n + 1..];
        }
        self.waiting.extend_from_slice(rest);
        (self.waiting.len() <= self.limit).then_some(out)
    }
}

/// How far either side of the camera still counts as pushed into it.
pub const REACH: f64 = 220.0;

/// Whether Flick's own window was pushed into the notch, so Nook should take it in: it moved, and was let go with the
/// pointer up in the menu bar (or the window's top above it) close to the camera. All from the bottom left.
pub fn pushed_in(before: Rect, after: Rect, pointer: Point, visible: Rect, camera: Rect) -> bool {
    let moved = (after.x - before.x).abs() + (after.y - before.y).abs() > 6.0;
    let up = pointer.y > visible.max_y() || after.max_y() > visible.max_y() + 4.0;
    let near = (pointer.x - camera.mid_x()).abs() < camera.width / 2.0 + REACH
        && after.max_x() > camera.x
        && after.x < camera.max_x();
    moved && up && near && after.width >= 200.0
}

/// Pulled down this far, the pill goes back to being Flick's own.
pub fn pulled_out(drop: f64) -> bool {
    drop > 70.0
}
