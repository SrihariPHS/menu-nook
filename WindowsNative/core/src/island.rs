use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Default, Debug, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "lowercase")]
pub enum Shape {
    Notch,
    Indent,
    Pill,
    Dot,
    #[default]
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
    pub movement: Motion,
    pub snap: bool,
    pub follow_pointer: bool,
    pub position: f32,
    pub configured: bool,
    pub home: Vec<String>,
}
impl Settings {
    pub fn left(&self, screen: i32, width: i32) -> i32 {
        ((screen - width).max(0) as f32 * (1. + self.position.clamp(-1., 1.)) / 2.).round() as i32
    }
}
#[cfg(test)]
mod tests {
    use super::*;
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
