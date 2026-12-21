#![windows_subsystem = "windows"]
mod board;
mod book;
mod cli;
mod companions;
mod flick;
mod mirror;
mod pages;
mod web;
#[derive(Clone, Copy, PartialEq)]
enum Page {
    Timers,
    Plan,
    Tray,
    Clipboard,
    Books,
    Stats,
    Mirror,
    Videos,
    Inbox,
    Websites,
}
impl Page {
    const ALL: [(Self, &'static str); 10] = [
        (Self::Timers, "Timers"),
        (Self::Plan, "Plan"),
        (Self::Tray, "Tray"),
        (Self::Clipboard, "Clipboard"),
        (Self::Books, "Book"),
        (Self::Stats, "Stats"),
        (Self::Mirror, "Mirror"),
        (Self::Inbox, "Inbox"),
        (Self::Videos, "Videos"),
        (Self::Websites, "Websites"),
    ];
    fn name(self) -> &'static str {
        Self::ALL.iter().find(|p| p.0 == self).unwrap().1
    }
    fn rows(self, mut all: Rows, d: &Data) -> Rows {
        all.retain(|(_, a)| match self {
            Self::Timers => {
                matches!(a, Action::Timer(_))
                    || matches!(a,Action::Fill(t) if t=="timer " || t=="study " || t=="every " || t=="daily ")
            }
            Self::Plan => {
                matches!(a, Action::Item(_))
                    || matches!(a,Action::Fill(t) if t=="todo " || t=="note ")
            }
            Self::Tray => matches!(a, Action::File(_)),
            Self::Books => matches!(a,Action::File(i) if pdf(&d.files[*i])),
            Self::Clipboard => matches!(a, Action::Clip(_) | Action::History),
            Self::Inbox=>matches!(a,Action::Open(t) if t.contains("outlook.live.com")||t.contains("whatsapp.com")||t.contains("mail.google.com")),
 Self::Videos=>matches!(a,Action::Open(t) if t.contains("youtube.com")||t.contains("vimeo.com")),
 Self::Websites => {
                matches!(a,Action::Open(t) if t.starts_with("https:"))
                    || matches!(a,Action::Fill(t) if t=="search ")
            }
            Self::Stats|Self::Mirror => false,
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

mod shared;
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
        System::WinRT::*,
        UI::{Input::KeyboardAndMouse::*, WindowsAndMessaging::*},
    },
};

use nook_core::island::{Motion, Settings, Shape};
use nook_core::session::{submit, Data};
#[derive(Clone)]
enum Action {
    Settings,
    Pick(Shape),
    Lock,
    ToggleHover,
    Tour(usize),
    Center,
    Snap,
    Movement,
    StartCamera,
    FollowPointer,
    Shift(f32),
    Vertical(f32),
    Apps,
    Flick,
    FlickDo(&'static str),
    Query(Companion),
    ConfirmSync(companions::Sync, bool),
    Spotify,
    Playback(spotify::Command),
    Back,
    Media(VIRTUAL_KEY),
    Page(Page),
    Idle,
    History,
    Clip(usize),
    File(usize),
    PickShare,
    Browse(bool),
    PreviewClip(usize),
    Minutes(u32),
    TimerMode(usize),
    StartMinutes(u32),
    Extend(usize),
    Dismiss(usize),
    UseClipFolder(String),
    DisconnectShare,
    Input,
    Timer(usize),
    Item(usize),
    SaveEdit,
    CancelEdit,
    Open(String),
    Fill(String),
    Awake,
    AwakeFor(u32),
    Quit,
}
impl Action {
    fn home_id(&self) -> Option<&'static str> {
        Some(match self {
            Self::Page(p) => p.name(),
            Self::Apps => "Apps",
            Self::Settings => "Settings",
            Self::Spotify => "Spotify",
            Self::Awake => "Awake",
            _ => return None,
        })
    }
    fn icon(&self) -> Option<char> {
        use glyph::*;
        Some(match self {
            Self::Settings => SETTINGS,
            Self::Apps => APPS,
            Self::Flick => MIC,
            Self::Spotify | Self::Media(_) => MUSIC,
            Self::Page(Page::Plan) => LIST,
            Self::Page(Page::Timers) => TIMER,
            Self::Page(Page::Books) => FILE,
            Self::Page(Page::Tray) => FOLDER,
            Self::Page(Page::Stats) => STATS,
            Self::Page(Page::Clipboard) => CLIPBOARD,
            Self::Page(Page::Websites) => GLOBE,
            Self::Page(Page::Mirror) => '\u{e722}',
            Self::Page(Page::Videos) => PLAY,
            Self::Page(Page::Inbox) => QUOTE,
            Self::Back => BACK,
            Self::Awake | Self::AwakeFor(_) => MOON,
            Self::Quit => POWER,
            Self::Playback(spotify::Command::Next) => NEXT,
            Self::Playback(spotify::Command::Previous) => PREV,
            Self::Fill(_) => ADD,
            Self::Clip(_) => COPY,
            Self::File(_) => FILE,
            Self::Open(_) => LINK,
            _ => return None,
        })
    }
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
            format!(
                "{} left · {}",
                fmt::clock(t.left(now)),
                end.with_timezone(&Local).format("%H:%M")
            )
        } else if t.paused_left.is_some() {
            format!("Paused {}", fmt::clock(t.left(now)))
        } else {
            "Finished".into()
        };
        rows.push((
            format!(
                "{}{}    {}",
                if t.repeats() { "↻  " } else { "" },
                t.title(),
                status
            ),
            Action::Timer(i),
        ));
    }
    let mut items: Vec<_> = d.items.iter().enumerate().collect();
    items.sort_by_key(|(_, p)| !p.pinned);
    for (i, p) in items {
        let badge = if p.pinned {
            "Pinned · "
        } else if p.remember.is_some() {
            "Review · "
        } else {
            ""
        };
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
        rows.push((
            format!("{badge}{prefix}  {}{due}", p.title),
            Action::Item(i),
        ));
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
        ("Repeat at an interval", "every "),
        ("Set a daily time", "daily "),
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
        ("Vimeo", "https://vimeo.com"),
        ("Gmail", "https://mail.google.com"),
        ("Instagram", "https://www.instagram.com"),
        ("Pinterest", "https://www.pinterest.com"),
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
                Action::Page(
                    Page::Stats | Page::Websites | Page::Inbox | Page::Videos | Page::Mirror
                ) | Action::Awake
                    | Action::Quit
                    | Action::Media(_)
            )
        }));
        return home;
    }
    if let Some(nook_core::time::TimeInput::Duration(t)) = q
        .trim()
        .to_lowercase()
        .strip_prefix("awake ")
        .and_then(nook_core::time::TimeInput::parse)
    {
        return vec![(
            format!("Keep awake for {}", fmt::clock(t)),
            Action::AwakeFor(t.ceil() as u32),
        )];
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
        "flick" => Some(("Flick · Use inside Nook", Action::Flick)),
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
            Some(Command::Repeat(..)) => "Start repeating timer",
            Some(Command::Daily(..)) => "Start daily timer",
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
        WM_COPYDATA => return cli::accept(h, l),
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
    cli::start();
    let initialized = unsafe { RoInitialize(RO_INIT_SINGLETHREADED) };
    let com = initialized.is_ok();
    let result = initialized.and_then(|_| unsafe { run() });
    trace("Surface dropped");
    // Release DirectComposition on the UI thread before TLS teardown.
    gfx::reset();
    trace("Graphics released");
    if com {
        unsafe { RoUninitialize() };
        trace("COM released");
    }
    if let Err(e) = result {
        trace(&e.to_string());
        win::message_box(&e.to_string(), "Nook")
    }
    trace("Returning from main");
}
#[derive(Default)]
struct CpuSample(Option<(u64, u64)>);
impl CpuSample {
    fn next(&mut self) -> Option<u64> {
        let (mut idle, mut kernel, mut user) = (
            FILETIME::default(),
            FILETIME::default(),
            FILETIME::default(),
        );
        unsafe {
            windows::Win32::System::Threading::GetSystemTimes(
                Some(&mut idle),
                Some(&mut kernel),
                Some(&mut user),
            )
            .ok()?;
        }
        let ticks = |t: FILETIME| (u64::from(t.dwHighDateTime) << 32) | u64::from(t.dwLowDateTime);
        self.usage(ticks(idle), ticks(kernel) + ticks(user))
    }
    fn usage(&mut self, idle: u64, total: u64) -> Option<u64> {
        let (old_idle, old_total) = self.0.replace((idle, total))?;
        let elapsed = total.checked_sub(old_total)?;
        let active = elapsed.checked_sub(idle.checked_sub(old_idle)?)?;
        (active * 100).checked_div(elapsed)
    }
}
#[test]
fn cpu_requires_two_distinct_samples() {
    let mut sample = CpuSample::default();
    assert_eq!(sample.usage(100, 200), None);
    assert_eq!(sample.usage(175, 300), Some(25));
    assert_eq!(sample.usage(175, 300), None);
}
fn draw_player(
    c: &mut gfx::Canvas,
    p: &spotify::Player,
    cover: Option<&windows::Win32::Graphics::Direct2D::ID2D1Bitmap1>,
    rows: &Rows,
    selected: usize,
) {
    let t = &p.track;
    let art = Rect::new(66., 22., 90., 90.);
    if let Some(bitmap) = cover {
        c.bitmap(bitmap, art, 1.)
    } else {
        c.fill(art, 14., WELL);
        c.icon(glyph::MUSIC, 32., art, DIM)
    }
    c.text(
        "Spotify",
        Font::text(14., 600),
        Rect::new(174., 22., 248., 22.),
        Align::Start,
        DIM,
    );
    c.text(
        &t.title,
        Font::text(18., 600),
        Rect::new(174., 44., 248., 30.),
        Align::Start,
        TEXT,
    );
    c.para(
        &t.artist,
        Font::text(14., 400),
        Rect::new(174., 76., 242., 38.),
        DIM,
    );
    if let Some((start, end, stamp)) = t.timeline {
        let now = if t.playing {
            start
                .saturating_add((stamp.elapsed().as_secs_f64() * 1e7) as i64)
                .min(end)
        } else {
            start
        };
        let fraction = now as f32 / end as f32;
        c.fill(Rect::new(26., 137., 388., 4.), 2., LIT);
        c.fill(Rect::new(26., 137., 388. * fraction, 4.), 2., TEXT);
        for (time, align) in [(now, Align::Start), (end, Align::End)] {
            let seconds = time / 10000000;
            c.text(
                &format!("{}:{:02}", seconds / 60, seconds % 60),
                Font::text(12., 500),
                Rect::new(26., 145., 388., 20.),
                align,
                DIM,
            );
        }
    }
    for (index, (title, action)) in rows.iter().enumerate() {
        let b = spotify::button(index, t.available);
        if index == 0 {
            c.fill(b, b.h / 2., if selected == 0 { TEXT } else { DIM });
        } else if selected == index {
            c.fill(b, b.h / 2., LIT);
        }
        let color = if index == 0 { Color::black(1.) } else { TEXT };
        match action {
            Action::Open(_) => c.text(title, Font::text(16., 600), b, Align::Center, color),
            Action::Playback(spotify::Command::Toggle) => c.icon(
                if t.playing { glyph::PAUSE } else { glyph::PLAY },
                24.,
                b,
                color,
            ),
            _ => {
                if let Some(icon) = action.icon() {
                    c.icon(icon, 19., b, color)
                }
            }
        }
    }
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
        let mut free = 0;
        let mut total = 0;
        let dir = win::wide(&store::dir().to_string_lossy());
        if windows::Win32::Storage::FileSystem::GetDiskFreeSpaceExW(
            windows::core::PCWSTR(dir.as_ptr()),
            Some(&mut free),
            Some(&mut total),
            None,
        )
        .is_ok()
        {
            lines.push(format!(
                "Disk    {:.1} GB available of {:.1} GB",
                free as f64 / 1073741824.,
                total as f64 / 1073741824.
            ));
        }
        if let Ok(n) = std::thread::available_parallelism() {
            lines.push(format!("CPU    {n} logical processors"))
        }
        let mins = GetTickCount64() / 60000;
        lines.push(format!("Uptime    {}h {}m", mins / 60, mins % 60));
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
fn move_to(h: HWND, prefs: &Settings, position: &mut Spring, frame: &mut std::time::Instant) {
    position.response = if prefs.movement == Motion::Quick {
        0.16
    } else {
        0.32
    };
    if prefs.movement == Motion::Instant || !win::animations_on() {
        position.jump(prefs.position)
    } else {
        position.to(prefs.position)
    }
    *frame = std::time::Instant::now();
    win::set_timer(h, 2, 15);
}
unsafe fn run() -> Result<()> {
    use windows::Win32::System::Power::*;
    win::dpi_aware();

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
    let mut frosted = false;
    win::tray_icon(h, true);
    struct IslandWindow(HWND);
    impl Drop for IslandWindow {
        fn drop(&mut self) {
            unsafe {
                let _ = DestroyWindow(self.0);
            }
        }
    }
    let _window = IslandWindow(h);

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
    let mut edit = None::<usize>;
    let mut pinned = false;
    let mut minutes = 60u32;
    let mut mode = 0usize;
    let mut counts = store::load::<pages::Pages>("page-counts");
    let mut selected = 0usize;
    let mut awake = false;
    let mut until = None::<chrono::DateTime<Utc>>;
    let Some(mut prefs): Option<Settings> = store::load("island") else {
        win::message_box(
            "Could not read island.json. Your settings were left untouched.",
            "Nook",
        );
        return Ok(());
    };
    let mut settings = !prefs.configured;
    let mut tour = (!prefs.configured).then_some(0usize);
    let mut open = settings;
    let mut hovered = false;
    let mut block_hover = false;
    let mut previously_open = false;
    const MOUSE_HOVER: u32 = 0x02A1;
    const MOUSE_LEAVE: u32 = 0x02A3;
    let mut flick = None::<flick::Link>;
    let mut connections = false;
    let mut metrics = vec![];
    let mut cpu = CpuSample::default();
    let mut page = None::<Page>;
    let mut reader = None::<book::Reader>;
    let mut image = None;
    let mut view = book::View::default();
    let mut photo = None::<mirror::Frame>;
    let mut photo_label = "Save photo";
    let mut camera = None::<mirror::Mirror>;
    let mut preview = None;
    let mut failed = false;
    let mut places = store::load::<std::collections::HashMap<String, u32>>("bookmarks");
    let mut message = String::new();
    let mut details = Rows::new();
    let mut pending = None::<std::sync::mpsc::Receiver<companions::Status>>;
    let mut player = None::<spotify::Player>;
    let mut cover = None;
    let mut display = win::primary_screen();
    let mut position = Spring::new(prefs.position, 0.30, 1.);
    let mut frame = std::time::Instant::now();
    let mut drag = None::<(POINT, i32, i32, bool)>;
    let mut surface = None::<Surface>;
    let mut last = (0, 0);
    let mut undo = None;
    let mut msg = MSG::default();
    let mut high = None;
    let mut snapshot = None;
    loop {
        let now = Utc::now();
        if until.is_some_and(|end| end <= now) {
            if SetThreadExecutionState(ES_CONTINUOUS).0 != 0 {
                awake = false;
                until = None;
            } else {
                until = Some(now + chrono::Duration::minutes(1));
            }
        }
        let due = d.items.iter().position(|p| p.pending() && p.is_due(now));
        let ringing = d
            .timers
            .iter()
            .position(|t| t.end.is_some_and(|a| a <= now));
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
            .chain(until)
            .min()
        {
            win::set_timer(
                h,
                1,
                (at - now).num_milliseconds().clamp(1, i32::MAX as i64) as u32,
            )
        }
        if !open || alert || settings || player.is_some() || connections || page.is_some() {
            if flick.take().is_some() {
                field = text::Field::default();
                selected = 0;
            }
        }
        if !open || alert || settings || player.is_some() || connections {
            page = None;
            reader = None;
            image = None;
        }
        if alert {
            settings = false;
            page = Some(if due.is_some() {
                Page::Plan
            } else {
                Page::Timers
            });
            selected = due.or(ringing).unwrap_or(0);
        }
        if !open {
            if previously_open {
                block_hover = win::contains_pointer(h);
                win::track_island(h, false);
            }
            hovered = false;
            pinned = false
        }
        if (!open || alert || settings || page.is_some()) && edit.take().is_some() {
            field = text::Field::default();
        }
        if page != Some(Page::Mirror) {
            camera = None;
            preview = None;
            photo = None;
            photo_label = "Save photo";
            failed = false;
        } else if let Some(m) = &camera {
            if let Ok(frame) = m.frames.try_recv() {
                photo = frame;
                preview = photo.as_ref().and_then(|f| {
                    gfx::bitmap_from_bgra(f.width, f.height, &f.pixels)
                        .map(|b| (b, f.width as f32, f.height as f32))
                });
                if preview.is_none() {
                    failed = true;
                    camera = None;
                }
            }
        }
        if let Some(r) = &mut reader {
            while let Ok(reply) = r.pages.try_recv() {
                if let Some(p) = reply {
                    if r.count != 0 && p.number != r.requested {
                        continue;
                    }
                    view = book::View::default();
                    r.count = p.count;
                    if let Some(map) = &mut counts {
                        if map.get(&r.path) != Some(&p.count) {
                            map.insert(r.path.clone(), p.count);
                            store::save("page-counts", map);
                        }
                    }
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
                    if image.is_some() {
                        trace("PDF page ready");
                    } else {
                        r.status = "Couldn’t draw this page".into();
                    }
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
                trace("Spotify");
            }
        }
        if !open || alert || settings || player.is_some() {
            connections = false;
        }
        if !connections {
            pending = None;
            message.clear();
            details.clear();
        }
        if let Some(reply) = pending.as_ref().and_then(|rx| rx.try_recv().ok()) {
            message = reply.title;
            details = reply.rows;
            selected = 0;
            pending = None;
        }
        if page != Some(Page::Stats) && cpu.0.is_some() {
            win::kill_timer(h, 4);
            cpu = CpuSample::default();
        }
        if !settings {
            tour = None;
        }
        let mut rows = if edit.is_some() {
            vec![
                ("Save changes".into(), Action::SaveEdit),
                ("Cancel".into(), Action::CancelEdit),
            ]
        } else if let Some(link) = &mut flick {
            link.update();
            link.rows()
        } else if let Some(p) = page {
            if p == Page::Mirror {
                if camera.is_some() {
                    vec![("Stop camera and return".into(), Action::Back)]
                } else {
                    vec![
                        (
                            (if failed {
                                "Camera unavailable · Retry"
                            } else {
                                "Start camera · Video only"
                            })
                            .into(),
                            Action::StartCamera,
                        ),
                        (
                            "Camera privacy settings".into(),
                            Action::Open("ms-settings:privacy-webcam".into()),
                        ),
                        ("Back to Nook".into(), Action::Back),
                    ]
                }
            } else if p == Page::Tray {
                let mut v = p.rows(catalog(&d, awake, &clips), &d);
                if let Some(dir) = &prefs.shared_folder {
                    v.insert(0, ("Open shared folder".into(), Action::Open(dir.clone())));
                    v.insert(1, ("Change shared folder…".into(), Action::PickShare));
                    v.insert(2, ("Disconnect folder".into(), Action::DisconnectShare));
                } else {
                    v.insert(0, ("Choose a shared folder…".into(), Action::PickShare));
                }
                v
            } else if p == Page::Stats {
                let mut v = metrics.clone();
                v.push(("Refresh".into(), Action::Page(p)));
                v.push(("Back to Nook".into(), Action::Back));
                v
            } else {
                p.rows(catalog(&d, awake, &clips), &d)
            }
        } else if connections {
            let mut entries = vec![
                ("Flick · Use inside Nook".into(), Action::Flick),
                (
                    "ClipSync · Check sync status".into(),
                    Action::Query(Companion::ClipSync),
                ),
                (
                    "Tandem · Check devices".into(),
                    Action::Query(Companion::Tandem),
                ),
            ];
            entries.splice(0..0, details.iter().cloned());
            entries.push((
                "Tandem · View screens and pair devices".into(),
                Action::Open("http://127.0.0.1:48480/".into()),
            ));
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
            choices.push((
                (if prefs.follow_pointer {
                    "Shortcut opens on pointer’s display"
                } else {
                    "Shortcut opens on main display"
                })
                .into(),
                Action::FollowPointer,
            ));
            choices.push((format!("Movement · {:?}", prefs.movement), Action::Movement));
            if !prefs.locked {
                choices.push(("Move left".into(), Action::Shift(-0.1)));
                choices.push(("Move right".into(), Action::Shift(0.1)));
                if !prefs.shape.attached() {
                    choices.push(("Move up".into(), Action::Vertical(-0.1)));
                    choices.push(("Move down".into(), Action::Vertical(0.1)));
                    choices.push(("Return to top".into(), Action::Vertical(-1.)));
                }
            }
            choices.push((
                (if prefs.click_only {
                    "Open on hover · Off"
                } else {
                    "Open on hover · On"
                })
                .into(),
                Action::ToggleHover,
            ));
            choices.push(("Show the welcome tour".into(), Action::Tour(0)));
            choices.push(("Back to Nook".into(), Action::Back));
            if tour.is_some() {
                choices.truncate(5);
            }
            choices
        } else {
            results(&d, &field.text, &apps, awake, &clips)
        };
        let home = open
            && page.is_none()
            && !settings
            && flick.is_none()
            && !connections
            && edit.is_none()
            && player.is_none()
            && reader.is_none()
            && field.is_empty();
        if home {
            if let Some(end) = until {
                if let Some((title, _)) = rows.iter_mut().find(|(_, a)| matches!(a, Action::Awake))
                {
                    *title = format!(
                        "Stop keeping awake · Until {}",
                        end.with_timezone(&Local).format("%H:%M")
                    );
                }
            }
            rows.sort_by_key(|(_, a)| match a {
                Action::Timer(_) => 0,
                _ => a
                    .home_id()
                    .and_then(|key| prefs.home.iter().position(|v| v == key))
                    .map_or(usize::MAX, |n| n + 1),
            });
        }
        if alert {
            if let Some(index) = due {
                selected = rows
                    .iter()
                    .position(|(_, a)| matches!(a,Action::Item(i) if *i==index))
                    .unwrap_or(0);
            }
        }
        selected = selected.min(rows.len() - 1);
        let cards = open
            && reader.is_none()
            && camera.is_none()
            && player.is_none()
            && flick.is_none()
            && edit.is_none()
            && (page.is_some() || settings || connections);
        let offset = if home {
            0
        } else if cards && settings {
            5 + selected.saturating_sub(5) / 6 * 6
        } else if cards {
            selected / 8 * 8
        } else {
            selected.saturating_sub(6)
        };
        let screen = display;
        let scale = screen.scale;
        let timed = d.timers.iter().any(|t| t.end.is_some());
        win::kill_timer(h, 5);
        if player
            .as_ref()
            .is_some_and(|p| p.track.playing && p.track.timeline.is_some())
        {
            win::set_timer(h, 5, 1000);
        }
        win::kill_timer(h, 3);
        if open
            && timed
            && (page == Some(Page::Timers)
                || rows
                    .iter()
                    .skip(offset)
                    .take(if cards { 8 } else { 7 })
                    .any(|(_, a)| matches!(a, Action::Timer(_))))
        {
            win::set_timer(h, 3, 1000 - now.timestamp_subsec_millis());
        } else if home {
            // Refresh the date and time at the next minute boundary only while visible.
            win::set_timer(
                h,
                3,
                60_000 - now.timestamp_millis().rem_euclid(60_000) as u32,
            );
        }
        let (width, height) = if reader.is_some() {
            (
                680f32.min((screen.work.right - screen.work.left) as f32 / scale),
                860f32.min((screen.work.bottom - screen.work.top) as f32 / scale - 12.),
            )
        } else if let Some(p) = &player {
            (440., if p.track.available { 258. } else { 204. })
        } else if home {
            (894., 246.)
        } else if cards && page.is_some() {
            pages::size(page.unwrap(), &d, &rows)
        } else if cards {
            (
                680.,
                if tour.is_some() {
                    466.
                } else if settings {
                    366.
                } else {
                    330.
                },
            )
        } else if open {
            (540., 344.)
        } else {
            prefs.shape.size(timed)
        };
        // Scale the complete page, including hit testing, to fit a small work area.
        let scale = scale
            .min((screen.work.right - screen.work.left) as f32 / width)
            .min((screen.work.bottom - screen.work.top) as f32 / height);
        let board = home.then(|| board::Board::new(&rows, width));
        let mut targets = pages::Targets::new();
        let state = pages::State {
            data: &d,
            clips: &clips,
            places: places.as_ref(),
            counts: counts.as_ref(),
            minutes,
            mode,
        };
        let px = ((width * scale) as u32, (height * scale) as u32);
        if px != last {
            frosted = win::set_glass(
                h,
                if open {
                    win::Glass::Acrylic
                } else {
                    win::Glass::None
                },
                true,
            ) && open;
            if frosted {
                win::glass_frame(h, true);
            }
            if !open && surface.is_some() {
                gfx::gfx().trim();
            }
            win::kill_timer(h, 2);
            position.jump(prefs.position);
            let x =
                screen.work.left + prefs.left(screen.work.right - screen.work.left, px.0 as i32);
            let y = screen.work.top
                + prefs.top(screen.work.bottom - screen.work.top, px.1 as i32, scale);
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
            if open && !hovered {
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
        let opening = open && !previously_open;
        previously_open = open;
        if opening && prefs.movement != Motion::Instant && win::animations_on() {
            let rest = prefs.shape.size(timed);
            let _ = surface
                .as_ref()
                .unwrap()
                .reveal(rest, prefs.movement == Motion::Quick);
        }
        let drawn = surface.as_mut().unwrap().draw(snapshot.take(), |c| {
            let bounds = Rect::new(0., 0., width, height);
            if prefs.shape.attached() {
                c.hanging(bounds, 16f32.min(height / 2.), Color::black(if frosted {0.72}else{0.98}))
            } else {
                c.fill(
                    bounds,
                    if open { 20. } else { height / 2. },
                    Color::black(if frosted {0.72}else{0.98}),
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
                    let area = Rect::new(14., 12., width - 28., height - 64.);
                    c.clip(area, |c| {
                        c.bitmap(bitmap, view.bounds(*w, *h, width - 28., height - 64.), 1.)
                    });
                }
                c.text(
                    &format!(
                        "‹ Prev     {}     Next ›      − / + Zoom     0 Fit     Esc Close",
                        r.status
                    ),
                    Font::text(15., 500),
                    Rect::new(0., height - 48., width, 38.),
                    Align::Center,
                    TEXT,
                );
                return;
            }
            if camera.is_some() {
                if let Some((bitmap, w, h)) = &preview {
                    let z = (408. / w).min(248. / h);
                    c.bitmap(
                        bitmap,
                        Rect::new(
                            (width - w * z) / 2.,
                            12. + (248. - h * z) / 2.,
                            w * z,
                            h * z,
                        ),
                        1.,
                    );
                } else {
                    c.text(
                        "Waiting for camera…",
                        Font::text(16., 500),
                        Rect::new(0., 40., width, 200.),
                        Align::Center,
                        DIM,
                    );
                }
                for (x, label) in [(14., photo_label), (226., "Stop camera")] {
                    let rect = Rect::new(x, 270., 200., 44.);
                    c.fill(rect, 12., WELL);
                    c.text(label, Font::text(14., 500), rect, Align::Center, TEXT);
                }
                return;
            }
            if let Some(step)=tour{pages::welcome(c,&mut targets,width,selected,step);return;}
            if let Some(board)=&board{
                board.draw(c,&rows,selected,&state,&mut targets,pinned);
                return;
            }
            if let Some(p) = &player {
                draw_player(c,p,cover.as_ref(),&rows,selected);
                return;
            } else if cards {
                let title = if settings && !prefs.configured {
                    "Welcome to Nook  ·  Choose a shape"
                } else if settings {
                    "Shape and position"
                } else if let Some(p) = page {
                    p.name()
                } else if message.is_empty() {
                    "Connected apps"
                } else {
                    &message
                };
                board::cards(c,&rows,offset,selected,width,settings,title,page,pinned);
                if let Some(p)=page{
                    pages::draw(c,&mut targets,p,width,&rows,selected,&state);
                    return;
                }
            } else {
                c.fill(Rect::new(14., 12., width-28., 44.), 16., WELL);
                let line = if edit.is_some() && field.is_empty() {
                    "Enter a title".into()
                } else if let Some(link) = flick.as_ref().filter(|_| field.is_empty()) {
                    link.hint.clone()
                } else if field.is_empty() {
                    "Search Nook".into()
                } else {
                    field.shown()
                };
                let font = Font::text(17., 500);
                let bounds = Rect::new(26., 12., width-90., 44.);
                if !field.is_empty() {
                    let g = gfx::gfx();
                    let x_at = |n| {
                        g.measure(&field.text.chars().take(n).collect::<String>(), font)
                            .0
                    };
                    let caret = x_at(field.caret);
                    let offset = (caret - (width-104.)).max(0.);
                    let (a, b) = field.selection();
                    c.clip(bounds, |c| {
                        if a != b {
                            c.fill(
                                Rect::new(bounds.x + x_at(a) - offset, 20., x_at(b) - x_at(a), 28.),
                                4.,
                                Color::white(0.23),
                            );
                        }
                        c.text(
                            &line,
                            font,
                            Rect::new(bounds.x - offset, 12., bounds.w + offset, 44.),
                            Align::Start,
                            TEXT,
                        );
                        if a == b {
                            c.fill(
                                Rect::new(bounds.x + caret - offset, 22., 1.5, 24.),
                                0.,
                                TEXT,
                            );
                        }
                    });
                } else {
                    c.text(&line, font, bounds, Align::Start, DIM);
                }
            }
            if !cards {
                c.icon(
                    glyph::PIN,
                    16.,
                    Rect::new(width-58., 12., 42., 44.),
                    if pinned { ORANGE } else { DIM },
                );
                for (i, (name, _)) in rows.iter().enumerate().skip(offset).take(7) {
                    let y = 64. + (i - offset) as f32 * 35.;
                    if i == selected {
                        c.fill(Rect::new(14., y, width-28., 34.), 12., LIT)
                    }
                    let start = if let Some(icon) = rows[i].1.icon() {
                        c.icon(icon, 15., Rect::new(23., y, 24., 34.), DIM);
                        54.
                    } else {
                        26.
                    };
                    c.text(
                        name,
                        Font::text(15., 500),
                        Rect::new(start, y, width-26. - start, 34.),
                        Align::Start,
                        TEXT,
                    );
                }
            }
            c.text(
                if edit.is_some() {
                    "Enter  Save       Esc  Cancel"
                } else if page==Some(Page::Tray) && prefs.shared_folder.is_some(){
                    "Right-click a file to copy it to your shared folder"
                } else if matches!(rows[selected].1, Action::Item(_)) {
                    "F2  Edit     Right-click for pin and reminders     Del  Remove"
                } else if matches!(rows[selected].1, Action::Timer(i) if d.timers[i].study.is_some()) {
                    "Enter  Toggle     Ctrl+S  Skip round     Del  Remove"
                } else if matches!(rows[selected].1, Action::Timer(_)) {
                    "Enter  Toggle     Ctrl+↑  +1 min     Ctrl+R  Repeat     Del  Remove"
                } else if flick.is_some() {
                    "Enter  Send draft      Esc  Disconnect"
                } else if settings {
                    match rows[selected].1 {
                        Action::Pick(Shape::Notch|Shape::Indent)=>"Attached to the top · Drag sideways · Ctrl+Alt+Space to open",
                        Action::Pick(Shape::Dynamic)=>"Grows for timers · Drag anywhere · Ctrl+Alt+Space to open",
                        Action::Pick(_)=>"Stays small · Drag anywhere · Ctrl+Alt+Space to open",
                        _=>"Enter to change · ↑ ↓ for more · Esc to return",
                    }
                } else {
                    "↑ ↓  Choose      Enter  Select      Esc  Back      Ctrl+Z  Undo"
                },
                Font::text(12., 400),
                Rect::new(15., height-32., width-30., 25.),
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
        let card_hit = |point| {
            if page.is_none() {
                return board::hit(point, width, settings, offset, rows.len());
            }
            let (_, a) = targets.iter().rev().find(|(r, _)| r.contains(point))?;
            rows.iter().position(|(_,b)|matches!((a,b),(Action::Item(i),Action::Item(j))|(Action::File(i),Action::File(j)) if i==j))
        };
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
                shared::COPIED => win::message_box(
                    if msg.wParam.0 == 1 {
                        "Copied to shared folder"
                    } else {
                        "Could not copy. Check the connection and whether the file already exists."
                    },
                    "Nook",
                ),
                cli::READY => match cli::pop() {
                    Some(cli::Request::Add(line)) => {
                        let previous = d.items.len();
                        submit(&line, &mut d, |_| false);
                        if let Some(index) = edit.as_mut() {
                            if d.items.len() > previous {
                                *index += 1;
                            }
                        }
                        undo = None;
                        store::save("native", &d);
                    }
                    Some(cli::Request::Shape(shape)) => {
                        prefs.shape = shape;
                        prefs.configured = true;
                        settings = false;
                        open = false;
                        store::save("island", &prefs);
                    }
                    Some(request) => {
                        settings = matches!(request, cli::Request::Settings);
                        field.clear();
                        open = true;
                        page = None;
                        reader = None;
                        image = None;
                        edit = None;
                        connections = false;
                        player = None;
                        cover = None;
                        flick = None;
                        selected = 0;
                    }
                    None => {}
                },
                mirror::UPDATED
                | flick::UPDATED
                | book::UPDATED
                | spotify::UPDATED
                | companions::UPDATED => {}
                WM_HOTKEY
                    if msg.wParam.0 == 773 && std::env::var_os("NOOK_SMOKE_DIR").is_some() =>
                {
                    if let Some(p) = &mut player {
                        let mut art = vec![];
                        for y in 0..144i32 {
                            for x in 0..144i32 {
                                let sun = (x - 72).pow(2) + (y - 65).pow(2) < 34 * 34;
                                art.extend_from_slice(&if y > 88 {
                                    [95 + y as u8 / 2, 68, 22, 255]
                                } else if sun {
                                    [100, 219, 255, 255]
                                } else {
                                    [128, 70 + y as u8, 180 + y as u8 / 2, 255]
                                });
                            }
                        }
                        cover = gfx::cover(&art);
                        p.track = spotify::Track {
                            timeline: Some((730000000, 2230000000, std::time::Instant::now())),
                            title: "First Light".into(),
                            artist: "Nook test track".into(),
                            available: true,
                            playing: true,
                            art,
                        };
                    }
                }
                WM_HOTKEY
                    if msg.wParam.0 == 772 && std::env::var_os("NOOK_SMOKE_DIR").is_some() =>
                {
                    snapshot = Some(msg.lParam.0 as usize);
                }
                WM_HOTKEY
                    if msg.wParam.0 == 771 && std::env::var_os("NOOK_SMOKE_DIR").is_some() =>
                {
                    open = false;
                    web::smoke();
                }
                WM_HOTKEY => {
                    if !open && prefs.follow_pointer {
                        use windows::Win32::Graphics::Gdi::*;
                        display = win::screen_of(MonitorFromPoint(
                            win::cursor(),
                            MONITOR_DEFAULTTONEAREST,
                        ));
                        last = (0, 0);
                    }
                    settings = false;
                    open = !open
                }
                WM_DISPLAYCHANGE => {
                    display = win::primary_screen();
                    last = (0, 0);
                }
                WM_DPICHANGED => {
                    display = win::screen_of(display.handle);
                    last = (0, 0);
                }
                win::WM_APP_EVENT if pinned => continue,
                win::WM_APP_EVENT => open = false,
                win::WM_APP_TRAY if msg.lParam.0 as u32 == WM_LBUTTONUP => open = true,
                WM_TIMER if msg.wParam.0 == 2 => {
                    let now = std::time::Instant::now();
                    if !position.step((now - frame).as_secs_f32()) {
                        position.jump(prefs.position);
                        win::kill_timer(h, 2)
                    }
                    frame = now;
                    let travel = (screen.work.right - screen.work.left - px.0 as i32).max(0);
                    let x = screen.work.left
                        + ((1. + position.value.clamp(-1., 1.)) * 0.5 * travel as f32).round()
                            as i32;
                    let y = screen.work.top
                        + prefs.top(screen.work.bottom - screen.work.top, px.1 as i32, scale);
                    let _ = SetWindowPos(
                        h,
                        None,
                        x,
                        y,
                        0,
                        0,
                        SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOZORDER,
                    );
                    continue;
                }
                WM_TIMER if msg.wParam.0 == 4 && page == Some(Page::Stats) => {
                    metrics = stats();
                    if let Some(percent) = cpu.next() {
                        if let Some((title, _)) =
                            metrics.iter_mut().find(|(s, _)| s.starts_with("CPU "))
                        {
                            *title =
                                title.replacen("CPU    ", &format!("CPU    {percent}% used · "), 1);
                        }
                    } else if cpu.0.is_none() {
                        win::kill_timer(h, 4);
                    }
                }
                WM_TIMER if msg.wParam.0 == 6 => {
                    win::kill_timer(h, 6);
                    if hovered && !pinned && !win::contains_pointer(h) {
                        open = false;
                    }
                }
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
                    let up = (msg.wParam.0 >> 16) as i16 > 0;
                    if GetKeyState(VK_CONTROL.0.into()) < 0 {
                        view.zoom(if up { 1 } else { -1 });
                        break;
                    }
                    if view.pan(0., if up { -0.2 } else { 0.2 }) {
                        break;
                    }
                    reader
                        .as_mut()
                        .unwrap()
                        .turn(if (msg.wParam.0 >> 16) as i16 > 0 {
                            -1
                        } else {
                            1
                        })
                }
                WM_MOUSEWHEEL
                    if (home && d.timers.is_empty())
                        || page == Some(Page::Timers) && d.timers.is_empty() =>
                {
                    minutes = pages::turn(minutes, (msg.wParam.0 >> 16) as i16 > 0);
                }
                WM_MOUSEWHEEL if open => {
                    if (msg.wParam.0 >> 16) as i16 > 0 {
                        selected = selected.saturating_sub(1)
                    } else {
                        selected += 1
                    }
                }
                WM_RBUTTONUP
                    if open && page == Some(Page::Tray) && prefs.shared_folder.is_some() =>
                {
                    let y = ((msg.lParam.0 >> 16) & 65535) as f32 / scale;
                    if let Some(row) = card_hit(((msg.lParam.0 & 65535) as f32 / scale, y)) {
                        if let Some((_, Action::File(i))) = rows.get(row) {
                            if win::popup_menu(h, &[(1, "Copy to shared folder")]) == 1 {
                                shared::send(
                                    h,
                                    d.files[*i].clone(),
                                    prefs.shared_folder.clone().unwrap(),
                                );
                            }
                        }
                    }
                }
                WM_RBUTTONUP if open && page == Some(Page::Plan) => {
                    let y = ((msg.lParam.0 >> 16) & 65535) as f32 / scale;
                    if let Some(row) = card_hit(((msg.lParam.0 & 65535) as f32 / scale, y)) {
                        if let Some((_, Action::Item(i))) = rows.get(row) {
                            let item = &mut d.items[*i];
                            let mut menu = vec![
                                (1, if item.pinned { "Unpin" } else { "Pin to top" }),
                                (2, "Remind in 10 minutes"),
                                (3, "Remind in an hour"),
                                (4, "Clear reminder"),
                            ];
                            if item.kind == Kind::Note {
                                menu.push((
                                    5,
                                    if item.remember.is_some() {
                                        "Stop reviewing"
                                    } else {
                                        "Review at spaced intervals"
                                    },
                                ));
                            }
                            match win::popup_menu(h, &menu) {
                                1 => item.pinned = !item.pinned,
                                2 => item.snooze(600, Utc::now()),
                                3 => item.snooze(3600, Utc::now()),
                                4 => {
                                    item.stop_remembering();
                                    item.set_remind(None);
                                }
                                5 if item.remember.is_some() => item.stop_remembering(),
                                5 => item.start_remembering(Local::now()),
                                _ => break,
                            }
                            item.edited = Utc::now();
                            undo = None;
                            store::save("native", &d);
                            selected = Page::Plan
                                .rows(catalog(&d, awake, &clips), &d)
                                .iter()
                                .position(|(_, a)| matches!(a,Action::Item(j) if i==j))
                                .unwrap_or(0);
                        }
                    }
                }
                WM_RBUTTONUP => {
                    open = true;
                    settings = true;
                    page = None;
                    connections = false;
                    player = None;
                    cover = None;
                    selected = 0;
                    field.clear();
                }
                WM_LBUTTONDOWN if !open && !prefs.locked => {
                    win::kill_timer(h, 2);
                    position.jump(prefs.position);
                    let _ = SetCapture(h);
                    drag = Some((
                        win::cursor(),
                        prefs.top(screen.work.bottom - screen.work.top, px.1 as i32, scale),
                        prefs.left(screen.work.right - screen.work.left, px.0 as i32),
                        false,
                    ));
                    continue;
                }
                WM_CAPTURECHANGED if drag.take().is_some() => {
                    store::save("island", &prefs);
                }
                WM_MOUSEMOVE if drag.is_none() => {
                    if hovered {
                        win::kill_timer(h, 6);
                    }
                    if !open || hovered {
                        win::track_island(h, !open && !block_hover && !prefs.click_only);
                    }
                    continue;
                }
                MOUSE_HOVER
                    if !open
                        && !block_hover
                        && !prefs.click_only
                        && drag.is_none()
                        && GetKeyState(VK_LBUTTON.0.into()) >= 0
                        && win::contains_pointer(h) =>
                {
                    open = true;
                    hovered = true;
                    selected = 0;
                    win::track_island(h, false);
                }
                MOUSE_LEAVE => {
                    block_hover = false;
                    if hovered && !pinned {
                        win::set_timer(h, 6, 120);
                    }
                    continue;
                }
                WM_LBUTTONDOWN if hovered => {
                    hovered = false;
                    win::kill_timer(h, 6);
                    let _ = SetForegroundWindow(h);
                    let _ = SetFocus(Some(h));
                    continue;
                }
                WM_MOUSEMOVE if drag.is_some() => {
                    let (start, top, left, moved) = drag.unwrap();
                    let cursor = win::cursor();
                    let dx = cursor.x - start.x;
                    let dy = cursor.y - start.y;
                    if moved || dx.abs() > 4 || (!prefs.shape.attached() && dy.abs() > 4) {
                        prefs.set_top(
                            top + dy,
                            screen.work.bottom - screen.work.top,
                            px.1 as i32,
                            scale,
                        );
                        let travel = (screen.work.right - screen.work.left - px.0 as i32).max(1);
                        let x = (left + dx).clamp(0, travel);
                        prefs.position = 2. * x as f32 / travel as f32 - 1.;
                        position.jump(prefs.position);
                        drag = Some((start, top, left, true));
                        let _ = SetWindowPos(
                            h,
                            None,
                            screen.work.left + x,
                            screen.work.top
                                + prefs.top(
                                    screen.work.bottom - screen.work.top,
                                    px.1 as i32,
                                    scale,
                                ),
                            0,
                            0,
                            SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOZORDER,
                        );
                    }
                    continue;
                }
                WM_LBUTTONUP if player.is_some() => {
                    let p = player.as_ref().unwrap();
                    let point = (
                        (msg.lParam.0 & 65535) as f32 / scale,
                        ((msg.lParam.0 >> 16) & 65535) as f32 / scale,
                    );
                    if let Some(i) = (0..rows.len())
                        .find(|i| spotify::button(*i, p.track.available).contains(point))
                    {
                        selected = i;
                        activate = true;
                    } else if let Some((_, end, _)) = p.track.timeline {
                        if Rect::new(26., 125., 388., 28.).contains(point) {
                            let _ = p.commands.send(spotify::Command::Seek(
                                ((point.0 - 26.) as f64 / 388. * end as f64) as i64,
                            ));
                        }
                    }
                }
                WM_LBUTTONUP if camera.is_some() => {
                    if (270.0..314.).contains(&(((msg.lParam.0 >> 16) & 65535) as f32 / scale)) {
                        if (msg.lParam.0 & 65535) as f32 / scale < 220. {
                            if let Some(f) = &photo {
                                photo_label = if f.save().is_ok() {
                                    "Saved to Pictures › Nook"
                                } else {
                                    "Save failed · Retry"
                                };
                            }
                        } else {
                            activate = true;
                        }
                    }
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
                    if let Some((_, _, _, moved)) = drag.take() {
                        let _ = ReleaseCapture();
                        if moved {
                            let travel =
                                (screen.work.right - screen.work.left - px.0 as i32).max(1);
                            if prefs.snap && prefs.position.abs() * (travel as f32) < 32. * scale {
                                prefs.position = 0.;
                                move_to(h, &prefs, &mut position, &mut frame);
                            }
                            store::save("island", &prefs);
                            continue;
                        }
                    }
                    if !open {
                        open = true
                    } else {
                        let y = ((msg.lParam.0 >> 16) & 65535) as f32 / scale;
                        let x = (msg.lParam.0 & 65535) as f32 / scale;
                        if let Some((_, a)) = targets.iter().rev().find(|(r, _)| r.contains((x, y)))
                        {
                            let mut a = a.clone();
                            if let Action::Dismiss(i) = a {
                                remove = true;
                                a = Action::Timer(i);
                            }
                            rows.push((String::new(), a));
                            selected = rows.len() - 1;
                            activate = true;
                            break;
                        }
                        if tour.is_some() {
                            break;
                        }
                        if let Some(board) = &board {
                            if board.pin.contains((x, y)) {
                                pinned = !pinned;
                            } else if board.more.contains((x, y)) {
                                let items: Vec<_> = rows
                                    .iter()
                                    .enumerate()
                                    .map(|(i, (name, _))| ((i + 1) as u32, name.as_str()))
                                    .collect();
                                let id = win::popup_menu(h, &items);
                                if id > 0 {
                                    selected = id as usize - 1;
                                    activate = true;
                                }
                            } else if let Some(i) = board.hit((x, y)) {
                                selected = i;
                                activate = true;
                            }
                            break;
                        }
                        if cards {
                            if page.is_none()
                                && (6. ..46.).contains(&y)
                                && (width - 175. ..width - 89.).contains(&x)
                            {
                                let base = if settings { 5 } else { 0 };
                                let per = if settings { 6 } else { 8 };
                                if rows.len() > base + per {
                                    selected = if x < width - 132. {
                                        offset.saturating_sub(per).max(base)
                                    } else if offset + per < rows.len() {
                                        offset + per
                                    } else {
                                        base
                                    };
                                }
                            } else if y < 44. && x < 50. {
                                page = None;
                                connections = false;
                                settings = false;
                                selected = 0;
                                field.clear();
                            } else if y < 50. && x > width - 52. {
                                pinned = !pinned;
                            } else if page.is_some() && width >= 600. && y < 50. {
                                if (width - 87. ..width - 53.).contains(&x) {
                                    page = None;
                                    settings = true;
                                    selected = 0;
                                } else if let Some((a, _)) = board::shortcuts(width)
                                    .into_iter()
                                    .find(|(_, r)| r.contains((x, y)))
                                {
                                    page = None;
                                    rows.push((String::new(), a));
                                    selected = rows.len() - 1;
                                    activate = true;
                                }
                            } else if let Some(i) = card_hit((x, y)) {
                                selected = i;
                                activate = true;
                            }
                            break;
                        }
                        if player.is_none()
                            && (12.0..56.).contains(&y)
                            && (msg.lParam.0 & 65535) as f32 / scale >= width - 58.
                        {
                            pinned = !pinned;
                            break;
                        }
                        if !field.is_empty() && (12.0..56.).contains(&y) {
                            let x = (msg.lParam.0 & 65535) as f32 / scale - 26.;
                            let g = gfx::gfx();
                            let font = Font::text(17., 500);
                            let measure = |n| {
                                g.measure(&field.text.chars().take(n).collect::<String>(), font)
                                    .0
                            };
                            let x = x + (measure(field.caret) - (width - 104.)).max(0.);
                            let (mut low, mut high) = (0, field.len());
                            while low < high {
                                let mid = (low + high) / 2;
                                if x < (measure(mid) + measure(mid + 1)) / 2. {
                                    high = mid
                                } else {
                                    low = mid + 1
                                }
                            }
                            field.caret = low;
                            if GetKeyState(VK_SHIFT.0.into()) >= 0 {
                                field.anchor = low;
                            }
                            break;
                        }
                        let top = 64.;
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
                    VK_ADD | VK_OEM_PLUS => view.zoom(1),
                    VK_SUBTRACT | VK_OEM_MINUS => view.zoom(-1),
                    VK_0 | VK_NUMPAD0 => view = book::View::default(),
                    VK_LEFT if view.pan(-0.2, 0.) => {}
                    VK_RIGHT if view.pan(0.2, 0.) => {}
                    VK_UP if view.pan(0., -0.2) => {}
                    VK_DOWN if view.pan(0., 0.2) => {}
                    VK_LEFT | VK_UP | VK_PRIOR => reader.as_mut().unwrap().turn(-1),
                    VK_RIGHT | VK_DOWN | VK_NEXT | VK_SPACE => reader.as_mut().unwrap().turn(1),
                    _ => continue,
                },
                WM_KEYDOWN if open => match VIRTUAL_KEY(msg.wParam.0 as u16) {
                    VK_ESCAPE if edit.is_some() => {
                        edit = None;
                        field = text::Field::default();
                        page = Some(Page::Plan);
                        selected = 0;
                    }
                    VK_R if GetKeyState(VK_CONTROL.0.into()) < 0
                        && matches!(rows[selected].1, Action::Timer(_)) =>
                    {
                        if let Action::Timer(i) = rows[selected].1 {
                            let timer = &mut d.timers[i];
                            if timer.study.is_none()
                                && timer.daily.is_none()
                                && timer.duration >= 1.
                            {
                                timer.repeat_every = if timer.repeats() {
                                    None
                                } else {
                                    Some(timer.duration)
                                };
                                store::save("native", &d);
                                undo = None
                            } else {
                                win::beep()
                            }
                        }
                    }
                    VK_S if GetKeyState(VK_CONTROL.0.into()) < 0
                        && matches!(rows[selected].1,Action::Timer(i) if d.timers[i].study.is_some()) =>
                    {
                        if let Action::Timer(i) = rows[selected].1 {
                            let timer = &mut d.timers[i];
                            let now = Utc::now();
                            timer.end = Some(now);
                            timer.finish(now);
                            store::save("native", &d);
                            undo = None;
                        }
                    }
                    VK_F2 if matches!(rows[selected].1, Action::Item(_)) => {
                        if let Action::Item(i) = rows[selected].1 {
                            edit = Some(i);
                            page = None;
                            field.set(&d.items[i].title);
                            selected = 0;
                        }
                    }
                    VK_R if GetKeyState(VK_CONTROL.0.into()) < 0
                        && matches!(rows[selected].1, Action::Item(_)) =>
                    {
                        if let Action::Item(i) = rows[selected].1 {
                            d.items[i].snooze(600, Utc::now());
                            store::save("native", &d);
                            undo = None;
                        }
                    }
                    VK_UP
                        if GetKeyState(VK_CONTROL.0.into()) < 0
                            && matches!(rows[selected].1, Action::Timer(_)) =>
                    {
                        if let Action::Timer(i) = rows[selected].1 {
                            d.timers[i].extend(60., Utc::now());
                            store::save("native", &d);
                            undo = None;
                        }
                    }
                    VK_ESCAPE if flick.is_some() => {
                        flick = None;
                        field = text::Field::default();
                        selected = 0;
                    }
                    VK_RETURN if flick.is_some() && !field.is_empty() => {
                        if flick.as_mut().unwrap().send("submit", &field.text) {
                            field = text::Field::default();
                            selected = 0;
                        } else {
                            win::beep()
                        }
                    }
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
                    VK_RIGHT if tour.is_some() => {
                        tour = Some((tour.unwrap() + 1).min(3));
                    }
                    VK_LEFT if tour.is_some() => {
                        tour = Some(tour.unwrap().saturating_sub(1));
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
                    VK_SPACE if player.as_ref().is_some_and(|p| p.track.available) => {
                        selected = 0;
                        activate = true;
                    }
                    VK_LEFT | VK_RIGHT if player.as_ref().is_some_and(|p| p.track.available) => {
                        let order = [1, 0, 2];
                        let i = order.iter().position(|i| *i == selected).unwrap_or(1);
                        selected = order[if msg.wParam.0 == VK_LEFT.0 as usize {
                            i.saturating_sub(1)
                        } else {
                            (i + 1).min(2)
                        }];
                    }
                    VK_LEFT | VK_RIGHT if home || page.is_some() => {
                        let next = board::adjacent(page, msg.wParam.0 == VK_RIGHT.0 as usize);
                        page = None;
                        selected = 0;
                        if let Some(a) = next {
                            rows.push((String::new(), a));
                            selected = rows.len() - 1;
                            activate = true;
                        }
                    }
                    VK_LEFT if home || cards => selected = selected.saturating_sub(1),
                    VK_RIGHT if home || cards => selected = (selected + 1).min(rows.len() - 1),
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
                    VK_UP | VK_DOWN
                        if home
                            && GetKeyState(VK_CONTROL.0.into()) < 0
                            && GetKeyState(VK_SHIFT.0.into()) < 0 =>
                    {
                        let other = if msg.wParam.0 == VK_UP.0 as usize {
                            selected.saturating_sub(1)
                        } else {
                            (selected + 1).min(rows.len() - 1)
                        };
                        if rows[selected].1.home_id().is_some() && rows[other].1.home_id().is_some()
                        {
                            rows.swap(selected, other);
                            selected = other;
                            prefs.home = rows
                                .iter()
                                .filter_map(|(_, a)| a.home_id().map(str::to_string))
                                .collect();
                            store::save("island", &prefs);
                        }
                    }
                    VK_UP | VK_DOWN
                        if (home && d.timers.is_empty())
                            || page == Some(Page::Timers) && d.timers.is_empty() =>
                    {
                        minutes = pages::turn(minutes, msg.wParam.0 == VK_UP.0 as usize);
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
                            if let Some(old) =
                                undo.take().filter(|_| edit.is_none() && flick.is_none())
                            {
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
            Action::UseClipFolder(path) => {
                prefs.shared_folder = Some(path.clone());
                store::save("island", &prefs);
                message = "Tray now uses Nook Shared".into();
                continue;
            }
            Action::Browse(books) => {
                if let Ok(path) = shared::pick(h, false) {
                    if *books && !pdf(&path) {
                        win::message_box("Choose a PDF to add to Book.", "Nook");
                    } else {
                        d.files.retain(|v| v != &path);
                        d.files.insert(0, path);
                        page = Some(if *books { Page::Books } else { Page::Tray });
                    }
                }
            }
            Action::PreviewClip(i) => {
                selected = *i;
                continue;
            }
            Action::Minutes(m) => {
                minutes = *m;
                selected = 0;
                continue;
            }
            Action::TimerMode(n) => {
                mode = *n;
                selected = 0;
                continue;
            }
            Action::Extend(i) => {
                d.timers[*i].extend(60., Utc::now());
            }
            Action::Dismiss(_) => continue,
            Action::StartMinutes(m) => {
                let cmd = match if home { 0 } else { mode } {
                    1 => format!("every {m}m"),
                    2 => format!(
                        "daily {}",
                        (Local::now() + chrono::Duration::minutes(*m as i64)).format("%H:%M")
                    ),
                    3 => format!("study {m}/5x4"),
                    _ => format!("{m}m"),
                };
                submit(&cmd, &mut d, |_| false);
            }
            Action::PickShare => {
                if let Ok(path) = shared::choose(h) {
                    prefs.shared_folder = Some(path);
                    store::save("island", &prefs);
                }
            }
            Action::DisconnectShare => {
                prefs.shared_folder = None;
                store::save("island", &prefs);
            }
            Action::Apps => connections = true,
            Action::Flick => {
                connections = false;
                flick = Some(flick::Link::new(h));
                field = text::Field::default();
                selected = 0;
                continue;
            }
            Action::FlickDo(verb) => {
                if let Some(link) = &mut flick {
                    if !link.send(verb, &field.text) {
                        win::beep()
                    } else if *verb == "submit" {
                        field = text::Field::default();
                    }
                }
                selected = 0;
                continue;
            }
            Action::ConfirmSync(kind, on) => {
                let label = rows[selected].0.clone();
                message = if matches!(kind, companions::Sync::Files) && *on {
                    "Share existing and new files up to 8 MB with paired LAN computers?"
                } else {
                    "Change ClipSync on this PC?"
                }
                .into();
                details = vec![
                    ("Cancel".into(), Action::Query(Companion::ClipSync)),
                    (label, Action::Query(Companion::Set(*kind, *on))),
                ];
                selected = 0;
                continue;
            }
            Action::Query(app) => {
                if pending.is_none() {
                    details.clear();
                    selected = 0;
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
                if flick.take().is_some() {
                    field = text::Field::default();
                }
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
            Action::Tour(step) => {
                tour = Some(*step);
                selected = Shape::ALL
                    .iter()
                    .position(|(s, _)| *s == prefs.shape)
                    .unwrap_or(0);
                continue;
            }
            Action::ToggleHover => {
                prefs.click_only = !prefs.click_only;
                store::save("island", &prefs);
                continue;
            }
            Action::Lock => {
                prefs.locked = !prefs.locked;
                store::save("island", &prefs);
            }
            Action::FollowPointer => {
                prefs.follow_pointer = !prefs.follow_pointer;
                if !prefs.follow_pointer {
                    display = win::primary_screen();
                    last = (0, 0);
                }
                store::save("island", &prefs);
                continue;
            }
            Action::StartCamera => {
                camera = mirror::Mirror::start(h).ok();
                failed = camera.is_none();
                continue;
            }
            Action::Movement => {
                prefs.movement = prefs.movement.next();
                store::save("island", &prefs);
                continue;
            }
            Action::Vertical(delta) => {
                prefs.vertical = (prefs.vertical + delta).clamp(0., 1.);
                last = (0, 0);
                store::save("island", &prefs);
                continue;
            }
            Action::Center | Action::Shift(_) => {
                prefs.position = match rows[selected].1 {
                    Action::Shift(delta) => (prefs.position + delta).clamp(-1., 1.),
                    _ => 0.,
                };
                move_to(h, &prefs, &mut position, &mut frame);
                store::save("island", &prefs);
                continue;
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
                    cpu.next();
                    if cpu.0.is_some() {
                        win::set_timer(h, 4, 1500);
                    }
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
            Action::SaveEdit | Action::CancelEdit => {
                if matches!(rows[selected].1, Action::SaveEdit) {
                    if field.text.trim().is_empty() {
                        win::beep();
                        continue;
                    }
                    if let Some(p) = edit.and_then(|i| d.items.get_mut(i)) {
                        p.title = field.text.trim().to_owned();
                        p.edited = Utc::now();
                    }
                }
                edit = None;
                page = Some(Page::Plan);
            }
            Action::Item(i) => {
                let p = &mut d.items[*i];
                if p.kind == Kind::Todo {
                    p.toggle_done(Utc::now())
                } else if p.remember.is_some() {
                    p.revised(Local::now())
                } else {
                    page = None;
                    edit = Some(*i);
                    next = p.title.clone()
                }
            }
            Action::Input => {
                next = submit(&field.text, &mut d, |url| {
                    web::open(url);
                    open = false;
                    true
                })
                .unwrap_or_default()
            }
            Action::Open(s) if s.starts_with("https://") || s == "http://127.0.0.1:48480/" => {
                web::open(s);
                open = false;
            }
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
            Action::AwakeFor(seconds) => {
                if SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED).0 != 0 {
                    awake = true;
                    until = Some(Utc::now() + chrono::Duration::seconds(*seconds as i64))
                } else {
                    win::beep()
                }
            }
            Action::Awake => {
                if SetThreadExecutionState(if awake {
                    ES_CONTINUOUS
                } else {
                    ES_CONTINUOUS | ES_SYSTEM_REQUIRED
                })
                .0 != 0
                {
                    until = None;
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
        assert!(matches!(find("flick"), Action::Flick));
        assert!(matches!(find("awake 2h"), Action::AwakeFor(7200)));
        assert!(matches!(find("spotify"), Action::Spotify));
        assert!(matches!(find("settings"), Action::Settings));
        assert!(matches!(find("tandem"), Action::Apps));
        assert!(matches!(find("note spotify"), Action::Input));
    }
}
