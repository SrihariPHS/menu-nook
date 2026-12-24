//! "12*4.5", "20% of 80", "(3+4)/2".

pub fn answer(raw: &str) -> Option<f64> {
    let mut text = raw.to_lowercase().replace("of", "*").replace(',', "");
    for (a, b) in [("×", "*"), ("÷", "/"), ("−", "-"), ("x", "*")] {
        text = text.replace(a, b);
    }
    if text.ends_with('=') {
        text.pop();
    }
    let chars: Vec<char> = text.chars().filter(|c| !c.is_whitespace()).collect();
    let ops = "+-*/^%";
    if !chars.iter().any(|c| c.is_ascii_digit())
        || !chars.iter().skip(1).any(|c| ops.contains(*c))
        || !chars.iter().all(|c| c.is_ascii_digit() || "+-*/^%().".contains(*c))
    {
        return None;
    }
    let mut p = Parser { c: &chars, at: 0, depth: 0 };
    let v = p.sum()?;
    (p.at == chars.len() && v.is_finite()).then_some(v)
}

/// Up to twelve significant digits, no grouping: 54, 0.333333333333, 1e+21.
pub fn text(v: f64) -> String {
    if v == v.trunc() && v.abs() < 1e15 {
        return format!("{}", v as i64);
    }
    let s = format!("{:.*e}", 11, v);
    let parsed: f64 = s.parse().unwrap_or(v);
    let plain = format!("{parsed}");
    if plain.len() <= 20 { plain } else { s }
}

struct Parser<'a> {
    c: &'a [char],
    at: usize,
    depth: usize,
}

impl Parser<'_> {
    fn next(&self) -> Option<char> {
        self.c.get(self.at).copied()
    }
    fn take(&mut self, ch: char) -> bool {
        if self.next() == Some(ch) {
            self.at += 1;
            true
        } else {
            false
        }
    }
    fn sum(&mut self) -> Option<f64> {
        let mut v = self.product()?;
        loop {
            if self.take('+') {
                v += self.product()?;
            } else if self.take('-') {
                v -= self.product()?;
            } else {
                return Some(v);
            }
        }
    }
    fn product(&mut self) -> Option<f64> {
        let mut v = self.power()?;
        loop {
            if self.take('*') {
                v *= self.power()?;
            } else if self.take('/') {
                v /= self.power()?;
            } else {
                return Some(v);
            }
        }
    }
    fn power(&mut self) -> Option<f64> {
        self.depth += 1;
        let out = (|| {
            if self.depth >= 60 {
                return None;
            }
            if self.take('-') {
                return self.power().map(|v| -v);
            }
            let base = self.atom()?;
            if self.take('^') { self.power().map(|e| base.powf(e)) } else { Some(base) }
        })();
        self.depth -= 1;
        out
    }
    fn atom(&mut self) -> Option<f64> {
        let mut v = if self.take('(') {
            let inner = self.sum()?;
            if !self.take(')') {
                return None;
            }
            inner
        } else {
            let start = self.at;
            while matches!(self.next(), Some(c) if c.is_ascii_digit() || c == '.') {
                self.at += 1;
            }
            self.c[start..self.at].iter().collect::<String>().parse().ok()?
        };
        while self.take('%') {
            v /= 100.0;
        }
        Some(v)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn sums() {
        assert_eq!(answer("12*4.5"), Some(54.0));
        assert_eq!(answer("20% of 80"), Some(16.0));
        assert_eq!(answer("(3+4)/2"), Some(3.5));
        assert_eq!(answer("2^10"), Some(1024.0));
        assert_eq!(answer("3 × 4 ="), Some(12.0));
        assert_eq!(answer("12"), None);
        assert_eq!(answer("-5"), None);
        assert_eq!(answer("call mum"), None);
        assert_eq!(text(54.0), "54");
        assert_eq!(text(3.5), "3.5");
        assert_eq!(text(1.0 / 3.0), "0.333333333333");
    }
}
