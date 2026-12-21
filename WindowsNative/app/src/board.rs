//! Home follows HomeTile.usual (6:9:5:7) and StripLead/StripTail on macOS.
use super::*;
use chrono::Timelike;
use gfx::Canvas;

pub struct Board {
    pub slots: Vec<(usize, Rect)>,
    pub strip: Vec<(usize, Rect)>,
    pub more: Rect,
    pub pin: Rect,
    pub date: Rect,
}
impl Board {
    pub fn new(rows: &Rows, w: f32) -> Self {
        let unit = (w - 32. - 30.) / 27.;
        let date = Rect::new(16., 44., 6. * unit, 182.);
        let timer = Rect::new(date.right() + 10., 44., 9. * unit, 182.);
        let book = Rect::new(timer.right() + 10., 44., 5. * unit, 182.);
        let plan = Rect::new(book.right() + 10., 44., 7. * unit, 86.);
        let clip = Rect { y: 140., ..plan };
        let mut slots = vec![];
        let mut strip = vec![];
        let step = ((w - 280.) / 5.).clamp(24., 37.);
        let mut x = (w - 5. * step) / 2.;
        for (i, (_, a)) in rows.iter().enumerate() {
            let tile = match a {
                Action::Page(Page::Timers) => Some(timer),
                Action::Page(Page::Books) => Some(book),
                Action::Page(Page::Plan) => Some(plan),
                Action::Page(Page::Clipboard) => Some(clip),
                _ => None,
            };
            if let Some(r) = tile {
                slots.push((i, r));
            }
            if matches!(a, Action::Settings) {
                strip.push((i, Rect::new(w - 82., 4., 34., 34.)));
            }
        }
        // The Mac strip keeps just the five usual tools. Everything else is under More.
        for name in ["Timers", "Plan", "Clipboard", "Book", "Spotify"] {
            if let Some(i) = rows.iter().position(|(_, a)| a.home_id() == Some(name)) {
                strip.push((i, Rect::new(x, 4., step, 34.)));
                x += step;
            }
        }
        Self {
            slots,
            strip,
            date,
            more: Rect::new(w - 120., 4., 34., 34.),
            pin: Rect::new(w - 46., 4., 34., 34.),
        }
    }
    pub fn hit(&self, p: (f32, f32)) -> Option<usize> {
        self.slots
            .iter()
            .chain(&self.strip)
            .find(|(_, r)| r.contains(p))
            .map(|(i, _)| *i)
    }
    pub fn draw(
        &self,
        c: &mut Canvas,
        rows: &Rows,
        selected: usize,
        d: &Data,
        clips: &Option<Vec<String>>,
        pinned: bool,
    ) {
        let now = Local::now();
        let greeting = match now.hour() {
            5..=11 => "Good morning",
            12..=16 => "Good afternoon",
            17..=21 => "Good evening",
            _ => "Good night",
        };
        c.text(
            greeting,
            Font::text(13., 600),
            Rect::new(20., 4., 134., 34.),
            Align::Start,
            Color::white(0.87),
        );
        for &(index, r) in &self.strip {
            let a = &rows[index].1;
            if selected == index {
                c.fill(r.inset(2., 2.), 15., LIT)
            }
            if let Some(icon) = a.icon() {
                c.icon(icon, 15., r, if selected == index { TEXT } else { DIM })
            }
        }
        if !self.strip.iter().any(|(i, _)| *i == selected) {
            c.fill(self.more, 17., LIT)
        }
        c.icon('\u{e712}', 17., self.more, DIM);
        c.icon(glyph::PIN, 15., self.pin, if pinned { TEXT } else { DIM });
        let r = self.date;
        for (line, y, size) in [
            (now.format("%H:%M").to_string(), 8., 32.),
            (now.format("%-d").to_string(), 86., 36.),
            (now.format("%A").to_string(), 129., 14.),
            (now.format("%B").to_string(), 148., 14.),
        ] {
            c.text(
                &line,
                Font::text(size, 650),
                Rect::new(r.x + 8., r.y + y, r.w - 8., size + 6.),
                Align::Start,
                TEXT,
            );
        }
        for &(i, r) in &self.slots {
            let a = &rows[i].1;
            c.fill(r, 20., if selected == i { LIT } else { WELL });
            let inner = r.inset(14., 12.);
            match a {
                Action::Page(Page::Timers) => {
                    let active = d.timers.first();
                    let time = active
                        .map(|t| fmt::clock(t.left(Utc::now())))
                        .unwrap_or_else(|| "25:00".into());
                    let label = active
                        .map(|t| t.title().to_string())
                        .unwrap_or_else(|| "Timer".into());
                    c.text(
                        &label,
                        Font::text(14., 600),
                        Rect { h: 24., ..inner },
                        Align::Start,
                        DIM,
                    );
                    c.text(
                        &time,
                        Font::text((r.w / 5.).min(if time.len() > 5 { 31. } else { 46. }), 600),
                        r,
                        Align::Center,
                        TEXT,
                    );
                    let b = Rect::new(r.centre().0 - 17., r.bottom() - 49., 34., 34.);
                    c.fill(b, 17., LIT);
                    c.icon(
                        glyph::TIMER,
                        17.,
                        b,
                        if active.is_some() { ORANGE } else { TEXT },
                    );
                }
                Action::Page(Page::Books) => {
                    let title = d
                        .files
                        .iter()
                        .find(|s| pdf(s))
                        .and_then(|p| std::path::Path::new(p).file_stem())
                        .and_then(|s| s.to_str())
                        .unwrap_or("Add a PDF");
                    c.icon('\u{e82d}', 30., Rect { h: 100., ..inner }, TEXT);
                    c.text(
                        "Book",
                        Font::text(14., 600),
                        Rect {
                            y: r.bottom() - 66.,
                            h: 24.,
                            ..inner
                        },
                        Align::Center,
                        TEXT,
                    );
                    c.text(
                        title,
                        Font::text(12., 500),
                        Rect {
                            y: r.bottom() - 42.,
                            h: 22.,
                            ..inner
                        },
                        Align::Center,
                        DIM,
                    );
                }
                _ => {
                    let (name, value) = if matches!(a, Action::Page(Page::Plan)) {
                        (
                            "Plan",
                            d.items
                                .iter()
                                .find(|p| !p.is_done())
                                .map(|p| p.title.clone())
                                .unwrap_or_else(|| "Add a to-do".into()),
                        )
                    } else {
                        (
                            "Clipboard",
                            clips
                                .as_ref()
                                .map(|v| format!("{} saved", v.len()))
                                .unwrap_or_else(|| "History is off".into()),
                        )
                    };
                    c.icon(
                        a.icon().unwrap(),
                        14.,
                        Rect {
                            w: 18.,
                            h: 23.,
                            ..inner
                        },
                        DIM,
                    );
                    c.text(
                        name,
                        Font::text(13., 600),
                        Rect::new(inner.x + 23., inner.y, inner.w - 23., 23.),
                        Align::Start,
                        DIM,
                    );
                    c.text(
                        &value,
                        Font::text(15., 600),
                        Rect {
                            y: inner.y + 28.,
                            h: 28.,
                            ..inner
                        },
                        Align::Start,
                        TEXT,
                    );
                }
            }
        }
        let hint = if rows[selected].1.home_id().is_none() {
            rows[selected].0.as_str()
        } else {
            rows[selected].0.split(" · ").next().unwrap_or("")
        };
        c.text(
            hint,
            Font::text(12., 500),
            Rect::new(18., 229., self.pin.right() - 36., 24.),
            Align::Center,
            DIM,
        );
    }
}

pub fn cell(index: usize, width: f32, settings: bool) -> Rect {
    if settings && index < 5 {
        let w = (width - 60.) / 5.;
        return Rect::new(14. + index as f32 * (w + 8.), 55., w, 88.);
    }
    let n = if settings { index - 5 } else { index };
    let w = (width - 36.) / 2.;
    Rect::new(
        14. + (n % 2) as f32 * (w + 8.),
        if settings { 151. } else { 55. } + (n / 2) as f32 * 61.,
        w,
        53.,
    )
}
pub fn hit(
    point: (f32, f32),
    width: f32,
    settings: bool,
    start: usize,
    len: usize,
) -> Option<usize> {
    (0..if settings { 11 } else { 8 })
        .find(|i| cell(*i, width, settings).contains(point))
        .map(|i| {
            if settings && i < 5 {
                i
            } else {
                start + i - if settings { 5 } else { 0 }
            }
        })
        .filter(|i| *i < len)
}
pub fn cards(
    c: &mut Canvas,
    rows: &Rows,
    start: usize,
    selected: usize,
    width: f32,
    settings: bool,
    title: &str,
    page: Option<Page>,
    pinned: bool,
) {
    let strip = page.is_some() && width >= 600.;
    if strip {
        for (a, r) in shortcuts(width) {
            if matches!(a,Action::Page(p) if Some(p)==page) {
                c.fill(r.inset(1., 4.), 16., LIT)
            }
            c.icon(a.icon().unwrap(), 15., r, TEXT);
        }
        c.icon(
            glyph::SETTINGS,
            15.,
            Rect::new(width - 87., 6., 34., 40.),
            DIM,
        );
    }
    c.icon(glyph::BACK, 15., Rect::new(12., 6., 34., 40.), DIM);
    c.text(
        title,
        Font::text(15., 600),
        Rect::new(
            54.,
            6.,
            if strip {
                width / 2. - 144.
            } else {
                width - 194.
            },
            40.,
        ),
        Align::Start,
        TEXT,
    );
    c.icon(
        glyph::PIN,
        15.,
        Rect::new(width - 50., 6., 36., 40.),
        if pinned { TEXT } else { DIM },
    );
    let fixed_count = if settings { 5 } else { 0 };
    let page_size = if settings { 6 } else { 8 };
    if rows.len() > fixed_count + page_size {
        let page = (start - fixed_count) / page_size + 1;
        let total = (rows.len() - fixed_count).div_ceil(page_size);
        c.text(
            &format!("{page} / {total}"),
            Font::text(12., 500),
            Rect::new(width - 175., 6., 86., 40.),
            Align::Center,
            DIM,
        );
    }
    for (i, (label, a)) in rows.iter().enumerate() {
        let fixed = settings && i < 5;
        if !fixed && !(start..start + if settings { 6 } else { 8 }).contains(&i) {
            continue;
        }
        let r = cell(
            if fixed {
                i
            } else {
                i - start + if settings { 5 } else { 0 }
            },
            width,
            settings,
        );
        c.fill(r, 16., if i == selected { LIT } else { WELL });
        if let Action::Pick(shape) = a {
            let (w, h) = shape.size(false);
            let z = ((r.w - 18.) / w).min(0.62);
            let preview = Rect::new(
                r.centre().0 - w * z / 2.,
                if shape.attached() {
                    r.y
                } else {
                    r.y + 24. - h * z / 2.
                },
                w * z,
                h * z,
            );
            if shape.attached() {
                c.hanging(preview, h * z / 2., TEXT)
            } else {
                c.fill(preview, h * z / 2., TEXT)
            }
            if label.starts_with('●') {
                c.stroke(r, 16., 1.5, Color::white(0.75))
            }
            c.text(
                label.trim_start_matches(['○', '●', ' ']),
                Font::text(13., 600),
                Rect::new(r.x, r.y + 45., r.w, 34.),
                Align::Center,
                TEXT,
            );
        } else {
            let x = if let Some(icon) = a.icon() {
                c.icon(icon, 16., Rect::new(r.x + 10., r.y, 28., r.h), DIM);
                r.x + 44.
            } else {
                r.x + 16.
            };
            let b = Rect::new(x, r.y, r.right() - x - 12., r.h);
            if let Some((name, detail)) = label.split_once(" · ") {
                c.text(
                    name,
                    Font::text(14., 600),
                    Rect {
                        y: r.y + 5.,
                        h: 22.,
                        ..b
                    },
                    Align::Start,
                    TEXT,
                );
                c.text(
                    detail,
                    Font::text(12., 500),
                    Rect {
                        y: r.y + 26.,
                        h: 20.,
                        ..b
                    },
                    Align::Start,
                    DIM,
                );
            } else {
                c.text(label, Font::text(14., 550), b, Align::Start, TEXT)
            }
        }
    }
}

pub fn shortcuts(width: f32) -> [(Action, Rect); 5] {
    let mut x = width / 2. - 85.;
    [
        Action::Page(Page::Timers),
        Action::Page(Page::Plan),
        Action::Page(Page::Clipboard),
        Action::Page(Page::Books),
        Action::Spotify,
    ]
    .map(|a| {
        let r = Rect::new(x, 6., 34., 40.);
        x += 34.;
        (a, r)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn tile_and_strip_hits_follow_actions_after_reordering() {
        let mut rows: Rows = shortcuts(680.)
            .into_iter()
            .map(|(a, _)| (String::new(), a))
            .collect();
        rows.push((String::new(), Action::Settings));
        rows.reverse();
        for width in [440., 640., 910.] {
            let b = Board::new(&rows, width);
            assert_eq!(b.slots.len(), 4);
            assert_eq!(b.strip.len(), 6);
            for &(i, r) in b.slots.iter().chain(&b.strip) {
                assert!(r.x >= 0. && r.right() <= width);
                assert_eq!(b.hit(r.centre()), Some(i));
                assert!(!b.more.contains(r.centre()) && !b.pin.contains(r.centre()));
            }
            assert_eq!(b.hit(b.date.centre()), None);
            assert_eq!(b.hit(b.more.centre()), None);
            assert_eq!(b.hit(b.pin.centre()), None);
        }
    }
    #[test]
    fn later_pages_keep_shape_previews_and_ignore_empty_cells() {
        for width in [440., 680.] {
            for i in 0..11 {
                assert_eq!(
                    hit(cell(i, width, true).centre(), width, true, 11, 17),
                    Some(if i < 5 { i } else { i + 6 })
                );
            }
            for i in 0..8 {
                assert_eq!(
                    hit(cell(i, width, false).centre(), width, false, 8, 14),
                    (i < 6).then_some(i + 8)
                );
            }
            assert_eq!(hit((width / 2., 75.), width, false, 0, 8), None);
        }
    }
}
