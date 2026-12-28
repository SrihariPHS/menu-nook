//! The link that joins a call, found in a calendar event. Invites can come from anyone, so only the meeting services'
//! own addresses count; any other link in an event stays just text.

use crate::link::Link;

/// Looks through each in turn: an event's own link, then its place, then its notes.
pub fn find(texts: &[Option<&str>]) -> Option<Link> {
    texts.iter().flatten().find_map(|t| links(t).find(joins))
}

fn links(text: &str) -> impl Iterator<Item = Link> {
    text.split(|c: char| c.is_whitespace() || "<>\"".contains(c))
        .filter_map(|w| w.find("http").map(|i| &w[i..]))
        .filter_map(|w| Link::parse(w.trim_end_matches(['.', ',', ';', ':', ')', ']', '!', '?', '\'', '’', '”'])))
}

fn joins(l: &Link) -> bool {
    if l.scheme != "https" || l.user {
        return false;
    }
    let path = l.path.to_lowercase();
    let starts = |p: &[&str]| p.iter().any(|p| path.starts_with(p));
    match l.host.as_str() {
        _ if l.at("zoom.us") || l.at("zoomgov.com") => starts(&["/j/", "/my/", "/w/", "/s/"]),
        "meet.google.com" => path.len() > 4,
        "teams.microsoft.com" | "teams.live.com" => starts(&["/l/meetup-join", "/meet/"]),
        "facetime.apple.com" => starts(&["/join"]),
        _ if l.at("webex.com") => ["/meet", "/j.php", "/m/"].iter().any(|p| path.contains(p)),
        _ => false,
    }
}
