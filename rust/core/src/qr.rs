//! The square a phone's camera reads. Words as bytes, with the middle amount of repair ("M"), up to 213 bytes, which is
//! plenty for a link.
#![allow(
    clippy::precedence,
    clippy::manual_is_multiple_of,
    clippy::needless_range_loop,
    reason = "written the way the standard writes it, so one can be checked against the other"
)]

/// For each size: repair bytes in a block, then how long each block is.
const PLANS: [(usize, &[usize]); 10] = [
    (10, &[16]),
    (16, &[28]),
    (26, &[44]),
    (18, &[32, 32]),
    (24, &[43, 43]),
    (16, &[27, 27, 27, 27]),
    (18, &[31, 31, 31, 31]),
    (22, &[38, 38, 39, 39]),
    (22, &[36, 36, 36, 37, 37]),
    (26, &[43, 43, 43, 43, 44]),
];
const MARKS: [&[usize]; 10] =
    [&[], &[6, 18], &[6, 22], &[6, 26], &[6, 30], &[6, 34], &[6, 22, 38], &[6, 24, 42], &[6, 26, 46], &[6, 28, 50]];

type Rows = Vec<Vec<bool>>;

/// Powers of two in the field the repair is worked out in, twice over so sums of two need no wrapping, and their inverse.
fn field() -> ([u8; 512], [usize; 256]) {
    let (mut exp, mut log, mut x) = ([0u8; 512], [0usize; 256], 1usize);
    for i in 0..255 {
        (exp[i], exp[i + 255]) = (x as u8, x as u8);
        log[x] = i;
        x <<= 1;
        if x > 255 {
            x ^= 0x11d;
        }
    }
    (exp, log)
}

fn repair(data: &[u8], n: usize) -> Vec<u8> {
    let (exp, log) = field();
    let times = |a: u8, b: u8| if a == 0 || b == 0 { 0 } else { exp[log[a as usize] + log[b as usize]] };
    let mut g = vec![1u8];
    for e in exp.iter().take(n) {
        let mut next = vec![0u8; g.len() + 1];
        for (j, c) in g.iter().enumerate() {
            next[j] ^= c;
            next[j + 1] ^= times(*c, *e);
        }
        g = next;
    }
    let mut r = data.to_vec();
    r.resize(data.len() + n, 0);
    for i in 0..data.len() {
        let k = r[i];
        for (j, c) in g.iter().enumerate().filter(|_| k != 0) {
            r[i + j] ^= times(*c, k);
        }
    }
    r.split_off(data.len())
}

/// Rows of dark squares, without the quiet edge. Nothing if it's too long.
pub fn make(text: &str) -> Option<Rows> {
    let bytes = text.as_bytes();
    let fits = |i: &usize| bytes.len() + if *i < 9 { 2 } else { 3 } <= PLANS[*i].1.iter().sum::<usize>();
    let v = (0..PLANS.len()).find(fits)? + 1;
    let (extra, plan) = PLANS[v - 1];
    let room: usize = plan.iter().sum();

    let mut bits: Vec<bool> = Vec::new();
    let mut put = |x: usize, n: usize| bits.extend((0..n).rev().map(|i| x >> i & 1 == 1));
    put(4, 4);
    put(bytes.len(), if v < 10 { 8 } else { 16 });
    bytes.iter().for_each(|b| put(*b as usize, 8));
    bits.resize((bits.len() + 4).min(room * 8).next_multiple_of(8), false);
    let mut words: Vec<u8> = bits.chunks(8).map(|c| c.iter().fold(0, |a, b| a << 1 | u8::from(*b))).collect();
    let pad = [0xec, 0x11].into_iter().cycle().take(room - words.len());
    words.extend(pad);

    let mut rest = &words[..];
    let blocks: Vec<&[u8]> = plan
        .iter()
        .map(|n| {
            let (block, after) = rest.split_at(*n);
            rest = after;
            block
        })
        .collect();
    let fixes: Vec<Vec<u8>> = blocks.iter().map(|b| repair(b, extra)).collect();
    let longest = plan.iter().copied().max()?;
    let mut all: Vec<u8> = (0..longest).flat_map(|i| blocks.iter().filter_map(move |b| b.get(i).copied())).collect();
    all.extend((0..extra).flat_map(|i| fixes.iter().map(move |f| f[i])));

    let (dark, fixed) = frame(v);
    let n = dark.len();
    let mut dark = dark;
    let mut stream = all.iter().flat_map(|b| (0..8).map(move |i| b >> (7 - i) & 1 == 1));
    let (mut c, mut up) = (n - 1, true);
    while c > 0 {
        if c == 6 {
            c -= 1;
        }
        for i in 0..n {
            let r = if up { n - 1 - i } else { i };
            for x in [c, c - 1] {
                if !fixed[r][x] {
                    dark[r][x] = stream.next().unwrap_or(false);
                }
            }
        }
        up = !up;
        c = c.saturating_sub(2);
    }
    (0..8).map(|m| laid(&dark, &fixed, m)).min_by_key(score)
}

/// The corner marks, the lines between them and what is kept free, and which squares those are.
fn frame(v: usize) -> (Rows, Rows) {
    let n = 17 + 4 * v;
    let (mut dark, mut fixed) = (vec![vec![false; n]; n], vec![vec![false; n]; n]);
    let mut set = |r: isize, c: isize, on: bool| {
        if (0..n as isize).contains(&r) && (0..n as isize).contains(&c) {
            dark[r as usize][c as usize] = on;
            fixed[r as usize][c as usize] = true;
        }
    };
    let last = n as isize;
    for i in 0..last {
        set(6, i, i % 2 == 0);
        set(i, 6, i % 2 == 0);
    }
    for (r, c) in [(0, 0), (0, last - 7), (last - 7, 0)] {
        for y in -1..=7 {
            for x in -1..=7isize {
                let d = (x - 3).abs().max((y - 3isize).abs());
                set(r + y, c + x, d != 2 && d < 4);
            }
        }
    }
    let marks = MARKS[v - 1];
    for r in marks {
        for c in marks {
            let corner = [(6, 6), (6, n - 7), (n - 7, 6)].contains(&(*r, *c));
            for (y, x) in (-2..=2isize).flat_map(|y| (-2..=2isize).map(move |x| (y, x))).filter(|_| !corner) {
                set(*r as isize + y, *c as isize + x, x.abs().max(y.abs()) != 1);
            }
        }
    }
    for i in (0..9).filter(|i| *i != 6) {
        set(8, i, false);
        set(i, 8, false);
    }
    for i in 0..8 {
        set(8, last - 1 - i, false);
        set(last - 1 - i, 8, false);
    }
    set(last - 8, 8, true);
    if v >= 7 {
        let rem = (0..12).fold(v, |r, _| r << 1 ^ (r >> 11) * 0x1f25);
        let info = v << 12 | rem;
        for i in 0..18 {
            let on = info >> i & 1 == 1;
            let (a, b) = (last - 11 + i % 3, i / 3);
            set(a, b, on);
            set(b, a, on);
        }
    }
    (dark, fixed)
}

/// With one of the eight patterns over it, and which one written beside the corners.
fn laid(dark: &Rows, fixed: &Rows, m: usize) -> Rows {
    let (n, mut d) = (dark.len(), dark.clone());
    for r in 0..n {
        for c in 0..n {
            d[r][c] ^= !fixed[r][c] && flips(m, r, c);
        }
    }
    // The amount of repair ("M" is 0) and the pattern.
    let rem = (0..10).fold(m, |r, _| r << 1 ^ (r >> 9) * 0x537);
    let info = (m << 10 | rem) ^ 0x5412;
    let on = |i: usize| info >> i & 1 == 1;
    for i in 0..6 {
        d[i][8] = on(i);
    }
    (d[7][8], d[8][8], d[8][7]) = (on(6), on(7), on(8));
    for i in 9..15 {
        d[8][14 - i] = on(i);
    }
    for i in 0..8 {
        d[8][n - 1 - i] = on(i);
    }
    for i in 8..15 {
        d[n - 15 + i][8] = on(i);
    }
    d
}
fn flips(m: usize, r: usize, c: usize) -> bool {
    match m {
        0 => (r + c) % 2 == 0,
        1 => r % 2 == 0,
        2 => c % 3 == 0,
        3 => (r + c) % 3 == 0,
        4 => (r / 2 + c / 3) % 2 == 0,
        5 => r * c % 2 + r * c % 3 == 0,
        6 => (r * c % 2 + r * c % 3) % 2 == 0,
        _ => ((r + c) % 2 + r * c % 3) % 2 == 0,
    }
}

/// Lower reads more easily: no long runs, no blocks, nothing like the corner marks, and about half dark.
fn score(d: &Rows) -> usize {
    const LOOK: [[bool; 11]; 2] = [
        [true, false, true, true, true, false, true, false, false, false, false],
        [false, false, false, false, true, false, true, true, true, false, true],
    ];
    let n = d.len();
    let line = |l: &[bool]| {
        let runs: usize = l.chunk_by(|a, b| a == b).map(|r| if r.len() >= 5 { r.len() - 2 } else { 0 }).sum();
        runs + 40 * l.windows(11).map(|w| LOOK.iter().filter(|x| *x == w).count()).sum::<usize>()
    };
    let mut s = 0;
    for i in 0..n {
        let down: Vec<bool> = d.iter().map(|r| r[i]).collect();
        s += line(&d[i]) + line(&down);
    }
    for r in 0..n - 1 {
        for c in 0..n - 1 {
            if d[r][c] == d[r][c + 1] && d[r][c] == d[r + 1][c] && d[r][c] == d[r + 1][c + 1] {
                s += 3;
            }
        }
    }
    let on = d.iter().flatten().filter(|x| **x).count();
    s + (on * 20).abs_diff(n * n * 10) / (n * n) * 10
}
