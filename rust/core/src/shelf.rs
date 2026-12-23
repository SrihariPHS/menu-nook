//! Where each shelf book sits in a sliding strip. Slots are virtual: they keep counting past the shelf's ends, so a run
//! of quick switches keeps travelling the same way instead of snapping back round the loop.

use crate::Uuid;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ShelfStrip {
    /// The slot the shown book sits in.
    pub slot: i64,
    pub shown: Option<Uuid>,
}

impl ShelfStrip {
    /// Centres on `id`, travelling `direction` (1 on, -1 back) along the shelf; 0 takes the shorter way (forwards on a
    /// tie). A book that isn't on the shelf, or the first one shown, takes the old one's place. Returns how many slots it
    /// moved.
    pub fn land(&mut self, id: Option<Uuid>, ids: &[Uuid], direction: i64) -> i64 {
        if id == self.shown {
            return 0;
        }
        let at = |id: Option<Uuid>| id.and_then(|id| ids.iter().position(|i| *i == id));
        let (from, to) = (at(self.shown), at(id));
        self.shown = id;
        let (Some(from), Some(to)) = (from, to) else { return 0 };
        let n = ids.len() as i64;
        let forward = (to as i64 - from as i64).rem_euclid(n);
        let by = match direction {
            1.. => forward,
            ..=-1 => forward - n,
            0 if forward * 2 <= n => forward,
            0 => forward - n,
        };
        self.slot += by;
        by
    }
    /// The book in `slot`, or nothing when the shown book has left the shelf.
    pub fn id_at(&self, slot: i64, ids: &[Uuid]) -> Option<Uuid> {
        let i = ids.iter().position(|i| Some(*i) == self.shown)? as i64;
        Some(ids[(i + slot - self.slot).rem_euclid(ids.len() as i64) as usize])
    }
    pub fn landing(mut self, id: Option<Uuid>, ids: &[Uuid], direction: i64) -> Self {
        self.land(id, ids, direction);
        self
    }
    /// The books that can be in view are within one slot of the middle.
    pub fn window(position: f64) -> std::ops::RangeInclusive<i64> {
        let c = position.round() as i64;
        c - 1..=c + 1
    }
    /// Where the strip is, `drag` books across: with the fingers from the first point to the last.
    pub fn position(&self, drag: f64) -> f64 {
        self.slot as f64 - drag
    }
}

/// Which way to move on while still swiping, once the next book is clearly the one in view.
pub fn passing(drag: f64) -> i64 {
    if drag <= -0.6 {
        1
    } else if drag >= 0.6 {
        -1
    } else {
        0
    }
}
