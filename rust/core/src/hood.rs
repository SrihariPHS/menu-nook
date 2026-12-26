//! The notch's outline as it opens, and the stops on a dial.

use crate::Size;
use std::f64::consts::PI;

/// The camera housing at rest, then a hood that widens along the screen's edge and drops. One progress value drives
/// both, width a little ahead of depth, so it pours out of the camera instead of growing.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Hood {
    pub width: f64,
    pub height: f64,
    /// The outward curve where the sides meet the screen's edge.
    pub flare: f64,
    pub radius: f64,
    /// How far the middle of the foot hangs below its corners, like a drop about to let go.
    pub sag: f64,
}

/// Pour runs down out of the camera, heavy in the middle, and levels off. Bloom grows every way at once.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Opening {
    #[default]
    Pour,
    Bloom,
}

impl Hood {
    /// `rest`: the camera (or the camera and its wings). `open`: the page's size. Progress may go past 1 on a soft
    /// landing; only depth follows it there. `gather` is for closing: at 1 the width draws in together with the depth.
    /// Left to lead, as it does while opening, it would end as a long strip along the menu bar. `rest_sag`: how far the
    /// middle of what it grows out of already bends down, easing out as it opens.
    pub fn at(progress: f64, rest: Size, open: Size, opening: Opening, gather: f64, rest_sag: f64) -> Hood {
        let p = progress.max(0.0);
        let c = p.min(1.0);
        let pours = opening == Opening::Pour;
        let (fall, lead) =
            if pours { (c * c * (3.0 - 2.0 * c) * 0.55 + c * 0.45, 1.0 - (1.0 - c).powf(2.2)) } else { (c, c) };
        let spread = lead + (fall - lead) * gather.clamp(0.0, 1.0);
        let drop = fall + (p - c);
        let width = rest.width + (open.width - rest.width) * spread;
        let height = (rest.height + (open.height - rest.height) * drop).max(1.0);
        let radius = (10.0 + 22.0 * spread).min(height * 0.5).min(width * 0.5);
        let hang = if pours {
            ((open.height - rest.height).max(0.0) * 0.18).min(34.0) * (PI * c).sin().powf(1.5)
        } else {
            0.0
        };
        Hood { width, height, flare: (6.0 + 8.0 * spread).min(height * 0.4), radius, sag: hang + rest_sag * (1.0 - c) }
    }

    /// Content arrives once there is room for it, and is gone before the hood closes over it. With Pour, parts come into
    /// focus one after another (`order`); all are there at 1.
    pub fn content_opacity(progress: f64, order: usize, opening: Opening) -> f64 {
        let start = if opening == Opening::Pour { 0.46 + 0.07 * order.min(3) as f64 } else { 0.5 };
        let t = ((progress - start) / 0.33).clamp(0.0, 1.0);
        t * t * (3.0 - 2.0 * t)
    }
}

/// Minutes: fine at the short end, coarse at the long one.
pub const MINUTES: [i32; 28] =
    [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60, 75, 90, 105, 120, 135, 150, 165, 180];

/// The marks that carry a number. Past an hour every stop is a quarter, so only the halves do; more than that and the
/// numbers run into each other.
pub fn labelled(minutes: i32) -> bool {
    if minutes < 60 { minutes == 5 || minutes % 15 == 0 } else { minutes % 30 == 0 }
}

pub fn index_of(minutes: i32) -> usize {
    MINUTES.iter().enumerate().min_by_key(|(_, m)| (*m - minutes).abs()).map_or(0, |(i, _)| i)
}

/// Past either end it gives a little, then stops giving.
pub fn rubber(position: f64, count: usize) -> f64 {
    let top = count.saturating_sub(1) as f64;
    let give = |over: f64| 1.6 * (over / 3.2).tanh();
    if position < 0.0 {
        -give(-position)
    } else if position > top {
        top + give(position - top)
    } else {
        position
    }
}

/// `velocity` in stops a second. The stop a flick would coast to.
pub fn landing(position: f64, velocity: f64, count: usize) -> usize {
    let coast = velocity / 1000.0 * 0.994 / (1.0 - 0.994);
    (position + coast).round().clamp(0.0, count.saturating_sub(1) as f64) as usize
}
