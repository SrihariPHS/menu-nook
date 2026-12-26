//! What is in the tray, in a row: press one to choose it, twice to open it, or drag it out.

use super::parts::{HoodButton, Well, hood_text, well_light};
use crate::{
    app, apps, clip,
    notch::notch,
    prefs,
    tools::{remind, sync, tray},
    ui::{
        Align, Grab, Kind, Node, ORANGE, QUIET, Weight, black, col, icon,
        menu::{Line, line},
        over, row, space, text, white,
    },
};
use nook_core::{Size, gesture::Phase, share::ShelfFile};
use objc2::{AnyThread, rc::Retained};
use objc2_core_foundation::{CFRetained, CGPoint, CGRect, CGSize};
use objc2_core_graphics::CGImage;
use objc2_foundation::{NSError, NSString, NSURL};
use objc2_quick_look_thumbnailing::{
    QLThumbnailGenerationRequest, QLThumbnailGenerationRequestRepresentationTypes as Types, QLThumbnailGenerator,
    QLThumbnailRepresentation,
};
use std::{cell::RefCell, collections::HashMap, path::Path, rc::Rc};

const WIDE: f64 = 600.0;
const TILE: f64 = 104.0;
const PITCH: f64 = 112.0;
const EDGE: f64 = 8.0;

#[derive(Default)]
struct Page {
    /// How far along the row is.
    along: f64,
    under: Option<String>,
    problem: Option<&'static str>,
    /// Home's tile has the pointer on it.
    fanned: bool,
}
/// What is in a file, or nothing.
type Thumb = Option<CFRetained<CGImage>>;
thread_local! {
    static PAGE: RefCell<Page> = RefCell::default();
    /// Pictures of what is in the files, by path and size. Nothing, for one that has none or is still being made.
    static THUMBS: RefCell<HashMap<(String, u32), Thumb>> = RefCell::default();
}
fn with<R>(f: impl FnOnce(&mut Page) -> R) -> R {
    PAGE.with_borrow_mut(f)
}
pub fn rest() {
    PAGE.take();
    THUMBS.take();
    look::close();
}

// Pictures of files.

struct Made(Option<CFRetained<CGImage>>);
// SAFETY: a picture that nothing can change any more, handed from the thread that made it to the one that shows it.
unsafe impl Send for Made {}

fn thumb(file: &str, side: f64) -> Option<CFRetained<CGImage>> {
    let key = (file.to_owned(), side as u32);
    if let Some(t) = THUMBS.with_borrow(|t| t.get(&key).cloned()) {
        return t;
    }
    THUMBS.with_borrow_mut(|t| t.insert(key.clone(), None));
    let url = NSURL::fileURLWithPath(&NSString::from_str(file));
    let size = CGSize::new(side * 1.4, side * 1.4);
    let done = block2::RcBlock::new(move |r: *mut QLThumbnailRepresentation, _: *mut NSError| {
        // SAFETY: what was made, or nothing when it couldn't be.
        let image = unsafe { r.as_ref().map(|r| r.CGImage()) }.and_then(|i| square(&i));
        let (made, key) = (Made(image), key.clone());
        app::on_main(move || {
            let Made(image) = made;
            // It may have been put away while this was being made.
            let wanted = image.is_some() && THUMBS.with_borrow(|t| t.contains_key(&key));
            if wanted {
                THUMBS.with_borrow_mut(|t| t.insert(key, image));
                notch().refresh(true);
            }
        });
    });
    // SAFETY: called as its documentation says, and the block may run on any thread: it only carries a picture back.
    unsafe {
        let r = QLThumbnailGenerationRequest::initWithFileAtURL_size_scale_representationTypes(
            QLThumbnailGenerationRequest::alloc(),
            &url,
            size,
            2.0,
            Types::Thumbnail,
        );
        QLThumbnailGenerator::sharedGenerator().generateBestRepresentationForRequest_completionHandler(&r, &done);
    }
    None
}
/// The middle of it, so it fills a square.
fn square(i: &CGImage) -> Option<CFRetained<CGImage>> {
    let (w, h) = (CGImage::width(Some(i)) as f64, CGImage::height(Some(i)) as f64);
    let side = w.min(h);
    let r = CGRect::new(CGPoint::new((w - side) / 2.0, (h - side) / 2.0), CGSize::new(side, side));
    CGImage::with_image_in_rect(Some(i), r)
}
fn symbol(file: &str) -> &'static str {
    let ext = Path::new(file).extension().map(|e| e.to_string_lossy().to_lowercase()).unwrap_or_default();
    match ext.as_str() {
        "app" => "app.fill",
        "png" | "jpg" | "jpeg" | "heic" | "gif" | "webp" | "tiff" | "svg" | "bmp" => "photo.fill",
        "mov" | "mp4" | "m4v" | "mkv" | "avi" | "webm" => "film.fill",
        "mp3" | "m4a" | "wav" | "aac" | "flac" | "aiff" => "waveform",
        "zip" | "tar" | "gz" | "rar" | "7z" | "bz2" | "xz" => "archivebox.fill",
        "dmg" | "iso" => "externaldrive.fill",
        "xls" | "xlsx" | "csv" | "numbers" => "tablecells.fill",
        "ppt" | "pptx" | "key" => "rectangle.on.rectangle.fill",
        "swift" | "rs" | "py" | "js" | "ts" | "c" | "h" | "cpp" | "m" | "go" | "rb" | "java" | "sh" | "json"
        | "html" | "css" => "chevron.left.forwardslash.chevron.right",
        "ttf" | "otf" | "woff" | "woff2" => "textformat",
        "" if tray::look(|t| t.is_folder(file)) => "folder.fill",
        _ => "doc.text.fill",
    }
}
/// Pictures, pages and films show themselves. Anything else is a plain tile with its kind.
fn face(file: &str, side: f64) -> Node {
    if let Some(i) = thumb(file, side) {
        return Node::new(Kind::Picture(i)).size(side, side).round(side * 0.2).clip().key("picture");
    }
    let mut inside = vec![icon(symbol(file), side * 0.36, Weight::Medium)];
    let ext = Path::new(file).extension().map(|e| e.to_string_lossy().to_uppercase()).filter(|_| side > 50.0);
    if let Some(e) = ext {
        inside.push(text(e, (side * 0.13).round(), Weight::Semibold).ink(white(0.7)));
    }
    // Opaque, so a fan of them stays readable.
    let tile = over(vec![col(side * 0.05, inside).align(Align::Middle)]).size(side, side);
    tile.round(side * 0.2).fill(crate::ui::Ink(0.25, 0.25, 0.25, 1.0)).key("kind")
}

// The page.

fn room(n: usize) -> f64 {
    (EDGE * 2.0 + n as f64 * PITCH - (PITCH - TILE) - WIDE).max(0.0)
}
/// Moves the row so the chosen one can be seen.
fn uncover() {
    let (files, on) = (tray::files(), tray::selected());
    if let Some(i) = on.and_then(|s| files.iter().position(|f| *f == s)) {
        let x = i as f64 * PITCH;
        with(|p| p.along = p.along.clamp((x + TILE + 2.0 * EDGE - WIDE).max(0.0), x).min(room(files.len())));
    }
}
pub fn scrolled(dx: f64, phase: Phase) {
    let n = tray::files().len();
    // A wheel with notches in it gives small numbers, one for each.
    let by = if phase == Phase::Other { dx * 24.0 } else { dx };
    let moved = with(|p| {
        let to = (p.along - by).clamp(0.0, room(n));
        std::mem::replace(&mut p.along, to) != to
    });
    if moved {
        notch().refresh(false);
    }
}
pub fn step(by: i32) {
    tray::change(|t| t.move_selection(i64::from(by)));
    with(|p| p.problem = None);
    uncover();
    notch().refresh(true);
}
pub fn enter() -> bool {
    tray::selected().is_some_and(|f| {
        checked(&f, look::toggle);
        true
    })
}
pub fn key(code: u16, again: bool) -> bool {
    let Some(f) = tray::selected() else { return false };
    match code {
        51 | 117 if !again => remove(&f),
        51 | 117 => {}
        49 => look::toggle(&f),
        _ => return false,
    }
    true
}
/// ⌘Z, when there is nothing newer to put back.
pub fn undo() -> bool {
    let can = tray::look(nook_core::tray::FileTray::can_undo);
    if can {
        tray::change(nook_core::tray::FileTray::undo);
    }
    can
}
fn remove(f: &str) {
    tray::change(|t| t.remove(f));
    uncover();
}
/// Does it if the file can be used, or says why not.
fn checked(file: &str, act: impl FnOnce(&str) + 'static) {
    let f = file.to_owned();
    tray::trouble(file, move |why| {
        with(|p| p.problem = why);
        if why.is_none() {
            act(&f);
        }
        notch().refresh(true);
    });
}
fn show(f: &str) {
    notch().hide(true);
    app::show_in_finder(&[f.to_owned()]);
}
fn send(files: Vec<String>) {
    notch().hide(true);
    tray::airdrop(files);
}

pub fn page() -> Node {
    let (files, on) = (tray::files(), tray::selected());
    let coming = sync::coming();
    let n = files.len() + coming.len();
    let body = if n == 0 {
        let more = if sync::sharing() {
            "They appear on your other devices too, and theirs appear here."
        } else {
            "They stay until you remove them. The originals don’t move."
        };
        let inside = vec![
            icon("tray.and.arrow.down", 30.0, Weight::Medium),
            text("Drag files here to keep them handy", 15.0, Weight::Semibold),
            hood_text(more, 12.0).ink(QUIET),
        ];
        over(vec![col(9.0, inside).align(Align::Middle)]).size(WIDE, 132.0).well(22.0, false).key("empty")
    } else {
        let along = with(|p| {
            p.along = p.along.clamp(0.0, room(n));
            p.along
        });
        let first = (along / PITCH).floor() as usize;
        let tiles = (first..n.min(first + (WIDE / PITCH) as usize + 2)).map(|i| {
            let x = EDGE + i as f64 * PITCH - along;
            // Those on their way come first.
            let (tile, key) = match i.checked_sub(coming.len()).map(|i| &files[i]) {
                Some(f) => (tile(f, on.as_ref() == Some(f)), f),
                None => (on_its_way(&coming[i]), &coming[i].id),
            };
            tile.at(Align::Start, Align::Middle).shift(x, 0.0).key(key)
        });
        let list = over(tiles.collect()).size(WIDE, 138.0).well(22.0, false).clip().key("files");
        // While they all fit, two fingers sideways still turn the page.
        if room(n) > 0.0 { list.grab(Grab::Swipe("tray")) } else { list }
    };

    let mut foot = vec![HoodButton::new("Add", "plus").labelled().node(tray::choose)];
    let can_undo = tray::look(nook_core::tray::FileTray::can_undo);
    let asks = tray::asks_to_share();
    if sync::there() {
        let shared = prefs::bool("tray.share");
        let title = if shared { "Sharing" } else { "Share with your devices" };
        let b = HoodButton::new(title, "arrow.trianglehead.2.clockwise").filled(asks);
        let b = if !can_undo || shared { b.labelled() } else { b };
        foot.push(b.node(move || tray::ask_to_share(!asks)));
    }
    if can_undo {
        foot.push(HoodButton::new("Undo", "arrow.uturn.backward").labelled().node(|| {
            undo();
        }));
    }
    foot.push(space(0.0));
    let problem = with(|p| p.problem).or(tray::failed().then_some("Couldn’t save the tray"));
    if let Some(p) = problem {
        foot.push(hood_text(p, 11.5).ink(ORANGE));
    }
    if let Some(f) = on {
        let (a, b, c) = (f.clone(), f.clone(), f);
        foot.push(HoodButton::new("Quick Look (Space)", "eye.fill").node(move || checked(&a, look::toggle)));
        foot.push(HoodButton::new("Copy", "document.on.document").node(move || {
            checked(&b, |f| {
                let board = clip::board();
                board.clearContents();
                clip::put_files(&board, &[f.to_owned()]);
                notch().confirm("Copied", "checkmark");
            });
        }));
        foot.push(HoodButton::new("Show in Finder", "folder.fill").node(move || checked(&c, show)));
        if files.len() > 1 {
            let clear = || tray::change(nook_core::tray::FileTray::clear);
            foot.push(HoodButton::new("Empty the tray", "xmark.bin.fill").node(clear));
        }
        let title = if files.len() == 1 { "AirDrop" } else { "AirDrop all" };
        let all = HoodButton::new(title, "dot.radiowaves.left.and.right").filled(true).labelled();
        foot.push(all.node(move || send(files.clone())));
    }
    let mut all = vec![body, row(7.0, foot).grow()];
    if asks && sync::there() {
        all.push(super::sync::tray(WIDE));
    }
    col(12.0, all).w(WIDE)
}

fn tile(f: &str, on: bool) -> Node {
    let under = with(|p| p.under.as_deref() == Some(f));
    let name = tray::name(f);
    let cut = crate::ui::text::middle(&name, 11.0, Weight::Semibold, 92.0);
    let label = over(vec![text(cut, 11.0, Weight::Semibold)]).w(92.0);
    // Where it came from, or why it isn't going anywhere. Nothing for the usual case.
    let why = sync::alone(f);
    let note = sync::sender(f).map(|s| format!("From {s}")).or(why.as_ref().map(|_| "Only on this Mac".into()));
    let help = why.map_or_else(|| f.to_owned(), |w| format!("Only on this Mac. {w}"));
    let mut inside = vec![face(f, 68.0), label];
    let gap = if note.is_some() { 4.0 } else { 7.0 };
    if let Some(n) = &note {
        inside.push(quiet(n));
    }
    let mut layers = vec![col(gap, inside).align(Align::Middle)];
    if under {
        let gone = f.to_owned();
        let x = over(vec![icon("xmark", 9.0, Weight::Bold)]).size(20.0, 20.0).round(10.0).fill(black(0.75));
        let x = x.press(0.8, move || remove(&gone)).label("Remove from tray");
        layers.push(x.at(Align::End, Align::Start).shift(-4.0, 4.0).key("remove"));
    }
    let light = if on {
        0.15
    } else if under {
        0.08
    } else {
        0.0
    };
    let (choose, hover, all) = (f.to_owned(), f.to_owned(), f.to_owned());
    over(layers)
        .size(TILE, if note.is_some() { 116.0 } else { 106.0 })
        .round(16.0)
        .fill(white(light))
        .press(0.97, move || {
            tray::change(|t| t.select(&choose));
            with(|p| p.problem = None);
            if app::clicks() == 2 {
                checked(&choose, |f| {
                    notch().hide(true);
                    app::open_file(f);
                });
            }
        })
        .over(move |on| {
            with(|p| {
                if on {
                    p.under = Some(hover.clone());
                } else if p.under.as_ref() == Some(&hover) {
                    p.under = None;
                }
            });
            notch().refresh(true);
        })
        .menu(move || options(&all))
        .grab(Grab::File(f.into()))
        .label(note.map_or(name.clone(), |n| format!("{name}, {n}")))
        .help(help)
        .chosen(on)
}
/// One short line under a name.
fn quiet(words: &str) -> Node {
    let cut = crate::ui::text::middle(words, 10.0, Weight::Medium, 92.0);
    over(vec![hood_text(cut, 10.0).ink(white(0.74))]).w(92.0)
}
/// A file coming from another device.
fn on_its_way(f: &ShelfFile) -> Node {
    let bad = !f.problem.is_empty();
    let mark = if bad {
        icon("exclamationmark.triangle.fill", 20.0, Weight::Medium).ink(ORANGE)
    } else {
        Node::new(Kind::Ring(f.part(), white(1.0), 3.0)).size(28.0, 28.0)
    };
    let name = crate::ui::text::middle(&f.name, 11.0, Weight::Semibold, 92.0);
    let words = if bad { f.problem.clone() } else { format!("From {}", f.from) };
    let (told, help) = if bad {
        (format!("{}, {}", f.name, f.problem), f.problem.clone())
    } else {
        let part = (f.part() * 100.0) as i64;
        (format!("{}, on its way from {}, {part} percent", f.name, f.from), format!("On its way from {}", f.from))
    };
    let inside = vec![
        over(vec![mark]).size(68.0, 68.0).round(14.0).fill(white(0.1)),
        over(vec![text(name, 11.0, Weight::Semibold)]).w(92.0),
        quiet(&words),
    ];
    over(vec![col(4.0, inside).align(Align::Middle)]).size(TILE, 116.0).press(1.0, || {}).label(told).help(help)
}
fn options(f: &str) -> Vec<Line> {
    let act = |g: fn(&str)| {
        let f = f.to_owned();
        move || checked(&f, g)
    };
    let gone = f.to_owned();
    let out = if sync::sharing() && sync::alone(f).is_none() { "Remove from every tray" } else { "Remove from tray" };
    vec![
        line(
            "Open",
            "arrow.up.forward.app",
            act(|f| {
                notch().hide(true);
                app::open_file(f);
            }),
        ),
        line("Quick Look", "eye", act(look::toggle)),
        line("Show in Finder", "folder", act(show)),
        Line::Rule,
        line("AirDrop", "dot.radiowaves.left.and.right", act(|f| send(vec![f.to_owned()]))),
        line("Remind me about this…", "bell.badge", act(|f| remind::about(remind::file(Path::new(f)), ""))),
        Line::Rule,
        line(out, "minus.circle", move || remove(&gone)),
    ]
}

// On Home: files waiting in the tray, fanned; drag one straight out.

pub fn zone(size: Size) -> Node {
    let (small, tall) = (size.width < 130.0, size.height >= 110.0 && size.width < 190.0);
    let files = tray::files();
    let words = |w: &str, s: f64| hood_text(w, s);
    let fanned = with(|p| p.fanned);
    let inside = if let Some(first) = files.first() {
        let fan = files.iter().take(3).enumerate().rev().map(|(i, f)| {
            let i = i as f64;
            let turn = i * if fanned { 13.0 } else { 8.0 };
            // Turned about its bottom left corner.
            let (s, c) = turn.to_radians().sin_cos();
            let x = 17.0 * c + 17.0 * s - 17.0 + i * if fanned { 6.0 } else { 3.0 };
            let y = 17.0 - 17.0 * c + 17.0 * s;
            face(f, 34.0).turn(turn).at(Align::Middle, Align::Middle).shift(x, y).key(f)
        });
        let fan = over(fan.collect()).size(44.0, 34.0).firm();
        if small {
            fan.shift(-4.0, 0.0)
        } else {
            let name = crate::ui::text::middle(&tray::name(first), 12.0, Weight::Semibold, size.width - 78.0);
            let more = match files.len() {
                1 => "In the tray".into(),
                n => format!("and {} more", n - 1),
            };
            let named = vec![text(name, 12.0, Weight::Semibold), words(&more, 11.0).ink(QUIET)];
            if tall {
                col(10.0, vec![fan, col(1.0, named).align(Align::Middle)]).align(Align::Middle)
            } else {
                row(10.0, vec![fan, col(1.0, named).align(Align::Start)])
            }
        }
    } else {
        let mark = over(vec![icon("tray.and.arrow.down", 17.0, Weight::Medium)]).w(38.0).firm();
        let hint = if small || tall { "Drop files here" } else { "Drop files here to keep them handy" };
        let hint = text(hint, 12.0, Weight::Semibold).ink(white(0.8)).lines(2);
        match (small, tall) {
            (_, true) => col(10.0, vec![mark, hint.centred()]).align(Align::Middle),
            (true, _) => mark,
            _ => row(10.0, vec![mark, hint]),
        }
    };
    let across = if small || tall { Align::Middle } else { Align::Start };
    let n = over(vec![inside.at(across, Align::Middle)]).size(size.width, size.height);
    let n = n.pad(if small { 4.0 } else { 11.0 }, 0.0).well(18.0, false).hot(white(well_light() + 0.07));
    let help = match files.len() {
        0 => "Tray".into(),
        n => format!("Tray, {n} kept. Drag one out, or click to see them all"),
    };
    let n = n.press(0.98, || notch().select("tray", false)).label(help.clone()).help(help).over(|on| {
        with(|p| p.fanned = on);
        notch().refresh(true);
    });
    match files.into_iter().next() {
        Some(f) => n.grab(Grab::File(f)),
        None => n,
    }
}

/// What a file looks like while it is being dragged.
pub fn held(f: &str) -> Retained<objc2_app_kit::NSImage> {
    let small = THUMBS.with_borrow(|t| t.iter().find_map(|((p, _), i)| i.clone().filter(|_| p == f)));
    match small {
        Some(i) => {
            objc2_app_kit::NSImage::initWithCGImage_size(objc2_app_kit::NSImage::alloc(), &i, CGSize::new(48.0, 48.0))
        }
        None => apps::icon(f),
    }
}

/// The system's own Quick Look.
pub mod look {
    use super::*;
    use objc2::{DefinedClass, MainThreadOnly, define_class, msg_send, runtime::ProtocolObject};
    use objc2_app_kit::NSPopUpMenuWindowLevel;
    use objc2_foundation::{NSInteger, NSObject, NSObjectProtocol};
    use objc2_quick_look_ui::{QLPreviewItem, QLPreviewPanel, QLPreviewPanelDataSource};

    #[derive(Default)]
    pub struct Shown {
        file: RefCell<Option<Retained<NSURL>>>,
    }
    define_class!(
        // SAFETY: an object that holds one address, with nothing that needs care when it goes.
        #[unsafe(super(NSObject))]
        #[thread_kind = MainThreadOnly]
        #[name = "NookLook"]
        #[ivars = Shown]
        pub struct Source;

        // SAFETY: NSObjectProtocol has no requirements of its own.
        unsafe impl NSObjectProtocol for Source {}

        // SAFETY: the signatures are the protocol's.
        unsafe impl QLPreviewPanelDataSource for Source {
            #[unsafe(method(numberOfPreviewItemsInPreviewPanel:))]
            fn count(&self, _p: Option<&QLPreviewPanel>) -> NSInteger {
                self.ivars().file.borrow().is_some().into()
            }
            #[unsafe(method_id(previewPanel:previewItemAtIndex:))]
            fn item(
                &self,
                _p: Option<&QLPreviewPanel>,
                _i: NSInteger,
            ) -> Option<Retained<ProtocolObject<dyn QLPreviewItem>>> {
                self.ivars().file.borrow().clone().map(ProtocolObject::from_retained)
            }
        }
    );
    thread_local! {
        static SOURCE: RefCell<Option<Rc<Retained<Source>>>> = RefCell::default();
    }

    pub fn toggle(file: &str) {
        if cfg!(feature = "check") {
            return println!("Quick Look: {}", tray::name(file));
        }
        let mtm = app::mtm();
        // SAFETY: the panel is used on the main thread, and the source outlives it: it is kept here until it is closed.
        unsafe {
            let Some(p) = QLPreviewPanel::sharedPreviewPanel(mtm) else { return };
            let url = NSURL::fileURLWithPath(&NSString::from_str(file));
            let source = SOURCE.with_borrow_mut(|s| {
                s.get_or_insert_with(|| {
                    let this = Source::alloc(mtm).set_ivars(Shown::default());
                    let made: Retained<Source> = msg_send![super(this), init];
                    Rc::new(made)
                })
                .clone()
            });
            let same = source.ivars().file.borrow().as_ref() == Some(&url);
            if p.isVisible() && same {
                return p.orderOut(None);
            }
            *source.ivars().file.borrow_mut() = Some(url);
            p.setDataSource(Some(ProtocolObject::from_ref(&**source)));
            p.setLevel(NSPopUpMenuWindowLevel);
            p.reloadData();
            p.orderFrontRegardless();
        }
    }
    pub fn close() {
        if SOURCE.take().is_none() {
            return;
        }
        let mtm = app::mtm();
        // SAFETY: as above.
        unsafe {
            if QLPreviewPanel::sharedPreviewPanelExists(mtm)
                && let Some(p) = QLPreviewPanel::sharedPreviewPanel(mtm)
            {
                p.setDataSource(None);
                p.orderOut(None);
            }
        }
    }
}
