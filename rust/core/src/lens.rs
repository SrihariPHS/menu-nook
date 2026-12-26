//! The dial's marks, and the pill of clear glass over them. The lens is from Muggleee/liquid-glass (MIT), stretched from a
//! circle to a pill: how far each point looks from where it is grows with its closeness to the rim, so the middle
//! magnifies and marks curve and crowd as they slide under the edge.

use std::ops::Range;

#[derive(Clone, Copy, Debug)]
pub struct Mark {
    /// In points.
    pub x: f32,
    /// Half its width and half its height; its ends are round.
    pub half: (f32, f32),
    /// Red, green, blue, alpha.
    pub colour: [f32; 4],
}

pub struct Lens {
    marks: Vec<Mark>,
    /// The middle of the marks and of the glass, and half the glass's size.
    middle: (f32, f32),
    pill: (f32, f32),
    /// The marks that could show at each whole point across.
    near: Vec<Range<usize>>,
}

impl Lens {
    pub fn new(mut marks: Vec<Mark>, middle: (f32, f32), pill: (f32, f32)) -> Lens {
        marks.sort_by(|a, b| a.x.total_cmp(&b.x));
        let across = marks.last().map_or(0.0, |m| m.x + 8.0).max(0.0) as usize;
        // Both ends only ever move along.
        let (mut first, mut last) = (0, 0);
        let near = (0..across)
            .map(|p| {
                let p = p as f32;
                while first < marks.len() && marks[first].x + marks[first].half.0 + 1.6 < p {
                    first += 1;
                }
                last = last.max(first);
                while last < marks.len() && marks[last].x - marks[last].half.0 - 1.6 <= p + 1.0 {
                    last += 1;
                }
                first..last
            })
            .collect();
        Lens { marks, middle, pill, near }
    }

    /// Fills `out` with blue, green, red, alpha bytes (colour already multiplied), `scale` pixels to a point.
    pub fn draw(&self, out: &mut [u8], width: usize, height: usize, stride: usize, scale: f32) {
        let (soft, step) = (0.5 / scale, 1.0 / scale);
        out.fill(0);
        let across = |x: f32, half: f32| {
            (((x - half - 1.0) * scale).max(0.0) as usize)
                ..(((x + half + 1.0) * scale).max(0.0) as usize + 1).min(width)
        };
        let down = |half: f32| {
            let y = self.middle.1;
            (((y - half - 1.0) * scale).max(0.0) as usize)
                ..(((y + half + 1.0) * scale).max(0.0) as usize + 1).min(height)
        };
        let mut put = |x: usize, y: usize, c: [f32; 4]| {
            let byte = |v: f32| (v.clamp(0.0, 1.0) * 255.0 + 0.5) as u8;
            let at = y * stride + x * 4;
            out[at..at + 4].copy_from_slice(&[byte(c[2]), byte(c[1]), byte(c[0]), byte(c[3])]);
        };
        // The marks, each in its own small box.
        for m in &self.marks {
            for y in down(m.half.1) {
                for x in across(m.x, m.half.0) {
                    let p = ((x as f32 + 0.5) * step, (y as f32 + 0.5) * step);
                    if self.cover(m, p, soft) > 0.002 {
                        put(x, y, self.behind(p, soft));
                    }
                }
            }
        }
        // And the glass over them.
        let q = soft * 0.5;
        for y in down(self.pill.1) {
            for x in across(self.middle.0, self.pill.0) {
                let p = ((x as f32 + 0.5) * step, (y as f32 + 0.5) * step);
                let st = (p.0 - self.middle.0, p.1 - self.middle.1);
                let rim = self.edge(st);
                if rim > soft {
                    continue;
                }
                // Only under the rim is so much squeezed in that one look isn't enough.
                let glass = if rim < -self.pill.1 * 0.4 {
                    self.seen(st, soft)
                } else {
                    let four = [(-q, -q), (q, -q), (-q, q), (q, q)].map(|o| self.seen((st.0 + o.0, st.1 + o.1), soft));
                    [0, 1, 2, 3].map(|i| four.iter().map(|c| c[i]).sum::<f32>() * 0.25)
                };
                let t = 1.0 - smooth(-soft, soft, rim);
                let under = if t > 0.999 { [0.0; 4] } else { self.behind(p, soft) };
                put(x, y, [0, 1, 2, 3].map(|i| under[i] * (1.0 - t) + glass[i] * t));
            }
        }
    }

    fn cover(&self, m: &Mark, p: (f32, f32), soft: f32) -> f32 {
        let dx = (p.0 - m.x).abs();
        if dx > m.half.0 + soft + 1.0 {
            return 0.0;
        }
        let dy = ((p.1 - self.middle.1).abs() - (m.half.1 - m.half.0)).max(0.0);
        m.colour[3] * (1.0 - smooth(-soft, soft, dx.hypot(dy) - m.half.0))
    }
    fn behind(&self, p: (f32, f32), soft: f32) -> [f32; 4] {
        let mut sum = [0.0; 4];
        if p.0 < 0.0 {
            return sum;
        }
        for i in self.near.get(p.0 as usize).cloned().unwrap_or_default() {
            let a = self.cover(&self.marks[i], p, soft);
            if a > 0.0 {
                let c = self.marks[i].colour;
                let ink = [c[0] * a, c[1] * a, c[2] * a, a];
                sum = [0, 1, 2, 3].map(|i| ink[i] + sum[i] * (1.0 - a));
            }
        }
        sum
    }
    fn edge(&self, p: (f32, f32)) -> f32 {
        (p.0.abs() - (self.pill.0 - self.pill.1)).max(0.0).hypot(p.1) - self.pill.1
    }
    /// What the glass shows at `st` from its middle: the middle a touch larger, and more and more of what lies beyond
    /// squeezed in under the rim.
    fn seen(&self, st: (f32, f32), soft: f32) -> [f32; 4] {
        let near = (1.0 + self.edge(st) / self.pill.1).clamp(0.0, 1.0);
        let bend = 0.94 + 0.30 * near * near * near;
        let ink = self.behind((self.middle.0 + st.0 * bend, self.middle.1 + st.1 * bend), soft);
        // Clear: barely lighter than what it lies on, a little more towards its foot. No glow.
        let light = 0.035 + 0.045 * (0.5 + 0.5 * st.1 / self.pill.1).clamp(0.0, 1.0);
        ink.map(|c| c + light * (1.0 - ink[3]))
    }
}

fn smooth(a: f32, b: f32, x: f32) -> f32 {
    let t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}
