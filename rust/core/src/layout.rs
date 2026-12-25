//! Where the notch is on a screen, and what stands in for one on a screen without a camera.

use crate::{Point, Rect, Size};

pub const ISLAND: Size = Size::new(126.0, 32.0);
/// The widest an island grows. Its window is this wide; only what is drawn in the middle shows or takes clicks.
pub const ISLAND_REACH: f64 = 320.0;

/// The pointer can stop at the very top of the screen, just outside a rectangle that ends there.
pub fn hover_hit(p: Point, r: Option<Rect>) -> bool {
    r.is_some_and(|r| !r.is_empty() && (r.x..=r.max_x()).contains(&p.x) && (r.y..=r.max_y()).contains(&p.y))
}

/// The island's window. On a screen without a camera it lives in the menu bar: the dip hangs from the top edge, the pill
/// and the dot sit in the middle of the bar. Under a camera, or with no menu bar, the pill floats just below the top.
pub fn island(screen: Rect, visible: Rect, form: IslandForm, camera: bool, position: f64) -> Option<Rect> {
    if visible.width < ISLAND_REACH || visible.height < 190.0 {
        return None;
    }
    let bar = screen.max_y() - visible.max_y();
    let travel = (visible.width - ISLAND_REACH) / 2.0;
    let x = (visible.x + travel * (1.0 + position.clamp(-1.0, 1.0))).round();
    if !camera && form.attached() {
        let h = if bar >= 20.0 { bar } else { 24.0 };
        return Some(Rect::new(x, screen.max_y() - h, ISLAND_REACH, h));
    }
    if !camera && bar >= 20.0 {
        let h = ISLAND.height.min((bar - 3.0).floor());
        let top = screen.max_y() - ((bar - h) / 2.0).floor();
        return Some(Rect::new(x, top - h, ISLAND_REACH, h));
    }
    Some(Rect::new(x, visible.max_y() - ISLAND.height - 6.0, ISLAND_REACH, ISLAND.height))
}

/// The gap the camera leaves between the two halves of the menu bar. Never a target over a menu bar that can be used.
pub fn cutout(screen: Rect, left: Option<Rect>, right: Option<Rect>, top: f64) -> Option<Rect> {
    let (l, r) = (left?, right?);
    let fits = top > 0.0 && top < screen.height && l.max_x() < r.x && l.max_x() > screen.x && r.x < screen.max_x();
    fits.then(|| Rect::new(l.max_x(), screen.max_y() - top, r.x - l.max_x(), top))
}

/// How deep the camera's black really goes. macOS gives the safe area, which stops a point short of it; the menu bar
/// reaches its bottom edge. With the menu bar hidden, that point is added.
pub fn depth(safe: f64, menu_bar: f64) -> f64 {
    if safe <= 0.0 {
        0.0
    } else if menu_bar > safe && menu_bar <= safe + 3.0 {
        menu_bar
    } else {
        safe + 1.0
    }
}

/// How the island looks on a screen without a camera.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum IslandForm {
    /// The screen's top edge bends down a little in the middle, like a notch only just begun.
    #[default]
    Dip,
    /// A pill in the middle of the menu bar, like the iPhone's.
    Pill,
    /// A small round dot, like a camera's lens.
    Dot,
    Dynamic,
    Notch,
}

impl IslandForm {
    pub const ALL: [IslandForm; 5] = [Self::Dip, Self::Pill, Self::Dot, Self::Dynamic, Self::Notch];
    pub fn id(self) -> &'static str {
        ["dip", "pill", "dot", "dynamic", "notch"][self as usize]
    }
    pub fn attached(self) -> bool {
        matches!(self, Self::Dip | Self::Notch)
    }
}

/// What the island draws inside its window, in the window's own points (from the bottom left).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct IslandLook {
    pub form: IslandForm,
    /// The shape's bounds. A dip's middle hangs `sag` further down.
    pub rect: Rect,
    pub sag: f64,
    /// Something is showing in it.
    pub live: bool,
}

impl IslandLook {
    /// Resting with nothing in it, or `content` wide with something.
    pub fn new(form: IslandForm, window: Size, content: Option<f64>) -> Self {
        let (w, h, mid) = (window.width, window.height, window.width / 2.0);
        let centred = |width: f64| Rect::new((mid - width / 2.0).round(), 0.0, width, h);
        let (rect, sag) = match (content, form) {
            (Some(c), _) => (
                Rect { width: c.max((h * 3.6).round()).min(w).round(), ..centred(c.max((h * 3.6).round()).min(w)) },
                0.0,
            ),
            (None, IslandForm::Pill) => (centred((h * 3.6).round().min(w)), 0.0),
            (None, IslandForm::Dynamic) => (centred((h * 5.6).round().min(w)), 0.0),
            (None, IslandForm::Notch) => (centred((h * 7.0).round().min(w)), 0.0),
            (None, IslandForm::Dot) => {
                let d = (h * 0.55).round().max(10.0).min(h);
                (Rect::new(mid - d / 2.0, (h - d) / 2.0, d, d), 0.0)
            }
            (None, IslandForm::Dip) => (Rect::new(mid - 88.0, h - 2.0, 176.0, 2.0), 6.0),
        };
        Self { form, rect, sag, live: content.is_some() }
    }
    /// Over a camera this wide, in the middle of the window: just the camera, or with something either side of it.
    pub fn camera(window: Size, camera: f64, wings: Option<(f64, f64)>) -> Self {
        let room = (window.width - camera) / 2.0;
        let (left, right) = wings.map_or((0.0, 0.0), |(l, r)| (l.min(room), r.min(room)));
        let rect = Rect::new(room - left, 0.0, left + camera + right, window.height);
        Self { form: IslandForm::Notch, rect, sag: 0.0, live: wings.is_some() }
    }

    /// Where the pointer opens it: never narrower than a fingertip's worth, and the whole height of its window.
    pub fn target(&self, window: Size) -> Rect {
        let width = self.rect.width.max(72.0).min(window.width);
        Rect::new(self.rect.mid_x() - width / 2.0, 0.0, width, window.height)
    }
}

/// What sits beside the camera while the notch is closed: how wide each thing may be. Each gets the width it wants, or a
/// dot's where that would run out of room, starting from the last. What still doesn't fit is left out, but the first
/// always shows.
pub fn live_fit(wanted: &[f64], dot: f64, gap: f64, room: f64) -> Vec<f64> {
    let mut widths: Vec<f64> = wanted.iter().map(|w| w.max(dot)).collect();
    let total = |w: &[f64]| w.iter().map(|w| w + gap).sum::<f64>();
    for i in (0..widths.len()).rev() {
        if total(&widths) > room {
            widths[i] = dot;
        }
    }
    while widths.len() > 1 && total(&widths) > room {
        widths.pop();
    }
    widths
}

/// Near edges, counted outward from the camera.
pub fn live_starts(widths: &[f64], gap: f64) -> Vec<f64> {
    let mut at = gap;
    widths
        .iter()
        .map(|w| {
            let here = at;
            at += w + gap;
            here
        })
        .collect()
}
