//! People you write to, where each conversation happens, and what is unread.

use crate::{
    Date, Uuid,
    command::encode,
    link::{self, Link, Site},
};
use serde::{Deserialize, Serialize};

/// Where a conversation happens. Each can open one person's chat directly; what else it allows differs.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Service {
    #[default]
    Messages,
    Whatsapp,
    Telegram,
    Messenger,
    Instagram,
    Teams,
    Email,
    Link,
}

impl Service {
    pub const ALL: [Service; 8] = [
        Self::Messages,
        Self::Whatsapp,
        Self::Telegram,
        Self::Messenger,
        Self::Instagram,
        Self::Teams,
        Self::Email,
        Self::Link,
    ];
    pub fn id(self) -> &'static str {
        match self {
            Self::Messages => "messages",
            Self::Whatsapp => "whatsapp",
            Self::Telegram => "telegram",
            Self::Messenger => "messenger",
            Self::Instagram => "instagram",
            Self::Teams => "teams",
            Self::Email => "email",
            Self::Link => "link",
        }
    }
    pub fn from_id(id: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|s| s.id() == id)
    }
    pub fn name(self) -> &'static str {
        match self {
            Self::Messages => "Messages",
            Self::Whatsapp => "WhatsApp",
            Self::Telegram => "Telegram",
            Self::Messenger => "Messenger",
            Self::Instagram => "Instagram",
            Self::Teams => "Teams",
            Self::Email => "Email",
            Self::Link => "Another app",
        }
    }
    /// What to type so Nook finds them there.
    pub fn asks(self) -> &'static str {
        match self {
            Self::Messages => "Phone number or Apple Account email",
            Self::Whatsapp => "Phone number",
            Self::Telegram | Self::Messenger | Self::Instagram => "Username",
            Self::Teams | Self::Email => "Email address",
            Self::Link => "Paste the link to your chat",
        }
    }
    /// The words you wrote arrive in the chat, ready to send. Elsewhere you paste them.
    pub fn carries_text(self) -> bool {
        matches!(self, Self::Messages | Self::Whatsapp | Self::Telegram | Self::Teams | Self::Email)
    }
    /// macOS can attach files for you. Elsewhere you paste them.
    pub fn carries_files(self) -> bool {
        matches!(self, Self::Messages | Self::Email)
    }
    /// The apps it can open, best first.
    pub fn apps(self) -> &'static [&'static str] {
        match self {
            Self::Messages => &["com.apple.MobileSMS"],
            Self::Whatsapp => &["net.whatsapp.WhatsApp"],
            Self::Telegram => &["ru.keepcoder.Telegram", "org.telegram.desktop"],
            Self::Teams => &["com.microsoft.teams2"],
            Self::Email => &["com.apple.mail"],
            Self::Messenger | Self::Instagram | Self::Link => &[],
        }
    }
    pub fn site(self) -> Option<Site> {
        match self {
            Self::Whatsapp => Some(Site::Whatsapp),
            Self::Telegram => Some(Site::Telegram),
            Self::Messenger => Some(Site::Messenger),
            Self::Instagram => Some(Site::Instagram),
            _ => None,
        }
    }
}

/// Someone you write to often, with what you were in the middle of saying.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Person {
    pub id: Uuid,
    #[serde(default, deserialize_with = "crate::json::or_default")]
    pub name: String,
    #[serde(default, deserialize_with = "crate::json::or_default")]
    pub service: Service,
    #[serde(default, deserialize_with = "crate::json::or_default")]
    pub handle: String,
    /// Kept until it is sent or cleared, through quits and restarts.
    #[serde(default, deserialize_with = "crate::json::or_default")]
    pub draft: String,
    #[serde(default, deserialize_with = "crate::json::or_default")]
    pub files: Vec<String>,
    /// The last thing handed to another app, so it can be put back if it didn't go.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub handed: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub handed_at: Option<Date>,
    /// Messages' own id for your chat, once Nook has seen it. Groups have only this.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub chat: Option<String>,
    /// A favourite. Someone you're only answering stays just until you have.
    #[serde(default = "yes", deserialize_with = "or_yes")]
    pub kept: bool,
}

fn or_yes<'de, D: serde::Deserializer<'de>>(d: D) -> Result<bool, D::Error> {
    Ok(Option::deserialize(d)?.unwrap_or(true))
}
fn yes() -> bool {
    true
}

impl Person {
    pub fn new(name: &str, service: Service, handle: &str) -> Self {
        Self {
            id: Uuid::new(),
            name: name.into(),
            service,
            handle: handle.into(),
            draft: String::new(),
            files: vec![],
            handed: None,
            handed_at: None,
            chat: None,
            kept: true,
        }
    }
    pub fn has_draft(&self) -> bool {
        !self.draft.trim().is_empty() || !self.files.is_empty()
    }
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct PeopleState {
    #[serde(default)]
    pub people: Vec<Person>,
}

/// How a person is reached, tidied: "@ana" and "instagram.com/ana" are both "ana". Nothing when it can't be one.
pub fn handle(raw: &str, on: Service, region: Option<&str>) -> Option<String> {
    let text = raw.trim();
    if text.is_empty() {
        return None;
    }
    match on {
        Service::Messages if text.contains('@') => email(text),
        Service::Messages | Service::Whatsapp => phone(text, region),
        Service::Teams | Service::Email => email(text),
        Service::Link => {
            let l = link::pasted(text).or_else(|| Link::parse(text))?;
            let ok =
                (l.is_web() || text.contains("://")) && !["file", "javascript", "data"].contains(&l.scheme.as_str());
            ok.then_some(l.text)
        }
        Service::Telegram if text.starts_with('+') => phone(text, region),
        Service::Telegram | Service::Messenger | Service::Instagram => {
            let last = link::pasted(text).and_then(|l| l.parts().pop());
            let name = last.as_deref().unwrap_or(text);
            let name = name.strip_prefix('@').unwrap_or(name);
            let ok = !name.is_empty() && name.chars().all(|c| c.is_ascii_alphanumeric() || "._-".contains(c));
            ok.then(|| name.into())
        }
    }
}

fn email(text: &str) -> Option<String> {
    let (name, host) = text.split_once('@')?;
    let ok = !name.is_empty() && host.contains('.') && !host.contains('@') && !text.contains(char::is_whitespace);
    ok.then(|| text.into())
}

/// With its country code, which WhatsApp and Telegram need. A local number gets this Mac's region's.
pub fn phone(raw: &str, region: Option<&str>) -> Option<String> {
    let text = raw.trim();
    if !text.chars().all(|c| c.is_numeric() || "+-(). \u{a0}".contains(c)) {
        return None;
    }
    let digits: String = text.chars().filter(char::is_ascii_digit).collect();
    if !(5..=15).contains(&digits.len()) {
        return None;
    }
    if text.starts_with('+') {
        return Some(format!("+{digits}"));
    }
    if let Some(rest) = digits.strip_prefix("00") {
        return Some(format!("+{rest}"));
    }
    let Some(code) = region.and_then(country) else { return Some(digits) };
    // Italy keeps its leading zero; most places drop it abroad.
    let rest = match digits.strip_prefix('0') {
        Some(rest) if region != Some("IT") => rest,
        _ if digits.len() > 10 => digits.strip_prefix(code).unwrap_or(&digits),
        _ => &digits,
    };
    Some(format!("+{code}{rest}"))
}

fn country(region: &str) -> Option<&'static str> {
    const CODES: &str = "AU61 NZ64 US1 CA1 GB44 IE353 IN91 LK94 PK92 BD880 NP977 SG65 MY60 ID62 PH63 TH66 VN84 JP81 KR82 \
                         CN86 HK852 TW886 AE971 SA966 QA974 IL972 TR90 ZA27 NG234 KE254 GH233 EG20 FR33 DE49 ES34 IT39 \
                         PT351 NL31 BE32 CH41 AT43 SE46 NO47 DK45 FI358 PL48 GR30 RO40 UA380 BR55 MX52 AR54 CL56 CO57";
    CODES.split(' ').find_map(|c| c.strip_prefix(region)).filter(|c| c.starts_with(|c: char| c.is_ascii_digit()))
}

/// The same person, however the number was written.
pub fn same(a: &str, b: &str) -> bool {
    if a.contains('@') || b.contains('@') {
        return a.to_lowercase() == b.to_lowercase();
    }
    let digits = |s: &str| -> Vec<char> { s.chars().filter(|c| c.is_numeric()).collect() };
    let (x, y) = (digits(a), digits(b));
    let end = |v: &[char]| v[v.len().saturating_sub(9)..].to_vec();
    x.len().min(y.len()) >= 7 && end(&x) == end(&y)
}

/// Opens their conversation: in the service's own Mac app, and in a browser or a window of Nook's.
pub fn links(to: &Person, text: &str) -> (Option<String>, Option<String>) {
    let (h, words) = (to.handle.as_str(), text.trim());
    let number: String = h.chars().filter(|c| c.is_numeric()).collect();
    let url = |base: &str, query: &[(&str, &str)]| {
        let q: Vec<String> =
            query.iter().filter(|(_, v)| !v.is_empty()).map(|(k, v)| format!("{k}={}", encode(v))).collect();
        Some(if q.is_empty() { base.to_owned() } else { format!("{base}?{}", q.join("&")) })
    };
    match to.service {
        Service::Messages => {
            let safe = |c: char| c.is_ascii_alphanumeric() || "-._~!$&'()*+,;=:@[]".contains(c);
            let to: String = h.chars().map(|c| if safe(c) { c.to_string() } else { encode(&c.to_string()) }).collect();
            (Some(format!("imessage://{to}")), None)
        }
        Service::Whatsapp => {
            let q = [("phone", number.as_str()), ("text", words)];
            (url("whatsapp://send", &q), url("https://web.whatsapp.com/send", &q))
        }
        Service::Telegram if h.starts_with('+') => {
            (url("tg://resolve", &[("phone", &number), ("text", words)]), url(&format!("https://t.me/+{number}"), &[]))
        }
        Service::Telegram => (
            url("tg://resolve", &[("domain", h), ("text", words)]),
            url(&format!("https://t.me/{h}"), &[("text", words)]),
        ),
        Service::Messenger => (None, url(&format!("https://m.me/{h}"), &[])),
        Service::Instagram => (None, url(&format!("https://ig.me/m/{h}"), &[])),
        Service::Teams => {
            let q = [("users", h), ("message", words)];
            (url("msteams:/l/chat/0/0", &q), url("https://teams.microsoft.com/l/chat/0/0", &q))
        }
        Service::Email => (url(&format!("mailto:{h}"), &[("body", words)]), None),
        Service::Link => match Link::parse(h) {
            Some(l) if l.is_web() => (None, Some(h.into())),
            Some(_) => (Some(h.into()), None),
            None => (None, None),
        },
    }
}

/// "mum running late" → (Mum, "running late"). The longest name wins.
pub fn find<'a>(line: &str, people: &'a [Person]) -> Option<(&'a Person, String)> {
    let words = line.trim();
    let lower = words.to_lowercase();
    let rest = |n: usize| {
        let r: String = words.chars().skip(n).collect();
        r.trim_matches([' ', ',', ':']).to_owned()
    };
    let named = |p: &&Person| {
        let name = p.name.to_lowercase();
        let after = lower.strip_prefix(&name).filter(|_| !name.is_empty());
        after.is_some_and(|a| !a.starts_with(char::is_alphabetic))
    };
    // The first of the longest, as Swift's `max` keeps the last of equals only when it is greater.
    let mut best: Option<&Person> = None;
    for p in people.iter().filter(named) {
        if best.is_none_or(|b| p.name.chars().count() > b.name.chars().count()) {
            best = Some(p);
        }
    }
    if let Some(hit) = best {
        return Some((hit, rest(hit.name.chars().count())));
    }
    // "sam" finds "Sam Lee" when there is only one Sam.
    let first = lower.split(' ').find(|w| !w.is_empty())?;
    let mut near = people.iter().filter(|p| p.name.to_lowercase().split(' ').find(|w| !w.is_empty()) == Some(first));
    let hit = near.next()?;
    near.next().is_none().then(|| (hit, rest(first.chars().count())))
}

/// What an app's badge in the Dock says: "3" is three, "•" is something without a number.
pub fn unread_badge(label: &str) -> Option<i64> {
    let text = label.trim();
    if text.is_empty() {
        return None;
    }
    let digits: String = text.chars().filter(char::is_ascii_digit).collect();
    if digits.is_empty() { Some(1) } else { digits.parse().ok().filter(|n| *n > 0) }
}

/// Sites put the count in their title: "(3) WhatsApp", "Inbox (12) - me@mail.com". Nothing: it doesn't say.
pub fn unread_title(title: &str) -> Option<i64> {
    let (_, rest) = title.split_once('(')?;
    let (inside, _) = rest.split_once(')')?;
    let digits: String = inside.chars().filter(|c| *c != ',' && *c != '+').collect();
    // "(500) Days of Summer" is a title too, but there is no telling; counts are short and only figures.
    let ok = (1..=5).contains(&digits.len()) && digits.bytes().all(|b| b.is_ascii_digit());
    ok.then(|| digits.parse().ok()).flatten().filter(|n| *n > 0)
}

/// One conversation in Messages.
#[derive(Clone, Debug, PartialEq)]
pub struct Conversation {
    /// Messages' own id for the chat, which is what a reply is sent to.
    pub id: String,
    pub name: String,
    /// Phone numbers or emails in it.
    pub members: Vec<String>,
    pub last: String,
    pub mine: bool,
    pub at: Date,
    pub unread: i64,
}

/// Messages keeps most text in an archived rich string rather than as plain text. This reads only the words, without
/// unarchiving: after "NSString" comes a short header, a length, then UTF-8.
pub fn message_text(archived: &[u8]) -> Option<String> {
    const MARK: &[u8] = b"NSString";
    let at = archived.windows(MARK.len()).position(|w| w == MARK)? + MARK.len();
    let plus = at + archived[at..].iter().take(12).position(|b| *b == 0x2b)?;
    let rest = &archived[plus + 1..];
    let (len, from): (usize, usize) = match *rest.first()? {
        0x81 => (usize::from(u16::from_le_bytes(rest.get(1..3)?.try_into().ok()?)), 3),
        0x82 => (u32::from_le_bytes(rest.get(1..5)?.try_into().ok()?) as usize, 5),
        n => (usize::from(n), 1),
    };
    let words = rest.get(from..from.checked_add(len)?).filter(|w| !w.is_empty())?;
    // Pictures and files leave a placeholder character where they sit.
    let text = String::from_utf8_lossy(words).replace('\u{fffc}', "");
    Some(text.trim().to_owned()).filter(|t| !t.is_empty())
}

/// Nanoseconds since 2001, or seconds on very old messages.
pub fn message_date(raw: i64) -> Date {
    let s = if raw > 1_000_000_000_000 { raw as f64 / 1e9 } else { raw as f64 };
    Date(978_307_200.0 + s)
}
