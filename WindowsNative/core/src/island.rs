use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Default, Debug, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "lowercase")]
pub enum Shape {
    Notch,
    #[default]
    Indent,
    Pill,
    Dot,
    Dynamic,
}
impl Shape {
    pub const ALL: [(Self, &'static str); 5] = [
        (Self::Notch, "Notch"),
        (Self::Indent, "Indent"),
        (Self::Pill, "Small pill"),
        (Self::Dot, "Dot"),
        (Self::Dynamic, "Dynamic Island"),
    ];
    pub fn size(self, timer: bool) -> (f32, f32) {
        match self {
            Self::Notch => (168., 32.),
            Self::Indent => (108., 10.),
            Self::Pill => (72., 22.),
            Self::Dot => (18., 18.),
            Self::Dynamic => {
                if timer {
                    (166., 32.)
                } else {
                    (114., 28.)
                }
            }
        }
    }
    pub fn attached(self) -> bool {
        matches!(self, Self::Notch | Self::Indent)
    }
}
#[derive(Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Settings {
    pub shape: Shape,
    pub locked: bool,
    pub click_only: bool,
    pub movement: Motion,
    pub snap: bool,
    pub follow_pointer: bool,
    pub position: f32,
    /// Fraction of the work area below the normal top inset, for floating shapes.
    pub vertical: f32,
    pub configured: bool,
    pub home: Vec<String>,
    pub shared_folder: Option<String>,
}
impl Settings {
    pub fn top(&self, screen: i32, height: i32, scale: f32) -> i32 {
        if self.shape.attached() {
            return 0;
        }
        let travel = (screen - height).max(0);
        let inset = ((7. * scale).round() as i32).min(travel);
        inset + ((travel - inset) as f32 * self.vertical.clamp(0., 1.)).round() as i32
    }
    pub fn set_top(&mut self, y: i32, screen: i32, height: i32, scale: f32) {
        if self.shape.attached() {
            return;
        }
        let inset = (7. * scale).round() as i32;
        self.vertical =
            ((y - inset) as f32 / (screen - height - inset).max(1) as f32).clamp(0., 1.);
    }
    pub fn left(&self, screen: i32, width: i32) -> i32 {
        ((screen - width).max(0) as f32 * (1. + self.position.clamp(-1., 1.)) / 2.).round() as i32
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn floating_height_survives_resizing_and_attached_shapes_stay_at_top() {
        let mut s = Settings::default();
        assert_eq!(s.shape, Shape::Indent);
        s.shape = Shape::Dynamic;
        s.set_top(610, 1000, 30, 1.5);
        assert_eq!(s.top(1000, 30, 1.5), 610);
        assert!(s.top(768, 344, 1.) <= 424);
        s.shape = Shape::Indent;
        s.set_top(0, 1000, 30, 1.5);
        assert_eq!(s.top(1000, 30, 1.5), 0);
        s.shape = Shape::Dot;
        assert_eq!(s.top(1000, 30, 1.5), 610);
        assert_eq!(s.top(240, 344, 1.), 0);
    }
    #[test]
    fn saved_choice_scales_and_stays_on_screen() {
        let mut s: Settings = serde_json::from_str("{}").unwrap();
        assert!(!s.configured);
        for (shape, _) in Shape::ALL {
            s.shape = shape;
            s.position = 1.;
            let saved: Settings =
                serde_json::from_str(&serde_json::to_string(&s).unwrap()).unwrap();
            assert_eq!(saved.shape, shape);
            assert_eq!(saved.left(1920, 440), 1480);
            assert_eq!(saved.left(800, 440), 360);
        }
        assert_ne!(Shape::Dynamic.size(false), Shape::Dynamic.size(true));
        assert_eq!(Shape::Dot.size(false), Shape::Dot.size(true));
    }
}

#[derive(Default, Clone, Copy, Debug, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "lowercase")]
pub enum Motion {
    Instant,
    #[default]
    Smooth,
    Quick,
}
impl Motion {
    pub fn next(self) -> Self {
        match self {
            Self::Instant => Self::Smooth,
            Self::Smooth => Self::Quick,
            Self::Quick => Self::Instant,
        }
    }
}
