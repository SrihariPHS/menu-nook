//! Quotes, as far as the reader needs it: words you choose on a page are kept as a line. Showing them comes with the tool.

use nook_core::{
    json::Store,
    wisdom::{Line, Origin, WisdomState, clean, key},
};

/// Whether it is kept now, just added or there already.
pub fn add(text: &str, source: &str, page: Option<i64>) -> bool {
    let text = clean(text);
    let store = Store::<WisdomState>::named(&crate::folder(), "wisdom");
    let mut state = store.load().value().unwrap_or_default();
    if text.is_empty() {
        return false;
    }
    if state.saved.iter().any(|l| key(&l.text) == key(&text)) {
        return true;
    }
    let source = if source.is_empty() { "You" } else { source };
    state.saved.insert(0, Line::new(&text, source, page, Origin::Saved));
    store.save(&state).inspect_err(|e| super::notices::say(&format!("Couldn't keep that: {e}"))).is_ok()
}
