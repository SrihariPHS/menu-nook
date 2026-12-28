//! Floating windows: a web page or a video, kept on top like picture in picture.

use crate::{Point, Rect, Uuid, fmt, link::Link, link::Site, link::x_sign_in};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FloatState {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub saved_frames: Option<BTreeMap<String, Rect>>,
    pub windows: Vec<FloatWindow>,
    pub bookmarks: Vec<Bookmark>,
}

impl Default for FloatState {
    fn default() -> Self {
        let mark = |t: &str, u: &str| Bookmark { title: t.into(), url: u.into() };
        Self {
            saved_frames: None,
            windows: vec![],
            bookmarks: vec![
                mark("X", "https://x.com/home"),
                mark("Pinterest", "https://www.pinterest.com/"),
                mark("YouTube", "https://m.youtube.com"),
            ],
        }
    }
}

impl FloatState {
    pub fn remember(&mut self, site: Site, frame: Rect) {
        if valid(&frame) && frame.width >= 230.0 && frame.height >= 138.0 {
            self.saved_frames.get_or_insert_default().insert(site.id().into(), frame);
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum FloatKind {
    /// A whole page you can scroll and click.
    Web,
    /// Only the video on a page, or a video file, with Nook's own subtitles.
    Video,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct FloatWindow {
    pub id: Uuid,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub site: Option<Site>,
    pub kind: FloatKind,
    pub url: String,
    pub title: String,
    /// On screen, from the bottom left, as AppKit has it.
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
    /// Stays above other windows, on every Space and over full-screen apps.
    pub pinned: bool,
    pub opacity: f64,
    /// The phone's layout, which reads better in a narrow window.
    pub mobile: bool,
    pub zoom: f64,
    /// Put away for now; the page stays as it was.
    pub hidden: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub subtitles: Option<String>,
}

impl FloatWindow {
    pub fn new(kind: FloatKind, url: &str) -> Self {
        Self {
            id: Uuid::new(),
            site: None,
            kind,
            url: url.into(),
            title: String::new(),
            x: 0.0,
            y: 0.0,
            width: 400.0,
            height: 640.0,
            pinned: true,
            opacity: 1.0,
            mobile: true,
            zoom: 1.0,
            hidden: false,
            subtitles: None,
        }
    }
    pub fn recover_x_sign_in(&mut self) -> bool {
        let stuck = self.kind == FloatKind::Web && Link::parse(&self.url).is_some_and(|l| x_sign_in::belongs_to_x(&l));
        if stuck {
            (self.site, self.title, self.url) = (Some(Site::X), "X".into(), x_sign_in::LOGIN.into());
        }
        stuck
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct Bookmark {
    pub title: String,
    pub url: String,
}

pub fn valid(r: &Rect) -> bool {
    [r.x, r.y, r.max_x(), r.max_y()].iter().all(|v| v.is_finite() && v.abs() < f64::from(i32::MAX))
        && r.width > 0.0
        && r.height > 0.0
}

/// Keeps the nearest edge where it is when a window turns between wide and tall.
pub fn fitted(frame: Rect, screen: Rect, aspect: Option<f64>) -> Rect {
    let (mut width, mut height) = (frame.width.min(screen.width), frame.height.min(screen.height));
    if let Some(a) = aspect.filter(|a| a.is_finite() && *a > 0.0) {
        width = width.min(screen.height * a);
        height = width / a;
    }
    let x = if frame.mid_x() > screen.mid_x() { frame.max_x() - width } else { frame.x };
    let y = if frame.mid_y() > screen.mid_y() { frame.max_y() - height } else { frame.y };
    Rect::new(x.min(screen.max_x() - width).max(screen.x), y.min(screen.max_y() - height).max(screen.y), width, height)
}

/// Top left, top right, bottom left, bottom right.
pub fn corner(corner: usize, size: (f64, f64), screen: Rect, margin: f64) -> Point {
    let (right, top) = (corner == 1 || corner == 3, corner < 2);
    Point::new(
        if right { screen.max_x() - size.0 - margin } else { screen.x + margin },
        if top { screen.max_y() - size.1 - margin } else { screen.y + margin },
    )
}

/// The corner a window ended up within `reach` of, if any.
pub fn snap(frame: Rect, screen: Rect, reach: f64) -> Option<Point> {
    let (left, right) = (frame.x - screen.x, screen.max_x() - frame.max_x());
    let (bottom, top) = (frame.y - screen.y, screen.max_y() - frame.max_y());
    if left.min(right) >= reach || top.min(bottom) >= reach {
        return None;
    }
    let c = if top < bottom { 0 } else { 2 } + usize::from(right < left);
    Some(corner(c, (frame.width, frame.height), screen, 16.0))
}

/// Option always wins, including when both keys are down.
pub fn snap_target(frame: Rect, screen: Rect, enabled: bool, option: bool, command: bool) -> Option<Rect> {
    if option || !(enabled || command) || !valid(&frame) || !valid(&screen) {
        return None;
    }
    let p = snap(frame, screen, if command { f64::INFINITY } else { 48.0 })?;
    Some(fitted(Rect { x: p.x, y: p.y, ..frame }, screen, None))
}

/// Leaves the title's grip on a screen even after a free drag. A grip across two displays is fine, so both of its ends
/// are looked at before the smallest move is chosen.
pub fn reachable(frame: Rect, screens: &[Rect]) -> Rect {
    if !valid(&frame) {
        return frame;
    }
    let half = (frame.width / 2.0).min(34.0);
    let height = frame.height.min(38.0);
    let grip = Rect::new(frame.mid_x() - half, frame.max_y() - height, 2.0 * half, height);
    let screens = || screens.iter().filter(|s| valid(s));
    let on = |x: f64| screens().any(|s| x >= s.x && x <= s.max_x() && grip.y >= s.y && grip.max_y() <= s.max_y());
    if on(grip.x) && on(grip.max_x()) {
        return frame;
    }
    let far = |r: &Rect| (r.x - frame.x).hypot(r.y - frame.y);
    screens()
        .map(|s| {
            let x = grip.x.max(s.x).min(s.max_x() - grip.width);
            let y = grip.y.max(s.y).min(s.max_y() - grip.height);
            frame.moved(x - grip.x, y - grip.y)
        })
        .min_by(|a, b| far(a).total_cmp(&far(b)))
        .unwrap_or(frame)
}

pub fn restored(saved: Rect, screen: Rect) -> Rect {
    let mut f =
        if valid(&saved) { saved } else { Rect::new(screen.max_x() - 412.0, screen.max_y() - 716.0, 396.0, 700.0) };
    f.width = f.width.max(230.0);
    f.height = f.height.max(138.0);
    fitted(f, screen, None)
}

pub fn radius(width: f64) -> f64 {
    (width * 0.052).clamp(17.0, 32.0)
}

/// Where a floating video is, as Nook's own controls show it.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct VideoStatus {
    pub time: f64,
    /// Nothing for a live stream, which has no end.
    pub duration: Option<f64>,
    pub paused: bool,
    pub rate: f64,
    pub muted: bool,
    /// An advert is playing.
    pub ad: bool,
}

impl VideoStatus {
    pub fn seek(&self, fraction: f64) -> Option<f64> {
        let d = self.duration.filter(|d| d.is_finite() && *d > 0.0)?;
        fraction.is_finite().then(|| fraction.clamp(0.0, 1.0) * d)
    }
    /// 0 to 1 along the video.
    pub fn progress(&self) -> f64 {
        self.duration.filter(|d| *d > 0.0).map_or(0.0, |d| (self.time / d).clamp(0.0, 1.0))
    }
}

/// `0:05`, `3:07`, `1:02:03`.
pub fn video_time(seconds: f64) -> String {
    if seconds.is_finite() && seconds < i64::MAX as f64 { fmt::hms(seconds.max(0.0) as i64) } else { "0:00".into() }
}

/// "1×", "1.5×", "0.75×".
pub fn video_rate(r: f64) -> String {
    let s = format!("{r:.2}");
    format!("{}×", s.trim_end_matches('0').trim_end_matches('.'))
}
