//! The sky as pictures: the sky itself, its clouds, and what falls from them. They are painted once and moved about by
//! Core Animation. Drawing them on the graphics chip from inside Nook would cost more memory than everything else.

use crate::sky::Scene;

/// Blue, green, red, alpha bytes, with the colour already multiplied by the alpha.
pub struct Picture {
    pub width: usize,
    pub height: usize,
    pub opaque: bool,
    pub pixels: Vec<u8>,
}

pub struct Pictures {
    pub sky: Picture,
    pub clouds: Option<Picture>,
    pub fall: Option<Picture>,
}

/// How far the clouds reach past the right edge, in points, so they have somewhere to drift from.
pub const DRIFT: f64 = 18.0;
/// How many times taller than the sky the rain or snow is.
pub const FALLEN: f64 = 2.0;
/// How far it leans as it falls its own height.
pub const LEAN: f64 = 0.16;

type C = [f32; 3];

pub fn paint(s: &Scene, width: f64, height: f64, scale: f64, seed: f32) -> Option<Pictures> {
    let (w, h) = ((width * scale).round() as usize, (height * scale).round() as usize);
    if w < 2 || h < 2 || w * h >= 4_000_000 {
        return None;
    }
    let clouds = (s.cloud > 0.02).then(|| clouds(s, w + (DRIFT * scale) as usize, h, w as f32 / h as f32, seed));
    let fall = if s.rain > 0.01 {
        Some(rain(s.rain as f32, w, h))
    } else {
        (s.snow > 0.01).then(|| snow(s.snow as f32, w, h))
    };
    Some(Pictures { sky: still(s, w, h), clouds, fall })
}

/// What everything in the picture shares.
struct Light {
    day: f32,
    dusk: f32,
    grey: f32,
    orb: (f32, f32),
    sun: bool,
}

impl Light {
    fn new(s: &Scene, across: f32) -> Light {
        let height = s.sun as f32;
        Light {
            day: smooth(-0.12, 0.42, height),
            dusk: (-(height * 3.1).powi(2)).exp(),
            grey: smooth(0.55, 1.0, s.cloud as f32),
            orb: ((0.14 + 0.72 * s.travel as f32) * across, 0.88 - 0.66 * height.abs()),
            sun: height >= 0.0,
        }
    }
}

/// The words over it stay readable: it darkens towards the foot.
fn shade(y: f32) -> f32 {
    1.0 - 0.34 * smooth(0.42, 1.0, y)
}

fn still(s: &Scene, w: usize, h: usize) -> Picture {
    let l = Light::new(s, w as f32 / h as f32);
    let grey = |c: C, tint: C| {
        let sum = (c[0] + c[1] + c[2]) * 0.33;
        mix(c, tint.map(|t| t * sum), l.grey * 0.72)
    };
    let top = mix([0.018, 0.026, 0.085], [0.07, 0.27, 0.62], l.day);
    let top = grey(mix(top, [0.13, 0.10, 0.34], l.dusk * 0.85), [0.78, 0.88, 1.06]);
    let low = mix([0.07, 0.10, 0.25], [0.47, 0.72, 0.93], l.day);
    let low = grey(mix(low, [0.98, 0.50, 0.31], l.dusk * 0.9), [0.82, 0.90, 1.02]);
    let (tint, bright, glow, reach) = if l.sun {
        (mix([1.0, 0.95, 0.82], [1.0, 0.62, 0.34], l.dusk), 1.08, 0.42, 3.6)
    } else {
        ([0.86, 0.90, 1.0], 1.0, 0.16, 7.5)
    };
    let veil = 1.0 - l.grey * 0.82;
    let faint = 1.0 - smooth(0.2, 0.5, s.cloud as f32);
    let night = (1.0 - l.day) * (1.0 - l.grey);
    picture(w, h, true, |x, y| {
        let (v, p) = ((y as f32 + 0.5) / h as f32, (x as f32 + 0.5) / h as f32);
        let mut c = mix(top, low, smooth(0.0, 1.06, v));
        if night > 0.02 {
            let (gx, gy) = (p * 34.0, v * 34.0);
            if hash(gx.floor(), gy.floor()) >= 0.955 {
                let (dx, dy) = (gx - gx.floor() - 0.5, gy - gy.floor() - 0.5);
                let star = (1.0 - smooth(0.0, 0.13, dx.hypot(dy))) * night * (1.0 - v * 0.7) * 0.8;
                c = c.map(|c| c + star);
            }
        }
        let (ox, oy) = (p - l.orb.0, v - l.orb.1);
        let d = ox.hypot(oy);
        let halo = (-d * reach).exp() * veil * glow;
        let mut disc = (1.0 - smooth(0.088, 0.098, d)) * faint * veil;
        if !l.sun {
            disc *= smooth(0.086, 0.098, (ox - 0.045).hypot(oy + 0.022));
        }
        // A fine grain, so the gradient never shows bands.
        let (k, grain) = (shade(v), (hash(x as f32 + 0.5, y as f32) - 0.5) * 0.022);
        let at = |i: usize| {
            let c = c[i] + halo * tint[i];
            (c + (tint[i] * bright - c) * disc) * k + grain
        };
        [at(0), at(1), at(2), 1.0]
    })
}

/// Two layers of cloud, lit from the sun's side.
fn clouds(s: &Scene, w: usize, h: usize, across: f32, seed: f32) -> Picture {
    let l = Light::new(s, across);
    let edge = 0.74 - 0.44 * s.cloud as f32;
    let lit = mix(mix([0.17, 0.20, 0.34], [1.0, 1.0, 1.0], l.day), [1.0, 0.70, 0.58], l.dusk * 0.75);
    let dark = mix(mix([0.07, 0.08, 0.17], [0.56, 0.66, 0.80], l.day), [0.40, 0.27, 0.46], l.dusk * 0.75);
    picture(w, h, false, |x, y| {
        let (v, p) = ((y as f32 + 0.5) / h as f32, (x as f32 + 0.5) / h as f32);
        let mut out = [0.0f32; 4];
        let (ox, oy) = (l.orb.0 - p + 0.001, l.orb.1 - v + 0.001);
        let far = ox.hypot(oy);
        for i in [0.0f32, 1.0] {
            let size = 1.5 + i * 1.3;
            let (qx, qy) = (p * size + seed * (0.022 + i * 0.016), (v * size + i * 9.7) * 1.75);
            let inner = fbm(qx * 1.4, qy * 1.4) * 0.55;
            let n = fbm(qx + inner, qy + inner);
            let m = smooth(edge, edge + 0.26, n + (v - 0.5) * 0.12) * (0.82 - i * 0.18);
            if m <= 0.0 {
                continue;
            }
            let lift = fbm(qx + ox / far * 0.16, qy + oy / far * 0.16);
            let t = smooth(-0.10, 0.20, lift - n + 0.07) * 0.8 + l.grey * 0.25;
            for c in 0..3 {
                out[c] = out[c] * (1.0 - m) + (lit[c] + (dark[c] - lit[c]) * t) * m;
            }
            out[3] = out[3] * (1.0 - m) + m;
        }
        let k = shade(v);
        [out[0] * k, out[1] * k, out[2] * k, out[3]]
    })
}

/// Taller than the sky, so it has somewhere to fall from.
fn falling(w: usize, h: usize) -> (usize, usize) {
    (w + (h as f64 * LEAN * FALLEN) as usize, (h as f64 * FALLEN) as usize)
}

fn rain(much: f32, w: usize, h: usize) -> Picture {
    let (fw, fh) = falling(w, h);
    picture(fw, fh, false, |x, y| {
        let (v, p) = ((y as f32 + 0.5) / h as f32, (x as f32 + 0.5) / h as f32);
        let mut a = 0.0;
        for k in [0.0f32, 1.0, 2.0] {
            let qx = (p + v * LEAN as f32) * (26.0 + k * 17.0);
            let cell = qx.floor();
            let qy = v * (2.1 + k * 0.8) + hash(cell, k * 7.0) * 9.0;
            let row = qy.floor();
            if hash(cell, row + k * 31.0) < 1.0 - much * 0.62 {
                continue;
            }
            let (side, fy) = ((qx - cell - 0.5).abs(), qy - row);
            a += (1.0 - smooth(0.0, 0.09, side))
                * smooth(0.0, 0.55, fy)
                * (1.0 - smooth(0.86, 1.0, fy))
                * (0.36 - k * 0.07);
        }
        [a * 0.72, a * 0.84, a, a]
    })
}

fn snow(much: f32, w: usize, h: usize) -> Picture {
    let (fw, fh) = falling(w, h);
    picture(fw, fh, false, |x, y| {
        let (v, p) = ((y as f32 + 0.5) / h as f32, (x as f32 + 0.5) / h as f32);
        let mut a = 0.0;
        for k in [0.0f32, 1.0, 2.0] {
            let (qx, qy) = (p * (7.0 + k * 4.0), v * (7.0 + k * 4.0));
            let (cx, cy) = (qx.floor(), qy.floor());
            if hash(cx + k * 13.0, cy + k * 13.0) < 1.0 - much * 0.5 {
                continue;
            }
            let dx = qx - cx - 0.5 - (hash(cx + k, cy + k) - 0.5) * 0.32;
            let dy = qy - cy - 0.5 - (hash(cy + k + 4.0, cx + k + 4.0) - 0.5) * 0.32;
            a += (1.0 - smooth(0.04, 0.16, dx.hypot(dy))) * (0.72 - k * 0.16);
        }
        [a, a, a, a]
    })
}

fn picture(width: usize, height: usize, opaque: bool, colour: impl Fn(usize, usize) -> [f32; 4]) -> Picture {
    let byte = |v: f32| (v.clamp(0.0, 1.0) * 255.0 + 0.5) as u8;
    let mut pixels = Vec::with_capacity(width * height * 4);
    for y in 0..height {
        for x in 0..width {
            let [r, g, b, a] = colour(x, y);
            pixels.extend([byte(b), byte(g), byte(r), if opaque { 255 } else { byte(a) }]);
        }
    }
    Picture { width, height, opaque, pixels }
}

fn smooth(a: f32, b: f32, x: f32) -> f32 {
    let t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}
fn mix(a: C, b: C, t: f32) -> C {
    [0, 1, 2].map(|i| a[i] + (b[i] - a[i]) * t)
}
fn fract(x: f32) -> f32 {
    x - x.floor()
}
fn hash(x: f32, y: f32) -> f32 {
    let (a, b) = (fract(x * 123.34), fract(y * 456.21));
    let d = a * (a + 45.32) + b * (b + 45.32);
    fract((a + d) * (b + d))
}
fn noise(x: f32, y: f32) -> f32 {
    let (ix, iy) = (x.floor(), y.floor());
    let ease = |d: f32| d * d * (3.0 - 2.0 * d);
    let (fx, fy) = (ease(x - ix), ease(y - iy));
    let (a, b) = (hash(ix, iy), hash(ix + 1.0, iy));
    let (c, d) = (hash(ix, iy + 1.0), hash(ix + 1.0, iy + 1.0));
    let up = a + (b - a) * fx;
    up + (c + (d - c) * fx - up) * fy
}
fn fbm(mut x: f32, mut y: f32) -> f32 {
    let (mut s, mut a) = (0.0, 0.5);
    for _ in 0..5 {
        s += noise(x, y) * a;
        (x, y) = (x * 2.03 + 17.1, y * 2.03 + 17.1);
        a *= 0.5;
    }
    s
}
