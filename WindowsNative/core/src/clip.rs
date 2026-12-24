//! Clipboard history: newest first, copies of the same thing counted once, pinned ones kept.

use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Clip {
    pub id: Uuid,
    #[serde(default)]
    pub text: Option<String>,
    #[serde(default)]
    pub files: Option<Vec<String>>,
    /// The app it was copied from.
    #[serde(default)]
    pub app: Option<String>,
    pub first: DateTime<Utc>,
    pub last: DateTime<Utc>,
    #[serde(default = "one")]
    pub count: u32,
    #[serde(default)]
    pub pinned: bool,
}

fn one() -> u32 {
    1
}

impl Clip {
    pub fn text(text: &str, app: Option<String>, now: DateTime<Utc>) -> Clip {
        Clip { id: Uuid::new_v4(), text: Some(text.to_owned()), files: None, app, first: now, last: now, count: 1, pinned: false }
    }
    pub fn files(files: Vec<String>, app: Option<String>, now: DateTime<Utc>) -> Clip {
        Clip { id: Uuid::new_v4(), text: None, files: Some(files), app, first: now, last: now, count: 1, pinned: false }
    }
    /// One line for the list.
    pub fn title(&self) -> String {
        if let Some(t) = &self.text {
            let line: String = t.chars().take(300).collect::<String>().trim().to_owned();
            return if line.is_empty() { "(spaces)".into() } else { line.replace("\r\n", " ⏎ ").replace('\n', " ⏎ ") };
        }
        if let Some(f) = &self.files {
            return f.iter().map(|p| p.rsplit(['\\', '/']).next().unwrap_or(p)).collect::<Vec<_>>().join(", ");
        }
        "Image".into()
    }
    pub fn same_content(&self, other: &Clip) -> bool {
        self.text == other.text && self.files == other.files
    }
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct History {
    #[serde(default)]
    pub clips: Vec<Clip>,
}

/// Longer than this isn't kept: it would be read and written again with every copy.
pub const LONGEST: usize = 1_000_000;

impl History {
    /// Copying something already here moves it to the top and counts it again. Past `keep`, the oldest unpinned
    /// clips go.
    pub fn add(&mut self, clip: Clip, keep: usize) {
        if let Some(i) = self.clips.iter().position(|c| c.same_content(&clip)) {
            let mut old = self.clips.remove(i);
            old.last = clip.last;
            old.count += 1;
            old.app = clip.app.or(old.app);
            self.clips.insert(0, old);
        } else {
            self.clips.insert(0, clip);
        }
        while self.clips.len() > keep {
            match self.clips.iter().rposition(|c| !c.pinned) {
                Some(i) => {
                    self.clips.remove(i);
                }
                None => break,
            }
        }
    }
    /// Pinned first, then the rest, newest first.
    pub fn ordered(&self) -> Vec<&Clip> {
        self.clips.iter().filter(|c| c.pinned).chain(self.clips.iter().filter(|c| !c.pinned)).collect()
    }
    pub fn matching(&self, query: &str) -> Vec<&Clip> {
        let q = query.trim().to_lowercase();
        if q.is_empty() {
            return self.ordered();
        }
        self.ordered()
            .into_iter()
            .filter(|c| {
                c.text.as_deref().map_or_else(|| c.title(), str::to_owned).to_lowercase().contains(&q)
                    || c.app.as_deref().unwrap_or("").to_lowercase().contains(&q)
            })
            .collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn history() {
        let now = Utc::now();
        let mut h = History::default();
        h.add(Clip::text("a", None, now), 2);
        h.add(Clip::text("b", None, now), 2);
        h.add(Clip::text("a", None, now), 2);
        assert_eq!(h.clips[0].text.as_deref(), Some("a"));
        assert_eq!(h.clips[0].count, 2);
        h.clips[1].pinned = true;
        h.add(Clip::text("c", None, now), 2);
        let texts: Vec<_> = h.ordered().iter().map(|c| c.text.clone().unwrap()).collect();
        assert_eq!(texts, ["b", "c"]);
    }
}
