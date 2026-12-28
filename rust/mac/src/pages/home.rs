//! Home: what you want to see each time the notch opens, on a grid of small squares.

use super::parts::{Well, lettered};
use crate::{
    prefs,
    ui::{Align, Kind, Node, QUIET, Weight, col, over, row, text, white},
    when,
};
use nook_core::{
    Calendar, Date, Size, arrange,
    home::{self, Tile},
    sky::Scene,
};

/// What there is a tile for so far.
const HERE: &[&str] = &["sky", "timer", "book", "next", "clipboard", "tray"];

pub fn usual(id: &str) -> Option<Tile> {
    let (wide, tall) = match id {
        "sky" => (6, 6),
        "timer" => (9, 6),
        "book" => (5, 6),
        "next" | "clipboard" | "week" | "wisdom" => (7, 3),
        "music" | "sites" | "awake" | "tray" => (7, 2),
        "stats" => (6, 2),
        _ => return None,
    };
    Some(Tile::new(id, 0, wide, tall))
}
pub fn available(id: &str) -> bool {
    HERE.contains(&id)
        && match id {
            "book" | "clipboard" => crate::notch::strip::is_on(id),
            _ => true,
        }
}

/// Whether Home has a tile for it.
pub fn has(id: &str) -> bool {
    tiles().iter().any(|t| t.id == id)
}
pub fn rows() -> i32 {
    let saved = prefs::int("notch.homeRows") as i32;
    let n = if saved > 0 { saved } else { home::steps(prefs::double("notch.homeHeight")) };
    n.clamp(2, 14)
}
pub fn tiles() -> Vec<Tile> {
    let on = |l: Vec<Tile>| l.into_iter().filter(|t| available(&t.id)).collect::<Vec<_>>();
    let saved = on(home::tiles(&prefs::string("notch.homeGrid")));
    if !saved.is_empty() {
        return saved;
    }
    let ids: Vec<String> =
        arrange::list(&prefs::string("notch.homeTiles")).into_iter().filter(|i| available(i)).collect();
    let widths = arrange::sizes(&prefs::string("notch.homeSizes"));
    let before = home::carried(&ids, &widths, rows(), usual);
    if before.is_empty() { usual("sky").into_iter().collect() } else { before }
}

pub fn page() -> Node {
    let (tiles, rows) = (tiles(), rows());
    let places = home::place(&tiles, rows);
    let across = places.iter().map(|p| p.column + p.tile.wide).max().unwrap_or(1).max(1);
    let down = places.iter().map(|p| p.tile.row + p.tile.tall).max().unwrap_or(1).max(1);
    let inside = places.iter().map(|p| {
        let r = home::rect(p);
        let n = tile(&p.tile.id, r.size());
        n.size(r.width, r.height).at(Align::Start, Align::Start).shift(r.x, r.y).key(&p.tile.id)
    });
    over(inside.collect()).size(home::length(across), home::length(down))
}

fn tile(id: &str, size: Size) -> Node {
    match id {
        "sky" => sky(size),
        "timer" if size.width >= 200.0 && size.height >= 150.0 => {
            let inner = Size::new(size.width - 28.0, size.height - 24.0);
            over(vec![super::timer::zone(inner, false)]).well(22.0, false)
        }
        "timer" => super::timer::small(size),
        "book" => super::book::tile(size),
        // Kept files wait beside the to-do when the tray has no tile of its own.
        "next" if size.width > 200.0 && !has("tray") && !crate::tools::tray::files().is_empty() => {
            let (tray, rest) = (Size::new(60.0, size.height), Size::new(size.width - 70.0, size.height));
            row(10.0, vec![super::plan::tile(rest).size(rest.width, rest.height), super::tray::zone(tray)])
        }
        "next" => super::plan::tile(size),
        "tray" => super::tray::zone(size),
        "clipboard" => super::clipboard::tile(size),
        _ => over(vec![]),
    }
}

/// The sky as it is now, to a few minutes, so the same one isn't painted twice.
pub fn scene() -> Scene {
    let now = Date((Date::now().0 / 300.0).floor() * 300.0);
    Scene::new(None, now, None, None, &Calendar::here())
}

/// Today, on the sky as it is now.
fn sky(size: Size) -> Node {
    let (now, cal) = (Date::now(), Calendar::here());
    let (tall, wide) = (size.height >= 140.0, size.width >= 140.0);
    let day = |points: f64| lettered(cal.parts(now).day.to_string(), points, "notch.calendar").h(points * 0.92).firm();
    let part = |template: &str| when::parts(now, template, None);
    let words = if tall {
        col(
            0.0,
            vec![
                day(if wide { 50.0 } else { 36.0 }),
                text(part(if wide { "EEEE" } else { "EEE" }), 14.0, Weight::Semibold),
                text(part(if wide { "LLLL" } else { "LLL" }), 12.0, Weight::Medium).ink(white(0.86)),
            ],
        )
        .pad(if wide { 13.0 } else { 10.0 }, if wide { 13.0 } else { 10.0 })
        .at(Align::Start, Align::End)
    } else if wide {
        let beside = col(
            0.0,
            vec![
                text(part(if size.width >= 260.0 { "EEEE" } else { "EEE" }), 13.0, Weight::Semibold),
                text(part("LLL"), 11.5, Weight::Medium).ink(QUIET),
            ],
        );
        row(9.0, vec![day(if size.height >= 80.0 { 40.0 } else { 30.0 }), beside])
            .pad(12.0, 12.0)
            .at(Align::Start, Align::Middle)
    } else {
        col(0.0, vec![day(if size.height >= 80.0 { 32.0 } else { 23.0 }), text(part("EEE"), 10.5, Weight::Semibold)])
            .align(Align::Middle)
    };
    let said = when::parts(now, "EEEEdMMMM", None);
    over(vec![Node::new(Kind::Sky(scene())).grow().tall(), words.firm()])
        .round((size.height * 0.32).min(22.0) * prefs::double("notch.corners"))
        .clip()
        .label(said)
}
