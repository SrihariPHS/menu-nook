//! Everything you copied on the left, all of the one you're on to the right. Return or a click copies it back.

use super::parts::{HoodButton, Well, hood_text, lens_picker, small_tile, well_field, well_light};
use crate::{
    app, apps,
    notch::{notch, stage::Part},
    prefs,
    tools::{clipboard, remind, sync, tray, words},
    ui::{
        Align, Design, Grab, Kind, Node, QUIET, Weight, col, icon,
        menu::{self, Line, line},
        motion::{self, Playing},
        over, row, space, text, white,
    },
    when,
};
use nook_core::{
    Size, Uuid,
    clip::{Clip, TextStyle, last_part},
    gesture::Phase,
    hood::rubber,
};
use std::{cell::RefCell, collections::BTreeSet, rc::Rc};

const WIDE: f64 = 640.0;
const TALL: f64 = 260.0;
const DETAIL: f64 = 270.0;
const ROW: f64 = 32.0;
const PITCH: f64 = 35.0;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
enum Sort {
    #[default]
    All,
    Text,
    Links,
    Images,
    Files,
    Pinned,
}
impl Sort {
    const EACH: [(Sort, &str); 6] = [
        (Sort::All, "All"),
        (Sort::Text, "Text"),
        (Sort::Links, "Links"),
        (Sort::Images, "Images"),
        (Sort::Files, "Files"),
        (Sort::Pinned, "Pinned"),
    ];
    fn holds(self, c: &Clip) -> bool {
        match self {
            Sort::All => true,
            Sort::Text => c.text.is_some() && !clipboard::is_link(c),
            Sort::Links => clipboard::is_link(c),
            Sort::Images => c.image.is_some(),
            Sort::Files => c.files.is_some(),
            Sort::Pinned => c.pinned,
        }
    }
}

#[derive(Default)]
struct Page {
    query: String,
    sort: Sort,
    /// Only what came from this app.
    from: Option<String>,
    selected: Option<Uuid>,
    /// Chosen to copy together.
    several: BTreeSet<Uuid>,
    /// The first row that is drawn: the rest of a long list is only room.
    top: usize,
    /// Your devices are showing.
    devices: bool,
}
thread_local! {
    static PAGE: RefCell<Page> = RefCell::default();
}
fn with<R>(f: impl FnOnce(&mut Page) -> R) -> R {
    PAGE.with_borrow_mut(f)
}
fn shown() -> Vec<Clip> {
    let (query, sort, from) = with(|p| (p.query.clone(), p.sort, p.from.clone()));
    clipboard::history(|h| {
        let fits = |c: &&&Clip| sort.holds(c) && (from.is_none() || c.bundle == from);
        h.matching(&query).iter().filter(fits).map(|c| (*c).clone()).collect()
    })
}
fn current(clips: &[Clip]) -> Option<&Clip> {
    let id = with(|p| p.selected);
    clips.iter().find(|c| Some(c.id) == id).or(clips.first())
}

fn from_the_top() {
    with(|p| (p.selected, p.top) = (None, 0));
    notch().with(Part::Page, |c| c.rewind("clips"));
}
pub fn typed(words: String, enter: bool) {
    if enter {
        self::enter();
        return;
    }
    with(|p| p.query = words);
    from_the_top();
    notch().refresh(true);
}
pub fn step(by: i32) {
    let clips = shown();
    let Some(now) = current(&clips) else { return };
    let at = clips.iter().position(|c| c.id == now.id).unwrap_or(0);
    let to = (at as i32 + by).clamp(0, clips.len() as i32 - 1) as usize;
    with(|p| p.selected = Some(clips[to].id));
    let y = 6.0 + to as f64 * PITCH;
    if notch().with(Part::Page, |c| c.uncover("clips", y - 6.0, y + ROW + 6.0)) == Some(true) {
        scrolled_list();
    }
    notch().refresh(false);
}
pub fn enter() -> bool {
    let clips = shown();
    current(&clips).is_some_and(|c| {
        clipboard::copy(c);
        true
    })
}
/// The list moved: other rows may have come into view.
pub fn scrolled_list() {
    let at = notch().with(Part::Page, |c| c.offset("clips")).unwrap_or(0.0);
    let top = ((at / PITCH) as usize).saturating_sub(4);
    // Drawn again every few rows, not for each.
    if with(|p| p.top.abs_diff(top) >= 3 && std::mem::replace(&mut p.top, top) != top) {
        notch().refresh(false);
    }
}
pub fn rest() {
    app::never("clip wheel");
    notch().rewind("clips");
    PAGE.take();
    WHEEL.with_borrow_mut(|w| w.settling = None);
    PICTURE.take();
}

fn pick(id: Uuid) {
    with(|p| {
        if !p.several.remove(&id) {
            p.several.insert(id);
        }
    });
    notch().refresh(true);
}
fn copy_together() {
    let all: Vec<Uuid> = with(|p| std::mem::take(&mut p.several)).into_iter().collect();
    if let Some(words) = clipboard::history(|h| h.joined(&all)) {
        clipboard::put_words(&words);
        notch().confirm(format!("Copied {} together", all.len()), "checkmark");
    }
    notch().refresh(true);
}

// The page.

pub fn page() -> Node {
    let clips = shown();
    let (query, sort, from, several) = with(|p| (p.query.clone(), p.sort, p.from.clone(), p.several.len()));
    let mut head = vec![
        well_field("clipboard", "Search what you copied", "magnifyingglass", &query, vec![]),
        HoodButton::new("Copy words from the screen", "text.viewfinder").node(words::from_screen),
        HoodButton::new("Copy a colour from the screen", "eyedropper.halffull").node(words::colour),
    ];
    let devices = with(|p| p.devices);
    if sync::there() {
        let here = sync::anyone_here();
        let help =
            if here { "Sharing copies. Click for your devices" } else { "Copy to your phone or another computer" };
        let button = HoodButton::new(help, "iphone.and.arrow.forward").filled(here).node(|| {
            with(|p| p.devices = !p.devices);
            notch().refresh(true);
        });
        head.insert(1, button);
    }
    if clipboard::history(|h| h.clips.iter().any(|c| !c.pinned)) {
        head.push(HoodButton::new("Clear all but pinned", "trash").node(clipboard::clear));
    }

    let mut menus = Vec::new();
    let apps = clipboard::history(|h| h.apps());
    if apps.len() > 1 {
        let name = apps.iter().find(|a| Some(&a.0) == from.as_ref()).map_or("any app", |a| &a.1);
        menus.push(setting("From", name, "Show only what came from one app", from_lines));
    }
    let keeps = format!("last {}", clipboard::keeps());
    menus.push(setting("Keeps", &keeps, "How many clips to keep. Pinned ones always stay.", || {
        let now = clipboard::keeps();
        let one = |(id, n): (&'static str, usize)| {
            Line::Tick(
                format!("{n} clips"),
                n == now,
                Rc::new(move || {
                    prefs::set_string("clipboard.keep", id);
                    notch().refresh(true);
                }),
            )
        };
        clipboard::KEEPS.into_iter().map(one).collect()
    }));
    let taken: f64 = menus.iter().map(|m| m.measure(f64::INFINITY).width + 8.0).sum();
    let sorts: Vec<(String, String)> = Sort::EACH.iter().map(|s| (s.1.into(), s.1.into())).collect();
    let name = Sort::EACH.iter().find(|s| s.0 == sort).map_or("All", |s| s.1);
    let picker = lens_picker("Show", (WIDE - taken).floor(), &sorts, name, |id| {
        with(|p| p.sort = Sort::EACH.iter().find(|s| s.1 == id).map_or(Sort::All, |s| s.0));
        from_the_top();
        notch().refresh(true);
    });
    menus.insert(0, picker);

    let body = match current(&clips) {
        None => {
            let words = if query.is_empty() {
                "Nothing copied yet. Copies show up here.".into()
            } else {
                format!("Nothing matches “{query}”")
            };
            let inside = vec![icon("doc.on.clipboard", 26.0, Weight::Regular), text(words, 13.0, Weight::Semibold)];
            over(vec![col(7.0, inside).align(Align::Middle)]).size(WIDE, TALL).well(20.0, false).key("empty")
        }
        Some(c) => row(10.0, vec![list(&clips, c.id), detail(c)]).size(WIDE, TALL),
    };
    let mut layers = vec![body];
    if several > 1 {
        let copy =
            HoodButton::new(format!("Copy {several} together"), "document.on.document.fill").labelled().filled(true);
        let cancel = HoodButton::new("Cancel", "xmark").node(|| {
            with(|p| p.several.clear());
            notch().refresh(true);
        });
        let bar =
            row(7.0, vec![copy.node(copy_together), cancel]).pad(7.0, 7.0).round(22.0).fill(crate::ui::black(0.86));
        layers.push(bar.at(Align::Middle, Align::End).shift(0.0, -10.0).key("together"));
    }
    let mut all = vec![row(8.0, head).grow(), row(8.0, menus).grow(), over(layers).size(WIDE, TALL)];
    if devices {
        all.insert(1, super::sync::pane(WIDE));
    }
    col(10.0, all).w(WIDE)
}

fn setting(name: &str, value: &str, help: &str, lines: impl Fn() -> Vec<Line> + 'static) -> Node {
    let value: String =
        if value.chars().count() > 12 { value.chars().take(11).chain(['…']).collect() } else { value.into() };
    let inside = vec![
        text(format!("{name}:"), 12.5, Weight::Semibold).ink(white(0.76)),
        text(value.clone(), 12.5, Weight::Semibold).digits(),
        icon("chevron.down", 9.0, Weight::Bold).ink(white(0.76)),
    ];
    let n = row(5.0, inside).pad(13.0, 0.0).h(36.0).well(18.0, false).hot(white(well_light() + 0.07));
    n.press(0.95, move || menu::pop(lines())).label(format!("{name}: {value}")).help(help).firm().key(name)
}
fn from_lines() -> Vec<Line> {
    let now = with(|p| p.from.clone());
    let set = |b: Option<String>| -> crate::ui::Act {
        Rc::new(move || {
            with(|p| p.from.clone_from(&b));
            from_the_top();
            notch().refresh(true);
        })
    };
    let mut out = vec![Line::Tick("Any app".into(), now.is_none(), set(None))];
    for (bundle, name) in clipboard::history(|h| h.apps()).into_iter().take(12) {
        out.push(Line::Tick(name, now.as_ref() == Some(&bundle), set(Some(bundle))));
    }
    out
}

/// The app it came from, or a plain mark for when that isn't known.
fn mark(bundle: Option<&str>, size: f64) -> Node {
    match bundle.and_then(apps::path_of) {
        Some(p) => Node::new(Kind::App(p)).size(size, size).firm(),
        None => over(vec![icon("app.dashed", size - 5.0, Weight::Regular).ink(white(0.6))]).size(size, size).firm(),
    }
}

fn list(clips: &[Clip], on: Uuid) -> Node {
    let (top, several) = with(|p| (p.top.min(clips.len().saturating_sub(1)), p.several.clone()));
    let many = (TALL / PITCH) as usize + 9;
    let mut rows: Vec<Node> = Vec::new();
    // Rows that can't be seen are only the room they take, however long the list.
    let gap = |n: usize, key: &str| over(vec![]).size(1.0, n as f64 * PITCH).key(key);
    if top > 0 {
        rows.push(gap(top, "before"));
    }
    for c in clips.iter().skip(top).take(many) {
        let (id, chosen) = (c.id, several.contains(&c.id));
        let lead = if chosen {
            over(vec![icon("checkmark.circle.fill", 15.0, Weight::Semibold)]).size(18.0, 18.0).firm()
        } else {
            mark(c.bundle.as_deref(), 18.0)
        };
        let mut inside = vec![lead, text(c.title(), 12.5, Weight::Medium).grow()];
        if c.pinned {
            inside.push(icon("pin.fill", 9.5, Weight::Regular));
        }
        inside.push(icon(clipboard::symbol(c), 10.5, Weight::Semibold).ink(white(0.45)));
        let light = if chosen {
            0.22
        } else if id == on {
            0.14
        } else {
            0.0
        };
        let (clip, all) = (c.clone(), c.clone());
        let line = row(9.0, inside).pad(9.0, 0.0).h(ROW).grow().round(12.0).fill(white(light));
        let line = line
            .press(0.98, move || {
                if app::command_held() {
                    pick(id);
                } else if with(|p| p.several.is_empty()) {
                    clipboard::copy(&clip);
                } else {
                    with(|p| p.several.clear());
                    notch().refresh(true);
                }
            })
            .over(move |on| {
                if on && notch().pointer_chose() && with(|p| p.selected.replace(id)) != Some(id) {
                    notch().refresh(false);
                }
            })
            .menu(move || options(&all))
            .grab(Grab::Clip(id))
            .label(c.title())
            .chosen(id == on)
            .key(id);
        rows.push(over(vec![line]).h(PITCH).grow().key(format!("row {id}")));
    }
    let after = clips.len().saturating_sub(top + many);
    if after > 0 {
        rows.push(gap(after, "after"));
    }
    let rows = col(0.0, rows).pads(5.0, 6.0, 5.0, 6.0).scroll("clips").grow().tall();
    over(vec![rows]).size(WIDE - DETAIL - 10.0, TALL).well(20.0, false).clip().key("clips box")
}

thread_local! {
    /// The picture that is showing, at the size it shows.
    static PICTURE: RefCell<Option<(String, crate::ui::Kind, Size)>> = const { RefCell::new(None) };
}
/// Drawn once at the size it shows, so a big screenshot isn't kept whole.
fn picture(path: &str, room: Size) -> Option<Node> {
    if let Some((p, k, s)) = PICTURE.with_borrow(Clone::clone)
        && p == path
    {
        return Some(Node::new(k).size(s.width, s.height));
    }
    let (image, size) = crate::ui::text::picture_file(path, room)?;
    let kind = Kind::Picture(image);
    PICTURE.set(Some((path.into(), kind.clone(), size)));
    Some(Node::new(kind).size(size.width, size.height))
}

fn detail(c: &Clip) -> Node {
    let room = Size::new(DETAIL - 24.0, TALL - 24.0 - 30.0 - 18.0 - 14.0);
    let all = if let Some(t) = &c.text {
        let first: String = t.chars().take(4000).collect();
        let code = first.contains('{') || first.contains("\n    ");
        let words = hood_text(first, 12.5).lines(0).font(|f| {
            if code {
                f.design = Design::Mono;
            }
        });
        col(0.0, vec![words.w(room.width)]).scroll("clip words").size(room.width, room.height).key(c.id)
    } else if c.image.is_some() {
        let shown = clipboard::paths(c).first().and_then(|p| picture(p, room));
        let shown = shown.unwrap_or_else(|| hood_text("This picture has gone", 12.5).ink(QUIET));
        over(vec![shown.round(10.0).clip()]).size(room.width, room.height)
    } else {
        let files = clipboard::paths(c);
        let one = |p: &String| {
            let art = Node::new(Kind::App(p.clone())).size(26.0, 26.0).firm();
            row(8.0, vec![art, hood_text(last_part(p), 12.0).grow()]).grow().key(p)
        };
        col(6.0, files.iter().take(5).map(one).collect()).size(room.width, room.height)
    };
    let count = c.text.as_ref().map(|t| format!("{} characters", t.chars().count()));
    let about: Vec<String> = c.app.clone().into_iter().chain([when::ago(c.last)]).chain(count).collect();
    let (id, clip) = (c.id, c.clone());
    let mut buttons = vec![
        HoodButton::new("Copy", "document.on.document.fill")
            .labelled()
            .filled(true)
            .node(move || clipboard::copy(&clip)),
        space(0.0),
    ];
    if let Some(w) = c.words.clone().filter(|w| !w.is_empty()) {
        buttons.push(HoodButton::new("Copy the words in it", "text.viewfinder").node(move || copy_words(&w)));
    }
    let files = clipboard::paths(c);
    if !files.is_empty() {
        let keep = HoodButton::new("Keep in the tray", "tray.and.arrow.down.fill");
        buttons.push(keep.node(move || tray::receive(files.clone())));
    }
    let (name, symbol) = if c.pinned { ("Unpin", "pin.fill") } else { ("Pin", "pin") };
    buttons.push(HoodButton::new(name, symbol).node(move || clipboard::toggle_pin(id)));
    buttons.push(HoodButton::new("Delete", "trash").node(move || clipboard::delete(id)));
    let inside = vec![
        all,
        space(0.0),
        hood_text(about.join(" · "), 10.5).ink(QUIET).key("about"),
        row(7.0, buttons).grow().pads(9.0, 0.0, 0.0, 0.0),
    ];
    col(0.0, inside).pad(12.0, 12.0).size(DETAIL, TALL).well(20.0, false).key("detail")
}
fn copy_words(w: &str) {
    clipboard::put_words(w);
    notch().confirm("Words copied", "checkmark");
}

/// What a right-click on something you copied offers, wherever it is shown.
pub fn options(c: &Clip) -> Vec<Line> {
    let mut out = Vec::new();
    let n = with(|p| p.several.len());
    if n > 1 {
        out.extend([line(format!("Copy {n} together"), "document.on.document", copy_together), Line::Rule]);
    }
    let clip = Rc::new(c.clone());
    let with_clip = |f: fn(&Clip)| {
        let c = clip.clone();
        move || f(&c)
    };
    out.push(line("Copy", "doc.on.doc", with_clip(clipboard::copy)));
    let mine = std::process::id() as i32;
    if let Some(name) = app::front().filter(|a| a.processIdentifier() != mine).and_then(|a| a.localizedName()) {
        out.push(line(format!("Paste into {name}"), "arrow.down.doc", with_clip(clipboard::paste)));
    }
    if let Some(w) = c.words.clone().filter(|w| !w.is_empty()) {
        out.push(line("Copy the words in it", "text.viewfinder", move || copy_words(&w)));
    }
    if let Some(t) = &c.text {
        let each = TextStyle::ALL.into_iter().map(|s| {
            let t = t.clone();
            line(s.label(), "", move || {
                clipboard::put_words(&s.apply(&t));
                notch().confirm("Copied", "checkmark");
            })
        });
        out.push(Line::More("Copy as".into(), "textformat", each.collect()));
    }
    out.push(Line::Rule);
    if clipboard::is_link(c)
        && let Some(url) = c.text.as_deref().and_then(nook_core::link::pasted)
    {
        out.push(line("Open in your browser", "globe", move || {
            notch().hide(true);
            app::open_link(&url.text);
        }));
    }
    if let Some([one]) = c.files.as_deref() {
        let one = one.clone();
        out.push(line("Show in Finder", "folder", move || {
            notch().hide(true);
            app::show_in_finder(std::slice::from_ref(&one));
        }));
    }
    if let Some(t) = c.text.clone() {
        out.push(line("Add to Plan as a note", "note.text.badge.plus", move || clipboard::keep_as_note(&t)));
    }
    let files = clipboard::paths(c);
    if let Some(first) = files.first().cloned() {
        out.push(line("Quick Look", "eye", move || super::tray::look::toggle(&first)));
        out.push(line("Keep in the tray", "tray.and.arrow.down", move || tray::receive(files.clone())));
    }
    out.push(line("Remind me about this…", "bell.badge", with_clip(|c| remind::about(remind::clip(c), ""))));
    out.push(Line::Rule);
    let id = c.id;
    let picked = with(|p| p.several.contains(&id));
    out.push(line(if picked { "Deselect" } else { "Select" }, "checkmark.circle", move || pick(id)));
    let (name, symbol) = if c.pinned { ("Unpin", "pin.slash") } else { ("Pin", "pin") };
    out.push(line(name, symbol, move || clipboard::toggle_pin(id)));
    out.push(line("Delete", "trash", move || clipboard::delete(id)));
    out
}

// On Home: a small wheel of what you copied. Two fingers up or down roll through it, and a click copies the one you
// stopped on (or stopping does, if you chose that).

#[derive(Default)]
struct Wheel {
    position: f64,
    target: usize,
    /// The one that is on the clipboard now, as far as this knows.
    on_board: Option<Uuid>,
    copied: bool,
    /// What scrolling took off the clipboard, to put back if you didn't mean it.
    replaced: Option<Uuid>,
    settling: Option<Playing>,
    /// The pointer is on it, so the arrows and Return are its own.
    under: bool,
}
thread_local! {
    static WHEEL: RefCell<Wheel> = RefCell::default();
}
fn wheel<R>(f: impl FnOnce(&mut Wheel) -> R) -> R {
    WHEEL.with_borrow_mut(f)
}
const LINE: f64 = 25.0;

fn turn_to(i: i64) {
    let last = clipboard::count().saturating_sub(1) as i64;
    let to = i.clamp(0, last) as usize;
    if wheel(|w| std::mem::replace(&mut w.target, to)) != to {
        app::tick(false);
    }
}
fn roll(to: i64) {
    turn_to(to);
    let (from, to) = wheel(|w| (w.position, w.target as f64));
    if from == to || !motion::moves() {
        wheel(|w| (w.position, w.settling) = (to, None));
        return notch().refresh(false);
    }
    let spring = motion::tuned(0.34, 0.12);
    let length = spring.settles().min(0.7);
    let playing = motion::play(length, move |t| {
        wheel(|w| w.position = if t >= length { to } else { from + spring.value(to - from, 0.0, t) });
        notch().refresh(false);
    });
    wheel(|w| w.settling = Some(playing));
}
pub fn under() -> bool {
    wheel(|w| w.under)
}
pub fn scrolled(dy: f64, phase: Phase) {
    let n = clipboard::count();
    if n == 0 {
        return;
    }
    if phase == Phase::Other {
        // A wheel with notches in it: one for each.
        if dy != 0.0 {
            roll_by(if dy > 0.0 { -1 } else { 1 });
        }
        return;
    }
    let at = wheel(|w| {
        w.settling = None;
        w.position = rubber(w.position - dy / (LINE * 1.5), n);
        w.position
    });
    turn_to(at.round() as i64);
    notch().refresh(false);
    settle_soon();
}
pub fn roll_by(by: i32) {
    roll(wheel(|w| w.target) as i64 + i64::from(by));
    settle_soon();
}
/// Finds a row once the fingers let go, then copies it if you stay there a moment.
fn settle_soon() {
    app::soon("clip wheel", 0.12, || {
        roll(wheel(|w| w.target) as i64);
        if prefs::bool("clipboard.flipCopies") {
            app::soon("clip wheel", 0.3, || {
                let (i, was) = wheel(|w| (w.target, w.on_board));
                if clipboard::history(|h| h.clips.get(i).map(|c| c.id)).is_some_and(|id| Some(id) != was) {
                    wheel_copy();
                    wheel(|w| w.replaced = was);
                }
            });
        }
    });
}
/// The list keeps its order, or the row you stopped on would jump away from under you.
pub fn wheel_copy() -> bool {
    let Some(c) = clipboard::history(|h| h.clips.get(wheel(|w| w.target)).cloned()) else { return false };
    clipboard::put(&c);
    wheel(|w| (w.on_board, w.copied, w.replaced) = (Some(c.id), true, None));
    app::announce("Copied");
    notch().refresh(true);
    app::soon("wheel copied", 3.0, || {
        wheel(|w| (w.copied, w.replaced) = (false, None));
        notch().refresh(true);
    });
    true
}
fn wheel_undo() {
    let Some(was) = wheel(|w| w.replaced) else { return };
    if let Some(i) = clipboard::history(|h| h.clips.iter().position(|c| c.id == was)) {
        roll(i as i64);
        wheel_copy();
    }
}
/// Something new was copied: back to the top, where it is.
pub fn arrived() {
    let first = clipboard::first().map(|c| c.id);
    wheel(|w| (w.position, w.target, w.on_board, w.settling) = (0.0, 0, first, None));
}
/// The notch opened: the newest is the one that shows.
pub fn opened() {
    clipboard::check();
    let first = clipboard::first().map(|c| c.id);
    wheel(|w| *w = Wheel { on_board: first, ..Wheel::default() });
}

pub fn tile(size: Size) -> Node {
    if size.height < 80.0 || size.width < 80.0 {
        let first = clipboard::first();
        let n = clipboard::count();
        if size.width < 110.0 {
            let mut inside = vec![icon("doc.on.clipboard", 15.0, Weight::Medium)];
            if n > 0 {
                inside.push(text(n.to_string(), 11.0, Weight::Semibold).digits());
            }
            return small_tile(col(1.0, inside).align(Align::Middle), "clipboard", "Clipboard", size);
        }
        let symbol = first.as_ref().map_or("doc.on.clipboard", clipboard::symbol);
        let words = first.map_or_else(|| "Nothing copied yet".into(), |c| c.title());
        let inside =
            vec![over(vec![icon(symbol, 14.0, Weight::Medium)]).w(20.0).firm(), text(words, 13.0, Weight::Semibold)];
        return small_tile(row(8.0, inside), "clipboard", "Clipboard", size);
    }
    let count = clipboard::count();
    let (position, target, copied, undo, under) =
        wheel(|w| (w.position, w.target.min(count.saturating_sub(1)), w.copied, w.replaced.is_some(), w.under));
    let mut head = vec![text(if copied { "Copied" } else { "Clipboard" }, 11.0, Weight::Semibold).ink(QUIET)];
    if copied {
        head.push(icon("checkmark", 9.5, Weight::Bold).ink(QUIET));
    }
    head.push(space(0.0));
    if copied && undo {
        let back = row(0.0, vec![text("Undo", 11.0, Weight::Semibold)]).press(0.9, wheel_undo);
        head.push(back.label("Undo").help("Put back what was on the clipboard").firm());
    } else if count > 1 && (under || target > 0) {
        head.push(text(format!("{} of {count}", target + 1), 11.0, Weight::Semibold).digits().ink(QUIET).firm());
    }
    let head = row(5.0, head).pads(10.0, 12.0, 4.0, 12.0).grow();
    let head = head.press(0.98, || notch().select("clipboard", false)).label(if copied {
        "Open Clipboard, Copied"
    } else {
        "Open Clipboard"
    });
    let room = Size::new(size.width, (size.height - 30.0).max(LINE));
    let inside = if count == 0 {
        over(vec![text("Nothing copied yet", 13.0, Weight::Semibold).at(Align::Start, Align::Middle)]).pad(12.0, 0.0)
    } else {
        let first = (position.round() as usize).saturating_sub(1);
        let many = (room.height / LINE).ceil() as usize + 2;
        let clips: Vec<Clip> = clipboard::history(|h| h.clips.iter().skip(first).take(many).cloned().collect());
        let now = clipboard::history(|h| h.clips.get(target).cloned());
        let rows = clips.iter().enumerate().map(|(i, c)| {
            let d = (first + i) as f64 - position;
            let near = (1.0 - d.abs()).max(0.0);
            let mut inside = vec![mark(c.bundle.as_deref(), 16.0), text(c.title(), 13.0, Weight::Semibold).grow()];
            if c.text.is_none() || clipboard::is_link(c) {
                inside.push(icon(clipboard::symbol(c), 10.0, Weight::Semibold).ink(white(0.6)));
            }
            // The one you are on sits under the heading; the older ones wait below it.
            let light = if d < 0.0 { (1.0 + d * 1.7).max(0.0) } else { 0.34 + 0.66 * near };
            let r = row(8.0, inside).pad(12.0, 0.0).size(size.width, LINE).opacity(light);
            r.at(Align::Start, Align::Start).shift(0.0, d * LINE).key(c.id)
        });
        let name = now.as_ref().map(Clip::title).unwrap_or_default();
        let wheel = over(rows.collect()).clip().press(0.99, || {
            wheel_copy();
        });
        let wheel =
            wheel.label(format!("Copy {name}")).help("Scroll to look through what you copied. Click to copy it again.");
        match now {
            Some(c) => wheel.menu(move || options(&c)),
            None => wheel,
        }
    };
    let n = col(0.0, vec![head, inside.size(room.width, room.height)]).size(size.width, size.height);
    let n = n.over(|on| {
        if wheel(|w| std::mem::replace(&mut w.under, on)) != on {
            notch().refresh(true);
        }
    });
    n.grab(Grab::Swipe("clip wheel")).well(18.0, false).clip()
}
