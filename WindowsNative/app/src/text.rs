//! A line you type into: caret, selection, word jumps, undo, and what the input method is still composing.

#[derive(Clone, Debug, Default)]
pub struct Field {
    pub text: String,
    /// Caret and the other end of the selection, as char indices.
    pub caret: usize,
    pub anchor: usize,
    /// What an input method (Japanese, Chinese, emoji panel…) is still composing, shown at the caret.
    pub composing: String,
    undo: Vec<(String, usize)>,
    redo: Vec<(String, usize)>,
}

fn byte(s: &str, chars: usize) -> usize {
    s.char_indices().nth(chars).map_or(s.len(), |(i, _)| i)
}

impl Field {
    pub fn len(&self) -> usize {
        self.text.chars().count()
    }
    pub fn is_empty(&self) -> bool {
        self.text.is_empty()
    }
    pub fn selection(&self) -> (usize, usize) {
        (self.caret.min(self.anchor), self.caret.max(self.anchor))
    }
    pub fn selected(&self) -> &str {
        let (a, b) = self.selection();
        &self.text[byte(&self.text, a)..byte(&self.text, b)]
    }
    fn remember(&mut self) {
        if self.undo.last().map(|u| &u.0) != Some(&self.text) {
            self.undo.push((self.text.clone(), self.caret));
            if self.undo.len() > 100 {
                self.undo.remove(0);
            }
        }
        self.redo.clear();
    }
    pub fn set(&mut self, s: &str) {
        self.remember();
        self.text = s.replace(['\r', '\n'], " ");
        self.caret = self.len();
        self.anchor = self.caret;
    }
    pub fn clear(&mut self) {
        if !self.text.is_empty() {
            self.set("");
        }
    }
    pub fn insert(&mut self, s: &str) {
        let clean: String = s.chars().map(|c| if c == '\n' || c == '\r' || c == '\t' { ' ' } else { c }).filter(|c| !c.is_control()).collect();
        if clean.is_empty() {
            return;
        }
        // Each word typed is its own step to undo; a paste is one.
        if clean.len() > 1 || clean == " " || self.undo.is_empty() {
            self.remember();
        }
        let (a, b) = self.selection();
        let (ba, bb) = (byte(&self.text, a), byte(&self.text, b));
        self.text.replace_range(ba..bb, &clean);
        self.caret = a + clean.chars().count();
        self.anchor = self.caret;
    }
    pub fn backspace(&mut self, word: bool) {
        let (a, b) = self.selection();
        if a != b {
            return self.delete_range(a, b);
        }
        if a == 0 {
            return;
        }
        let from = if word { self.word_left(a) } else { a - 1 };
        self.delete_range(from, a);
    }
    pub fn delete(&mut self, word: bool) {
        let (a, b) = self.selection();
        if a != b {
            return self.delete_range(a, b);
        }
        if a >= self.len() {
            return;
        }
        let to = if word { self.word_right(a) } else { a + 1 };
        self.delete_range(a, to);
    }
    fn delete_range(&mut self, a: usize, b: usize) {
        self.remember();
        let (ba, bb) = (byte(&self.text, a), byte(&self.text, b));
        self.text.replace_range(ba..bb, "");
        self.caret = a;
        self.anchor = a;
    }
    fn word_left(&self, from: usize) -> usize {
        let c: Vec<char> = self.text.chars().collect();
        let mut i = from;
        while i > 0 && c[i - 1].is_whitespace() {
            i -= 1;
        }
        while i > 0 && !c[i - 1].is_whitespace() {
            i -= 1;
        }
        i
    }
    fn word_right(&self, from: usize) -> usize {
        let c: Vec<char> = self.text.chars().collect();
        let mut i = from;
        while i < c.len() && c[i].is_whitespace() {
            i += 1;
        }
        while i < c.len() && !c[i].is_whitespace() {
            i += 1;
        }
        i
    }
    pub fn left(&mut self, word: bool, extend: bool) {
        let (a, b) = self.selection();
        self.caret = if !extend && a != b { a } else if word { self.word_left(self.caret) } else { self.caret.saturating_sub(1) };
        if !extend {
            self.anchor = self.caret;
        }
    }
    pub fn right(&mut self, word: bool, extend: bool) {
        let (a, b) = self.selection();
        self.caret = if !extend && a != b { b } else if word { self.word_right(self.caret) } else { (self.caret + 1).min(self.len()) };
        if !extend {
            self.anchor = self.caret;
        }
    }
    pub fn home(&mut self, extend: bool) {
        self.caret = 0;
        if !extend {
            self.anchor = 0;
        }
    }
    pub fn end(&mut self, extend: bool) {
        self.caret = self.len();
        if !extend {
            self.anchor = self.caret;
        }
    }
    pub fn select_all(&mut self) {
        self.anchor = 0;
        self.caret = self.len();
    }
    /// Returns false when there was nothing to undo, so Ctrl+Z can undo something bigger instead.
    pub fn undo(&mut self) -> bool {
        let Some((t, c)) = self.undo.pop() else { return false };
        self.redo.push((self.text.clone(), self.caret));
        self.text = t;
        self.caret = c.min(self.len());
        self.anchor = self.caret;
        true
    }
    pub fn redo(&mut self) -> bool {
        let Some((t, c)) = self.redo.pop() else { return false };
        self.undo.push((self.text.clone(), self.caret));
        self.text = t;
        self.caret = c.min(self.len());
        self.anchor = self.caret;
        true
    }
    /// The text before the caret, for placing the caret and the input method's window.
    pub fn before_caret(&self) -> &str {
        &self.text[..byte(&self.text, self.caret)]
    }
    pub fn upto(&self, chars: usize) -> &str {
        &self.text[..byte(&self.text, chars)]
    }
    /// What is shown: the text with the input method's composition at the caret.
    pub fn shown(&self) -> String {
        if self.composing.is_empty() {
            return self.text.clone();
        }
        let b = byte(&self.text, self.caret);
        format!("{}{}{}", &self.text[..b], self.composing, &self.text[b..])
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn editing() {
        let mut f = Field::default();
        f.insert("call");
        f.insert(" ");
        f.insert("mum");
        assert_eq!(f.text, "call mum");
        f.backspace(true);
        assert_eq!(f.text, "call ");
        assert!(f.undo());
        assert_eq!(f.text, "call mum");
        f.select_all();
        f.insert("x");
        assert_eq!(f.text, "x");
        f.left(false, false);
        f.insert("é");
        assert_eq!(f.text, "éx");
        assert_eq!(f.before_caret(), "é");
    }
}
