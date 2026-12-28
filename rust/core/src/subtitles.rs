//! SubRip (.srt) and WebVTT (.vtt) files, read into lines in order.

/// One line on screen, from `start` to `end` in seconds.
#[derive(Clone, Debug, PartialEq)]
pub struct Cue {
    pub start: f64,
    pub end: f64,
    pub text: String,
}

pub fn parse(raw: &str) -> Vec<Cue> {
    let text = raw.replace("\r\n", "\n").replace('\r', "\n").replace('\u{feff}', "");
    let mut out: Vec<Cue> = text.split("\n\n").filter_map(cue).collect();
    out.sort_by(|a, b| a.start.total_cmp(&b.start));
    out
}

fn cue(block: &str) -> Option<Cue> {
    let lines: Vec<&str> = block.split('\n').collect();
    let timing = lines.iter().position(|l| l.contains("-->"))?;
    let (start, end) = lines[timing].split_once("-->").filter(|(_, e)| !e.contains("-->"))?;
    let (start, end) = (time(start)?, time(end.split_whitespace().next()?)?);
    let body = lines[timing + 1..].join("\n");
    let body = body.trim();
    (!body.is_empty()).then(|| Cue { start, end, text: clean(body) })
}

/// `00:01:02,500`, `01:02.500`, `1:02:03.5`.
pub fn time(s: &str) -> Option<f64> {
    let t = s.trim().replace(',', ".");
    let parts: Vec<&str> = t.split(':').filter(|p| !p.is_empty()).collect();
    if !(2..=3).contains(&parts.len()) {
        return None;
    }
    let (sec, rest) = parts.split_last()?;
    let mut total = 0.0;
    for p in rest {
        total = total * 60.0 + f64::from(p.parse::<i32>().ok()?);
    }
    Some(total * 60.0 + sec.parse::<f64>().ok()?)
}

/// Drops what is only styling (`<i>`, `<c.yellow>`, `{\an8}`) and keeps the line breaks.
fn clean(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut rest = s;
    while let Some(i) = rest.find(['<', '{']) {
        let (before, from) = rest.split_at(i);
        out.push_str(before);
        let end = if from.starts_with('<') {
            from.find('>').filter(|e| *e > 1)
        } else {
            from.starts_with("{\\").then(|| from.find('}')).flatten()
        };
        match end {
            Some(e) => rest = &from[e + 1..],
            None => {
                out.push_str(&from[..1]);
                rest = &from[1..];
            }
        }
    }
    out.push_str(rest);
    out.replace("&amp;", "&").replace("&lt;", "<").replace("&gt;", ">").replace("&nbsp;", " ")
}

/// What is showing at `t` (several at once are joined), or nothing.
pub fn text_at(t: f64, cues: &[Cue]) -> String {
    // They start in order: find the last one starting at or before `t`, then look back a little for long ones.
    let end = cues.partition_point(|c| c.start <= t);
    let shown = cues[end.saturating_sub(8)..end].iter().filter(|c| t < c.end);
    shown.map(|c| c.text.as_str()).collect::<Vec<_>>().join("\n")
}

/// Every moment the text can change, for a player that wakes only then.
pub fn boundaries(cues: &[Cue]) -> Vec<f64> {
    let mut out: Vec<f64> = cues.iter().flat_map(|c| [c.start, c.end]).collect();
    out.sort_by(f64::total_cmp);
    out.dedup();
    out
}
