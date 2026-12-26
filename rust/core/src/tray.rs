//! The tray: where files are, never the files themselves. Undoing belongs to this session only.

use serde::{Deserialize, Deserializer, Serialize, Serializer};
use std::{
    collections::{BTreeSet, HashSet},
    fs, io,
    path::{Path, PathBuf},
};

/// `/a/b/../c/` → `/a/c`. Swift's `standardizedFileURL`, without asking the disk.
pub fn standard(path: &str) -> String {
    let mut out: Vec<&str> = Vec::new();
    for part in path.split('/') {
        match part {
            "" | "." => {}
            ".." => {
                out.pop();
            }
            p => out.push(p),
        }
    }
    format!("/{}", out.join("/"))
}

/// Swift keeps a file as `file:///a%20b.pdf`, and a folder with a slash at its end.
pub fn file_url(path: &str, folder: bool) -> String {
    let safe = |b: u8| b.is_ascii_alphanumeric() || b"-._~/!$&'()*+,;=:@".contains(&b);
    let mut out = String::from("file://");
    for b in path.bytes() {
        if safe(b) { out.push(b as char) } else { out.push_str(&format!("%{b:02X}")) }
    }
    if path != "/" && folder {
        out.push('/');
    }
    out
}

pub fn from_file_url(url: &str) -> Option<String> {
    let path = url.strip_prefix("file://")?;
    let path = path.strip_prefix("localhost").unwrap_or(path);
    crate::command::decode(path).filter(|p| p.starts_with('/')).map(|p| standard(&p))
}

#[derive(Clone, Debug, PartialEq, Eq)]
struct Removal {
    files: Vec<String>,
    next: Option<String>,
    selection: Option<String>,
}

#[derive(Clone, Debug, Default)]
pub struct FileTray {
    files: Vec<String>,
    selected: Option<String>,
    removal: Option<Removal>,
    /// Which of them are folders, known from when each was added or from the file it was saved in. Asked of the disk only
    /// once, so a folder that has gone, or is on a disk that isn't plugged in, keeps its saved address.
    folders: BTreeSet<String>,
}
/// What is known of the disk doesn't make two trays different.
impl PartialEq for FileTray {
    fn eq(&self, o: &Self) -> bool {
        (&self.files, &self.selected, &self.removal) == (&o.files, &o.selected, &o.removal)
    }
}
impl Eq for FileTray {}

#[derive(Serialize, Deserialize)]
struct Kept {
    files: Vec<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    selected: Option<String>,
}

impl Serialize for FileTray {
    fn serialize<S: Serializer>(&self, s: S) -> Result<S::Ok, S::Error> {
        let url = |f: &String| file_url(f, self.folders.contains(f));
        Kept { files: self.files.iter().map(url).collect(), selected: self.selected.as_ref().map(url) }.serialize(s)
    }
}

impl<'de> Deserialize<'de> for FileTray {
    fn deserialize<D: Deserializer<'de>>(d: D) -> Result<Self, D::Error> {
        let kept = Kept::deserialize(d)?;
        let mut tray = Self::default();
        let files: Vec<_> = kept.files.iter().filter_map(|f| Some((from_file_url(f)?, f.ends_with('/')))).collect();
        tray.folders = files.iter().filter(|f| f.1).map(|f| f.0.clone()).collect();
        tray.put(files.into_iter().map(|f| f.0));
        if let Some(s) = kept.selected.as_deref().and_then(from_file_url) {
            tray.select(&s);
        }
        Ok(tray)
    }
}

impl FileTray {
    pub fn files(&self) -> &[String] {
        &self.files
    }
    pub fn selected(&self) -> Option<&str> {
        self.selected.as_deref()
    }
    pub fn is_folder(&self, file: &str) -> bool {
        self.folders.contains(file)
    }
    pub fn can_undo(&self) -> bool {
        self.removal.is_some()
    }

    pub fn add(&mut self, incoming: impl IntoIterator<Item = String>) {
        let new: Vec<String> = incoming.into_iter().map(|f| standard(&f)).collect();
        self.folders.extend(new.iter().filter(|f| Path::new(f).is_dir()).cloned());
        self.put(new);
    }
    fn put(&mut self, incoming: impl IntoIterator<Item = String>) {
        let mut files: Vec<String> = Vec::new();
        let had = std::mem::take(&mut self.files);
        let mut seen = HashSet::new();
        for f in incoming.into_iter().chain(had) {
            if seen.insert(f.clone()) {
                files.push(f);
            }
        }
        self.files = files;
        if self.selected.is_none() {
            self.selected = self.files.first().cloned();
        }
        // A new drop can put back some or all of what was last taken out, all by itself.
        if let Some(r) = &mut self.removal {
            r.files.retain(|f| !seen.contains(f));
            if r.files.is_empty() {
                self.removal = None;
            }
        }
    }

    pub fn select(&mut self, file: &str) {
        if self.files.iter().any(|f| f == file) {
            self.selected = Some(file.into());
        }
    }
    pub fn move_selection(&mut self, by: i64) {
        let Some(i) = self.selected.as_ref().and_then(|s| self.files.iter().position(|f| f == s)) else { return };
        self.selected = Some(self.files[(i as i64 + by).rem_euclid(self.files.len() as i64) as usize].clone());
    }

    pub fn remove(&mut self, file: &str) {
        let file = standard(file);
        let Some(i) = self.files.iter().position(|f| *f == file) else { return };
        let chosen = self.selected.as_deref() == Some(&file);
        self.files.remove(i);
        let next = self.files.get(i).cloned();
        if chosen {
            self.selected = next.clone().or_else(|| self.files.last().cloned());
        }
        self.removal = Some(Removal { selection: chosen.then(|| file.clone()), files: vec![file], next });
    }
    /// Gone because it was taken off on another device. Nothing you did, so there is nothing here to undo.
    pub fn lose(&mut self, file: &str) {
        let was = self.removal.clone();
        self.remove(file);
        self.removal = was;
    }
    pub fn clear(&mut self) {
        if !self.files.is_empty() {
            let files = std::mem::take(&mut self.files);
            self.removal = Some(Removal { files, next: None, selection: self.selected.take() });
        }
    }
    pub fn undo(&mut self) {
        let Some(r) = self.removal.take() else { return };
        let at = r.next.and_then(|n| self.files.iter().position(|f| *f == n)).unwrap_or(self.files.len());
        self.files.splice(at..at, r.files.iter().cloned());
        if let Some(s) = r.selection.filter(|s| r.files.contains(s)) {
            self.selected = Some(s);
        } else if self.selected.is_none() {
            self.selected = self.files.first().cloned();
        }
    }
}

/// Copies one file into a folder you chose to share. It never replaces another device's copy, and never makes a folder
/// where a disk used to be.
pub fn copy_into(source: &Path, folder: &Path) -> io::Result<PathBuf> {
    let (file, to) = (fs::symlink_metadata(source)?, fs::symlink_metadata(folder)?);
    let name = source.file_name().filter(|_| file.is_file() && to.is_dir()).ok_or(io::ErrorKind::InvalidInput)?;
    let partial = folder.join(format!(".nook-{}.partial", crate::Uuid::new()));
    let end = folder.join(name);
    // A hard link fails if the name is taken, where a rename would replace it.
    let done = fs::copy(source, &partial).and_then(|_| fs::hard_link(&partial, &end));
    let _ = fs::remove_file(&partial);
    done.map(|()| end)
}
