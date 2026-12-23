//! Home's tiles on a grid of small squares. A tile has a size and the row it starts on; it slides as far left as
//! whatever comes before it allows, so any mix of sizes packs without holes to mend.

use crate::{Rect, arrange};
use std::collections::BTreeMap;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Tile {
    pub id: String,
    pub row: i32,
    pub wide: i32,
    pub tall: i32,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Placed {
    pub tile: Tile,
    pub column: i32,
}

pub const STEP: f64 = 32.0;
pub const GAP: f64 = 10.0;
pub const LEAST: i32 = 2;
pub const WIDEST: i32 = 14;

impl Tile {
    pub fn new(id: &str, row: i32, wide: i32, tall: i32) -> Self {
        Self { id: id.into(), row, wide, tall }
    }
    fn fitted(&self, rows: i32) -> Tile {
        let tall = self.tall.max(LEAST).min(rows);
        Tile { id: self.id.clone(), row: self.row.max(0).min(rows - tall), wide: self.wide.clamp(LEAST, WIDEST), tall }
    }
}

pub fn length(steps: i32) -> f64 {
    f64::from(steps) * STEP - GAP
}
pub fn steps(length: f64) -> i32 {
    ((length + GAP) / STEP).round() as i32
}

pub fn place(tiles: &[Tile], rows: i32) -> Vec<Placed> {
    let rows = rows.max(LEAST);
    let mut edge = vec![0; rows as usize];
    tiles
        .iter()
        .map(|t| {
            let t = t.fitted(rows);
            let across = t.row as usize..(t.row + t.tall) as usize;
            let column = edge[across.clone()].iter().copied().max().unwrap_or(0);
            edge[across].fill(column + t.wide);
            Placed { tile: t, column }
        })
        .collect()
}

pub fn width(tiles: &[Tile], rows: i32) -> i32 {
    place(tiles, rows).iter().map(|p| p.column + p.tile.wide).max().unwrap_or(0)
}

pub fn rect(p: &Placed) -> Rect {
    let at = |n: i32| f64::from(n) * STEP;
    Rect::new(at(p.column), at(p.tile.row), length(p.tile.wide), length(p.tile.tall))
}

/// Puts a tile where its corner was let go, as near as the others allow. `column` and `row` are in squares and may fall
/// between two.
pub fn put(tile: &Tile, column: f64, row: f64, tiles: &[Tile], rows: i32) -> Vec<Tile> {
    let held = Tile { row: row.round() as i32, ..tile.clone() }.fitted(rows);
    let others: Vec<Tile> = tiles.iter().filter(|t| t.id != tile.id).cloned().collect();
    let at = |slot: usize| {
        let mut o = others.clone();
        o.insert(slot, held.clone());
        o
    };
    let off = |order: &[Tile]| {
        let mine = place(order, rows).into_iter().find(|p| p.tile.id == tile.id);
        mine.map_or(f64::INFINITY, |p| (f64::from(p.column) - column).abs())
    };
    let mut best = (0, f64::INFINITY);
    for slot in 0..=others.len() {
        let d = off(&at(slot));
        if d < best.1 {
            best = (slot, d);
        }
    }
    // Where it is now keeps it unless somewhere else is clearly nearer, so it never flickers between two.
    if let Some(now) = tiles.iter().position(|t| t.id == tile.id)
        && tiles[now].row == held.row
        && off(&at(now)) < best.1 + 0.75
    {
        return at(now);
    }
    at(best.0)
}

/// Finds room for a new tile: inside the width there already is if it can, otherwise at the end.
pub fn add(tile: &Tile, tiles: &[Tile], rows: i32) -> Vec<Tile> {
    let t = tile.fitted(rows);
    let with = |new: Tile| [tiles, &[new]].concat();
    let columns: Vec<i32> = place(tiles, rows).iter().map(|p| p.column).collect();
    let mut best = with(t.clone());
    let mut least = width(&best, rows);
    for row in 0..=(rows - t.tall) {
        let order = with(Tile { row, ..t.clone() });
        let wide = width(&order, rows);
        let same = place(&order, rows).iter().zip(&columns).all(|(p, c)| p.column == *c);
        if wide < least && same {
            (best, least) = (order, wide);
        }
    }
    best
}

/// "sky:0.6.6,timer:0.9.6": each tile's row, width and height, in order.
pub fn text(tiles: &[Tile]) -> String {
    tiles.iter().map(|t| format!("{}:{}.{}.{}", t.id, t.row, t.wide, t.tall)).collect::<Vec<_>>().join(",")
}

pub fn tiles(saved: &str) -> Vec<Tile> {
    let mut out: Vec<Tile> = Vec::new();
    for part in arrange::list(saved) {
        let bits: Vec<&str> = part.split(':').filter(|b| !b.is_empty()).collect();
        let [id, n] = bits[..] else { continue };
        let n: Vec<i32> = n.split('.').filter_map(|v| v.parse().ok()).collect();
        if let [row, wide, tall] = n[..]
            && !out.iter().any(|t| t.id == id)
        {
            out.push(Tile::new(id, row, wide, tall));
        }
    }
    out
}

/// Home as it was kept before: columns of one width, small tiles sharing one.
pub fn carried(
    order: &[String],
    widths: &BTreeMap<String, f64>,
    rows: i32,
    usual: impl Fn(&str) -> Option<Tile>,
) -> Vec<Tile> {
    let mut out: Vec<Tile> = Vec::new();
    let mut under: Option<Tile> = None;
    for id in order {
        let Some(mut t) = usual(id) else { continue };
        if let Some(w) = widths.get(id) {
            t.wide = steps(*w);
        }
        if t.tall < 6 {
            match &under {
                Some(above) if above.row + above.tall + t.tall <= rows => {
                    t.row = above.row + above.tall;
                    t.wide = above.wide;
                }
                _ => t.row = 0,
            }
            under = Some(t.clone());
        } else {
            t.tall = rows;
            under = None;
        }
        out.push(t);
    }
    // A column's last tile takes what is left of it.
    for i in 0..out.len() {
        if out[i].tall < 6 && out.get(i + 1).is_none_or(|n| n.row == 0) {
            out[i].tall = rows - out[i].row;
        }
    }
    out
}
