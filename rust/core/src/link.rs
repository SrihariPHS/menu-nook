//! Web addresses: which typed or pasted words are one, and which site they belong to.

use crate::command::{decode, encode};
use serde::{Deserialize, Serialize};

/// An address in its parts. Nothing is looked up or changed: `text` is what was given, with a scheme in front.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Link {
    pub text: String,
    pub scheme: String,
    pub user: bool,
    pub host: String,
    pub path: String,
    pub query: String,
}

impl Link {
    pub fn parse(text: &str) -> Option<Link> {
        let bad = |c: char| c.is_whitespace() || c.is_control() || "<>\"{}|\\^`".contains(c);
        if text.is_empty() || text.contains(bad) {
            return None;
        }
        let (scheme, rest) = text.split_once(':')?;
        let ok = scheme.starts_with(|c: char| c.is_ascii_alphabetic())
            && scheme.chars().all(|c| c.is_ascii_alphanumeric() || "+-.".contains(c));
        if !ok {
            return None;
        }
        let rest = rest.split('#').next().unwrap_or_default();
        let (rest, query) = rest.split_once('?').unwrap_or((rest, ""));
        let (authority, path) = match rest.strip_prefix("//") {
            Some(r) => r.find('/').map_or((r, ""), |i| r.split_at(i)),
            None => ("", rest),
        };
        let (user, at) = authority.rsplit_once('@').map_or((false, authority), |(_, h)| (true, h));
        let host = if at.starts_with('[') {
            at.split_inclusive(']').next().unwrap_or_default()
        } else {
            match at.rsplit_once(':') {
                Some((h, port)) if port.chars().all(|c| c.is_ascii_digit()) => h,
                Some(_) => return None,
                None => at,
            }
        };
        Some(Link {
            text: text.into(),
            scheme: scheme.to_lowercase(),
            user,
            host: host.to_lowercase(),
            path: path.into(),
            query: query.into(),
        })
    }
    pub fn is_web(&self) -> bool {
        matches!(self.scheme.as_str(), "http" | "https")
    }
    /// The parts of the path, decoded, without the slashes.
    pub fn parts(&self) -> Vec<String> {
        self.path.split('/').filter(|p| !p.is_empty()).filter_map(decode).collect()
    }
    pub fn value(&self, name: &str) -> Option<String> {
        let found = self.query.split('&').find_map(|p| p.split_once('=').filter(|(k, _)| *k == name).map(|p| p.1));
        found.and_then(decode)
    }
    fn ending(&self) -> String {
        let last = self.path.rsplit('/').next().unwrap_or_default();
        last.rsplit_once('.').map_or_else(String::new, |(_, e)| e.to_lowercase())
    }
    /// `host` is `domain`, or is inside it.
    pub fn at(&self, domain: &str) -> bool {
        self.host == domain || self.host.strip_suffix(domain).is_some_and(|h| h.ends_with('.'))
    }

    /// The video in a YouTube link (`watch?v=`, `youtu.be/`, `shorts/`, `embed/`, `live/`).
    pub fn youtube_id(&self) -> Option<String> {
        let parts = self.parts();
        if self.at("youtu.be") {
            return parts.into_iter().next();
        }
        if !self.at("youtube.com") && !self.at("youtube-nocookie.com") {
            return None;
        }
        self.value("v").or_else(|| {
            let i = parts.iter().position(|p| matches!(p.as_str(), "shorts" | "embed" | "live" | "v"))?;
            parts.get(i + 1).cloned()
        })
    }
    /// A file or stream that plays by itself, with no page around it.
    pub fn is_media(&self) -> bool {
        ["mp4", "m4v", "mov", "m3u8", "mp3", "m4a", "aac", "wav", "webm"].contains(&self.ending().as_str())
    }
    /// Better floated as a video than as a page.
    pub fn looks_like_video(&self) -> bool {
        self.is_media()
            || self.youtube_id().is_some()
            || ["vimeo.com", "twitch.tv", "dailymotion.com"].iter().any(|d| self.at(d))
    }
}

/// What someone typed: a whole address, `x.com`, a file, or words to search for.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Place {
    Web(Link),
    /// As typed: `~` still has to be made into a folder.
    File(String),
}

pub fn normalize(raw: &str) -> Option<Place> {
    let s = raw.trim();
    if s.is_empty() {
        return None;
    }
    if s.starts_with(['/', '~']) {
        return Some(Place::File(s.into()));
    }
    if let Some(l) = Link::parse(s).filter(|l| l.is_web() || l.scheme == "file") {
        return Some(if l.scheme == "file" { Place::File(decode(&l.path)?) } else { Place::Web(l) });
    }
    if !s.contains(' ')
        && s.contains('.')
        && let Some(l) = Link::parse(&format!("https://{s}")).filter(|l| !l.host.is_empty())
    {
        return Some(Place::Web(l));
    }
    Link::parse(&format!("https://duckduckgo.com/?q={}", encode(s))).map(Place::Web)
}

/// What was put into a box that takes a link or words. An address that isn't allowed never becomes a search.
pub fn entry(raw: &str) -> Option<Place> {
    let q = raw.trim();
    if q.is_empty() {
        return None;
    }
    if q.starts_with('/') || q.starts_with("~/") {
        return normalize(q);
    }
    if let Some(web) = pasted(q) {
        return Some(Place::Web(web));
    }
    let words = q.contains(char::is_whitespace) || (Link::parse(q).is_none() && !q.contains('@'));
    if q.contains("://") || q.starts_with('~') || !words {
        return None;
    }
    Link::parse(&format!("https://m.youtube.com/results?search_query={}", encode(q))).map(Place::Web)
}

/// Endings that make "report.pdf" a file someone copied the name of, not a site.
const FILES: &[&str] = &[
    "txt", "pdf", "png", "jpeg", "jpg", "gif", "heic", "svg", "webp", "doc", "docx", "xls", "xlsx", "csv", "ppt",
    "pptx", "pages", "key", "numbers", "zip", "dmg", "mp4", "mov", "webm", "mp3", "wav", "srt", "vtt", "swift", "json",
    "html", "log",
];

/// A web link and nothing else. Other words on the clipboard never go to a search.
pub fn pasted(raw: &str) -> Option<Link> {
    let s = raw.trim();
    if s.is_empty() || s.chars().count() > 8192 || s.contains(|c: char| c.is_whitespace() || c == '\\') {
        return None;
    }
    let lower = s.to_lowercase();
    let whole = lower.starts_with("https://") || lower.starts_with("http://");
    if !whole && (s.contains("://") || s.starts_with('/')) {
        return None;
    }
    let link = Link::parse(&if whole { s.to_owned() } else { format!("https://{s}") })?;
    if link.host.is_empty() || link.user {
        return None;
    }
    if !whole {
        let labels: Vec<&str> = link.host.split('.').collect();
        let last = labels.last()?;
        if !s.contains('/') && FILES.contains(last) {
            return None;
        }
        let label = |l: &&str| {
            !l.is_empty()
                && !l.starts_with('-')
                && !l.ends_with('-')
                && l.chars().all(|c| c.is_alphanumeric() || c == '-')
        };
        if labels.len() < 2
            || last.chars().count() < 2
            || !last.chars().all(char::is_alphabetic)
            || !labels.iter().all(label)
        {
            return None;
        }
    }
    Some(link)
}

/// Sites Nook knows: where they start, how they like to be shown and what to call them.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Site {
    Instagram,
    Whatsapp,
    Youtube,
    X,
    Pinterest,
    Tiktok,
    Reddit,
    Threads,
    Facebook,
    Messenger,
    Telegram,
    Discord,
    Linkedin,
    Snapchat,
}

impl Site {
    pub const ALL: [Site; 14] = [
        Site::Instagram,
        Site::Whatsapp,
        Site::Youtube,
        Site::X,
        Site::Pinterest,
        Site::Tiktok,
        Site::Reddit,
        Site::Threads,
        Site::Facebook,
        Site::Messenger,
        Site::Telegram,
        Site::Discord,
        Site::Linkedin,
        Site::Snapchat,
    ];
    /// What a new Nook shows; the rest are a click away.
    pub const FIRST: [Site; 5] = [Site::Instagram, Site::Whatsapp, Site::Youtube, Site::X, Site::Pinterest];

    /// id, name, where it starts, the addresses that are it.
    fn facts(self) -> (&'static str, &'static str, &'static str, &'static [&'static str]) {
        match self {
            Site::Instagram => ("instagram", "Instagram", "https://www.instagram.com/", &["instagram.com", "ig.me"]),
            Site::Whatsapp => ("whatsapp", "WhatsApp", "https://web.whatsapp.com/", &["whatsapp.com"]),
            Site::Youtube => ("youtube", "YouTube", "https://m.youtube.com/", &["youtube.com", "youtu.be"]),
            Site::X => ("x", "X", "https://x.com/home", &["x.com", "twitter.com"]),
            Site::Pinterest => {
                ("pinterest", "Pinterest", "https://www.pinterest.com/", &["pinterest.com", "pinterest.com.au"])
            }
            Site::Tiktok => ("tiktok", "TikTok", "https://www.tiktok.com/", &["tiktok.com"]),
            Site::Reddit => ("reddit", "Reddit", "https://www.reddit.com/", &["reddit.com"]),
            Site::Threads => ("threads", "Threads", "https://www.threads.com/", &["threads.com", "threads.net"]),
            Site::Facebook => ("facebook", "Facebook", "https://m.facebook.com/", &["facebook.com"]),
            Site::Messenger => ("messenger", "Messenger", "https://www.messenger.com/", &["messenger.com", "m.me"]),
            Site::Telegram => ("telegram", "Telegram", "https://web.telegram.org/a/", &["web.telegram.org", "t.me"]),
            Site::Discord => ("discord", "Discord", "https://discord.com/app", &["discord.com"]),
            Site::Linkedin => ("linkedin", "LinkedIn", "https://www.linkedin.com/", &["linkedin.com"]),
            Site::Snapchat => ("snapchat", "Snapchat", "https://www.snapchat.com/web", &["snapchat.com"]),
        }
    }
    pub fn id(self) -> &'static str {
        self.facts().0
    }
    pub fn name(self) -> &'static str {
        self.facts().1
    }
    pub fn home(self) -> &'static str {
        self.facts().2
    }
    pub fn from_id(id: &str) -> Option<Site> {
        Self::ALL.into_iter().find(|s| s.id() == id)
    }
    /// Its own Mac app, for the sites people message on.
    pub fn apps(self) -> &'static [&'static str] {
        match self {
            Site::Whatsapp => &["net.whatsapp.WhatsApp"],
            Site::Telegram => &["ru.keepcoder.Telegram", "org.telegram.desktop"],
            Site::Discord => &["com.hnc.Discord"],
            Site::Messenger => &["com.facebook.archon"],
            _ => &[],
        }
    }
    /// Has no phone version: shown wide, as a Mac's browser would.
    pub fn desktop(self) -> bool {
        matches!(self, Site::Whatsapp | Site::Messenger | Site::Discord | Site::Snapchat)
    }
    pub fn size(self) -> (f64, f64) {
        if self.desktop() { (860.0, 640.0) } else { (396.0, 700.0) }
    }
    pub fn of(link: &Link) -> Option<Site> {
        Self::ALL.into_iter().find(|s| s.facts().3.iter().any(|d| link.at(d)))
    }
}

/// The window Google opens to sign in to X needs the one that opened it. It isn't a page to come back to.
pub mod x_sign_in {
    use super::{Link, Site};

    pub const LOGIN: &str = "https://x.com/i/flow/login";

    pub fn is_provider(l: &Link) -> bool {
        let paths = ["/gsi/", "/o/oauth2/", "/signin/", "/v3/signin/"];
        l.scheme == "https" && l.host == "accounts.google.com" && paths.iter().any(|p| l.path.starts_with(p))
    }
    pub fn belongs_to_x(l: &Link) -> bool {
        let origin = || l.value("origin").and_then(|o| Link::parse(&o));
        is_provider(l) && origin().is_some_and(|o| o.scheme == "https" && Site::of(&o) == Some(Site::X))
    }
    pub fn intercept(target: &Link, from: Option<&Link>) -> bool {
        belongs_to_x(target) || (from.and_then(Site::of) == Some(Site::X) && is_provider(target))
    }
}
