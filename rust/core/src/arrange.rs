//! Putting things in an order by hand: the notch's strip, Home's tiles and Websites' sites. Orders are kept as ids with
//! commas between.

use crate::{Point, Rect};
use std::collections::BTreeMap;

pub fn list(saved: &str) -> Vec<String> {
    saved.split(',').filter(|s| !s.is_empty()).map(Into::into).collect()
}

/// The saved order, without anything that no longer exists. Whatever is new goes after the neighbour it has by default,
/// so an update never shuffles what you arranged.
pub fn order(saved: &str, all: &[&str]) -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    for id in list(saved) {
        if all.contains(&id.as_str()) && !out.contains(&id) {
            out.push(id);
        }
    }
    let had = out.clone();
    for (i, id) in all.iter().enumerate() {
        if had.iter().any(|h| h == id) {
            continue;
        }
        let after = all[..i].iter().rev().find_map(|a| out.iter().position(|o| o == a));
        out.insert(after.map_or(0, |a| a + 1), (*id).into());
    }
    out
}

/// `slot` counts the others, without `id`.
pub fn put(id: &str, slot: usize, order: &[String]) -> Vec<String> {
    let mut out: Vec<String> = order.iter().filter(|o| *o != id).cloned().collect();
    out.insert(slot.min(out.len()), id.into());
    out
}

/// Where in rows of things a point falls.
pub fn slot(p: Point, frames: &[Rect]) -> usize {
    frames.iter().filter(|f| f.max_y() < p.y || (f.y <= p.y && f.mid_x() < p.x)).count()
}

/// Sizes by name, "sky:200,timer:310".
pub fn sizes(saved: &str) -> BTreeMap<String, f64> {
    let one = |part: String| {
        let (id, v) = part.split_once(':')?;
        Some((id.to_owned(), v.parse::<f64>().ok().filter(|v| v.is_finite())?))
    };
    list(saved).into_iter().filter_map(one).collect()
}

pub fn sizes_text(sizes: &BTreeMap<String, f64>) -> String {
    sizes.iter().map(|(k, v)| format!("{k}:{}", v.round() as i64)).collect::<Vec<_>>().join(",")
}
