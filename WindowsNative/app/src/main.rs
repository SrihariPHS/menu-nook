#![windows_subsystem = "windows"]
mod book;
mod companions;
#[derive(Clone, Copy, PartialEq)]
enum Page {
    Timers,
    Plan,
    Tray,
    Clipboard,
    Books,
    Stats,
    Websites,
}
impl Page {
    const ALL: [(Self, &'static str); 7] = [
        (Self::Timers, "Timers"),
        (Self::Plan, "Plan"),
        (Self::Tray, "Tray"),
        (Self::Clipboard, "Clipboard"),
        (Self::Books, "Book"),
        (Self::Stats, "Stats"),
        (Self::Websites, "Websites"),
    ];
    fn name(self) -> &'static str {
        Self::ALL.iter().find(|p| p.0 == self).unwrap().1
    }
    fn rows(self, mut all: Rows, d: &Data) -> Rows {
        all.retain(|(_, a)| match self {
            Self::Timers => {
                matches!(a, Action::Timer(_))
                    || matches!(a,Action::Fill(t) if t=="timer " || t=="study ")
            }
            Self::Plan => {
                matches!(a, Action::Item(_))
                    || matches!(a,Action::Fill(t) if t=="todo " || t=="note ")
            }
            Self::Tray => matches!(a, Action::File(_)),
            Self::Books => matches!(a,Action::File(i) if pdf(&d.files[*i])),
            Self::Clipboard => matches!(a, Action::Clip(_) | Action::History),
            Self::Websites => {
                matches!(a,Action::Open(t) if t.starts_with("https:"))
                    || matches!(a,Action::Fill(t) if t=="search ")
            }
            Self::Stats => false,
        });

        if self == Self::Books {
            for (label, _) in &mut all {
                *label = label.trim_start_matches("Tray    ").to_owned();
            }
        }
        if all.is_empty() {
            all.push((
                match self {
                    Self::Books => "Drop a PDF on Nook to start reading",
                    Self::Tray => "Drop files on Nook to keep them here",
                    _ => "Nothing to show",
                }
                .into(),
                Action::Idle,
            ))
        }
        all.push(("Back to Nook".into(), Action::Back));
        all
    }
}
fn pdf(path: &str) -> bool {
    path.to_ascii_lowercase().ends_with(".pdf")
}

mod spotify;
use companions::Companion;
mod clipboard;
mod gfx;
use windows::Win32::{
    System::DataExchange::*,
    UI::Shell::{DragAcceptFiles, DragFinish, DragQueryFileW, HDROP},
};
mod store;
mod text;
mod ui;
mod win;
use chrono::{Local, Utc};
use gfx::{Align, Font, Surface};
use nook_core::{
    command::{self, Command},
    fmt,
    plan::{self, Kind},
    search, sum,
};

use ui::*;
use windows::{
    core::{w, Result},
    Win32::{
        Foundation::*,
        System::Com::*,
        UI::{Input::KeyboardAndMouse::*, WindowsAndMessaging::*},
    },
};

use nook_core::island::{Settings, Shape};
use nook_core::session::{submit, Data};
#[derive(Clone)]
enum Action {
    Settings,
    Pick(Shape),
    Lock,
    Center,
    Snap,
    Apps,
    Query(Companion),
    Spotify,
    Playback(spotify::Command),
    Back,
    Media(VIRTUAL_KEY),
    Page(Page),
    Idle,
    History,
    Clip(usize),
    File(usize),
    Input,
    Timer(usize),
    Item(usize),
    Open(String),
    Fill(String),
    Awake,
    Quit,
}
type Rows = Vec<(String, Action)>;

fn shortcuts(dir: &std::path::Path, rows: &mut Rows, depth: u8) {
    if depth == 0 {
        return;
    }
    if let Ok(entries) = dir.read_dir() {
        for e in entries.flatten() {
            let p = e.path();
            if p.is_dir() {
                shortcuts(&p, rows, depth - 1)
            } else if p.extension().is_some_and(|s| s.eq_ignore_ascii_case("lnk")) {
                rows.push((
                    p.file_stem().unwrap().to_string_lossy().into_owned(),
                    Action::Open(p.to_string_lossy().into_owned()),
                ));
            }
        }
    }
}
fn catalog(d: &Data, awake: bool, clips: &Option<Vec<String>>) -> Rows {
    let mut rows = vec![];
    let now = Utc::now();
    for (i, t) in d.timers.iter().enumerate() {
        let status = if let Some(end) = t.end {
            format!("Until {}", end.with_timezone(&Local).format("%H:%M:%S"))
        } else if t.paused_left.is_some() {
            format!("Paused {}", fmt::clock(t.left(now)))
        } else {
            "Finished".into()
        };
        rows.push((format!("{}    {}", t.title(), status), Action::Timer(i)));
    }
    for (i, p) in d.items.iter().enumerate() {
        let prefix = if p.is_done() {
            "✓"
        } else if p.kind == Kind::Note {
            "Note"
        } else {
            "○"
        };
        let due = p
            .remind_at
            .map(|a| a.with_timezone(&Local).format("    %a %H:%M").to_string())
            .unwrap_or_default();
        rows.push((format!("{prefix}  {}{due}", p.title), Action::Item(i)));
    }
    for (i, path) in d.files.iter().enumerate() {
        rows.push((
            format!(
                "Tray    {}",
                std::path::Path::new(path)
                    .file_name()
                    .unwrap_or_default()
                    .to_string_lossy()
            ),
            Action::File(i),
        ))
    }
    rows.push((
        if clips.is_some() {
            "Stop and clear clipboard history"
        } else {
            "Enable clipboard history for this session"
        }
        .into(),
        Action::History,
    ));
    if let Some(history) = clips {
        for (i, line) in history.iter().enumerate() {
            rows.push((
                format!(
                    "Copy    {}",
                    line.chars()
                        .take(100)
                        .collect::<String>()
                        .replace(['\n', '\r'], " ")
                ),
                Action::Clip(i),
            ))
        }
    }
    for (name, s) in [
        ("Start a timer", "timer "),
        ("Add a to-do", "todo "),
        ("Write a note", "note "),
        ("Study in rounds", "study "),
        ("Search the web", "search "),
    ] {
        rows.push((name.into(), Action::Fill(s.into())))
    }
    rows.push((
        if awake {
            "Stop keeping awake"
        } else {
            "Keep awake"
        }
        .into(),
        Action::Awake,
    ));
    for (page, title) in Page::ALL {
        rows.push((title.into(), Action::Page(page)))
    }
    for (name, key) in [
        ("Music · Play or pause", VK_MEDIA_PLAY_PAUSE),
        ("Music · Next track", VK_MEDIA_NEXT_TRACK),
        ("Music · Previous track", VK_MEDIA_PREV_TRACK),
    ] {
        rows.push((name.into(), Action::Media(key)))
    }
    for (name, url) in [
        ("Calculator", "calculator:"),
        ("Camera", "microsoft.windows.camera:"),
        ("Windows settings", "ms-settings:"),
        ("YouTube", "https://www.youtube.com"),
        ("WhatsApp", "https://web.whatsapp.com"),
        ("Inbox · Outlook", "https://outlook.live.com"),
        ("Calendar", "https://calendar.google.com"),
        ("OneDrive", "https://onedrive.live.com"),
    ] {
        rows.push((name.into(), Action::Open(url.into())));
    }
    rows.insert(
        0,
        (
            "Connected apps · Flick, ClipSync and Tandem".into(),
            Action::Apps,
        ),
    );
    rows.insert(0, ("Spotify · Now playing".into(), Action::Spotify));
    rows.insert(
        0,
        (
            "Nook settings · Shape and position".into(),
            Action::Settings,
        ),
    );
    rows.push(("Quit Nook".into(), Action::Quit));
    rows
}
fn results(d: &Data, q: &str, apps: &Rows, awake: bool, clips: &Option<Vec<String>>) -> Rows {
    let rows = catalog(d, awake, clips);
    if q.is_empty() {
        let mut home: Rows = rows
            .iter()
            .filter(|(_, a)| matches!(a, Action::Timer(_)))
            .take(2)
            .cloned()
            .collect();
        home.extend([
            ("Plan · To-dos and notes".into(), Action::Page(Page::Plan)),
            (
                "Timers · Focus and breaks".into(),
                Action::Page(Page::Timers),
            ),
            ("Spotify · Now playing".into(), Action::Spotify),
            ("Clipboard".into(), Action::Page(Page::Clipboard)),
            ("Tray · Files".into(), Action::Page(Page::Tray)),
            ("Book · Read PDFs".into(), Action::Page(Page::Books)),
            (
                "Connected apps · Flick, ClipSync and Tandem".into(),
                Action::Apps,
            ),
            (
                "Nook settings · Shape and position".into(),
                Action::Settings,
            ),
        ]);
        home.extend(rows.into_iter().filter(|(_, a)| {
            matches!(
                a,
                Action::Page(Page::Stats | Page::Websites)
                    | Action::Awake
                    | Action::Quit
                    | Action::Media(_)
            )
        }));
        return home;
    }
    let mut hits: Vec<_> = rows
        .iter()
        .chain(apps)
        .filter_map(|r| search::score(q, &r.0, &[]).map(|s| (s, r.clone())))
        .collect();
    hits.sort_by_key(|r| std::cmp::Reverse(r.0));
    if let Some(&(page, title)) = Page::ALL
        .iter()
        .find(|(_, name)| name.eq_ignore_ascii_case(q.trim()))
    {
        return vec![(title.into(), Action::Page(page))];
    }
    let direct = match q.trim().to_lowercase().as_str() {
        "spotify" => Some(("Spotify · Now playing", Action::Spotify)),
        "settings" | "nook settings" => {
            Some(("Nook settings · Shape and position", Action::Settings))
        }
        "connected apps" | "clipsync" | "tandem" => {
            Some(("Connected apps · Flick, ClipSync and Tandem", Action::Apps))
        }
        _ => None,
    };
    if let Some((title, action)) = direct {
        hits.retain(|(_, (name, _))| name != title);
        hits.insert(0, (0, (title.into(), action)));
    }
    let mut rows: Rows = hits.into_iter().map(|r| r.1).collect();
    let label = if let Some(v) = sum::answer(q) {
        format!("= {}", sum::text(v))
    } else if q.starts_with("search ") {
        "Search the web".into()
    } else {
        match command::parse(q, &[], &Local::now()) {
            Some(Command::Timer(..)) => "Start timer",
            Some(Command::Study(_)) => "Start study",
            Some(Command::Link(_)) => "Open website",
            Some(Command::Note(_)) => "Save note",
            Some(Command::Remember(_)) => "Remember note",
            _ => "Add to Plan",
        }
        .into()
    };
    let pos = if label == "Add to Plan" && !command::looks_like_a_task(q) && !q.starts_with("todo ")
    {
        rows.len()
    } else {
        0
    };
    rows.insert(pos, (label, Action::Input));
    rows
}
unsafe extern "system" fn proc(h: HWND, m: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    match m {
        WM_ACTIVATE if w.0 & 65535 == 0 => win::post(h, win::WM_APP_EVENT, 0, 0),
        // Finish the message loop before destroying the composition target.
        // Otherwise deactivation queues a redraw against an already closed window.
        WM_CLOSE | WM_DESTROY => {
            trace("Close requested");
            PostQuitMessage(0)
        }
        _ => return DefWindowProcW(h, m, w, l),
    }
    LRESULT(0)
}
fn trace(stage: &str) {
    if let Some(dir) = std::env::var_os("NOOK_SMOKE_DIR") {
        use std::io::Write;
        if let Ok(mut file) = std::fs::OpenOptions::new()
            .create(true)
            .append(true)
            .open(std::path::PathBuf::from(dir).join("shutdown.log"))
        {
            let _ = writeln!(file, "{stage}");
        }
    }
}
fn main() {
    let result = unsafe { run() };
    trace("Surface dropped");
    // Release DirectComposition on the UI thread before TLS teardown.
    gfx::reset();
    trace("Graphics released");
    if let Err(e) = result {
        trace(&e.to_string());
        win::message_box(&e.to_string(), "Nook")
    }
    trace("Returning from main");
}
fn stats() -> Rows {
    unsafe {
        use windows::Win32::System::Power::*;
        use windows::Win32::System::SystemInformation::*;
        let mut mem = MEMORYSTATUSEX {
            dwLength: std::mem::size_of::<MEMORYSTATUSEX>() as u32,
            ..Default::default()
        };
        let mut power = SYSTEM_POWER_STATUS::default();
        let mut lines = vec![];
        if GlobalMemoryStatusEx(&mut mem).is_ok() {
            lines.push(format!(
                "Memory    {}% used of {:.1} GB",
                mem.dwMemoryLoad,
                mem.ullTotalPhys as f64 / 1073741824.
            ))
        }
        if GetSystemPowerStatus(&mut power).is_ok() {
            if power.BatteryLifePercent <= 100 {
                lines.push(format!("Battery    {}%", power.BatteryLifePercent))
            }
            if power.ACLineStatus == 1 {
                lines.push("Connected to power".into())
            }
        }
        lines.into_iter().map(|l| (l, Action::Idle)).collect()
    }
}
unsafe fn run() -> Result<()> {
    use windows::Win32::System::Power::*;
    win::dpi_aware();
    CoInitializeEx(None, COINIT_APARTMENTTHREADED).ok()?;
    let class = w!("NookNativeIsland");
    if let Ok(other) = FindWindowW(class, None) {
        win::post(other, WM_HOTKEY, 1, 0);
        return Ok(());
    }
    win::register_class(class, Some(proc));
    let h = CreateWindowExW(
        WS_EX_TOOLWINDOW | WS_EX_TOPMOST | WS_EX_NOREDIRECTIONBITMAP,
        class,
        w!("Nook"),
        WS_POPUP,
        0,
        0,
        1,
        1,
        None,
        None,
        Some(win::instance()),
        None,
    )?;
    let _ = RegisterHotKey(
        Some(h),
        1,
        MOD_CONTROL | MOD_ALT | MOD_NOREPEAT,
        VK_SPACE.0.into(),
    );
    win::tray_icon(h, true);
    let Some(mut d): Option<Data> = store::load("native") else {
        win::message_box(
            "Could not read native.json. Your data was left untouched.",
            "Nook",
        );
        return Ok(());
    };
    let mut apps = vec![];
    for key in ["APPDATA", "ProgramData"] {
        if let Some(base) = std::env::var_os(key) {
            shortcuts(
                &std::path::PathBuf::from(base).join("Microsoft/Windows/Start Menu/Programs"),
                &mut apps,
                6,
            )
        }
    }
    apps.sort_by(|a, b| a.0.cmp(&b.0));
    DragAcceptFiles(h, true);
    let mut clips: Option<Vec<String>> = None;
    let mut field = text::Field::default();
    let mut selected = 0usize;
    let mut awake = false;
    let Some(mut prefs): Option<Settings> = store::load("island") else {
        win::message_box(
            "Could not read island.json. Your settings were left untouched.",
            "Nook",
        );
        return Ok(());
    };
    let mut settings = !prefs.configured;
    let mut open = settings;
    let mut connections = false;
    let mut metrics = vec![];
    let mut page = None::<Page>;
    let mut reader = None::<book::Reader>;
    let mut image = None;
    let mut places = store::load::<std::collections::HashMap<String, u32>>("bookmarks");
    let mut message = String::new();
    let mut pending = None::<std::sync::mpsc::Receiver<String>>;
    let mut player = None::<spotify::Player>;
    let mut cover = None;
    let mut drag = None::<(i32, i32, bool)>;
    let mut surface = None::<Surface>;
    let mut last = (0, 0);
    let mut undo = None;
    let mut msg = MSG::default();
    let mut high = None;
    loop {
        let now = Utc::now();
        let alert = d.fire(now);
        if alert {
            undo = None;
            win::beep();
            open = true;
            field.clear();
            selected = 0;
            store::save("native", &d)
        }
        win::kill_timer(h, 1);
        if let Some(at) = d
            .timers
            .iter()
            .filter_map(|t| t.end)
            .chain(plan::next_fire(&d.items))
            .min()
        {
            win::set_timer(
                h,
                1,
                (at - now).num_milliseconds().clamp(1, i32::MAX as i64) as u32,
            )
        }
        if !open || alert || settings || player.is_some() || connections {
            page = None;
            reader = None;
            image = None;
        }
        if alert {
            settings = false;
            page = Some(
                if d.items.iter().any(|p| {
                    p.notified == p.remind_at
                        && p.remind_at
                            .is_some_and(|t| (now - t).num_seconds().abs() < 3)
                }) {
                    Page::Plan
                } else {
                    Page::Timers
                },
            );
            selected = 0;
        }
        if let Some(r) = &mut reader {
            while let Ok(reply) = r.pages.try_recv() {
                if let Some(p) = reply {
                    if r.count != 0 && p.number != r.requested {
                        continue;
                    }
                    r.count = p.count;
                    r.requested = p.number;
                    if p.width > 0
                        && p.height > 0
                        && p.pixels.len() == p.width as usize * p.height as usize * 4
                    {
                        image = gfx::bitmap_from_bgra(p.width, p.height, &p.pixels)
                            .map(|b| (b, p.width as f32, p.height as f32));
                    }
                    r.status = format!("Page {} of {}", p.number, p.count);
                    if let Some(map) = &mut places {
                        map.insert(r.path.clone(), p.number);
                        store::save("bookmarks", map);
                    }
                    trace("PDF page ready");
                } else {
                    image = None;
                    r.status = "Couldn’t read this PDF · Esc to go back".into()
                }
            }
        }
        if !open || alert {
            player = None;
            cover = None;
        }
        if let Some(p) = &mut player {
            while let Ok(update) = p.updates.try_recv() {
                cover = gfx::cover(&update.art);
                p.track = update;
            }
        }
        if !open || alert || settings || player.is_some() {
            connections = false;
        }
        if !connections {
            pending = None;
            message.clear();
        }
        if let Some(reply) = pending.as_ref().and_then(|rx| rx.try_recv().ok()) {
            message = reply;
            pending = None;
        }
        let rows = if let Some(p) = page {
            if p == Page::Stats {
                let mut v = metrics.clone();
                v.push(("Refresh".into(), Action::Page(p)));
                v.push(("Back to Nook".into(), Action::Back));
                v
            } else {
                p.rows(catalog(&d, awake, &clips), &d)
            }
        } else if connections {
            let mut entries = vec![
                (
                    "ClipSync · Check sync status".into(),
                    Action::Query(Companion::ClipSync),
                ),
                (
                    "Tandem · Check devices".into(),
                    Action::Query(Companion::Tandem),
                ),
            ];
            for name in ["Flick", "ClipSync", "Tandem"] {
                if let Some((_, action)) = apps
                    .iter()
                    .find(|(title, _)| title.eq_ignore_ascii_case(name))
                {
                    entries.push((format!("Open {name}"), action.clone()));
                } else if name == "Flick" {
                    entries.push((
                        "Flick · Installation guide".into(),
                        Action::Open(
                            "https://github.com/SrihariPHS/Flick/tree/main/Windows".into(),
                        ),
                    ));
                }
            }
            entries.push(("Back to Nook".into(), Action::Back));
            entries
        } else if let Some(p) = &player {
            use spotify::Command::*;
            let mut buttons = if p.track.available {
                vec![
                    (
                        (if p.track.playing { "Pause" } else { "Play" }).into(),
                        Action::Playback(Toggle),
                    ),
                    ("Previous track".into(), Action::Playback(Previous)),
                    ("Next track".into(), Action::Playback(Next)),
                ]
            } else {
                vec![("Open Spotify".into(), Action::Open("spotify:".into()))]
            };
            buttons.push(("Back to Nook".into(), Action::Back));
            buttons
        } else if settings {
            let mut choices: Rows = Shape::ALL
                .iter()
                .map(|&(shape, name)| {
                    (
                        format!("{}   {name}", if shape == prefs.shape { "●" } else { "○" }),
                        Action::Pick(shape),
                    )
                })
                .collect();
            choices.push((
                if prefs.locked {
                    "Unlock position"
                } else {
                    "Lock position"
                }
                .into(),
                Action::Lock,
            ));
            choices.push(("Center on screen".into(), Action::Center));
            choices.push((
                if prefs.snap {
                    "Snap near center · On"
                } else {
                    "Snap near center · Off"
                }
                .into(),
                Action::Snap,
            ));
            choices
        } else {
            results(&d, &field.text, &apps, awake, &clips)
        };
        selected = selected.min(rows.len() - 1);
        let offset = selected.saturating_sub(6);
        let screen = win::primary_screen();
        let scale = screen.scale;
        let timed = d.timers.iter().any(|t| t.end.is_some());
        let (width, height) = if reader.is_some() {
            (
                680f32.min((screen.work.right - screen.work.left) as f32 / scale),
                860f32.min((screen.work.bottom - screen.work.top) as f32 / scale - 12.),
            )
        } else if open {
            (440., 344.)
        } else {
            prefs.shape.size(timed)
        };
        let px = ((width * scale) as u32, (height * scale) as u32);
        if px != last {
            let x =
                screen.work.left + prefs.left(screen.work.right - screen.work.left, px.0 as i32);
            let y = screen.work.top
                + if prefs.shape.attached() {
                    0
                } else {
                    (7. * scale) as i32
                };
            win::move_window(
                h,
                RECT {
                    left: x,
                    top: y,
                    right: x + px.0 as i32,
                    bottom: y + px.1 as i32,
                },
                true,
            );
            if open {
                let _ = SetForegroundWindow(h);
                let _ = SetFocus(Some(h));
            }
            if let Some(s) = surface.as_mut() {
                s.resize(px, scale)
            } else {
                surface = Some(Surface::new(h, px, scale)?)
            }
            last = px;
        }
        let drawn = surface.as_mut().unwrap().draw(|c| {
            let bounds = Rect::new(0., 0., width, height);
            if prefs.shape.attached() {
                c.hanging(bounds, 16f32.min(height / 2.), Color::black(0.98))
            } else {
                c.fill(
                    bounds,
                    if open { 20. } else { height / 2. },
                    Color::black(0.98),
                )
            }
            if !open {
                if width < 100. || height < 18. {
                    return;
                }
                let title = d
                    .timers
                    .iter()
                    .filter_map(|t| t.end)
                    .min()
                    .map(|a| a.with_timezone(&Local).format("Timer   %H:%M").to_string())
                    .unwrap_or_else(|| "Nook".into());
                c.text(
                    &title,
                    Font::text(14., 600),
                    Rect::new(0., 0., width, height),
                    Align::Center,
                    TEXT,
                );
                return;
            }
            if let Some(r) = &reader {
                if let Some((bitmap, w, h)) = &image {
                    let z = ((width - 28.) / w).min((height - 64.) / h);
                    c.bitmap(
                        bitmap,
                        Rect::new((width - w * z) / 2., 12., w * z, h * z),
                        1.,
                    );
                }
                c.text(
                    &format!("‹ Previous      {}      Next ›       Esc  Close", r.status),
                    Font::text(15., 500),
                    Rect::new(0., height - 48., width, 38.),
                    Align::Center,
                    TEXT,
                );
                return;
            }
            if let Some(p) = &player {
                let art = Rect::new(22., 20., 84., 84.);
                if let Some(bitmap) = &cover {
                    c.bitmap(bitmap, art, 1.)
                } else {
                    c.fill(art, 12., WELL);
                    c.icon('\u{e8d6}', 32., art, DIM)
                }
                c.text(
                    "Spotify",
                    Font::text(13., 500),
                    Rect::new(122., 19., 288., 21.),
                    Align::Start,
                    DIM,
                );
                c.text(
                    &p.track.title,
                    Font::text(19., 600),
                    Rect::new(122., 40., 288., 31.),
                    Align::Start,
                    TEXT,
                );
                c.text(
                    &p.track.artist,
                    Font::text(14., 400),
                    Rect::new(122., 71., 288., 28.),
                    Align::Start,
                    DIM,
                );
            } else {
                c.fill(Rect::new(14., 12., 412., 44.), 12., WELL);
                let line = if let Some(p) = page {
                    format!("{}    ·    Type to search Nook", p.name())
                } else if connections {
                    if message.is_empty() {
                        "Connected apps".into()
                    } else {
                        message.clone()
                    }
                } else if settings {
                    if prefs.configured {
                        "Choose a shape · Enter to apply"
                    } else {
                        "Welcome to Nook · Choose a shape"
                    }
                    .into()
                } else if field.is_empty() {
                    "Type an app, 25m tea, a task or a sum".into()
                } else {
                    let mut visible = field.shown();
                    let at = visible
                        .char_indices()
                        .nth(field.caret)
                        .map_or(visible.len(), |p| p.0);
                    visible.insert(at, '│');
                    visible
                };
                c.text(
                    &line,
                    Font::text(17., 500),
                    Rect::new(26., 12., 388., 44.),
                    Align::Start,
                    if field.is_empty() { DIM } else { TEXT },
                );
            }
            for (i, (name, _)) in rows.iter().enumerate().skip(offset).take(7) {
                let y = (if player.is_some() { 128. } else { 64. }) + (i - offset) as f32 * 35.;
                if i == selected {
                    c.fill(Rect::new(14., y, 412., 34.), 9., LIT)
                }
                if let Action::Pick(shape) = rows[i].1 {
                    let (w, h) = shape.size(false);
                    let preview = Rect::new(358. - w / 4., y + 17. - h / 4., w / 2., h / 2.);
                    if shape.attached() {
                        c.hanging(preview, h / 4., DIM)
                    } else {
                        c.fill(preview, h / 4., DIM)
                    }
                }
                c.text(
                    name,
                    Font::text(15., 500),
                    Rect::new(26., y, 388., 34.),
                    Align::Start,
                    TEXT,
                );
            }
            c.text(
                if settings {
                    "Drag to move · ↓ for more · Ctrl+Alt+Space opens Nook"
                } else {
                    "↑ ↓  Choose      Enter  Select      Esc  Back      Ctrl+Z  Undo"
                },
                Font::text(12., 400),
                Rect::new(15., 312., 410., 25.),
                Align::Center,
                DIM,
            );
        });
        if !drawn {
            return Err(windows::core::Error::new(
                E_FAIL,
                "Nook could not draw the island",
            ));
        }
        let mut activate = false;
        let mut remove = false;
        loop {
            if GetMessageW(&mut msg, None, 0, 0).0 <= 0 {
                trace("Removing tray icon");
                win::tray_icon(h, false);
                trace("Tray removed");
                return Ok(());
            }
            match msg.message {
                book::UPDATED | spotify::UPDATED | companions::UPDATED => {}
                WM_HOTKEY => {
                    settings = false;
                    open = !open
                }
                WM_DISPLAYCHANGE | WM_DPICHANGED => {
                    last = (0, 0);
                }
                win::WM_APP_EVENT => open = false,
                win::WM_APP_TRAY if msg.lParam.0 as u32 == WM_LBUTTONUP => open = true,
                WM_TIMER => {}
                WM_DROPFILES => {
                    let drop = HDROP(msg.wParam.0 as _);
                    for i in 0..DragQueryFileW(drop, u32::MAX, None) {
                        let mut buf = vec![0; DragQueryFileW(drop, i, None) as usize + 1];
                        if DragQueryFileW(drop, i, Some(&mut buf)) > 0 {
                            let path = win::from_wide(&buf);
                            d.files.retain(|p| *p != path);
                            d.files.insert(0, path);
                        }
                    }
                    DragFinish(drop);
                    store::save("native", &d);
                    open = true;
                    undo = None;
                    settings = false;
                    player = None;
                    cover = None;
                    connections = false;
                    reader = None;
                    image = None;
                    page = Some(Page::Tray);
                    field.clear();
                    selected = 0;
                }
                WM_CLIPBOARDUPDATE => {
                    if let Some(history) = clips.as_mut() {
                        if let Some(s) = clipboard::read(h, true).filter(|s| !s.is_empty()) {
                            history.retain(|line| line != &s);
                            history.insert(0, s);
                            history.truncate(20)
                        }
                    }
                    if !open {
                        continue;
                    }
                }
                WM_MOUSEWHEEL if reader.is_some() => {
                    reader
                        .as_mut()
                        .unwrap()
                        .turn(if (msg.wParam.0 >> 16) as i16 > 0 {
                            -1
                        } else {
                            1
                        })
                }
                WM_MOUSEWHEEL if open => {
                    if (msg.wParam.0 >> 16) as i16 > 0 {
                        selected = selected.saturating_sub(1)
                    } else {
                        selected += 1
                    }
                }
                WM_RBUTTONUP => {
                    open = true;
                    settings = true;
                    player = None;
                    cover = None;
                    selected = 0;
                    field.clear();
                }
                WM_LBUTTONDOWN if !open && !prefs.locked => {
                    let _ = SetCapture(h);
                    drag = Some((
                        win::cursor().x,
                        prefs.left(screen.work.right - screen.work.left, px.0 as i32),
                        false,
                    ));
                    continue;
                }
                WM_MOUSEMOVE if drag.is_some() => {
                    let (start, left, moved) = drag.unwrap();
                    let dx = win::cursor().x - start;
                    if moved || dx.abs() > 4 {
                        let travel = (screen.work.right - screen.work.left - px.0 as i32).max(1);
                        let mut x = (left + dx).clamp(0, travel);
                        if prefs.snap && (x - travel / 2).abs() < (16. * scale) as i32 {
                            x = travel / 2
                        }
                        prefs.position = 2. * x as f32 / travel as f32 - 1.;
                        drag = Some((start, left, true));
                        let _ = SetWindowPos(
                            h,
                            None,
                            screen.work.left + x,
                            screen.work.top
                                + if prefs.shape.attached() {
                                    0
                                } else {
                                    (7. * scale) as i32
                                },
                            0,
                            0,
                            SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOZORDER,
                        );
                    }
                    continue;
                }
                WM_LBUTTONUP if reader.is_some() => {
                    let x = (msg.lParam.0 & 65535) as f32 / scale;
                    if x > width - 110.
                        && ((msg.lParam.0 >> 16) & 65535) as f32 / scale > height - 50.
                    {
                        reader = None;
                        image = None;
                    } else {
                        reader
                            .as_mut()
                            .unwrap()
                            .turn(if x < width / 2. { -1 } else { 1 })
                    }
                }
                WM_LBUTTONUP => {
                    if let Some((_, _, moved)) = drag.take() {
                        let _ = ReleaseCapture();
                        if moved {
                            store::save("island", &prefs);
                            continue;
                        }
                    }
                    if !open {
                        open = true
                    } else {
                        let y = ((msg.lParam.0 >> 16) & 65535) as f32 / scale;
                        let top = if player.is_some() { 128. } else { 64. };
                        if (top..309.0).contains(&y) {
                            let i = offset + ((y - top) / 35.) as usize;
                            if i < rows.len() {
                                selected = i;
                                activate = true
                            }
                        }
                    }
                }
                WM_KEYDOWN if reader.is_some() => match VIRTUAL_KEY(msg.wParam.0 as u16) {
                    VK_ESCAPE => {
                        reader = None;
                        image = None;
                    }
                    VK_LEFT | VK_UP | VK_PRIOR => reader.as_mut().unwrap().turn(-1),
                    VK_RIGHT | VK_DOWN | VK_NEXT | VK_SPACE => reader.as_mut().unwrap().turn(1),
                    _ => continue,
                },
                WM_KEYDOWN if open => match VIRTUAL_KEY(msg.wParam.0 as u16) {
                    VK_ESCAPE if page.is_some() => {
                        page = None;
                        selected = 0;
                    }
                    VK_ESCAPE if connections => {
                        connections = false;
                        selected = 0
                    }
                    VK_ESCAPE if player.is_some() => {
                        player = None;
                        cover = None;
                        selected = 0
                    }
                    VK_ESCAPE if settings => {
                        settings = false;
                        selected = 0
                    }
                    VK_ESCAPE => {
                        if field.is_empty() {
                            open = false
                        } else {
                            field.clear();
                            selected = 0
                        }
                    }
                    VK_LEFT => field.left(
                        GetKeyState(VK_CONTROL.0.into()) < 0,
                        GetKeyState(VK_SHIFT.0.into()) < 0,
                    ),
                    VK_RIGHT => field.right(
                        GetKeyState(VK_CONTROL.0.into()) < 0,
                        GetKeyState(VK_SHIFT.0.into()) < 0,
                    ),
                    VK_HOME => field.home(GetKeyState(VK_SHIFT.0.into()) < 0),
                    VK_END => field.end(GetKeyState(VK_SHIFT.0.into()) < 0),
                    VK_DELETE if !field.is_empty() => {
                        field.delete(GetKeyState(VK_CONTROL.0.into()) < 0)
                    }
                    VK_UP => selected = selected.saturating_sub(1),
                    VK_DOWN => selected += 1,
                    VK_RETURN => activate = true,
                    VK_DELETE if field.is_empty() && !settings => remove = true,
                    VK_V if GetKeyState(VK_CONTROL.0.into()) < 0 => {
                        settings = false;
                        connections = false;
                        player = None;
                        cover = None;
                        page = None;
                        if let Some(s) = clipboard::read(h, false) {
                            field.insert(&s.replace(['\r', '\n'], " "));
                            selected = 0
                        }
                    }
                    VK_A if GetKeyState(VK_CONTROL.0.into()) < 0 => field.select_all(),
                    VK_C if GetKeyState(VK_CONTROL.0.into()) < 0 => {
                        let _ = clipboard::copy(
                            h,
                            if field.selected().is_empty() {
                                &field.text
                            } else {
                                field.selected()
                            },
                        );
                    }
                    VK_BACK => {
                        field.backspace(false);
                        selected = 0
                    }
                    VK_Z if GetKeyState(VK_CONTROL.0.into()) < 0 => {
                        if field.is_empty() {
                            if let Some(old) = undo.take() {
                                d = old;
                                store::save("native", &d)
                            }
                        } else {
                            field.undo();
                        }
                    }
                    _ => {
                        let _ = TranslateMessage(&msg);
                        continue;
                    }
                },
                WM_CHAR if open && msg.wParam.0 >= 32 => {
                    let unit = msg.wParam.0 as u16;
                    if (0xd800..=0xdbff).contains(&unit) {
                        high = Some(unit);
                        continue;
                    }
                    let s = String::from_utf16_lossy(
                        &high.take().into_iter().chain([unit]).collect::<Vec<_>>(),
                    );
                    connections = false;
                    player = None;
                    cover = None;
                    settings = false;
                    page = None;
                    field.insert(&s);
                    selected = 0
                }
                _ => {
                    let _ = TranslateMessage(&msg);
                    DispatchMessageW(&msg);
                    continue;
                }
            }
            break;
        }
        if !activate && !remove {
            continue;
        }
        let mut next = String::new();
        match &rows[selected].1 {
            Action::Timer(i) if remove => {
                undo = Some(Data {
                    files: d.files.clone(),
                    items: d.items.clone(),
                    timers: d.timers.clone(),
                });
                d.timers.remove(*i);
            }
            Action::Item(i) if remove => {
                undo = Some(Data {
                    files: d.files.clone(),
                    items: d.items.clone(),
                    timers: d.timers.clone(),
                });
                d.items.remove(*i);
            }
            Action::File(i) if remove => {
                undo = Some(Data {
                    files: d.files.clone(),
                    items: d.items.clone(),
                    timers: d.timers.clone(),
                });
                d.files.remove(*i);
            }
            _ if remove => continue,
            Action::Apps => connections = true,
            Action::Query(app) => {
                if pending.is_none() {
                    pending = Some(app.query(h));
                    message = "Checking…".into()
                }
                continue;
            }
            Action::Snap => {
                prefs.snap = !prefs.snap;
                store::save("island", &prefs);
                continue;
            }
            Action::Spotify => player = Some(spotify::Player::start(h)),
            Action::Playback(cmd) => {
                if let Some(p) = &player {
                    let _ = p.commands.send(*cmd);
                }
                continue;
            }
            Action::Back => {
                page = None;
                settings = false;
                connections = false;
                player = None;
                cover = None;
            }
            Action::Settings => settings = true,
            Action::Pick(shape) => {
                prefs.shape = *shape;
                prefs.configured = true;
                store::save("island", &prefs);
                settings = false;
                open = false;
            }
            Action::Lock => {
                prefs.locked = !prefs.locked;
                store::save("island", &prefs);
            }
            Action::Center => {
                prefs.position = 0.;
                last = (0, 0);
                store::save("island", &prefs);
            }
            Action::File(i) if pdf(&d.files[*i]) => {
                let path = d.files[*i].clone();
                let n = places
                    .as_ref()
                    .and_then(|m| m.get(&path))
                    .copied()
                    .unwrap_or(1);
                reader = Some(book::Reader::open(h, path, n));
                continue;
            }
            Action::File(i) => {
                if win::open(&d.files[*i]) {
                    open = false
                } else {
                    win::beep()
                }
            }
            Action::Media(k) => {
                keybd_event(k.0 as u8, 0, KEYEVENTF_EXTENDEDKEY, 0);
                keybd_event(k.0 as u8, 0, KEYEVENTF_EXTENDEDKEY | KEYEVENTF_KEYUP, 0);
                next = "music".into()
            }
            Action::Page(p) => {
                trace(p.name());
                page = Some(*p);
                if *p == Page::Stats {
                    metrics = stats();
                }
            }
            Action::Idle => continue,
            Action::History => {
                if clips.is_some() {
                    RemoveClipboardFormatListener(h)?;
                    clips = None
                } else {
                    AddClipboardFormatListener(h)?;
                    clips = Some(vec![])
                }
            }
            Action::Clip(i) => {
                if let Some(s) = clips.as_ref().and_then(|v| v.get(*i)) {
                    if clipboard::copy(h, s).is_ok() {
                        open = false
                    } else {
                        win::beep()
                    }
                }
            }

            Action::Timer(i) => {
                let t = &mut d.timers[*i];
                let now = Utc::now();
                if t.end.is_some() {
                    t.pause(now)
                } else if t.paused_left.is_some() {
                    t.resume(now)
                } else {
                    t.restart(now)
                }
            }
            Action::Item(i) => {
                let p = &mut d.items[*i];
                if p.kind == Kind::Todo {
                    p.toggle_done(Utc::now())
                } else if p.remember.is_some() {
                    p.revised(Local::now())
                } else {
                    page = None;
                    next = p.title.clone()
                }
            }
            Action::Input => next = submit(&field.text, &mut d, win::open).unwrap_or_default(),
            Action::Open(s) => {
                if win::open(s) {
                    open = false
                } else {
                    win::beep()
                }
            }
            Action::Fill(s) => {
                page = None;
                next = s.clone()
            }
            Action::Awake => {
                if SetThreadExecutionState(if awake {
                    ES_CONTINUOUS
                } else {
                    ES_CONTINUOUS | ES_SYSTEM_REQUIRED
                })
                .0 != 0
                {
                    awake = !awake
                }
            }
            Action::Quit => {
                trace("Removing tray icon");
                win::tray_icon(h, false);
                trace("Tray removed");
                return Ok(());
            }
        }
        if !remove {
            undo = None
        }
        field.set(&next);
        selected = 0;
        store::save("native", &d);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn sections_keep_original_indices() {
        let mut d = Data::default();
        d.files = vec!["a.txt".into(), "b.PDF".into()];
        submit("25m tea", &mut d, |_| false);
        submit("note read", &mut d, |_| false);
        let section = |p: Page| p.rows(catalog(&d, false, &None), &d);
        assert!(matches!(section(Page::Books)[0].1, Action::File(1)));
        assert!(matches!(section(Page::Timers)[0].1, Action::Timer(0)));
        assert!(matches!(section(Page::Plan)[0].1, Action::Item(0)));
        for (page, name) in Page::ALL {
            assert!(
                matches!(results(&d,name,&vec![],false,&None)[0].1,Action::Page(found) if found==page)
            );
        }
    }
    #[test]
    fn nook_pages_precede_installed_apps() {
        let apps = vec![("Spotify".into(), Action::Open("Spotify.lnk".into()))];
        let find = |q| {
            results(&Data::default(), q, &apps, false, &None)
                .remove(0)
                .1
        };
        assert!(matches!(find("spotify"), Action::Spotify));
        assert!(matches!(find("settings"), Action::Settings));
        assert!(matches!(find("tandem"), Action::Apps));
        assert!(matches!(find("note spotify"), Action::Input));
    }
}
