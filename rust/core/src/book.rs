//! Everything Nook remembers about your PDFs.

use crate::{Date, Rect, Uuid};
use serde::{Deserialize, Deserializer, Serialize, Serializer};

/// Bytes, which Swift writes as base64.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Bytes(pub Vec<u8>);

const BASE64: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

impl Serialize for Bytes {
    fn serialize<S: Serializer>(&self, s: S) -> Result<S::Ok, S::Error> {
        let mut out = String::with_capacity(self.0.len().div_ceil(3) * 4);
        for c in self.0.chunks(3) {
            let n = c.iter().fold(0u32, |n, b| n << 8 | u32::from(*b)) << (8 * (3 - c.len()));
            for i in 0..4 {
                let digit = BASE64[(n >> (18 - 6 * i) & 63) as usize] as char;
                out.push(if i <= c.len() { digit } else { '=' });
            }
        }
        s.serialize_str(&out)
    }
}

impl<'de> Deserialize<'de> for Bytes {
    fn deserialize<D: Deserializer<'de>>(d: D) -> Result<Self, D::Error> {
        let text = String::deserialize(d)?;
        let (mut out, mut n, mut bits) = (Vec::with_capacity(text.len() * 3 / 4), 0u32, 0);
        for b in text.bytes().filter(|b| *b != b'=') {
            let v = BASE64.iter().position(|c| *c == b).ok_or_else(|| serde::de::Error::custom("not base64"))?;
            n = n << 6 | v as u32;
            bits += 6;
            if bits >= 8 {
                bits -= 8;
                out.push((n >> bits) as u8);
            }
        }
        Ok(Self(out))
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BookRecord {
    pub id: Uuid,
    pub title: String,
    /// Where it was last, to show and to fall back on when the bookmark can't find it.
    pub path: String,
    /// macOS's own bookmark, which survives the file being moved or renamed.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub bookmark: Option<Bytes>,
    pub page_index: i64,
    /// The point on the page at the top left of the view.
    pub point_x: f64,
    pub point_y: f64,
    /// Nothing: fits the window.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub scale: Option<f64>,
    pub page_count: i64,
    pub bookmarks: Vec<i64>,
    pub seconds_read: f64,
    pub pages_timed: i64,
    pub last_opened: Date,
}

impl BookRecord {
    pub fn new(title: &str, path: &str, page_index: i64, page_count: i64, last_opened: Date) -> Self {
        Self {
            id: Uuid::new(),
            title: title.into(),
            path: path.into(),
            bookmark: None,
            page_index,
            point_x: 0.0,
            point_y: 0.0,
            scale: None,
            page_count,
            bookmarks: vec![],
            seconds_read: 0.0,
            pages_timed: 0,
            last_opened,
        }
    }
    /// 0 to 1 through the book, counting this page as read.
    pub fn progress(&self) -> f64 {
        if self.page_count > 0 { (self.page_index + 1) as f64 / self.page_count as f64 } else { 0.0 }
    }
    pub fn seconds_per_page(&self) -> Option<f64> {
        (self.pages_timed >= 3).then_some(self.seconds_read / self.pages_timed as f64)
    }
    pub fn time_left(&self) -> Option<f64> {
        self.seconds_per_page().map(|s| s * (self.page_count - self.page_index - 1).max(0) as f64)
    }
    /// Time spent on one page. Skims (under 5 s) and walking away (over 10 min) don't count.
    pub fn record_page(&mut self, seconds: f64) {
        if (5.0..=600.0).contains(&seconds) {
            self.seconds_read += seconds;
            self.pages_timed += 1;
        }
    }
    pub fn toggle_bookmark(&mut self, page: i64) {
        match self.bookmarks.iter().position(|p| *p == page) {
            Some(i) => {
                self.bookmarks.remove(i);
            }
            None => self.bookmarks.push(page),
        }
        self.bookmarks.sort_unstable();
    }

    /// The PDF's own title, unless it's empty or a leftover file name ("Book_Final.indd", "Microsoft Word - draft.docx").
    pub fn title(metadata: Option<&str>, file: &str) -> String {
        let t = metadata.unwrap_or_default().trim();
        let ending = t.rsplit_once('.').map_or_else(String::new, |(_, e)| e.to_lowercase());
        let left_over = matches!(
            ending.as_str(),
            "indd" | "doc" | "docx" | "pdf" | "qxd" | "qxp" | "pages" | "rtf" | "txt" | "ppt" | "pptx" | "tex" | "dvi"
        );
        if t.is_empty() || t.starts_with("Microsoft Word - ") || left_over { file.into() } else { t.into() }
    }
}

pub const SHELF: usize = 6;

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct BookState {
    #[serde(rename = "currentID", default, skip_serializing_if = "Option::is_none")]
    pub current_id: Option<Uuid>,
    pub records: Vec<BookRecord>,
    /// The reader's window: x, y, width, height.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub frame: Option<Vec<f64>>,
    pub locked: bool,
    /// The books a swipe moves between, in the order you set. Missing in files from before the shelf: it starts as the
    /// most recent books.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub shelf: Option<Vec<Uuid>>,
}

impl BookState {
    pub fn record(&self, id: Uuid) -> Option<&BookRecord> {
        self.records.iter().find(|r| r.id == id)
    }
    pub fn current(&self) -> Option<&BookRecord> {
        self.current_id.and_then(|id| self.record(id))
    }
    pub fn recent(&self) -> Vec<&BookRecord> {
        let mut out: Vec<&BookRecord> = self.records.iter().collect();
        out.sort_by(|a, b| b.last_opened.0.total_cmp(&a.last_opened.0));
        out
    }
    pub fn upsert(&mut self, record: BookRecord) {
        match self.records.iter_mut().find(|r| r.id == record.id) {
            Some(r) => *r = record,
            None => self.records.push(record),
        }
    }
    /// The shelf as it stands: only books still in the library, six at most.
    pub fn shelf_ids(&self) -> Vec<Uuid> {
        let ids = self.shelf.clone().unwrap_or_else(|| self.recent().iter().map(|r| r.id).collect());
        ids.into_iter().filter(|id| self.record(*id).is_some()).take(SHELF).collect()
    }
    /// A book you open or add goes on the shelf. When it's full, it takes the place of the one you've gone longest
    /// without opening (never the one you're reading).
    pub fn shelve(&mut self, id: Uuid) {
        let mut ids = self.shelf_ids();
        if !ids.contains(&id) {
            let opened = |id: Uuid| self.record(id).map_or(Date::DISTANT_PAST, |r| r.last_opened).0;
            if ids.len() < SHELF {
                ids.push(id);
            } else if let Some(i) = (0..ids.len())
                .filter(|i| Some(ids[*i]) != self.current_id)
                .min_by(|a, b| opened(ids[*a]).total_cmp(&opened(ids[*b])))
            {
                ids[i] = id;
            }
        }
        self.shelf = Some(ids);
    }
    pub fn unshelve(&mut self, id: Uuid) {
        self.shelf = Some(self.shelf_ids().into_iter().filter(|i| *i != id).collect());
    }
    /// To `position`, from 0.
    pub fn move_to(&mut self, id: Uuid, position: i64) {
        let mut ids = self.shelf_ids();
        if let Some(from) = ids.iter().position(|i| *i == id) {
            ids.remove(from);
            ids.insert(position.clamp(0, ids.len() as i64) as usize, id);
            self.shelf = Some(ids);
        }
    }
    /// The book `by` steps along the shelf from the current one, going round. Nothing with fewer than two.
    pub fn stepped(&self, by: i64) -> Option<Uuid> {
        let ids = self.shelf_ids();
        if ids.len() < 2 {
            return None;
        }
        let here = self.current_id.and_then(|c| ids.iter().position(|i| *i == c));
        let i = here.map_or(if by > 0 { -1 } else { 0 }, |i| i as i64);
        Some(ids[(i + by).rem_euclid(ids.len() as i64) as usize])
    }
}

/// How the reader opens.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Style {
    /// Where you left it, or in the middle, as Quick Look does.
    #[default]
    QuickLook,
    /// Along the right edge, at full height.
    Drawer,
    /// Tall, with the rest of the screen dimmed.
    Focus,
}
impl Style {
    pub fn named(name: &str) -> Self {
        match name {
            "drawer" => Self::Drawer,
            "focus" => Self::Focus,
            _ => Self::QuickLook,
        }
    }

    /// Where the reader's window goes, with y counted up. `aspect` is how wide what it shows is for its height, `here` what
    /// is free of the screen it opens on, and `saved` where you left it: it goes back there if that is still on `screens`.
    pub fn frame(self, aspect: f64, here: Rect, saved: Option<&[f64]>, screens: &[Rect]) -> Rect {
        match self {
            Self::QuickLook => {
                if let Some(&[x, y, width, height]) = saved {
                    let seen = |s: &Rect| {
                        let across = s.max_x().min(x + width) - s.x.max(x);
                        across > 100.0 && s.max_y().min(y + height) > s.y.max(y)
                    };
                    if screens.iter().any(seen) {
                        return Rect::new(x, y, width, height);
                    }
                }
                let h = here.height * 0.8;
                let w = (here.width * 0.9).min(h * aspect + 24.0);
                Rect::new(here.mid_x() - w / 2.0, here.mid_y() - h / 2.0, w, h)
            }
            Self::Drawer => {
                let w = (here.width * 0.36).max(420.0).min(here.width - 40.0);
                Rect::new(here.max_x() - w - 10.0, here.y + 10.0, w, here.height - 20.0)
            }
            Self::Focus => {
                let h = here.height - 40.0;
                let w = (here.width - 80.0).min(h * aspect + 24.0);
                Rect::new(here.mid_x() - w / 2.0, here.y + 20.0, w, h)
            }
        }
    }
}
