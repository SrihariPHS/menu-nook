//! The one thing worth showing while the notch is closed.

use crate::ui::{Node, Weight, icon, row, text};

pub struct Live {
    /// What VoiceOver says.
    pub label: String,
    pub symbol: &'static str,
    pub words: String,
}

/// What matters most now, if anything does.
pub fn now() -> Option<Live> {
    None
}

impl Live {
    fn lead(&self, tall: f64) -> Node {
        let size = if tall < 26.0 { 12.0 } else { 13.0 };
        let words =
            text(self.words.clone(), size, Weight::Semibold).font(|f| f.design = crate::ui::Design::Rounded).digits();
        row(7.0, vec![icon(self.symbol, size - 1.0, Weight::Semibold), words])
    }
    /// How wide the island has to be for it.
    pub fn width(&self, tall: f64) -> f64 {
        let edge = (tall * 0.5).round();
        (self.lead(tall).measure(f64::INFINITY).width + 2.0 * edge + 6.0).ceil()
    }
    pub fn node(&self, tall: f64) -> Node {
        self.lead(tall).pads(0.0, 0.0, 0.0, (tall * 0.5).round())
    }
}
