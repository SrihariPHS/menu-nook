//! What you copied: text, files, or a picture (kept as a PNG beside the history file).

use crate::{Date, Uuid};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use unicode_normalization::UnicodeNormalization;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Clip {
    pub id: Uuid,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub text: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub files: Option<Vec<String>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub image: Option<String>,
    /// The app it was copied from.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub app: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub bundle: Option<String>,
    pub first: Date,
    pub last: Date,
    pub count: i64,
    pub pinned: bool,
    /// The text in a picture, once Nook has looked: empty when there is none.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub words: Option<String>,
}

impl Clip {
    pub fn text(text: &str, now: Date) -> Self {
        Self { text: Some(text.into()), ..Self::empty(now) }
    }
    pub fn files(files: Vec<String>, now: Date) -> Self {
        Self { files: Some(files), ..Self::empty(now) }
    }
    pub fn image(name: &str, now: Date) -> Self {
        Self { image: Some(name.into()), ..Self::empty(now) }
    }
    fn empty(now: Date) -> Self {
        Self {
            id: Uuid::new(),
            text: None,
            files: None,
            image: None,
            app: None,
            bundle: None,
            first: now,
            last: now,
            count: 1,
            pinned: false,
            words: None,
        }
    }

    /// One line for the list.
    pub fn title(&self) -> String {
        if let Some(text) = &self.text {
            let start: String = text.chars().take(300).collect();
            let line = start.trim();
            return if line.is_empty() { "(spaces)".into() } else { line.replace('\n', " ⏎ ") };
        }
        match &self.files {
            Some(f) => f.iter().map(|f| last_part(f)).collect::<Vec<_>>().join(", "),
            None => "Image".into(),
        }
    }
    /// The same thing, whatever the app or time.
    pub fn same(&self, other: &Clip) -> bool {
        same_words(self.text.as_deref(), other.text.as_deref())
            && self.files == other.files
            && self.image.is_none()
            && other.image.is_none()
    }
}

/// é can be one letter or an e with an accent after it. They read the same, so they are.
fn same_words(a: Option<&str>, b: Option<&str>) -> bool {
    match (a, b) {
        (Some(a), Some(b)) => a == b || !(a.is_ascii() || b.is_ascii()) && a.nfd().eq(b.nfd()),
        _ => a == b,
    }
}
/// Letters as they are compared when searching: small, ß as ss, and accents written one way.
fn plain(text: &str) -> String {
    if text.is_ascii() { text.to_ascii_lowercase() } else { text.to_lowercase().replace('ß', "ss").nfc().collect() }
}

/// A path's file name.
pub fn last_part(path: &str) -> &str {
    path.trim_end_matches('/').rsplit('/').next().unwrap_or(path)
}

/// Longer than this isn't kept: it would be read and written again with every copy.
pub const LONGEST: usize = 1_000_000;

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct ClipHistory {
    pub clips: Vec<Clip>,
}

impl ClipHistory {
    /// Newest first. Copying something already here moves it to the top and counts it again (keeping where it first came
    /// from). Past `keep`, the oldest that aren't pinned go; returns them so their pictures can be removed.
    pub fn add(&mut self, clip: Clip, keep: usize) -> Vec<Clip> {
        let new = match self.clips.iter().position(|c| c.same(&clip)) {
            Some(i) => {
                let mut old = self.clips.remove(i);
                old.last = clip.last;
                old.count += 1;
                old
            }
            None => clip,
        };
        self.clips.insert(0, new);
        self.trim(keep)
    }

    /// Something copied a while ago on another device goes in at its own time. What is here already stays as it is.
    pub fn insert(&mut self, clip: Clip, keep: usize) -> Vec<Clip> {
        if self.clips.iter().any(|c| c.same(&clip)) {
            return Vec::new();
        }
        let at = self.clips.iter().position(|c| c.last <= clip.last).unwrap_or(self.clips.len());
        self.clips.insert(at, clip);
        self.trim(keep)
    }

    fn trim(&mut self, keep: usize) -> Vec<Clip> {
        let mut dropped = Vec::new();
        while self.clips.len() > keep
            && let Some(i) = self.clips.iter().rposition(|c| !c.pinned)
        {
            dropped.push(self.clips.remove(i));
        }
        dropped
    }

    /// Pinned first, then the rest, newest first.
    pub fn ordered(&self) -> Vec<&Clip> {
        self.clips.iter().filter(|c| c.pinned).chain(self.clips.iter().filter(|c| !c.pinned)).collect()
    }

    pub fn matching(&self, query: &str) -> Vec<&Clip> {
        let q = plain(query.trim());
        let has = |t: &str| plain(t).contains(&q);
        self.ordered()
            .into_iter()
            .filter(|c| {
                q.is_empty()
                    || c.text.as_deref().map_or_else(|| has(&c.title()), has)
                    || c.app.as_deref().is_some_and(has)
                    || c.words.as_deref().is_some_and(has)
            })
            .collect()
    }

    /// The apps things came from (bundle id and name), the most used first.
    pub fn apps(&self) -> Vec<(String, String)> {
        let mut found: HashMap<&str, (usize, &str)> = HashMap::new();
        for c in &self.clips {
            if let Some(b) = &c.bundle {
                let e = found.entry(b).or_insert((0, ""));
                *e = (e.0 + 1, c.app.as_deref().unwrap_or(b));
            }
        }
        let mut out: Vec<_> = found.into_iter().collect();
        out.sort_by(|a, b| b.1.0.cmp(&a.1.0).then_with(|| a.0.cmp(b.0)));
        out.into_iter().map(|(b, (_, n))| (b.into(), n.into())).collect()
    }

    /// Several as one, in the order you copied them. Nothing when there is no text among them.
    pub fn joined(&self, ids: &[Uuid]) -> Option<String> {
        let ids: HashSet<&Uuid> = ids.iter().collect();
        let mut chosen: Vec<&Clip> = self.clips.iter().filter(|c| ids.contains(&c.id)).collect();
        chosen.sort_by(|a, b| a.last.0.total_cmp(&b.last.0));
        let words = |c: &Clip| {
            let files = || c.files.as_ref().map(|f| f.join("\n"));
            c.text.clone().or_else(files).or_else(|| c.words.clone().filter(|w| !w.is_empty()))
        };
        let parts: Vec<String> = chosen.into_iter().filter_map(words).collect();
        (!parts.is_empty()).then(|| parts.join("\n"))
    }
}

/// The same words, written another way.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TextStyle {
    Upper,
    Lower,
    Title,
    Line,
}

impl TextStyle {
    pub const ALL: [TextStyle; 4] = [Self::Upper, Self::Lower, Self::Title, Self::Line];
    pub fn label(self) -> &'static str {
        match self {
            Self::Upper => "UPPER CASE",
            Self::Lower => "lower case",
            Self::Title => "Capitalise Each Word",
            Self::Line => "On one line",
        }
    }
    pub fn apply(self, text: &str) -> String {
        // Only the first letter is touched: "NASA" and "don’t" stay as they are.
        let word = |w: &str| {
            let mut c = w.chars();
            c.next().map_or_else(String::new, |f| f.to_uppercase().chain(c).collect::<String>())
        };
        match self {
            Self::Upper => text.to_uppercase(),
            Self::Lower => text.to_lowercase(),
            Self::Title => text.split(' ').map(word).collect::<Vec<_>>().join(" "),
            Self::Line => text.split_whitespace().collect::<Vec<_>>().join(" "),
        }
    }
}
