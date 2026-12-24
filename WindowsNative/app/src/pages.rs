//! Page content uses the same bounds for drawing and pointer actions.
use super::*;
use gfx::Canvas;
use std::collections::HashMap;

pub type Targets = Vec<(Rect, Action)>;
pub type Pages = HashMap<String, u32>;
pub struct State<'a> {
    pub data: &'a Data,
    pub clips: &'a Option<Vec<String>>,
    pub places: Option<&'a Pages>,
    pub counts: Option<&'a Pages>,
    pub minutes: u32,
    pub mode: usize,
}
const TILE: Color = Color::white(0.095);
const SUB: Color = Color::white(0.78);
fn label(c: &mut Canvas, s: &str, r: Rect, size: f32, col: Color) {
    c.text(s, Font::text(size, 600), r, Align::Start, col)
}
fn center(c: &mut Canvas, s: &str, r: Rect, size: f32, col: Color) {
    c.text(s, Font::text(size, 600), r, Align::Center, col)
}
fn button(c: &mut Canvas, h: &mut Targets, r: Rect, s: &str, a: Action, lit: bool) {
    c.fill(r, r.h / 2., if lit { TEXT } else { TILE });
    center(c, s, r, 13., if lit { Color::black(1.) } else { TEXT });
    h.push((r, a));
}
fn icon(c: &mut Canvas, h: &mut Targets, r: Rect, g: char, a: Action, lit: bool) {
    c.fill(r, r.h / 2., if lit { TEXT } else { LIT });
    c.icon(g, 14., r, if lit { Color::black(1.) } else { TEXT });
    h.push((r, a));
}
fn levels(c: &mut Canvas, r: Rect, f: f32) {
    let n = (r.w / 8.).floor().max(2.) as usize;
    for i in 0..n {
        let delta = i as f32 - f.clamp(0., 1.) * (n - 1) as f32;
        let height = 9. + (r.h - 9.) * (1. - delta.abs() / 4.).max(0.);
        c.fill(
            Rect::new(r.x + i as f32 * 8., r.centre().1 - height / 2., 4., height),
            2.,
            Color::white(if delta <= 0. {
                0.94
            } else if delta < 3. {
                0.58
            } else {
                0.22
            }),
        );
    }
}
fn reading(
    c: &mut Canvas,
    h: &mut Targets,
    r: Rect,
    state: &State,
    file: Option<usize>,
    first: bool,
) {
    label(
        c,
        if first && file.is_some() {
            "Reading"
        } else {
            "Book"
        },
        Rect::new(r.x + 14., r.y + 12., r.w - 24., 17.),
        12.,
        SUB,
    );
    let path = file.map(|i| &state.data.files[i]);
    let title = path
        .and_then(|p| std::path::Path::new(p).file_stem())
        .and_then(|s| s.to_str())
        .unwrap_or("Add a PDF");
    label(
        c,
        title,
        Rect::new(r.x + 14., r.y + 29., r.w - 24., 24.),
        17.,
        TEXT,
    );
    if let Some(p) = path {
        let page = state.places.and_then(|v| v.get(p)).copied().unwrap_or(1);
        let count = state.counts.and_then(|v| v.get(p)).copied().unwrap_or(0);
        let f = page as f32 / count.max(1) as f32;
        let progress = if count > 0 {
            format!("{:.0}%", 100. * f.min(1.))
        } else {
            format!("Page {page}")
        };
        label(
            c,
            &progress,
            Rect::new(r.x + 14., r.bottom() - 90., r.w - 22., 40.),
            if count == 0 { 20. } else { 32. },
            TEXT,
        );
        levels(
            c,
            Rect::new(r.x + 14., r.bottom() - 46., r.w - 28., 30.),
            if count == 0 { 0. } else { f },
        );
    } else {
        c.icon(
            glyph::ADD,
            20.,
            Rect::new(r.x + 10., r.bottom() - 48., 30., 36.),
            TEXT,
        )
    }
    h.push((r, file.map(Action::File).unwrap_or(Action::Browse(true))));
}
fn timer_line(
    c: &mut Canvas,
    h: &mut Targets,
    r: Rect,
    state: &State,
    i: usize,
    small: bool,
    focus: bool,
) {
    let t = &state.data.timers[i];
    let now = Utc::now();
    c.fill(
        r,
        if small { 12. } else { 18. },
        if focus { LIT } else { TILE },
    );
    let left = fmt::clock(t.left(now));
    let time_width = if small {
        if left.len() > 5 {
            94.
        } else {
            68.
        }
    } else {
        134.
    };
    label(
        c,
        &left,
        Rect::new(r.x + 12., r.y, time_width, r.h),
        if small {
            if left.len() > 5 {
                18.
            } else {
                23.
            }
        } else {
            29.
        },
        TEXT,
    );
    let x = r.x + time_width + 12.;
    let name = t.title();
    let right = r.right() - if small { 78. } else { 240. };
    label(
        c,
        if name.is_empty() { "Timer" } else { &name },
        Rect::new(
            x,
            r.y + if small { 0. } else { 9. },
            (right - x).max(1.),
            if small { r.h } else { 22. },
        ),
        if small { 12. } else { 14. },
        TEXT,
    );
    if !small {
        let note = t
            .end
            .map(|end| {
                end.with_timezone(&Local)
                    .format("Ends %-I:%M %p")
                    .to_string()
            })
            .unwrap_or_else(|| {
                if t.paused_left.is_some() {
                    "Paused"
                } else {
                    "Finished"
                }
                .into()
            });
        label(
            c,
            &note,
            Rect::new(x, r.y + 30., (right - x).max(1.), 20.),
            12.,
            SUB,
        );
        levels(
            c,
            Rect::new(r.right() - 234., r.y + 18., 110., 24.),
            t.progress(now) as f32,
        );
        icon(
            c,
            h,
            Rect::new(r.right() - 114., r.y + 15., 30., 30.),
            glyph::ADD,
            Action::Extend(i),
            false,
        );
    }
    let y = r.centre().1 - 15.;
    icon(
        c,
        h,
        Rect::new(r.right() - 71., y, 30., 30.),
        if t.end.is_some() {
            glyph::PAUSE
        } else {
            glyph::PLAY
        },
        Action::Timer(i),
        !small,
    );
    icon(
        c,
        h,
        Rect::new(r.right() - 35., y, 30., 30.),
        glyph::CLOSE,
        Action::Dismiss(i),
        false,
    );
}
// Same stops and label cadence as DialScale in NookCore/Hood.swift.
const STOPS: [u32; 28] = [
    1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60, 75, 90, 105, 120, 135,
    150, 165, 180,
];
pub fn turn(minutes: u32, up: bool) -> u32 {
    let i = STOPS.partition_point(|&m| m < minutes);
    STOPS[if up {
        (i + 1).min(STOPS.len() - 1)
    } else {
        i.saturating_sub(1)
    }]
}
#[test]
fn dial_steps_change_at_ten_and_sixty() {
    for pair in STOPS.windows(2) {
        assert_eq!(turn(pair[0], true), pair[1]);
        assert_eq!(turn(pair[1], false), pair[0]);
    }
    assert_eq!(turn(180, true), 180);
    assert_eq!(turn(1, false), 1);
}
fn dial(c: &mut Canvas, h: &mut Targets, r: Rect, minutes: u32) {
    let number = minutes.to_string();
    label(
        c,
        &number,
        Rect::new(r.x + 18., r.y + 12., r.w - 90., 60.),
        48.,
        TEXT,
    );
    label(
        c,
        "min",
        Rect::new(r.x + 22. + number.len() as f32 * 28., r.y + 41., 44., 28.),
        16.,
        SUB,
    );
    icon(
        c,
        h,
        Rect::new(r.right() - 60., r.y + 22., 42., 42.),
        glyph::PLAY,
        Action::StartMinutes(minutes),
        true,
    );
    let current = STOPS.partition_point(|&m| m < minutes);
    let spacing = (r.w - 48.) / 14.;
    let y = r.y + 109.;
    c.fill(Rect::new(r.centre().0 - 38., y - 23., 76., 46.), 23., WELL);
    for (i, &m) in STOPS.iter().enumerate() {
        let distance = i as i32 - current as i32;
        if distance.abs() > 7 {
            continue;
        }
        let x = r.centre().0 + spacing * distance as f32;
        let labelled = if m < 60 {
            m == 5 || m % 15 == 0
        } else {
            m % 30 == 0
        };
        let height = if distance == 0 {
            34.
        } else if labelled {
            18.
        } else {
            11.
        };
        c.fill(
            Rect::new(x - 2., y - height / 2., 4., height),
            2.,
            if distance == 0 { ORANGE } else { FAINT },
        );
        if labelled {
            let name = if m < 60 {
                m.to_string()
            } else if m % 60 == 0 {
                format!("{}h", m / 60)
            } else {
                format!("{}½h", m / 60)
            };
            center(
                c,
                &name,
                Rect::new(x - 16., y + 25., 32., 28.),
                12.,
                if distance == 0 { TEXT } else { DIM },
            );
        }
        h.push((
            Rect::new(x - spacing / 2., y - 26., spacing, 80.),
            Action::Minutes(m),
        ));
    }
}
pub fn home(c: &mut Canvas, h: &mut Targets, r: Rect, page: Page, state: &State) {
    let d = state.data;
    c.fill(r, 22., TILE);
    match page {
        Page::Timers => {
            if d.timers.is_empty() {
                dial(c, h, r, state.minutes);
                return;
            }
            let n = d.timers.len();
            label(
                c,
                &match n {
                    0 => "Timer".into(),
                    1 => "1 timer".into(),
                    _ => format!("{n} timers"),
                },
                Rect::new(r.x + 18., r.y + 12., r.w - 134., 30.),
                13.,
                SUB,
            );
            button(
                c,
                h,
                Rect::new(r.right() - 116., r.y + 12., 102., 30.),
                "+  New timer",
                Action::Page(Page::Timers),
                false,
            );
            for i in 0..n.min(3) {
                timer_line(
                    c,
                    h,
                    Rect::new(r.x + 14., r.y + 48. + 42. * i as f32, r.w - 28., 38.),
                    state,
                    i,
                    true,
                    false,
                )
            }
        }
        Page::Books => reading(c, h, r, state, d.files.iter().position(|p| pdf(p)), true),
        Page::Plan => {
            label(
                c,
                "Next to-do",
                Rect::new(r.x + 12., r.y + 9., r.w - 48., 18.),
                12.,
                SUB,
            );
            let mut pending = d
                .items
                .iter()
                .enumerate()
                .filter(|(_, p)| p.kind != Kind::Note && !p.is_done());
            if let Some((i, item)) = pending.next() {
                center(
                    c,
                    &(pending.count() + 1).to_string(),
                    Rect::new(r.right() - 32., r.y + 8., 26., 18.),
                    12.,
                    SUB,
                );
                let check = Rect::new(r.x + 14., r.y + 32., 16., 16.);
                c.stroke(check, 8., 1.5, TEXT);
                h.push((Rect::new(r.x, r.y + 24., 38., 36.), Action::Item(i)));
                label(
                    c,
                    &item.title,
                    Rect::new(r.x + 40., r.y + 26., r.w - 50., 23.),
                    14.,
                    TEXT,
                );
                if let Some(t) = item.remind_at {
                    label(
                        c,
                        &t.with_timezone(&Local).format("%a %-I:%M %p").to_string(),
                        Rect::new(r.x + 40., r.y + 46., r.w - 48., 18.),
                        12.,
                        SUB,
                    )
                }
            } else {
                label(
                    c,
                    "+  Add a to-do",
                    Rect::new(r.x + 12., r.y + 28., r.w - 20., 36.),
                    14.,
                    TEXT,
                );
                h.push((
                    Rect::new(r.x, r.y + 28., r.w, 45.),
                    Action::Fill("todo ".into()),
                ))
            }
        }
        Page::Clipboard => {
            label(
                c,
                "Clipboard",
                Rect::new(r.x + 12., r.y + 8., r.w - 24., 18.),
                12.,
                SUB,
            );
            let history = state.clips.as_deref().unwrap_or_default();
            if history.is_empty() {
                label(
                    c,
                    if state.clips.is_some() {
                        "Nothing copied yet"
                    } else {
                        "History is off"
                    },
                    Rect::new(r.x + 12., r.y + 28., r.w - 20., 30.),
                    14.,
                    TEXT,
                )
            }
            for (i, s) in history.iter().take(2).enumerate() {
                let line = Rect::new(r.x + 12., r.y + 28. + i as f32 * 24., r.w - 24., 24.);
                c.icon(glyph::CLIPBOARD, 12., Rect { w: 16., ..line }, DIM);
                label(
                    c,
                    &s.replace(['\r', '\n'], " "),
                    Rect {
                        x: line.x + 23.,
                        w: line.w - 23.,
                        ..line
                    },
                    13.,
                    if i == 0 { TEXT } else { DIM },
                );
                h.push((line, Action::Clip(i)));
            }
        }
        _ => {}
    }
}
pub fn size(page: Page, d: &Data, rows: &Rows) -> (f32, f32) {
    match page {
        Page::Timers => (670., 250. + 68. * d.timers.len().min(4) as f32),
        Page::Plan => (708., 294.),
        Page::Books => (534., if rows.len() > 3 { 366. } else { 210. }),
        Page::Clipboard => (680., if rows.len() > 2 { 370. } else { 200. }),
        Page::Websites => (600., 274.),
        Page::Videos => (600., 150.),
        Page::Stats => (572., 314.),
        Page::Inbox => (700., 316.),
        Page::Tray => (640., 260.),
        Page::Mirror => (520., 220.),
    }
}
fn scroll_start(values: &[usize], selected: usize, cap: usize) -> usize {
    values
        .iter()
        .position(|i| *i == selected)
        .unwrap_or(0)
        .saturating_sub(cap - 1)
}
pub fn draw(
    c: &mut Canvas,
    h: &mut Targets,
    p: Page,
    w: f32,
    rows: &Rows,
    selected: usize,
    state: &State,
) {
    let d = state.data;
    let indices = |f: fn(&Action) -> bool| {
        rows.iter()
            .enumerate()
            .filter(|(_, (_, a))| f(a))
            .map(|(i, _)| i)
            .collect::<Vec<_>>()
    };
    let files = indices(|a| matches!(a, Action::File(_)));
    match p {
        Page::Plan => {
            for notes in [false, true] {
                let x = if notes {
                    20. + (w - 56.) * 0.59 + 16.
                } else {
                    20.
                };
                let width = (w - 56.) * if notes { 0.41 } else { 0.59 };
                let r = Rect::new(x, 44., width, 36.);
                c.fill(r, 18., TILE);
                label(
                    c,
                    if notes {
                        "＋  Write a note"
                    } else {
                        "＋  Add a to-do, like “call mum 4pm”"
                    },
                    r.inset(14., 0.),
                    14.,
                    SUB,
                );
                h.push((
                    r,
                    Action::Fill(if notes { "note " } else { "todo " }.into()),
                ));
                let items: Vec<_> = rows
                    .iter()
                    .enumerate()
                    .filter_map(|(j, (_, a))| match a {
                        Action::Item(i) if (d.items[*i].kind == Kind::Note) == notes => Some(j),
                        _ => None,
                    })
                    .collect();
                if items.is_empty() {
                    label(
                        c,
                        if notes {
                            "No notes yet"
                        } else {
                            "No to-dos yet"
                        },
                        Rect::new(x + 10., 90., width - 20., 32.),
                        13.,
                        DIM,
                    )
                }
                for (k, &j) in items
                    .iter()
                    .skip(scroll_start(&items, selected, 5))
                    .take(5)
                    .enumerate()
                {
                    let Action::Item(i) = rows[j].1 else { continue };
                    let item = &d.items[i];
                    let r = Rect::new(x, 88. + k as f32 * 37., width, 36.);
                    if j == selected {
                        c.fill(r, 12., Color::white(0.05))
                    }
                    let dx = if notes { 10. } else { 40. };
                    if !notes {
                        let check = Rect::new(x + 11., r.y + 9., 18., 18.);
                        c.stroke(check, 9., 1.6, DIM);
                        if item.is_done() {
                            c.icon(glyph::CHECK, 12., check, TEXT)
                        }
                    }
                    let due = item
                        .remind_at
                        .map(|t| t.with_timezone(&Local).format("%a %-I:%M %p").to_string())
                        .unwrap_or_default();
                    label(
                        c,
                        &item.title,
                        Rect::new(
                            x + dx,
                            r.y,
                            width - dx - if due.is_empty() { 12. } else { 112. },
                            36.,
                        ),
                        14.,
                        if item.is_done() { DIM } else { TEXT },
                    );
                    c.text(
                        &due,
                        Font::text(12., 500),
                        Rect::new(r.right() - 110., r.y, 100., 36.),
                        Align::End,
                        SUB,
                    );
                    h.push((r, Action::Item(i)));
                }
            }
        }
        Page::Timers => {
            let wide = (w - 50.) * 0.484;
            let r = Rect::new(20., 44., wide, 176.);
            c.fill(r, 22., TILE);
            dial(c, h, r, state.minutes);
            let x = r.right() + 10.;
            let width = w - x - 20.;
            c.fill(Rect::new(x, 44., width, 36.), 18., TILE);
            for (k, name) in ["Once", "Every", "Daily", "Study"].iter().enumerate() {
                let r = Rect::new(x + k as f32 * width / 4. + 3., 47., width / 4. - 6., 30.);
                if k == state.mode {
                    button(c, h, r, name, Action::TimerMode(k), true)
                } else {
                    center(c, name, r, 13., SUB);
                    h.push((r, Action::TimerMode(k)));
                }
            }
            let field = Rect::new(x, 90., width, 36.);
            c.fill(field, 18., TILE);
            label(
                c,
                ["25m, 1h30, 3:30pm", "Every 45m", "9:00am", "25/5 × 4"][state.mode],
                field.inset(16., 0.),
                14.,
                SUB,
            );
            h.push((
                field,
                Action::Fill(["timer ", "every ", "daily ", "study "][state.mode].into()),
            ));
            label(
                c,
                "Type a time and an optional name",
                Rect::new(x + 6., 130., width - 6., 24.),
                12.,
                SUB,
            );
            for (k, m) in [60, 25].into_iter().enumerate() {
                button(
                    c,
                    h,
                    Rect::new(x + 70. * k as f32, 190., 62., 30.),
                    if m == 60 { "↻  1h" } else { "↻  25m" },
                    Action::StartMinutes(m),
                    false,
                )
            }
            let timers = indices(|a| matches!(a, Action::Timer(_)));
            for (k, &j) in timers
                .iter()
                .skip(scroll_start(&timers, selected, 4))
                .take(4)
                .enumerate()
            {
                if let Action::Timer(i) = rows[j].1 {
                    timer_line(
                        c,
                        h,
                        Rect::new(20., 230. + k as f32 * 68., w - 40., 60.),
                        state,
                        i,
                        false,
                        j == selected,
                    )
                }
            }
        }
        Page::Books => {
            let start = scroll_start(&files, selected, 6);
            let width = (w - 60.) / 3.;
            for k in 0..6 {
                let file = files.get(k + start).and_then(|j| match rows[*j].1 {
                    Action::File(i) => Some(i),
                    _ => None,
                });
                let r = Rect::new(
                    20. + (k % 3) as f32 * (width + 10.),
                    44. + (k / 3) as f32 * 156.,
                    width,
                    146.,
                );
                c.fill(r, 20., TILE);
                reading(c, h, r, state, file, k + start == 0);
                if file.is_none() {
                    break;
                }
            }
        }
        Page::Clipboard => {
            let history = state.clips.as_deref().unwrap_or_default();
            let list = indices(|a| matches!(a, Action::Clip(_)));
            label(
                c,
                "Clipboard history",
                Rect::new(20., 44., w - 234., 36.),
                16.,
                TEXT,
            );
            button(
                c,
                h,
                Rect::new(w - 216., 44., 196., 36.),
                if state.clips.is_some() {
                    "Stop and clear history"
                } else {
                    "Enable for this session"
                },
                Action::History,
                true,
            );
            if history.is_empty() {
                let r = Rect::new(20., 94., w - 40., 84.);
                c.fill(r, 20., TILE);
                center(
                    c,
                    if state.clips.is_some() {
                        "Copy text to see it here"
                    } else {
                        "History is off. Your clipboard stays private."
                    },
                    r,
                    14.,
                    SUB,
                );
            } else {
                let left = (w - 50.) * 0.56;
                c.fill(Rect::new(20., 92., left, 258.), 18., TILE);
                let active = match rows[selected].1 {
                    Action::Clip(i) => i,
                    _ => 0,
                };
                for (k, &j) in list
                    .iter()
                    .skip(scroll_start(&list, selected, 7))
                    .take(7)
                    .enumerate()
                {
                    let Action::Clip(i) = rows[j].1 else { continue };
                    let r = Rect::new(26., 98. + k as f32 * 35., left - 12., 32.);
                    if i == active {
                        c.fill(r, 12., LIT)
                    }
                    c.icon(glyph::CLIPBOARD, 13., Rect { w: 32., ..r }, SUB);
                    label(
                        c,
                        &history[i].replace(['\n', '\r'], " "),
                        Rect {
                            x: 62.,
                            w: r.w - 42.,
                            ..r
                        },
                        13.,
                        TEXT,
                    );
                    h.push((r, Action::PreviewClip(j)));
                }
                let r = Rect::new(left + 30., 92., w - left - 50., 258.);
                c.fill(r, 18., TILE);
                c.clip(r.inset(10., 12.), |c| {
                    c.para(
                        &history[active],
                        Font::text(14., 500),
                        Rect {
                            h: 166.,
                            ..r.inset(12., 12.)
                        },
                        TEXT,
                    );
                });
                label(
                    c,
                    &format!("{} characters", history[active].chars().count()),
                    Rect::new(r.x + 14., r.y + 184., r.w - 24., 18.),
                    12.,
                    DIM,
                );
                button(
                    c,
                    h,
                    Rect::new(r.x + 12., r.bottom() - 44., 80., 32.),
                    "Copy",
                    Action::Clip(active),
                    true,
                );
            }
        }
        Page::Tray => {
            let r = Rect::new(20., 44., w - 40., 138.);
            c.fill(r, 22., TILE);
            if files.is_empty() {
                c.icon(glyph::FOLDER, 28., Rect { h: 86., ..r }, TEXT);
                center(
                    c,
                    "Drag files here to keep them handy",
                    Rect {
                        y: 115.,
                        h: 28.,
                        ..r
                    },
                    15.,
                    TEXT,
                );
                center(
                    c,
                    "The originals don’t move.",
                    Rect {
                        y: 142.,
                        h: 20.,
                        ..r
                    },
                    12.,
                    DIM,
                );
            }
            let cap = ((w - 50.) / 110.).floor().max(1.) as usize;
            for (k, &j) in files
                .iter()
                .skip(scroll_start(&files, selected, cap))
                .take(cap)
                .enumerate()
            {
                let r = Rect::new(30. + 110. * k as f32, 54., 102., 118.);
                if j == selected {
                    c.fill(r, 15., LIT)
                }
                c.icon(glyph::FILE, 34., Rect { h: 82., ..r }, TEXT);
                center(
                    c,
                    rows[j].0.trim_start_matches("Tray    "),
                    Rect {
                        y: 133.,
                        h: 28.,
                        ..r
                    },
                    12.,
                    TEXT,
                );
                h.push((r, rows[j].1.clone()));
            }
            button(
                c,
                h,
                Rect::new(20., 195., 78., 36.),
                "+ Add",
                Action::Browse(false),
                false,
            );
            let actions = indices(|a| {
                matches!(
                    a,
                    Action::PickShare | Action::DisconnectShare | Action::Open(_)
                )
            });
            let width = (w - 128.) / actions.len().max(1) as f32;
            for (k, j) in actions.into_iter().enumerate() {
                button(
                    c,
                    h,
                    Rect::new(106. + k as f32 * width, 195., width - 6., 36.),
                    &rows[j].0,
                    rows[j].1.clone(),
                    false,
                );
            }
        }
        Page::Stats => {
            label(c, "Overview", Rect::new(20., 44., w - 165., 36.), 15., TEXT);
            button(
                c,
                h,
                Rect::new(w - 124., 44., 104., 34.),
                "Refresh",
                Action::Page(p),
                false,
            );
            let stats = indices(|a| matches!(a, Action::Idle));
            let width = (w - 56.) / 3.;
            for (k, i) in stats.into_iter().take(6).enumerate() {
                let r = Rect::new(
                    20. + (k % 3) as f32 * (width + 8.),
                    90. + (k / 3) as f32 * 105.,
                    width,
                    96.,
                );
                c.fill(r, 18., TILE);
                let (name, value) = rows[i].0.split_once("    ").unwrap_or((&rows[i].0, ""));
                label(
                    c,
                    name,
                    Rect {
                        h: 34.,
                        ..r.inset(12., 0.)
                    },
                    13.,
                    SUB,
                );
                let (number, rest) = value.split_once(' ').unwrap_or((value, ""));
                label(
                    c,
                    number,
                    Rect::new(r.x + 12., r.y + 29., r.w - 24., 36.),
                    27.,
                    TEXT,
                );
                label(
                    c,
                    rest,
                    Rect::new(r.x + 12., r.y + 64., r.w - 24., 21.),
                    12.,
                    SUB,
                );
            }
        }
        Page::Websites | Page::Videos => {
            let sites = indices(|a| matches!(a, Action::Open(_)));
            if p == Page::Websites {
                let r = Rect::new(20., 44., w - 40., 36.);
                c.fill(r, 18., TILE);
                label(c, "Any site, or search the web", r.inset(18., 0.), 14., SUB);
                h.push((r, Action::Fill("search ".into())));
            }
            let cols = if p == Page::Videos { 2 } else { 5 };
            let width = (w - 40. - 10. * (cols - 1) as f32) / cols as f32;
            for (k, i) in sites.iter().enumerate() {
                let r = Rect::new(
                    20. + (k % cols) as f32 * (width + 10.),
                    if p == Page::Videos { 44. } else { 92. } + (k / cols) as f32 * 86.,
                    width,
                    76.,
                );
                c.fill(r, 18., if selected == *i { LIT } else { TILE });
                c.icon(
                    if rows[*i].0 == "YouTube" || p == Page::Videos {
                        glyph::PLAY
                    } else {
                        glyph::GLOBE
                    },
                    22.,
                    Rect { h: 48., ..r },
                    TEXT,
                );
                center(
                    c,
                    &rows[*i].0,
                    Rect {
                        y: r.y + 44.,
                        h: 24.,
                        ..r
                    },
                    12.,
                    TEXT,
                );
                h.push((r, rows[*i].1.clone()));
            }
        }
        Page::Inbox | Page::Mirror => {
            let actions = indices(|a| !matches!(a, Action::Back));
            let mirror = p == Page::Mirror;
            let r = Rect::new(20., 44., w - 240., if mirror { 156. } else { 252. });
            c.fill(r, 22., TILE);
            c.icon(
                if mirror { '\u{e722}' } else { '\u{e715}' },
                32.,
                Rect { h: r.h - 48., ..r },
                TEXT,
            );
            center(
                c,
                if mirror {
                    "Camera is off"
                } else {
                    "Mail and chats"
                },
                Rect {
                    y: r.centre().1 + 4.,
                    h: 30.,
                    ..r
                },
                16.,
                TEXT,
            );
            center(
                c,
                if mirror {
                    "Start the camera to see your mirror."
                } else {
                    "Choose a service to open it in Nook."
                },
                Rect {
                    y: r.centre().1 + 34.,
                    h: 24.,
                    ..r
                },
                12.,
                DIM,
            );
            for (k, i) in actions.into_iter().enumerate() {
                let r = Rect::new(w - 210., 44. + k as f32 * 60., 190., 52.);
                c.fill(r, 16., if i == selected { LIT } else { TILE });
                center(
                    c,
                    rows[i].0.trim_start_matches("Inbox · "),
                    r.inset(7., 0.),
                    13.,
                    TEXT,
                );
                h.push((r, rows[i].1.clone()));
            }
        }
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn dimensions_follow_content() {
        let mut d = Data::default();
        let rows = Vec::new();
        assert_eq!(size(Page::Plan, &d, &rows), (708., 294.));
        assert_eq!(size(Page::Timers, &d, &rows), (670., 250.));
        for _ in 0..8 {
            submit("25m tea", &mut d, |_| false);
        }
        assert_eq!(size(Page::Timers, &d, &rows), (670., 522.));
        assert_eq!(scroll_start(&[0, 2, 4, 6, 8, 10], 10, 4), 2);
    }
    #[test]
    fn shelf_has_space_for_add_and_a_second_row() {
        let mut d = Data::default();
        for name in ["a.pdf", "b.pdf", "c.pdf"] {
            d.files.push(name.into())
        }
        let rows = Page::Books.rows(catalog(&d, false, &None), &d);
        assert_eq!(size(Page::Books, &d, &rows), (534., 366.));
    }
}

// Reuse the real shape actions, so setup and the keyboard always agree.
pub fn welcome(c: &mut Canvas, targets: &mut Targets, w: f32, selected: usize, step: usize) {
    let (title, subtitle, tips) = match step {
        0 => (
            "Nook lives behind your island",
            "Pick a shape below to get started, or take a quick tour.",
            [
                (
                    '\u{e7c9}',
                    "Point at it to open",
                    "Move to the island. Move away to close it.",
                ),
                (
                    glyph::PIN,
                    "Pin it to keep it open",
                    "Click the pin at the top right. Esc closes Nook.",
                ),
                (
                    glyph::KEYBOARD,
                    "Type anything",
                    "Press Ctrl + Alt + Space and start typing.",
                ),
            ],
        ),
        1 => (
            "Type anything",
            "Nook shows what it will do before you press Enter.",
            [
                (
                    glyph::TIMER,
                    "25m tea",
                    "Start a countdown. Click the timer to pause it.",
                ),
                (
                    glyph::LIST,
                    "todo call mum tomorrow 4pm",
                    "Save a task with a reminder in Plan.",
                ),
                (
                    glyph::ADD,
                    "note gate 12",
                    "Keep a note in the column beside your tasks.",
                ),
            ],
        ),
        2 => (
            "Keep your work close",
            "Your original files stay where they are.",
            [
                (
                    glyph::FOLDER,
                    "Drop files on the island",
                    "Find them in Tray. Right-click a file to share it.",
                ),
                (
                    glyph::FILE,
                    "Open a PDF in Book",
                    "Turn pages with the arrow keys. Nook remembers your page.",
                ),
                (
                    glyph::CLIPBOARD,
                    "Keep clipboard history",
                    "Turn this on in Clipboard for the current session.",
                ),
            ],
        ),
        _ => (
            "Make it yours",
            "Click your preferred shape. You can change it later in Settings.",
            [
                (
                    glyph::SETTINGS,
                    "Choose how Nook moves",
                    "Right-click the island to change the position, speed or shape.",
                ),
                (
                    glyph::MUSIC,
                    "Control Spotify",
                    "Play a track in Spotify, then open Music in Nook.",
                ),
                (
                    glyph::APPS,
                    "Connected apps",
                    "Find Flick, ClipSync and Tandem under More.",
                ),
            ],
        ),
    };
    label(c, title, Rect::new(20., 40., w - 40., 36.), 26., TEXT);
    label(c, subtitle, Rect::new(20., 78., w - 40., 24.), 14., SUB);
    let demo = Rect::new(20., 110., (w - 60.) * 0.46, 208.);
    c.fill(demo, 20., TILE);
    c.clip(demo, |c| {
        c.fill(Rect { h: 18., ..demo }, 6., WELL);
        let shape = Shape::ALL[selected.min(4)].0;
        let (sw, sh) = shape.size(false);
        let r = Rect::new(
            demo.centre().0 - sw / 2.,
            demo.y + if shape.attached() { 0. } else { 6. },
            sw,
            sh,
        );
        if shape.attached() {
            c.hanging(r, 12., Color::black(1.))
        } else {
            c.fill(r, sh / 2., Color::black(1.))
        }
        let tile = Rect::new(demo.x + 20., demo.y + 64., demo.w - 40., 100.);
        if step == 0 {
            c.icon('\u{e7c9}', 22., tile, TEXT)
        } else if step == 1 {
            c.fill(tile, 18., TILE);
            center(c, "25:00", tile, 35., TEXT)
        } else if step == 2 {
            c.icon(glyph::FOLDER, 40., tile, TEXT)
        } else {
            c.icon(glyph::SETTINGS, 38., tile, TEXT)
        }
    });
    let x = demo.right() + 20.;
    for (i, (g, name, info)) in tips.iter().enumerate() {
        let y = 112. + i as f32 * 69.;
        c.icon(*g, 18., Rect::new(x, y, 24., 24.), TEXT);
        label(c, name, Rect::new(x + 34., y, w - x - 54., 23.), 14., TEXT);
        c.para(
            info,
            Font::text(13., 500),
            Rect::new(x + 34., y + 24., w - x - 54., 42.),
            SUB,
        );
    }
    let slot = (w - 40.) / 5.;
    for (i, (shape, name)) in Shape::ALL.iter().enumerate() {
        let r = Rect::new(20. + slot * i as f32, 330., slot - 5., 66.);
        c.fill(r, 14., if selected == i { LIT } else { TILE });
        if selected == i {
            c.stroke(r, 14., 1.4, SUB)
        }
        let (sw, sh) = shape.size(false);
        let z = ((r.w - 12.) / sw).min(0.6);
        let b = Rect::new(
            r.centre().0 - sw * z / 2.,
            r.y + if shape.attached() {
                0.
            } else {
                18. - sh * z / 2.
            },
            sw * z,
            sh * z,
        );
        if shape.attached() {
            c.hanging(b, sh * z / 2., TEXT)
        } else {
            c.fill(b, sh * z / 2., TEXT)
        }
        center(
            c,
            name,
            Rect {
                y: r.y + 34.,
                h: 24.,
                ..r
            },
            12.,
            TEXT,
        );
        targets.push((r, Action::Pick(*shape)));
    }
    for k in 0..4 {
        c.fill(
            Rect::new(
                20. + 20. * k as f32,
                428.,
                if step == k { 16. } else { 5. },
                5.,
            ),
            2.5,
            if step == k { TEXT } else { FAINT },
        )
    }
    label(
        c,
        if step == 3 { "Set up" } else { "What it does" },
        Rect::new(110., 413., 180., 34.),
        12.,
        SUB,
    );
    if step > 0 {
        button(
            c,
            targets,
            Rect::new(w - 212., 414., 86., 32.),
            "Back",
            Action::Tour(step - 1),
            false,
        )
    }
    button(
        c,
        targets,
        Rect::new(w - 118., 414., 98., 32.),
        if step == 3 { "Done" } else { "Next  ›" },
        if step == 3 {
            Action::Pick(Shape::ALL[selected.min(4)].0)
        } else {
            Action::Tour(step + 1)
        },
        true,
    );
}
