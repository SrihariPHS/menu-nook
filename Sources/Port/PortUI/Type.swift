// Setting text: where lines break, where each letter stands, and what is left out when it doesn't fit.

/// Text measured and broken into lines, ready to draw.
final class TextLayout {
    /// Part of one run on one line. `x` is where each of its UTF-16 units starts, and where the last one ends.
    struct Bit { var run: TextRun, x: ArraySlice<CGFloat>, at: CGFloat, start: Int, icon: Icon? }
    struct Line { var bits: [Bit] = [], start = 0, end = 0, top: CGFloat = 0, base: CGFloat = 0, height: CGFloat = 0, width: CGFloat = 0, dx: CGFloat = 0 }
    private(set) var lines: [Line] = [], size = CGSize.zero, truncated = false
    var first: CGFloat { lines.first?.base ?? 0 }
    var last: CGFloat { lines.last?.base ?? 0 }

    /// One run, measured whole so its letters are spaced as neighbours.
    private struct Stretch { let run: TextRun, units: [UInt16], x: [CGFloat], start: Int, icon: Icon? }
    private let parts: [Stretch], units: [UInt16]

    init(_ runs: [TextRun], _ s: TextShape) {
        var n = 0, all: [UInt16] = []
        parts = runs.map { r in
            let u = Array(r.text.utf16); defer { n += u.count; all += u }
            if let name = r.symbol, let i = Icons.find(name) { return Stretch(run: r, units: u, x: [0, i.size(r.font.size, r.font.weight).width], start: n, icon: i) }
            var x = _Platform.measure(r.text, r.font)
            if r.tracking != 0 { for i in x.indices { x[i] += r.tracking * CGFloat(i) } }
            return Stretch(run: r, units: u, x: x, start: n, icon: nil)
        }
        units = all
        breakUp(s)
    }
    private func width(_ a: Int, _ b: Int) -> CGFloat {
        guard b > a else { return 0 }
        var w: CGFloat = 0
        for p in parts where p.start < b && p.start + p.units.count > a { w += p.x[min(b - p.start, p.units.count)] - p.x[max(a - p.start, 0)] }
        return w
    }
    private static func gap(_ u: UInt16) -> Bool { u == 32 || u == 9 }
    private static func wide(_ u: UInt16) -> Bool { u >= 0x2E80 && u < 0xD800 || u >= 0xF900 && u < 0xFE00 || u >= 0xFF00 }
    private func visible(_ a: Int, _ b: Int) -> Int { var e = b; while e > a, Self.gap(units[e - 1]) || units[e - 1] == 10 { e -= 1 }; return e }
    /// Never inside a character made of several units.
    private func whole(_ i: Int) -> Int { var i = i; while i > 0, i < units.count, units[i] & 0xFC00 == 0xDC00 || units[i] == 0xFE0F || units[i] == 0x200D || units[i - 1] == 0x200D { i -= 1 }; return i }

    private func breakUp(_ s: TextShape) {
        let n = units.count, room = s.width + 0.01
        var spans: [(Int, Int)] = [], a = 0
        while a < n || spans.isEmpty || (a == n && units.last == 10 && spans.last?.1 == n) {
            if a >= n { spans.append((n, n)); break }
            var end = a, good = a, i = a
            while i < n {
                if units[i] == 10 { i += 1; good = i; break }
                // The end of this word.
                var j = i
                while j < n, Self.gap(units[j]) { j += 1 }
                while j < n, !Self.gap(units[j]), units[j] != 10 { j += 1; if units[j - 1] == 45 || Self.wide(units[j - 1]) || j < n && Self.wide(units[j]) { break } }
                if width(a, j) > room { break }
                i = j; good = j
            }
            if good == a {
                // A word too long for a line of its own.
                var k = a + 1
                while k < n, units[k] != 10, width(a, k + 1) <= room { k += 1 }
                good = max(a + 1, whole(k))
                if good <= a { good = min(n, a + 2) }
            }
            while good < n, Self.gap(units[good]), units[good - 1] != 10 { good += 1 }
            end = good
            spans.append((a, end)); a = end
            if s.lines > 0, spans.count == s.lines { break }
            if a == n, units.last != 10 { break }
        }
        // One word is rarely left on the second line alone, as on a Mac: the word before it comes down too.
        for k in spans.indices.dropLast() {
            let (a, b) = spans[k], (_, e) = spans[k + 1], from = visible(b, e)
            guard k == 0 || units[a - 1] == 10, units[b - 1] != 10, e == n || units[e - 1] == 10, from > b, !units[b..<from].contains(where: { Self.gap($0) || Self.wide($0) }) else { continue }
            var w = visible(a, b)
            while w > a, !Self.gap(units[w - 1]) { w -= 1 }
            // As far as the second line stays no longer than about twice what is left of the first.
            if w > a, Self.gap(units[b - 1]), width(w, from) <= min(room, width(a, visible(a, w)) * 1.82) { spans[k].1 = w; spans[k + 1].0 = w }
        }
        let cut = (spans.last?.1 ?? 0) < n && visible(spans.last!.1, n) > spans.last!.1
        truncated = cut
        var y: CGFloat = 0
        for (k, (a, b)) in spans.enumerated() {
            var l = cut && k == spans.count - 1 ? short(a, s) : line(a, visible(a, b))
            l.start = a; l.end = b
            var up: CGFloat = 0, down: CGFloat = 0
            for f in parts where l.bits.contains(where: { $0.start >= f.start && $0.start <= f.start + f.units.count }) { up = max(up, f.run.font.ascent); down = max(down, f.run.font.descent) }
            if up == 0, let f = parts.last(where: { $0.start <= a }) ?? parts.first { up = f.run.font.ascent; down = f.run.font.descent }
            if k > 0 { y += s.spacing }
            (l.top, l.base, l.height) = (y, y + up, up + down)
            y += up + down
            lines.append(l)
        }
        let w = lines.map(\.width).max() ?? 0
        size = CGSize(width: (min(w, max(room, 0)) * 2 - 0.02).rounded(.up) / 2, height: y)
        for i in lines.indices { let over = size.width - lines[i].width; lines[i].dx = s.align == .center ? max(0, over / 2) : s.align == .trailing ? max(0, over) : 0 }
    }
    private func line(_ a: Int, _ b: Int, from: CGFloat = 0) -> Line {
        var l = Line(), x = from
        for p in parts where p.start < b && p.start + p.units.count > a {
            let i = max(a - p.start, 0), j = min(b - p.start, p.units.count)
            var r = p.run; r.text = String(decoding: p.units[i..<j], as: UTF16.self)
            l.bits.append(Bit(run: r, x: p.x[i...j], at: x, start: p.start + i, icon: p.icon)); x += p.x[j] - p.x[i]
        }
        l.width = x
        return l
    }
    /// The last line there is room for, with what didn't fit replaced by three dots.
    private func short(_ a: Int, _ s: TextShape) -> Line {
        var stop = a; while stop < units.count, units[stop] != 10 { stop += 1 }
        let f = parts.last { $0.start <= a } ?? parts[0]
        var dots = f.run; dots.text = "…"; dots.symbol = nil
        let d = _Platform.measure("…", dots.font), room = s.width - d[1]
        func add(_ l: inout Line, _ at: Int) { l.bits.append(Bit(run: dots, x: d[...], at: l.width, start: at, icon: nil)); l.width += d[1] }
        func back(_ to: Int, _ w: CGFloat) -> Int { var i = to; while i > a, width(i - 1, to) <= w { i -= 1 }; return i }
        func on(_ from: Int, _ w: CGFloat) -> Int { var i = from; while i < stop, width(from, i + 1) <= w { i += 1 }; return whole(i) }
        switch s.cut {
        case .tail: var l = line(a, visible(a, on(a, room))); add(&l, l.bits.last.map { $0.start + $0.x.count - 1 } ?? a); return l
        case .head: var l = Line(); add(&l, a); let r = line(back(units.count, room), units.count, from: l.width); l.bits += r.bits; l.width = r.width; return l
        case .middle: let i = visible(a, on(a, room / 2)); var l = line(a, i); add(&l, i); let r = line(back(units.count, s.width - l.width), units.count, from: l.width); l.bits += r.bits; l.width = r.width; return l
        }
    }

    // MARK: Finding places in it
    private func x(_ l: Line, _ i: Int) -> CGFloat {
        for b in l.bits where i <= b.start + b.x.count - 1 { return l.dx + b.at + (i <= b.start ? 0 : b.x[b.x.startIndex + i - b.start] - b.x[b.x.startIndex]) }
        return l.dx + l.width + (i > visible(l.start, l.end) ? width(visible(l.start, l.end), min(i, l.end)) : 0)
    }
    private func line(of i: Int) -> Line? { lines.last { $0.start <= i } ?? lines.first }
    func caret(_ i: Int) -> CGRect { guard let l = line(of: i) else { return .zero }; return CGRect(x: x(l, i), y: l.top, width: 0, height: l.height) }
    func index(at p: CGPoint) -> Int {
        guard let l = lines.last(where: { $0.top <= p.y }) ?? lines.first else { return 0 }
        let stop = l.end > l.start && l.end <= units.count && units[l.end - 1] == 10 ? l.end - 1 : l.end
        var best = l.start, off = CGFloat.infinity
        for i in l.start...max(l.start, stop) where whole(i) == i { let d = abs(x(l, i) - p.x); if d < off { off = d; best = i } }
        return best
    }
    func rects(_ r: Range<Int>) -> [CGRect] { lines.compactMap { l in let a = max(r.lowerBound, l.start), b = min(r.upperBound, l.end); guard b > a else { return nil }; let x0 = x(l, a); return CGRect(x: x0, y: l.top, width: max(2, x(l, b) - x0), height: l.height) } }
}
extension Pen {
    func text(_ t: TextLayout, _ paint: Paint) {
        let box = CGRect(origin: .zero, size: t.size)
        for l in t.lines { for b in l.bits {
            let look = b.run.color.map { Paint($0) } ?? paint, at = CGPoint(x: l.dx + b.at, y: l.base)
            save(); move(at)
            if let i = b.icon { move(.init(x: 0, y: -i.baseline(b.run.font.size, b.run.font.weight))); i.draw(self, b.run.font.size, b.run.font.weight, look, many: false, small: box.offsetBy(dx: -at.x, dy: -at.y)) }
            else { glyphs(b.run.text, b.x, b.run.font, look, in: box.offsetBy(dx: -at.x, dy: -at.y)) }
            let w = b.x.last! - b.x.first!, thick = max(0.5, b.run.font.size / 16)
            if b.run.underline { fill(Path(CGRect(x: 0, y: b.run.font.size * 0.11, width: w, height: thick)), look, in: box, eo: false) }
            if b.run.strike { fill(Path(CGRect(x: 0, y: -b.run.font.size * 0.28, width: w, height: thick)), look, in: box, eo: false) }
            restore()
        } }
    }
}
