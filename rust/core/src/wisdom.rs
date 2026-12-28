//! Short lines of wisdom: timeless ones, lines found in the books you're reading, and lines you keep yourself.

mod classics;

use crate::{Calendar, Date, Uuid};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet, HashSet};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Origin {
    Classic,
    Book,
    Saved,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Line {
    pub id: String,
    pub text: String,
    /// Who said it, or the book it came from.
    pub source: String,
    /// The page in the book, from 1.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub page: Option<i64>,
    pub origin: Origin,
}

impl Line {
    pub fn new(text: &str, source: &str, page: Option<i64>, origin: Origin) -> Self {
        Self { id: Uuid::new().to_string(), text: text.into(), source: source.into(), page, origin }
    }
    pub fn attribution(&self) -> String {
        self.page.map_or_else(|| self.source.clone(), |p| format!("{}, p. {p}", self.source))
    }
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct WisdomState {
    /// Lines you kept: typed, or selected in the reader.
    #[serde(default, deserialize_with = "crate::json::or_default")]
    pub saved: Vec<Line>,
    /// Lines found in pages you've read, up to a limit.
    #[serde(default, deserialize_with = "crate::json::or_default")]
    pub found: Vec<Line>,
    #[serde(default, deserialize_with = "crate::json::or_default")]
    pub shown: BTreeMap<String, Date>,
    /// "Not for me": never shown again.
    #[serde(default, deserialize_with = "crate::json::or_default")]
    pub hidden: BTreeSet<String>,
}

impl WisdomState {
    pub const FOUND: usize = 300;

    /// Adds lines found in a book, without ones already known. Returns the new ones.
    pub fn add_found(&mut self, lines: Vec<Line>) -> Vec<Line> {
        let mut seen: HashSet<String> = self.found.iter().chain(&self.saved).map(|l| key(&l.text)).collect();
        let fresh: Vec<Line> = lines.into_iter().filter(|l| seen.insert(key(&l.text))).collect();
        self.found.extend(fresh.iter().cloned());
        if self.found.len() > Self::FOUND {
            // The ones shown longest ago go first; ones never shown stay.
            let shown = &self.shown;
            let when = |l: &Line| shown.get(&l.id).copied().unwrap_or(Date::DISTANT_FUTURE).0;
            self.found.sort_by(|a, b| when(b).total_cmp(&when(a)));
            self.found.truncate(Self::FOUND);
        }
        fresh
    }
}

pub fn classics() -> Vec<Line> {
    let line = |(i, &(text, source)): (usize, &(&str, &str))| Line {
        id: format!("classic-{i}"),
        text: text.into(),
        source: source.into(),
        page: None,
        origin: Origin::Classic,
    };
    classics::CLASSICS.iter().enumerate().map(line).collect()
}

/// The line shown longest ago (never shown first). `pick` chooses among `n` equals.
pub fn next<'a>(pool: &'a [Line], state: &WisdomState, pick: impl FnOnce(usize) -> usize) -> Option<&'a Line> {
    let when = |l: &Line| state.shown.get(&l.id).copied().unwrap_or(Date::DISTANT_PAST);
    let left: Vec<&Line> = pool.iter().filter(|l| !state.hidden.contains(&l.id)).collect();
    let oldest = left.iter().map(|l| when(l)).min_by(|a, b| a.0.total_cmp(&b.0))?;
    let ties: Vec<&Line> = left.into_iter().filter(|l| when(l) == oldest).collect();
    ties.get(pick(ties.len()).min(ties.len() - 1)).copied()
}

/// The same line all day, a different one tomorrow.
pub fn of_the_day<'a>(pool: &'a [Line], hidden: &BTreeSet<String>, day: Date, cal: &Calendar) -> Option<&'a Line> {
    let mut lines: Vec<&Line> = pool.iter().filter(|l| !hidden.contains(&l.id)).collect();
    lines.sort_by(|a, b| a.id.cmp(&b.id));
    // A prime stride, so neighbours don't follow each other.
    let i = cal.day_number(day) as usize * 7919;
    (!lines.is_empty()).then(|| lines[i % lines.len()])
}

/// For spotting the same line twice whatever its quotes and spacing.
pub fn key(text: &str) -> String {
    text.to_lowercase().chars().filter(|c| c.is_alphanumeric()).collect()
}

/// A page's text made readable: words split across lines joined again, marks like [12] dropped, line breaks to spaces.
pub fn clean(text: &str) -> String {
    let c: Vec<char> = text.chars().collect();
    let mut out = String::with_capacity(text.len());
    let mut i = 0;
    while i < c.len() {
        let small = |i: usize| c.get(i).is_some_and(|c| c.is_lowercase());
        if c[i] == '-' && c.get(i + 1) == Some(&'\n') && i > 0 && small(i - 1) && small(i + 2) {
            i += 2;
            continue;
        }
        if c[i] == '[' {
            let digits = c[i + 1..].iter().take_while(|c| c.is_numeric()).count();
            if digits > 0 && c.get(i + 1 + digits) == Some(&']') {
                i += digits + 2;
                continue;
            }
        }
        out.push(c[i]);
        i += 1;
    }
    out.split_whitespace().collect::<Vec<_>>().join(" ")
}

const STORY: &str = " i i'm i've i'd i'll me my mine myself he she him his her hers himself herself he's she's they them their \
    theirs themselves they're they'd they'll they've was were had did said told asked became began came went took gave knew \
    saw wrote grew fell ran rose chose spoke broke drove drew flew forgot threw wore ";
const LEANING: &str = " and but so or then because this that these those it it's they he she his her also yes no well \
    obviously basically here there now which such if when as again still anyway first second third finally however \
    meanwhile later today once like ";

/// A sentence worth keeping on its own: short, general, and not leaning on what came before. Stories, questions, numbers
/// and names are left out. `names_someone` is asked last, as it is slow.
pub fn is_aphorism(s: &str, names_someone: impl FnOnce(&str) -> bool) -> bool {
    let words: Vec<&str> = s.split(' ').filter(|w| !w.is_empty()).collect();
    let capital = |w: &str| w.starts_with(char::is_uppercase);
    let shaped = (5..=30).contains(&words.len())
        && (capital(s) || s.starts_with('“'))
        && [".", ".”", "!"].iter().any(|e| s.ends_with(e))
        && !s.contains(|c: char| c.is_numeric() || c == '?' || c == '@')
        && !s.contains("http");
    if !shaped {
        return false;
    }
    let marks = |c: char| c.is_ascii_punctuation() || "“”‘’–—…".contains(c);
    let plain: Vec<String> =
        words.iter().map(|w| w.to_lowercase().replace('’', "'").trim_matches(marks).to_owned()).collect();
    let among = |list: &str, w: &str| list.contains(&format!(" {w} "));
    // First and third person and the past tense mean a story, not a principle.
    if plain.iter().any(|w| among(STORY, w))
        || among(LEANING, &plain[0])
        || (plain[0] == "for" && plain[1] == "example")
    {
        return false;
    }
    words[1..].iter().filter(|w| capital(w)).count() <= 2 && !names_someone(s)
}

/// The words of a page without its running heads and page numbers (lines with no small letters).
pub fn body(page: &str) -> String {
    clean(&page.lines().filter(|l| l.contains(char::is_lowercase)).collect::<Vec<_>>().join("\n"))
}
