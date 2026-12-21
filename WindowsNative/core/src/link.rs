//! Whether something typed or pasted is a web link. Filenames that look like hostnames never are.

pub fn pasted_link(raw: &str) -> Option<String> {
    let s = raw.trim();
    if s.is_empty() || s.len() > 8192 || s.contains(char::is_whitespace) || s.contains('\\') {
        return None;
    }
    let lower = s.to_lowercase();
    let explicit = lower.starts_with("https://") || lower.starts_with("http://");
    if !explicit && (s.contains("://") || s.starts_with('/')) {
        return None;
    }
    let url = if explicit { s.to_owned() } else { format!("https://{s}") };
    let after = &url[url.find("://")? + 3..];
    let authority = after.split(['/', '?', '#']).next()?;
    if authority.contains('@') {
        return None;
    }
    let host = authority.rsplit_once(':').map_or(authority, |(h, port)| if port.chars().all(|c| c.is_ascii_digit()) { h } else { authority });
    if host.is_empty() {
        return None;
    }
    if !explicit {
        const FILES: [&str; 33] = ["txt", "pdf", "png", "jpeg", "jpg", "gif", "heic", "svg", "webp", "doc", "docx", "xls",
            "xlsx", "csv", "ppt", "pptx", "pages", "key", "numbers", "zip", "dmg", "mp4", "mov", "webm", "mp3", "wav",
            "srt", "vtt", "swift", "json", "html", "log", "exe"];
        let labels: Vec<&str> = host.split('.').collect();
        let suffix = labels.last()?.to_lowercase();
        if !s.contains('/') && FILES.contains(&suffix.as_str()) {
            return None;
        }
        let ok = labels.len() > 1
            && suffix.len() >= 2
            && suffix.chars().all(char::is_alphabetic)
            && labels.iter().all(|l| {
                !l.is_empty() && !l.starts_with('-') && !l.ends_with('-') && l.chars().all(|c| c.is_alphanumeric() || c == '-')
            });
        if !ok {
            return None;
        }
    }
    Some(url)
}

/// The host, for saying where a link goes.
pub fn host(url: &str) -> &str {
    let after = url.find("://").map_or(url, |i| &url[i + 3..]);
    let h = after.split(['/', '?', '#', ':']).next().unwrap_or(after);
    h.strip_prefix("www.").unwrap_or(h)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn links() {
        assert_eq!(pasted_link("youtube.com/watch?v=1").as_deref(), Some("https://youtube.com/watch?v=1"));
        assert_eq!(pasted_link("https://example.com").as_deref(), Some("https://example.com"));
        assert_eq!(pasted_link("notes.txt"), None);
        assert_eq!(pasted_link("call mum"), None);
        assert_eq!(pasted_link("3.5"), None);
        assert_eq!(pasted_link("C:\\x"), None);
        assert_eq!(host("https://www.bbc.co.uk/news"), "bbc.co.uk");
    }
}
