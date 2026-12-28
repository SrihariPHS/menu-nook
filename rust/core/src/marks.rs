//! The marks people and models write inside a line: **bold**, *italic*, `code` and [links](https://…). What isn't a mark
//! stays as it was written.

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Mark {
    pub bold: bool,
    pub italic: bool,
    pub code: bool,
    pub link: bool,
}

/// The words without their marks, in runs that look the same.
pub fn read(text: &str) -> Vec<(String, Mark)> {
    let mut out = Vec::new();
    let all: Vec<char> = text.chars().collect();
    run(&all, Mark::default(), &mut out);
    out
}
pub fn plain(text: &str) -> String {
    read(text).into_iter().map(|r| r.0).collect()
}

fn push(out: &mut Vec<(String, Mark)>, c: char, m: Mark) {
    match out.last_mut() {
        Some((words, had)) if *had == m => words.push(c),
        _ => out.push((c.into(), m)),
    }
}
/// Where the same mark closes, with something between.
fn closes(all: &[char], mark: &[char]) -> Option<usize> {
    let n = mark.len();
    let wordy = |i: usize| all.get(i).is_some_and(|c| c.is_alphanumeric());
    (1..(all.len() + 1).saturating_sub(n)).find(|&i| {
        all[i..].starts_with(mark)
            && !all[i - 1].is_whitespace()
            && all.get(i + n) != Some(&mark[0])
            && !(mark[0] == '_' && wordy(i + n))
    })
}

fn run(all: &[char], m: Mark, out: &mut Vec<(String, Mark)>) {
    let mut i = 0;
    while let Some(&c) = all.get(i) {
        let rest = &all[i..];
        if c == '\\' && rest.get(1).is_some_and(char::is_ascii_punctuation) {
            push(out, rest[1], m);
            i += 2;
            continue;
        }
        if c == '`' {
            let n = rest.iter().take_while(|c| **c == '`').count();
            let ends = (n..=rest.len().saturating_sub(n)).find(|&j| {
                rest[j..].iter().take_while(|c| **c == '`').count() == n && rest.get(j.wrapping_sub(1)) != Some(&'`')
            });
            if let Some(j) = ends.filter(|j| *j > n) {
                rest[n..j].iter().for_each(|c| push(out, *c, Mark { code: true, ..m }));
                i += j + n;
                continue;
            }
        }
        if c == '['
            && let Some(j) = rest.iter().position(|c| *c == ']')
            && rest.get(j + 1) == Some(&'(')
            && let Some(k) = rest[j..].iter().position(|c| *c == ')')
        {
            run(&rest[1..j], Mark { link: true, ..m }, out);
            i += j + k + 1;
            continue;
        }
        // A mark hugs what it marks, and an underscore inside a word is only an underscore.
        let inside_word = c == '_' && i > 0 && all[i - 1].is_alphanumeric();
        if (c == '*' || c == '_') && !inside_word {
            let n = rest.iter().take_while(|x| **x == c).count().min(3);
            let opens = rest.get(n).is_some_and(|c| !c.is_whitespace());
            if let Some(j) = closes(&rest[n..], &rest[..n]).filter(|_| opens) {
                let new = Mark { bold: m.bold || n > 1, italic: m.italic || n != 2, ..m };
                run(&rest[n..n + j], new, out);
                i += j + 2 * n;
                continue;
            }
        }
        push(out, c, m);
        i += 1;
    }
}
