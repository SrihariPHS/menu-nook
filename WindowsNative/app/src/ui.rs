//! Geometry, colour, motion and the icons Windows itself uses.

#[derive(Clone, Copy, Debug, PartialEq, Default)]
pub struct Color {
    pub r: f32,
    pub g: f32,
    pub b: f32,
    pub a: f32,
}

impl Color {
    pub const fn rgba(r: u8, g: u8, b: u8, a: f32) -> Color {
        Color { r: r as f32 / 255.0, g: g as f32 / 255.0, b: b as f32 / 255.0, a }
    }
    pub const fn white(a: f32) -> Color {
        Color { r: 1.0, g: 1.0, b: 1.0, a }
    }
    pub const fn black(a: f32) -> Color {
        Color { r: 0.0, g: 0.0, b: 0.0, a }
    }
    pub fn with(self, a: f32) -> Color {
        Color { a, ..self }
    }
}

/// Colour only for meaning: the timer's orange, a done tick's green, a warning's red.
pub const ORANGE: Color = Color::rgba(255, 159, 10, 1.0);
pub const GREEN: Color = Color::rgba(48, 209, 88, 1.0);
pub const RED: Color = Color::rgba(255, 69, 58, 1.0);
pub const TEXT: Color = Color::white(1.0);
pub const DIM: Color = Color::white(0.66);
pub const FAINT: Color = Color::white(0.42);
pub const WELL: Color = Color::white(0.08);
pub const LIT: Color = Color::white(0.14);

#[derive(Clone, Copy, Debug, PartialEq, Default)]
pub struct Rect {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
}

impl Rect {
    pub const fn new(x: f32, y: f32, w: f32, h: f32) -> Rect {
        Rect { x, y, w, h }
    }
    pub fn contains(&self, p: (f32, f32)) -> bool {
        p.0 >= self.x && p.0 < self.x + self.w && p.1 >= self.y && p.1 < self.y + self.h
    }
    pub fn inset(&self, dx: f32, dy: f32) -> Rect {
        Rect { x: self.x + dx, y: self.y + dy, w: (self.w - 2.0 * dx).max(0.0), h: (self.h - 2.0 * dy).max(0.0) }
    }
    pub fn right(&self) -> f32 {
        self.x + self.w
    }
    pub fn bottom(&self) -> f32 {
        self.y + self.h
    }
    pub fn centre(&self) -> (f32, f32) {
        (self.x + self.w / 2.0, self.y + self.h / 2.0)
    }
    /// The part `w` wide at the right, and what is left.
    pub fn split_right(&self, w: f32) -> (Rect, Rect) {
        (Rect { w: self.w - w, ..*self }, Rect { x: self.right() - w, w, ..*self })
    }
    pub fn lerp(a: Rect, b: Rect, t: f32) -> Rect {
        Rect { x: lerp(a.x, b.x, t), y: lerp(a.y, b.y, t), w: lerp(a.w, b.w, t), h: lerp(a.h, b.h, t) }
    }
}

pub fn lerp(a: f32, b: f32, t: f32) -> f32 {
    a + (b - a) * t
}

/// A spring that can be retargeted at any moment and keeps its speed, so motion can always be interrupted.
/// `response` is roughly how long it takes to get there, `damping` 1 settles without overshoot.
#[derive(Clone, Copy, Debug)]
pub struct Spring {
    pub value: f32,
    pub velocity: f32,
    pub target: f32,
    pub response: f32,
    pub damping: f32,
}

impl Spring {
    pub const fn new(value: f32, response: f32, damping: f32) -> Spring {
        Spring { value, velocity: 0.0, target: value, response, damping }
    }
    pub fn to(&mut self, target: f32) {
        self.target = target;
    }
    pub fn jump(&mut self, v: f32) {
        self.value = v;
        self.target = v;
        self.velocity = 0.0;
    }
    pub fn moving(&self) -> bool {
        (self.value - self.target).abs() > 0.0005 || self.velocity.abs() > 0.002
    }
    /// Moves on by `dt` seconds; returns whether it is still moving.
    pub fn step(&mut self, dt: f32) -> bool {
        if !self.moving() {
            self.value = self.target;
            self.velocity = 0.0;
            return false;
        }
        let k = (std::f32::consts::TAU / self.response.max(0.01)).powi(2);
        let c = 4.0 * std::f32::consts::PI * self.damping / self.response.max(0.01);
        // Small fixed steps keep a stiff spring steady at any frame rate.
        let mut left = dt.min(0.064);
        while left > 0.0 {
            let h = left.min(1.0 / 240.0);
            let a = -k * (self.value - self.target) - c * self.velocity;
            self.velocity += a * h;
            self.value += self.velocity * h;
            left -= h;
        }
        self.moving()
    }
}

/// Segoe Fluent Icons (Segoe MDL2 Assets on Windows 10): the icons Windows draws its own UI with.
pub mod glyph {
    pub const SEARCH: char = '\u{E721}';
    pub const SETTINGS: char = '\u{E713}';
    pub const TIMER: char = '\u{E916}';
    pub const LIST: char = '\u{E9D5}';
    pub const NOTE: char = '\u{E70B}';
    pub const CLIPBOARD: char = '\u{E77F}';
    pub const MUSIC: char = '\u{E8D6}';
    pub const PLAY: char = '\u{E768}';
    pub const PAUSE: char = '\u{E769}';
    pub const NEXT: char = '\u{E893}';
    pub const PREV: char = '\u{E892}';
    pub const GLOBE: char = '\u{E774}';
    pub const APPS: char = '\u{E71D}';
    pub const SUM: char = '\u{E8EF}';
    pub const FOLDER: char = '\u{E8B7}';
    pub const ADD: char = '\u{E710}';
    pub const DELETE: char = '\u{E74D}';
    pub const CHECK: char = '\u{E73E}';
    pub const BOX: char = '\u{E739}';
    pub const PIN: char = '\u{E718}';
    pub const BACK: char = '\u{E72B}';
    pub const CLOSE: char = '\u{E711}';
    pub const MOON: char = '\u{E708}';
    pub const SUN: char = '\u{E706}';
    pub const STATS: char = '\u{E9D9}';
    pub const LINK: char = '\u{E71B}';
    pub const BELL: char = '\u{EA8F}';
    pub const UNDO: char = '\u{E7A7}';
    pub const REPEAT: char = '\u{E8EE}';
    pub const COPY: char = '\u{E8C8}';
    pub const QUOTE: char = '\u{E8BD}';
    pub const KEYBOARD: char = '\u{E765}';
    pub const DOWNLOAD: char = '\u{E896}';
    pub const SCHOOL: char = '\u{E7BE}';
    pub const CALENDAR: char = '\u{E787}';
    pub const FILE: char = '\u{E7C3}';
    pub const RESTART: char = '\u{E72C}';
    pub const STOP: char = '\u{E71A}';
    pub const UP: char = '\u{E70E}';
    pub const DOWN: char = '\u{E70D}';
    pub const RETURN: char = '\u{E751}';
    pub const MIC: char = '\u{E720}';
    pub const SPARK: char = '\u{E945}';
    pub const POWER: char = '\u{E7E8}';
}
