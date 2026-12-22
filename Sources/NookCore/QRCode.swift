import Foundation

/// The square a phone's camera reads. A Mac has one built in; this is for Windows. Words as bytes, with the middle amount
/// of repair ("M"), up to 213 bytes, which is plenty for a link.
public enum QRCode {
    /// For each size: repair bytes in a block, then blocks of a length, twice.
    private static let plans: [(repair: Int, blocks: [Int])] = [
        (10, [16]), (16, [28]), (26, [44]), (18, [32, 32]), (24, [43, 43]), (16, [27, 27, 27, 27]), (18, [31, 31, 31, 31]),
        (22, [38, 38, 39, 39]), (22, [36, 36, 36, 37, 37]), (26, [43, 43, 43, 43, 44]),
    ]
    private static let marks: [[Int]] = [[], [6, 18], [6, 22], [6, 26], [6, 30], [6, 34], [6, 22, 38], [6, 24, 42], [6, 26, 46], [6, 28, 50]]
    private static let field: (exp: [Int], log: [Int]) = {
        var e = [Int](repeating: 0, count: 512), l = [Int](repeating: 0, count: 256), x = 1
        for i in 0..<255 { e[i] = x; l[x] = i; x <<= 1; if x > 255 { x ^= 0x11d } }
        for i in 255..<512 { e[i] = e[i - 255] }
        return (e, l)
    }()
    private static func times(_ a: Int, _ b: Int) -> Int { a == 0 || b == 0 ? 0 : field.exp[field.log[a] + field.log[b]] }

    static func repair(_ data: [Int], _ n: Int) -> [Int] {
        var g = [1]
        for i in 0..<n { var next = [Int](repeating: 0, count: g.count + 1); for (j, c) in g.enumerated() { next[j] ^= c; next[j + 1] ^= times(c, field.exp[i]) }; g = next }
        var r = data + [Int](repeating: 0, count: n)
        for i in data.indices where r[i] != 0 { let k = r[i]; for j in g.indices { r[i + j] ^= times(g[j], k) } }
        return Array(r.suffix(n))
    }

    /// Rows of dark squares, without the quiet edge. Nothing if it's too long.
    public static func make(_ text: String) -> [[Bool]]? {
        let bytes = Array(text.utf8)
        guard let v = plans.indices.first(where: { i in bytes.count + (i < 9 ? 2 : 3) <= plans[i].blocks.reduce(0, +) }).map({ $0 + 1 }) else { return nil }
        let plan = plans[v - 1], room = plan.blocks.reduce(0, +)
        var bits: [Bool] = []
        func put(_ x: Int, _ n: Int) { for i in (0..<n).reversed() { bits.append(x >> i & 1 == 1) } }
        put(4, 4); put(bytes.count, v < 10 ? 8 : 16); bytes.forEach { put(Int($0), 8) }
        put(0, min(4, room * 8 - bits.count)); while bits.count % 8 != 0 { bits.append(false) }
        var words = stride(from: 0, to: bits.count, by: 8).map { i in (0..<8).reduce(0) { $0 << 1 | (bits[i + $1] ? 1 : 0) } }
        var pad = 0xec; while words.count < room { words.append(pad); pad ^= 0xec ^ 0x11 }
        var blocks: [[Int]] = [], at = 0
        for n in plan.blocks { blocks.append(Array(words[at..<at + n])); at += n }
        let fixes = blocks.map { repair($0, plan.repair) }
        var all: [Int] = []
        for i in 0..<plan.blocks.max()! { for b in blocks where i < b.count { all.append(b[i]) } }
        for i in 0..<plan.repair { for f in fixes { all.append(f[i]) } }

        let n = 17 + 4 * v
        var dark = [[Bool]](repeating: [Bool](repeating: false, count: n), count: n), fixed = dark
        func set(_ r: Int, _ c: Int, _ on: Bool) { guard (0..<n).contains(r), (0..<n).contains(c) else { return }; dark[r][c] = on; fixed[r][c] = true }
        for i in 0..<n { set(6, i, i % 2 == 0); set(i, 6, i % 2 == 0) }
        for (r, c) in [(0, 0), (0, n - 7), (n - 7, 0)] { for y in -1...7 { for x in -1...7 { let d = max(abs(x - 3), abs(y - 3)); set(r + y, c + x, d != 2 && d < 4) } } }
        for r in marks[v - 1] { for c in marks[v - 1] where !(r == 6 && c == 6) && !(r == 6 && c == n - 7) && !(r == n - 7 && c == 6) { for y in -2...2 { for x in -2...2 { set(r + y, c + x, max(abs(x), abs(y)) != 1) } } } }
        for i in 0..<9 { for (r, c) in [(8, i), (i, 8)] where !fixed[r][c] { set(r, c, false) } }
        for i in 0..<8 { set(8, n - 1 - i, false); set(n - 1 - i, 8, false) }
        set(n - 8, 8, true)
        if v >= 7 {
            var rem = v; for _ in 0..<12 { rem = rem << 1 ^ (rem >> 11) * 0x1f25 }
            let info = v << 12 | rem
            for i in 0..<18 { let on = info >> i & 1 == 1; set(n - 11 + i % 3, i / 3, on); set(i / 3, n - 11 + i % 3, on) }
        }
        var stream = all.flatMap { b in (0..<8).map { b >> (7 - $0) & 1 == 1 } }.makeIterator()
        var c = n - 1, up = true
        while c > 0 {
            if c == 6 { c -= 1 }
            for i in 0..<n { let r = up ? n - 1 - i : i; for x in [c, c - 1] where !fixed[r][x] { dark[r][x] = stream.next() ?? false } }
            up.toggle(); c -= 2
        }
        return (0..<8).map { m -> [[Bool]] in
            var d = dark
            for r in 0..<n { for c in 0..<n where !fixed[r][c] { if flips(m, r, c) { d[r][c].toggle() } } }
            // The amount of repair ("M" is 0) and which pattern was laid over it.
            var rem = m; for _ in 0..<10 { rem = rem << 1 ^ (rem >> 9) * 0x537 }
            let info = (m << 10 | rem) ^ 0x5412
            func on(_ i: Int) -> Bool { info >> i & 1 == 1 }
            for i in 0..<6 { d[i][8] = on(i) }
            d[7][8] = on(6); d[8][8] = on(7); d[8][7] = on(8)
            for i in 9..<15 { d[8][14 - i] = on(i) }
            for i in 0..<8 { d[8][n - 1 - i] = on(i) }
            for i in 8..<15 { d[n - 15 + i][8] = on(i) }
            return d
        }.min { score($0) < score($1) }
    }
    private static func flips(_ m: Int, _ r: Int, _ c: Int) -> Bool {
        switch m {
        case 0: (r + c) % 2 == 0
        case 1: r % 2 == 0
        case 2: c % 3 == 0
        case 3: (r + c) % 3 == 0
        case 4: (r / 2 + c / 3) % 2 == 0
        case 5: r * c % 2 + r * c % 3 == 0
        case 6: (r * c % 2 + r * c % 3) % 2 == 0
        default: ((r + c) % 2 + r * c % 3) % 2 == 0
        }
    }
    /// Lower reads more easily: no long runs, no blocks, nothing like the corner marks, and about half dark.
    private static func score(_ d: [[Bool]]) -> Int {
        let n = d.count
        var s = 0
        func line(_ at: (Int) -> Bool) {
            var run = 1
            for i in 1...n { if i < n, at(i) == at(i - 1) { run += 1 } else { if run >= 5 { s += run - 2 }; run = 1 } }
            let look: [[Bool]] = [[true, false, true, true, true, false, true, false, false, false, false], [false, false, false, false, true, false, true, true, true, false, true]]
            for i in 0...(n - 11) { for l in look where (0..<11).allSatisfy({ at(i + $0) == l[$0] }) { s += 40 } }
        }
        for i in 0..<n { line { d[i][$0] }; line { d[$0][i] } }
        for r in 0..<n - 1 { for c in 0..<n - 1 where d[r][c] == d[r][c + 1] && d[r][c] == d[r + 1][c] && d[r][c] == d[r + 1][c + 1] { s += 3 } }
        return s + abs(d.joined().filter { $0 }.count * 20 - n * n * 10) / (n * n) * 10
    }
}
