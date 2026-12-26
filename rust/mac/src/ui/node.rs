//! What a page is made of, and how it is laid out.

use super::menu::Line;
use super::text::{self, Font};
use nook_core::{Rect, Size};
use objc2_core_foundation::CFRetained;
use objc2_core_graphics::CGImage;
use std::rc::Rc;

pub type Act = Rc<dyn Fn()>;

/// Red, green, blue and how solid.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Ink(pub f64, pub f64, pub f64, pub f64);
pub const fn white(a: f64) -> Ink {
    Ink(1.0, 1.0, 1.0, a)
}
pub const fn black(a: f64) -> Ink {
    Ink(0.0, 0.0, 0.0, a)
}
/// Whether windows are dark now. The notch always is; what floats by itself goes with the rest of the Mac.
pub fn dark() -> bool {
    use objc2_app_kit::{NSAppearanceNameAqua, NSAppearanceNameDarkAqua, NSApplication};
    let now = NSApplication::sharedApplication(crate::app::mtm()).effectiveAppearance();
    // SAFETY: constants that live as long as AppKit.
    let (light, dark) = unsafe { (NSAppearanceNameAqua, NSAppearanceNameDarkAqua) };
    let near = now.bestMatchFromAppearancesWithNames(&objc2_foundation::NSArray::from_slice(&[light, dark]));
    near.is_some_and(|n| &*n == dark)
}
/// What words are written in there: white on dark, black on light.
pub fn primary(a: f64) -> Ink {
    if dark() { white(a) } else { black(a) }
}
/// The colour chosen in System Settings.
pub fn accent() -> Ink {
    let c = objc2_app_kit::NSColor::controlAccentColor();
    let c = c.colorUsingColorSpace(&objc2_app_kit::NSColorSpace::sRGBColorSpace());
    c.map_or(Ink(0.0, 0.48, 1.0, 1.0), |c| Ink(c.redComponent(), c.greenComponent(), c.blueComponent(), 1.0))
}
pub const ORANGE: Ink = Ink(1.0, 0.62, 0.04, 1.0);
/// Second lines.
pub const QUIET: Ink = white(0.78);

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub enum Align {
    Start,
    #[default]
    Middle,
    End,
    /// On the first line of text, for a row.
    Base,
}

/// Something under the fingers that isn't a press.
#[derive(Clone, Debug, PartialEq)]
pub enum Grab {
    /// The ruler of minutes.
    Dial,
    /// Two fingers over a list of its own that moves sideways or up, by name.
    Swipe(&'static str),
    /// A tool in the strip.
    Strip(String),
    /// A file to drag out of the tray, by path.
    File(String),
    /// Something you copied, to drag into another app.
    Clip(nook_core::Uuid),
    /// The window it is in.
    Window,
}

pub trait Painter {
    /// The same number: the same picture, so it isn't drawn again.
    fn sign(&self) -> u64;
    /// Into blue, green, red, alpha; four bytes a dot, already multiplied.
    fn paint(&self, out: &mut [u8], width: usize, height: usize, stride: usize, scale: f64);
}

#[derive(Clone)]
pub enum Kind {
    Row(f64, Align),
    Col(f64, Align),
    /// On top of each other, each placed by its own `spot`.
    Over,
    Space(f64),
    Text {
        words: String,
        font: Font,
        ink: Ink,
        lines: usize,
        middle: bool,
    },
    Icon {
        name: String,
        size: f64,
        weight: Weight,
        ink: Ink,
    },
    Picture(CFRetained<CGImage>),
    Paint(Rc<dyn Painter>),
    /// The weather outside, or just the time of day.
    Sky(nook_core::sky::Scene),
    /// An app's icon, by where the app is.
    App(String),
    /// Rounded bars.
    Bars(Vec<(Rect, Ink)>),
    /// How much of a circle, its colour, and how thick.
    Ring(f64, Ink, f64),
    /// Something is going on.
    Beats(Ink),
    /// A broken line around the edge, this round at the corners.
    Dashes(f64, Ink),
    /// A place to type, by name.
    Field {
        id: &'static str,
        prompt: String,
        text: String,
        size: f64,
        /// How many lines it may grow to.
        lines: usize,
        ink: Ink,
        /// Dots instead of letters.
        secret: bool,
    },
}

pub use super::text::{Design, Weight};

#[derive(Clone)]
pub struct Node {
    pub kind: Kind,
    pub children: Vec<Node>,
    /// Which one it is among its neighbours, for things that come, go and change places.
    pub key: Option<String>,
    /// Top, right, bottom, left.
    pub pad: [f64; 4],
    pub w: Option<f64>,
    pub h: Option<f64>,
    pub max_h: Option<f64>,
    pub grow_x: bool,
    pub grow_y: bool,
    /// Keeps its width when a row runs out of room.
    pub firm: bool,
    /// Where it sits in an `Over`, across and down.
    pub spot: (Align, Align),
    pub shift: (f64, f64),
    pub fill: Option<Ink>,
    /// The fill with the pointer on it.
    pub hot: Option<Ink>,
    pub round: f64,
    pub edge: Option<(Ink, f64)>,
    pub opacity: f64,
    /// Degrees, clockwise, about its middle.
    pub turn: f64,
    pub clip: bool,
    /// Up and down, when there is more of it than fits.
    pub scroll: Option<&'static str>,
    pub press: Option<Act>,
    pub give: f64,
    pub over: Option<Rc<dyn Fn(bool)>>,
    pub menu: Option<Rc<dyn Fn() -> Vec<Line>>>,
    pub grab: Option<Grab>,
    pub label: String,
    pub help: String,
    pub chosen: bool,
    pub frame: Rect,
}

impl Node {
    pub fn new(kind: Kind) -> Self {
        Self {
            kind,
            children: Vec::new(),
            key: None,
            pad: [0.0; 4],
            w: None,
            h: None,
            max_h: None,
            grow_x: false,
            grow_y: false,
            firm: false,
            spot: (Align::Middle, Align::Middle),
            shift: (0.0, 0.0),
            fill: None,
            hot: None,
            round: 0.0,
            edge: None,
            opacity: 1.0,
            turn: 0.0,
            clip: false,
            scroll: None,
            press: None,
            give: 0.93,
            over: None,
            menu: None,
            grab: None,
            label: String::new(),
            help: String::new(),
            chosen: false,
            frame: Rect::default(),
        }
    }
    pub fn key(mut self, k: impl ToString) -> Self {
        self.key = Some(k.to_string());
        self
    }
    pub fn pad(self, x: f64, y: f64) -> Self {
        self.pads(y, x, y, x)
    }
    pub fn pads(mut self, top: f64, right: f64, bottom: f64, left: f64) -> Self {
        self.pad = [top, right, bottom, left];
        self
    }
    pub fn w(mut self, w: f64) -> Self {
        self.w = Some(w);
        self
    }
    pub fn h(mut self, h: f64) -> Self {
        self.h = Some(h);
        self
    }
    pub fn size(self, w: f64, h: f64) -> Self {
        self.w(w).h(h)
    }
    pub fn max_h(mut self, h: f64) -> Self {
        self.max_h = Some(h);
        self
    }
    pub fn grow(mut self) -> Self {
        self.grow_x = true;
        self
    }
    pub fn tall(mut self) -> Self {
        self.grow_y = true;
        self
    }
    pub fn firm(mut self) -> Self {
        self.firm = true;
        self
    }
    pub fn at(mut self, x: Align, y: Align) -> Self {
        self.spot = (x, y);
        self
    }
    pub fn shift(mut self, x: f64, y: f64) -> Self {
        self.shift = (x, y);
        self
    }
    pub fn turn(mut self, degrees: f64) -> Self {
        self.turn = degrees;
        self
    }
    pub fn fill(mut self, i: Ink) -> Self {
        self.fill = Some(i);
        self
    }
    pub fn hot(mut self, i: Ink) -> Self {
        self.hot = Some(i);
        self
    }
    pub fn round(mut self, r: f64) -> Self {
        self.round = r;
        self
    }
    pub fn edge(mut self, i: Ink, w: f64) -> Self {
        self.edge = Some((i, w));
        self
    }
    pub fn opacity(mut self, o: f64) -> Self {
        self.opacity = o;
        self
    }
    pub fn clip(mut self) -> Self {
        self.clip = true;
        self
    }
    pub fn scroll(mut self, id: &'static str) -> Self {
        self.scroll = Some(id);
        self.clip = true;
        self
    }
    pub fn press(mut self, give: f64, act: impl Fn() + 'static) -> Self {
        self.press = Some(Rc::new(act));
        self.give = give;
        self
    }
    pub fn over(mut self, act: impl Fn(bool) + 'static) -> Self {
        self.over = Some(Rc::new(act));
        self
    }
    pub fn menu(mut self, make: impl Fn() -> Vec<Line> + 'static) -> Self {
        self.menu = Some(Rc::new(make));
        self
    }
    pub fn grab(mut self, g: Grab) -> Self {
        self.grab = Some(g);
        self
    }
    /// What VoiceOver calls it.
    pub fn label(mut self, l: impl Into<String>) -> Self {
        self.label = l.into();
        self
    }
    pub fn help(mut self, l: impl Into<String>) -> Self {
        self.help = l.into();
        self
    }
    pub fn chosen(mut self, on: bool) -> Self {
        self.chosen = on;
        self
    }
    pub fn ink(mut self, i: Ink) -> Self {
        if let Kind::Text { ink, .. } | Kind::Icon { ink, .. } | Kind::Field { ink, .. } = &mut self.kind {
            *ink = i;
        }
        self
    }
    pub fn lines(mut self, n: usize) -> Self {
        if let Kind::Text { lines, .. } | Kind::Field { lines, .. } = &mut self.kind {
            *lines = n;
        }
        self
    }
    /// For a password.
    pub fn secret(mut self) -> Self {
        if let Kind::Field { secret, .. } = &mut self.kind {
            *secret = true;
        }
        self
    }
    pub fn centred(mut self) -> Self {
        if let Kind::Text { middle, .. } = &mut self.kind {
            *middle = true;
        }
        self
    }
    pub fn font(mut self, change: impl FnOnce(&mut Font)) -> Self {
        if let Kind::Text { font, .. } = &mut self.kind {
            change(font);
        }
        self
    }
    pub fn digits(self) -> Self {
        self.font(|f| f.digits = true)
    }

    fn across(&self) -> f64 {
        self.pad[1] + self.pad[3]
    }
    fn down(&self) -> f64 {
        self.pad[0] + self.pad[2]
    }
    /// How big it would be with `room` across.
    pub fn measure(&self, room: f64) -> Size {
        let room = self.w.unwrap_or(room);
        let inner = (room - self.across()).max(0.0);
        let mut s = match &self.kind {
            Kind::Row(gap, _) => {
                let sizes = self.columns(inner);
                let gaps = gap * self.children.len().saturating_sub(1) as f64;
                let tall = sizes.iter().map(|s| s.height).fold(0.0, f64::max);
                Size::new(sizes.iter().map(|s| s.width).sum::<f64>() + gaps, tall)
            }
            Kind::Col(gap, _) => {
                let mut s = Size::new(0.0, gap * self.children.len().saturating_sub(1) as f64);
                for c in &self.children {
                    let m = c.measure(inner);
                    s = Size::new(s.width.max(m.width), s.height + m.height);
                }
                s
            }
            Kind::Over => self.children.iter().fold(Size::default(), |s, c| {
                let m = c.measure(inner);
                Size::new(s.width.max(m.width), s.height.max(m.height))
            }),
            Kind::Space(least) => Size::new(*least, *least),
            Kind::Text { words, font, lines, .. } => text::measure(words, font, *lines, inner),
            Kind::Icon { name, size, weight, ink } => text::icon(name, *size, *weight, *ink).1,
            Kind::Ring(..) => Size::new(12.0, 12.0),
            Kind::Dashes(..) => Size::default(),
            Kind::Field { size, lines, text: words, .. } => {
                let one = (size * 1.32).ceil();
                let font = Font { size: *size, weight: Weight::Medium, ..Font::default() };
                let tall = if *lines > 1 {
                    text::measure(&format!("{words}\u{200b}"), &font, *lines, inner).height
                } else {
                    one
                };
                Size::new(0.0, tall.max(one))
            }
            Kind::Picture(_) | Kind::Beats(_) | Kind::Paint(_) | Kind::Bars(_) | Kind::Sky(_) | Kind::App(_) => {
                Size::default()
            }
        };
        s = Size::new(s.width + self.across(), s.height + self.down());
        if let Some(most) = self.max_h {
            s.height = s.height.min(most);
        }
        if self.grow_x && room.is_finite() {
            s.width = room;
        }
        Size::new(self.w.unwrap_or(s.width), self.h.unwrap_or(s.height))
    }

    /// What each child of a row gets: what it asks for, the rest shared by those that grow, and words cut short first
    /// when there isn't enough.
    fn columns(&self, inner: f64) -> Vec<Size> {
        let Kind::Row(gap, _) = self.kind else { return Vec::new() };
        let grows = |c: &Node| c.grow_x && c.w.is_none();
        let gaps = gap * self.children.len().saturating_sub(1) as f64;
        let mut sizes: Vec<Size> = self
            .children
            .iter()
            .map(|c| match c.kind {
                Kind::Space(least) => Size::new(c.w.unwrap_or(least), 0.0),
                _ => c.measure(f64::INFINITY),
            })
            .collect();
        if !inner.is_finite() {
            return sizes;
        }
        let shares = |c: &Node| grows(c) || (matches!(c.kind, Kind::Space(_)) && c.w.is_none());
        let has_growing = self.children.iter().any(grows);
        let taking = |c: &Node| if has_growing { grows(c) } else { shares(c) };
        let fixed: f64 = self.children.iter().zip(&sizes).filter(|(c, _)| !taking(c)).map(|(_, s)| s.width).sum();
        let left = inner - gaps - fixed;
        let n = self.children.iter().filter(|c| taking(c)).count();
        if n > 0 && left > 0.0 {
            for (c, s) in self.children.iter().zip(&mut sizes).filter(|(c, _)| taking(c)) {
                s.width = (left / n as f64).max(if let Kind::Space(l) = c.kind { l } else { 0.0 });
            }
        }
        // The widest words give first.
        let mut over = sizes.iter().map(|s| s.width).sum::<f64>() + gaps - inner;
        while over > 0.5 {
            let bends = |c: &Node| !c.firm && c.w.is_none() && !matches!(c.kind, Kind::Icon { .. } | Kind::Ring(..));
            let widest = (0..sizes.len())
                .filter(|&i| bends(&self.children[i]) && sizes[i].width > 1.0)
                .max_by(|&a, &b| sizes[a].width.total_cmp(&sizes[b].width));
            let Some(i) = widest else { break };
            let cut = over.min(sizes[i].width - 1.0);
            sizes[i].width -= cut;
            over -= cut;
        }
        for (c, s) in self.children.iter().zip(&mut sizes) {
            if !matches!(c.kind, Kind::Space(_)) {
                s.height = Node::measure_in(c, s.width).height;
            }
        }
        sizes
    }
    fn measure_in(c: &Node, width: f64) -> Size {
        c.measure(width)
    }

    /// From its top to its first line of text's feet.
    fn base(&self, size: Size) -> f64 {
        match &self.kind {
            Kind::Text { font, .. } => self.pad[0] + text::ascent(font),
            Kind::Row(..) | Kind::Col(..) | Kind::Over => match self.children.first() {
                Some(c) => self.pad[0] + c.base(c.measure(f64::INFINITY)),
                None => size.height,
            },
            _ => size.height / 2.0 + 5.0,
        }
    }

    /// Gives it and everything in it a place.
    pub fn place(&mut self, r: Rect) {
        self.frame = r;
        let [top, right, bottom, left] = self.pad;
        let inner =
            Rect::new(r.x + left, r.y + top, (r.width - left - right).max(0.0), (r.height - top - bottom).max(0.0));
        let along = |a: Align, room: f64, size: f64| match a {
            Align::Start | Align::Base => 0.0,
            Align::Middle => (room - size) / 2.0,
            Align::End => room - size,
        };
        match self.kind {
            Kind::Row(gap, align) => {
                let sizes = self.columns(inner.width);
                let line = self.children.iter().zip(&sizes).map(|(c, s)| c.base(*s)).fold(0.0, f64::max);
                let mut x = inner.x;
                for (c, s) in self.children.iter_mut().zip(sizes) {
                    let h = if c.grow_y && c.h.is_none() { inner.height } else { s.height };
                    let y = if align == Align::Base { line - c.base(s) } else { along(align, inner.height, h) };
                    c.place(Rect::new(x + c.shift.0, inner.y + y + c.shift.1, s.width, h));
                    x += s.width + gap;
                }
            }
            Kind::Col(gap, align) => {
                let scrolls = self.scroll.is_some();
                let mut sizes: Vec<Size> = self.children.iter().map(|c| c.measure(inner.width)).collect();
                let used =
                    sizes.iter().map(|s| s.height).sum::<f64>() + gap * self.children.len().saturating_sub(1) as f64;
                let taking = |c: &Node| c.h.is_none() && (c.grow_y || matches!(c.kind, Kind::Space(_)));
                let n = self.children.iter().filter(|c| taking(c)).count();
                if n > 0 && !scrolls {
                    for (c, s) in self.children.iter().zip(&mut sizes).filter(|(c, _)| taking(c)) {
                        let _ = c;
                        s.height = (s.height + (inner.height - used) / n as f64).max(0.0);
                    }
                }
                let mut y = inner.y;
                for (c, s) in self.children.iter_mut().zip(sizes) {
                    let w = if c.grow_x && c.w.is_none() { inner.width } else { s.width.min(inner.width.max(1.0)) };
                    let w = c.w.unwrap_or(w);
                    c.place(Rect::new(inner.x + along(align, inner.width, w) + c.shift.0, y + c.shift.1, w, s.height));
                    y += s.height + gap;
                }
            }
            Kind::Over => {
                for c in &mut self.children {
                    let s = c.measure(inner.width);
                    let w = if c.grow_x && c.w.is_none() { inner.width } else { s.width };
                    let h = if c.grow_y && c.h.is_none() { inner.height } else { s.height };
                    let x = inner.x + along(c.spot.0, inner.width, w) + c.shift.0;
                    c.place(Rect::new(x, inner.y + along(c.spot.1, inner.height, h) + c.shift.1, w, h));
                }
            }
            // Nothing goes inside it, so its room is what the padding leaves.
            _ => self.frame = inner,
        }
    }
}

// The words a page is written in.

/// A name kept for good, for fields that come and go with what they are about.
pub fn intern(name: &str) -> &'static str {
    thread_local!(static NAMES: std::cell::RefCell<std::collections::HashSet<&'static str>> = std::cell::RefCell::default());
    NAMES.with_borrow_mut(|n| {
        n.get(name).copied().unwrap_or_else(|| {
            let kept: &'static str = Box::leak(name.to_owned().into_boxed_str());
            n.insert(kept);
            kept
        })
    })
}

pub fn row(gap: f64, children: Vec<Node>) -> Node {
    Node { children, ..Node::new(Kind::Row(gap, Align::Middle)) }
}
pub fn col(gap: f64, children: Vec<Node>) -> Node {
    Node { children, ..Node::new(Kind::Col(gap, Align::Start)) }
}
pub fn over(children: Vec<Node>) -> Node {
    Node { children, ..Node::new(Kind::Over) }
}
impl Node {
    pub fn align(mut self, a: Align) -> Self {
        if let Kind::Row(_, x) | Kind::Col(_, x) = &mut self.kind {
            *x = a;
        }
        self
    }
}
pub fn space(least: f64) -> Node {
    Node::new(Kind::Space(least))
}
pub fn text(words: impl Into<String>, size: f64, weight: Weight) -> Node {
    let font = Font { size, weight, ..Font::default() };
    Node::new(Kind::Text { words: words.into(), font, ink: white(1.0), lines: 1, middle: false })
}
pub fn icon(name: impl Into<String>, size: f64, weight: Weight) -> Node {
    Node::new(Kind::Icon { name: name.into(), size, weight, ink: white(1.0) }).firm()
}
pub fn bars(b: Vec<(Rect, Ink)>) -> Node {
    Node::new(Kind::Bars(b))
}
pub fn field(id: &'static str, prompt: impl Into<String>, text: impl Into<String>, size: f64) -> Node {
    Node::new(Kind::Field {
        id,
        prompt: prompt.into(),
        text: text.into(),
        size,
        lines: 1,
        ink: white(1.0),
        secret: false,
    })
    .grow()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rows_share_what_is_left_and_columns_stack() {
        let boxy = |w: f64| Node::new(Kind::Bars(Vec::new())).size(w, 10.0);
        let mut n = row(10.0, vec![boxy(50.0), space(0.0), boxy(30.0)]).w(200.0);
        let s = n.measure(f64::INFINITY);
        assert_eq!((s.width, s.height), (200.0, 10.0));
        n.place(Rect::new(0.0, 0.0, 200.0, 10.0));
        assert_eq!(n.children[2].frame.x, 170.0);

        let mut c = col(4.0, vec![boxy(50.0), boxy(60.0).grow(), boxy(5.0)]).pad(8.0, 6.0);
        let s = c.measure(f64::INFINITY);
        assert_eq!((s.width, s.height), (76.0, 50.0));
        c.place(Rect::new(0.0, 0.0, 100.0, 50.0));
        assert_eq!(c.children[1].frame, Rect::new(8.0, 20.0, 60.0, 10.0));

        let mut o = over(vec![boxy(10.0).at(Align::End, Align::Start)]).size(40.0, 40.0);
        o.place(Rect::new(5.0, 5.0, 40.0, 40.0));
        assert_eq!(o.children[0].frame, Rect::new(35.0, 5.0, 10.0, 10.0));
    }
}
