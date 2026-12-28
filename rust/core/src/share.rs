//! Keeping the tray and the shelf ClipSync shares the same. The tray holds where files are; the shelf holds copies that
//! travel. It works out what to do from what it knows, so it can be asked at any time, any number of times, after a
//! restart or a day away, and the answer comes out right.

use crate::tray::standard;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::{BTreeMap, BTreeSet, HashMap};

/// One file on the shared shelf: the same list on every device you paired.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ShelfFile {
    pub id: String,
    pub name: String,
    pub from: String,
    pub size: i64,
    pub got: i64,
    /// Put there by this computer.
    pub mine: bool,
    /// All of it has arrived.
    pub here: bool,
    /// Where this computer keeps its copy, and the file it was copied from if that was here.
    pub path: String,
    pub source: String,
    pub problem: String,
}

impl ShelfFile {
    pub fn from_json(d: &Value) -> Option<Self> {
        let text = |k: &str| d[k].as_str().unwrap_or_default().to_owned();
        let number = |k: &str| d[k].as_i64().or_else(|| d[k].as_f64().map(|v| v as i64)).unwrap_or(0);
        let on = |k: &str| d[k].as_bool().unwrap_or(false);
        d["name"].as_str()?;
        Some(Self {
            id: Some(text("id")).filter(|i| !i.is_empty())?,
            name: text("name"),
            from: text("from"),
            size: number("size"),
            got: number("got"),
            mine: on("mine"),
            here: on("here"),
            path: text("path"),
            source: text("source"),
            problem: text("problem"),
        })
    }
    /// How much of it has arrived, 0 to 1.
    pub fn part(&self) -> f64 {
        if self.here {
            1.0
        } else if self.size > 0 {
            (self.got as f64 / self.size as f64).min(1.0)
        } else {
            0.0
        }
    }
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct TrayShare {
    /// Which computer this was when it was last asked. Set up again, or joined to others, it starts afresh.
    me: String,
    /// Each tray file that is on the shelf, by path, and its name there.
    links: BTreeMap<String, String>,
    /// Taken out of the tray, and not yet known to be off the shelf.
    leaving: BTreeSet<String>,
    /// What can't be shared and why, until Nook opens again.
    #[serde(skip)]
    refused: BTreeMap<String, String>,
    /// Given to ClipSync and not on the list yet.
    #[serde(skip)]
    asked: BTreeSet<String>,
    /// Taken off here, so it can be brought back.
    #[serde(skip)]
    taken: BTreeMap<String, String>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Steps {
    /// For the tray.
    pub show: Vec<String>,
    pub drop: Vec<String>,
    /// For the shelf: files to put on it, and ids to take off or bring back.
    pub put: Vec<String>,
    pub take_off: Vec<String>,
    pub bring_back: Vec<String>,
}

impl TrayShare {
    /// `files` is the tray, `shelf` the whole shared list, `folder` where ClipSync keeps its copies.
    pub fn sync(&mut self, files: &[String], shelf: &[ShelfFile], me: &str, folder: &str) -> Steps {
        if self.me != me {
            *self = Self { me: me.into(), refused: std::mem::take(&mut self.refused), ..Self::default() };
        }
        let mut steps = Steps::default();
        let known: HashMap<&str, &ShelfFile> = shelf.iter().rev().map(|f| (f.id.as_str(), f)).collect();
        self.leaving.retain(|id| known.contains_key(id.as_str()));
        steps.take_off = self.leaving.iter().cloned().collect();

        let mut paths: Vec<String> = files.iter().map(|f| standard(f)).collect();
        // Gone from the tray here.
        let gone: Vec<String> = self.links.keys().filter(|p| !paths.contains(p)).cloned().collect();
        for path in gone {
            let Some(id) = self.links.remove(&path) else { continue };
            self.taken.insert(path, id.clone());
            if known.contains_key(id.as_str()) && self.leaving.insert(id.clone()) {
                steps.take_off.push(id);
            }
        }
        // Gone from the shelf, so taken off on another device.
        for path in &paths {
            if self.links.get(path).is_some_and(|id| !known.contains_key(id.as_str())) {
                self.links.remove(path);
                steps.drop.push(path.clone());
            }
        }
        paths.retain(|p| !steps.drop.contains(p));

        // On the shelf and not yet in the tray.
        let mut linked: BTreeSet<String> = self.links.values().cloned().collect();
        for item in shelf {
            if linked.contains(&item.id) || self.leaving.contains(&item.id) {
                continue;
            }
            if !item.source.is_empty() && paths.contains(&item.source) && !self.links.contains_key(&item.source) {
                self.links.insert(item.source.clone(), item.id.clone());
            } else if item.here && !item.path.is_empty() {
                let path = standard(&item.path);
                self.links.insert(path.clone(), item.id.clone());
                if !paths.contains(&path) {
                    steps.show.push(path.clone());
                    paths.push(path);
                }
            } else {
                continue;
            }
            linked.insert(item.id.clone());
        }

        // In the tray and not on the shelf.
        for path in &paths {
            if self.links.contains_key(path) || self.refused.contains_key(path) {
                continue;
            }
            if inside(path, folder) {
                // ClipSync's own copy, which goes when it is taken off. Undo asks for it back; otherwise nothing is there.
                steps.bring_back.extend(self.taken.remove(path));
                steps.drop.push(path.clone());
            } else if self.asked.insert(path.clone()) {
                steps.put.push(path.clone());
            }
        }
        let links = &self.links;
        self.asked.retain(|p| paths.contains(p) && !links.contains_key(p));
        steps
    }

    /// ClipSync said why a file can't go on the shelf. It stays in the tray here.
    pub fn refuse(&mut self, path: &str, why: &str) {
        self.asked.remove(path);
        self.refused.insert(path.into(), why.into());
    }
    pub fn refused(&self) -> &BTreeMap<String, String> {
        &self.refused
    }
    /// Turned off or on again: what couldn't be shared may be tried again, and nothing is waiting for an answer.
    pub fn rest(&mut self) {
        self.asked.clear();
        self.refused.clear();
    }
    pub fn item(&self, file: &str) -> Option<&str> {
        self.links.get(&standard(file)).map(String::as_str)
    }
}

pub fn inside(path: &str, folder: &str) -> bool {
    let folder = folder.trim_end_matches('/');
    !folder.is_empty() && path.strip_prefix(folder).is_some_and(|p| p.starts_with('/'))
}
