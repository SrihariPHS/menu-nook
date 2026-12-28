//! Fingers and the pointer: what a swipe or an approach means.

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Direction {
    Down,
    Up,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Phase {
    Began,
    Changed,
    Other,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Arrival {
    Upward,
    Sideways,
}

/// How the pointer got to the camera: a push up at it means it, crossing the menu bar doesn't.
pub fn arrival(dx: f64, dy: f64) -> Option<Arrival> {
    let (across, along) = (dx.abs(), dy.abs());
    if dy <= -2.0 && along >= 1.5 * across {
        Some(Arrival::Upward)
    } else if across >= 2.0 && across >= 1.5 * along {
        Some(Arrival::Sideways)
    } else {
        None
    }
}

pub fn hover_delay(preference: f64, arrival: Option<Arrival>) -> f64 {
    let base = preference.clamp(0.0, 1.0);
    match arrival {
        _ if base <= 0.0 => 0.0,
        Some(Arrival::Upward) => base * 0.65,
        Some(Arrival::Sideways) => base + 0.18,
        None => base,
    }
}

/// One movement of the fingers, as the system reports it.
#[derive(Clone, Copy, Debug)]
pub struct Scroll {
    pub phase: Phase,
    pub precise: bool,
    pub momentum: bool,
    /// It started, and is still, where this swipe counts.
    pub eligible: bool,
    pub dx: f64,
    pub dy: f64,
    pub inverted: bool,
}

/// A two-finger swipe that opens or closes the notch.
#[derive(Clone, Copy, Debug, Default)]
pub struct NotchSwipe {
    tracking: bool,
    across: f64,
    along: f64,
    forward: f64,
}

impl NotchSwipe {
    /// True once, when the swipe has gone far enough. Positive `dy` means fingers moving up, whatever the scrolling
    /// setting.
    pub fn update(&mut self, s: Scroll, toward: Direction) -> bool {
        if !s.precise || s.momentum || !s.eligible || s.phase == Phase::Other {
            *self = Self::default();
            return false;
        }
        if s.phase == Phase::Began {
            *self = Self { tracking: true, ..Self::default() };
        }
        if !self.tracking {
            return false;
        }
        let up = if s.inverted { -s.dy } else { s.dy };
        let along = if toward == Direction::Up { up } else { -up };
        self.across += s.dx.abs();
        self.along += along.abs();
        self.forward += along;
        if (self.across >= 8.0 && self.across >= self.along) || self.forward <= -8.0 {
            self.tracking = false;
            return false;
        }
        let done = self.forward >= 34.0 && self.forward >= 1.5 * self.across;
        self.tracking = !done;
        done
    }
}

/// Moving between pages. It chooses an axis once, even on trackpads that start with an empty event. Whoever uses it acts
/// only when the fingers lift, so a cancelled one never changes the page.
#[derive(Clone, Copy, Debug, Default)]
pub struct SectionSwipe {
    pub distance: f64,
    pub horizontal: bool,
    vertical: f64,
    rejected: bool,
}

impl SectionSwipe {
    pub fn go(&mut self, x: f64, y: f64) {
        if self.rejected {
            return;
        }
        self.distance += x;
        if self.horizontal {
            return;
        }
        self.vertical += y.abs();
        self.rejected = self.vertical >= 7.0 && self.vertical >= self.distance.abs() * 1.2;
        self.horizontal = self.distance.abs() >= 6.0 && self.distance.abs() > self.vertical * 1.2;
    }
    pub fn step(&self) -> i32 {
        match self.distance {
            d if !self.horizontal || d.abs() < 18.0 => 0,
            d if d < 0.0 => 1,
            _ => -1,
        }
    }
}
