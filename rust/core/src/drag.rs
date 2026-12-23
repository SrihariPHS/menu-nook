//! Turning how far something was pulled into a length of time.

use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum DragScaleMode {
    #[default]
    Progressive,
    Sideways,
    Linear,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct DragValue {
    pub seconds: f64,
    /// Changes exactly when the value does: haptic ticks go by it.
    pub step: usize,
    /// Round numbers, which are felt more.
    pub major: bool,
}

pub const DEAD_ZONE: f64 = 8.0;
const MAJORS: [f64; 7] = [60.0, 300.0, 900.0, 1800.0, 3600.0, 7200.0, 10_800.0];

/// Fine near the icon, coarse far away: 5 s → 3 h in 39 steps.
pub const STEPS: [f64; 39] = {
    let mut out = [0.0; 39];
    let mut i = 0;
    while i < 39 {
        out[i] = if i < 11 {
            5.0 * (i + 1) as f64
        } else if i < 21 {
            60.0 * (i - 10) as f64
        } else if i < 31 {
            60.0 * (15 + 5 * (i - 21)) as f64
        } else {
            60.0 * (75 + 15 * (i - 31)) as f64
        };
        i += 1;
    }
    out
};

/// Points below the tile into a timer's length. `None` means cancel.
#[derive(Clone, Copy, Debug)]
pub struct DragScale {
    mode: DragScaleMode,
    per_step: f64,
    linear_max: f64,
    sideways: f64,
    last: f64,
}

impl DragScale {
    pub fn new(mode: DragScaleMode, per_step: f64, linear_max: f64) -> Self {
        Self { mode, per_step: per_step.max(1.0), linear_max: linear_max.max(60.0), sideways: 0.0, last: 0.0 }
    }

    /// `dy`: points pulled down from the start; `dx`: how far to the side (for `Sideways`).
    pub fn value(&mut self, dy: f64, dx: f64) -> Option<DragValue> {
        let before = std::mem::replace(&mut self.last, dy);
        if dy < DEAD_ZONE {
            self.sideways = 0.0;
            return None;
        }
        let past = dy - DEAD_ZONE;
        match self.mode {
            DragScaleMode::Progressive => {
                let i = ((past / self.per_step) as usize).min(STEPS.len() - 1);
                Some(make(STEPS[i], i))
            }
            DragScaleMode::Linear => {
                let step = if self.linear_max <= 7200.0 { 60.0 } else { 300.0 };
                let count = ((self.linear_max / step) as usize).max(1);
                let span = self.per_step * STEPS.len() as f64;
                let i = ((past / span * count as f64) as usize).min(count - 1);
                Some(make((i + 1) as f64 * step, i))
            }
            DragScaleMode::Sideways => {
                // Like scrubbing a video: down adds time, how far to the side picks the unit.
                let unit = if dx < -60.0 {
                    5.0
                } else if dx > 60.0 {
                    900.0
                } else {
                    60.0
                };
                self.sideways = (self.sideways + (dy - before) / self.per_step * unit).clamp(0.0, 12.0 * 3600.0);
                let q = (self.sideways / unit).floor() * unit;
                (q >= 5.0).then(|| make(q, (q / 5.0) as usize))
            }
        }
    }
}

fn make(seconds: f64, step: usize) -> DragValue {
    DragValue { seconds, step, major: MAJORS.contains(&seconds) }
}
