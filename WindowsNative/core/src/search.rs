//! How a few typed letters find a thing by name (a port of the Mac's `TypedSearch`). The same letters always
//! give the same answer, and what you picked for them last time comes first.

use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use unicode_normalization::UnicodeNormalization;

/// Letters and numbers only, without case or accents.
pub fn words(text: &str) -> Vec<String> {
    let folded: String = text
        .nfd()
        .filter(|c| !unicode_normalization::char::is_combining_mark(*c))
        .flat_map(char::to_lowercase)
        .collect();
    folded
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty())
        .map(str::to_owned)
        .collect()
}

/// Below this a match is a guess (a slip of a key, letters in order): fine for a word, not ahead of a sentence.
pub const SURE: i32 = 40;

/// How well a name answers what was typed, or `None` when it doesn't. `also` is other names for it.
pub fn score(typed: &str, name: &str, also: &[&str]) -> Option<i32> {
    let want = words(typed);
    let parts = words(name);
    let others: Vec<Vec<String>> = also.iter().map(|a| words(a)).collect();
    let whole: String = want.concat();
    let plain: String = parts.concat();
    if whole.is_empty() {
        return None;
    }
    let n = whole.chars().count();
    if plain == whole {
        return Some(100);
    }
    if others.iter().any(|o| o.concat() == whole) {
        return Some(95);
    }
    if n >= 4 && stem(&whole) == stem(&plain) {
        return Some(92);
    }
    if plain.starts_with(&whole) {
        return Some(90);
    }
    let all = |list: &[&String]| want.iter().all(|w| list.iter().any(|p| p.starts_with(w.as_str())));
    let part_refs: Vec<&String> = parts.iter().collect();
    let mut every: Vec<&String> = parts.iter().collect();
    every.extend(others.iter().flatten());
    if all(&part_refs) {
        return Some(75);
    }
    if n > 1 {
        let initials: String = parts.iter().filter_map(|p| p.chars().next()).collect();
        if initials.starts_with(&whole) {
            return Some(65);
        }
    }
    if others.iter().any(|o| o.concat().starts_with(&whole)) {
        return Some(60);
    }
    if all(&every) {
        return Some(40);
    }
    let near = |list: &[&String]| want.iter().all(|w| list.iter().any(|p| close(w, p)));
    if near(&part_refs) {
        return Some(35);
    }
    if near(&every) {
        return Some(30);
    }
    if n > 2 && plain.contains(&whole) {
        return Some(20);
    }
    if n > 2 && want.len() == 1 {
        if let Some(span) = in_order(&whole, &plain) {
            if span <= n + n / 2 + 1 {
                return Some(15);
            }
        }
    }
    None
}

/// The same word, its ending aside, or one slip away from how it starts: a letter wrong, missing, doubled or two
/// swapped (two for long words). Short words must be exact, or anything would match.
pub fn close(w: &str, target: &str) -> bool {
    if target.starts_with(w) {
        return true;
    }
    let a: Vec<char> = w.chars().collect();
    if a.len() >= 4 && stem(w) == stem(target) {
        return true;
    }
    if a.len() < 4 {
        return false;
    }
    let allowed = if a.len() >= 8 { 2 } else { 1 };
    let t: Vec<char> = target.chars().collect();
    let shortest = 1.max(a.len().saturating_sub(allowed));
    let longest = t.len().min(a.len() + 1);
    if shortest > longest {
        return false;
    }
    (shortest..=longest).any(|n| distance(&a, &t[..n], allowed) <= allowed)
}

pub fn stem(w: &str) -> String {
    let n = w.chars().count();
    for ending in ["ings", "ing", "ies", "es", "ed", "s"] {
        if n > ending.len() + 2 && w.ends_with(ending) {
            let base = &w[..w.len() - ending.len()];
            return if ending == "ies" { format!("{base}y") } else { base.to_owned() };
        }
    }
    w.to_owned()
}

/// Edits between two short words, counting a swap of neighbours as one. Stops early past `limit`.
pub fn distance(a: &[char], b: &[char], limit: usize) -> usize {
    if a.len().abs_diff(b.len()) > limit {
        return limit + 1;
    }
    if a.is_empty() || b.is_empty() {
        return a.len().max(b.len());
    }
    let mut before = vec![0usize; b.len() + 1];
    let mut row: Vec<usize> = (0..=b.len()).collect();
    let mut now = row.clone();
    for i in 1..=a.len() {
        now[0] = i;
        let mut best = now[0];
        for j in 1..=b.len() {
            let cost = usize::from(a[i - 1] != b[j - 1]);
            now[j] = (row[j] + 1).min(now[j - 1] + 1).min(row[j - 1] + cost);
            if i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1] {
                now[j] = now[j].min(before[j - 2] + 1);
            }
            best = best.min(now[j]);
        }
        if best > limit {
            return limit + 1;
        }
        before = std::mem::replace(&mut row, now.clone());
    }
    row[b.len()]
}

/// How far into `text` the letters of `typed` run, in order and starting with its first letter.
pub fn in_order(typed: &str, text: &str) -> Option<usize> {
    let t: Vec<char> = text.chars().collect();
    let mut chars = typed.chars();
    let first = chars.next()?;
    if t.first() != Some(&first) {
        return None;
    }
    let mut at = 0usize;
    let mut used = 0usize;
    for c in typed.chars() {
        let found = t[at..].iter().position(|&x| x == c)? + at;
        used = found + 1;
        at = found + 1;
    }
    Some(used)
}

/// What was chosen for what was typed, kept on this PC.
#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq)]
pub struct Habits {
    #[serde(default)]
    picks: HashMap<String, String>,
    /// Oldest first, so the list can't grow for ever.
    #[serde(default)]
    order: Vec<String>,
}

impl Habits {
    const MOST: usize = 300;
    fn key(typed: &str) -> String {
        words(typed).join(" ")
    }
    pub fn chose(&mut self, id: &str, typed: &str) {
        let key = Self::key(typed);
        if key.is_empty() {
            return;
        }
        self.picks.insert(key.clone(), id.to_owned());
        self.order.retain(|k| *k != key);
        self.order.push(key);
        while self.order.len() > Self::MOST {
            let old = self.order.remove(0);
            self.picks.remove(&old);
        }
    }
    /// The same letters, or the most of them that were typed before, so it doesn't lose its place as you type.
    pub fn choice(&self, typed: &str) -> Option<&str> {
        let mut key = Self::key(typed);
        while !key.is_empty() {
            if let Some(id) = self.picks.get(&key) {
                return Some(id);
            }
            key.pop();
        }
        None
    }
    /// What was picked last, newest first, each once, with letters that find it.
    pub fn recent(&self, most: usize) -> Vec<(String, String)> {
        let mut seen = std::collections::HashSet::new();
        let mut out = Vec::new();
        for key in self.order.iter().rev() {
            if let Some(id) = self.picks.get(key) {
                if seen.insert(id.clone()) {
                    out.push((id.clone(), key.clone()));
                    if out.len() == most {
                        break;
                    }
                }
            }
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn tiers() {
        assert_eq!(score("timer", "Timer", &[]), Some(100));
        assert_eq!(score("timers", "Timer", &[]), Some(92));
        assert_eq!(score("tim", "Timer", &[]), Some(90));
        assert_eq!(score("vis code", "Visual Studio Code", &[]), Some(75));
        assert_eq!(score("vsc", "Visual Studio Code", &[]), Some(65));
        assert_eq!(score("timre", "Timer", &[]), Some(35));
        assert_eq!(score("clipbaord", "Clipboard", &[]), Some(35));
        assert_eq!(score("clpbrd", "Clipboard", &[]), Some(15));
        assert_eq!(score("café", "Cafe", &[]), Some(100));
        assert_eq!(score("pomodoro", "Study", &["pomodoro"]), Some(95));
        assert_eq!(score("xyz", "Timer", &[]), None);
        assert_eq!(score("", "Timer", &[]), None);
    }
    #[test]
    fn habits_keep_their_place() {
        let mut h = Habits::default();
        h.chose("app:code", "vs");
        assert_eq!(h.choice("vs c"), Some("app:code"));
        assert_eq!(h.choice("x"), None);
        h.chose("tool:timer", "ti");
        assert_eq!(h.recent(5)[0].0, "tool:timer");
    }
}
