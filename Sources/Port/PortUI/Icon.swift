// The icons Nook asks for by SF Symbol name, drawn from open ones that were fitted to the same sizes.

/// One icon. Its measures are the symbol's own, so what stands beside it stands where it does on a Mac.
final class Icon {
    private let wide: [CGFloat], tall: [CGFloat], base: CGFloat, bold: [CGFloat], ink: [CGRect], parts: [(Character, Path)]
    init?(_ line: Substring) {
        let f = line.split(separator: "|", omittingEmptySubsequences: false)
        guard f.count == 7 else { return nil }
        func nums(_ s: Substring) -> [CGFloat] { s.split(separator: " ").map { CGFloat(Int($0) ?? 0) / 1000 } }
        (wide, tall, base, bold) = (nums(f[1]), nums(f[2]), nums(f[3])[0], nums(f[4]))
        ink = f[5].split(separator: ",").map { let n = nums($0); return CGRect(x: n[0], y: n[1], width: n[2], height: n[3]) }
        parts = f[6].split(separator: ";").map { s in s.first == "M" ? ("-", Self.path(s)) : (s.first!, Self.path(s.dropFirst())) }
    }
    private static func path(_ s: Substring) -> Path {
        var p = Path(), n: [CGFloat] = [], v = 0, neg = false, any = false, op: UInt8 = 0
        func done() { if any { n.append(CGFloat(neg ? -v : v) / 1000) }; v = 0; neg = false; any = false }
        func flush() {
            done()
            func at(_ i: Int) -> CGPoint { .init(x: n[i], y: n[i + 1]) }
            switch op { case 77: p.move(to: at(0)); case 76: p.addLine(to: at(0)); case 81: p.addQuadCurve(to: at(2), control: at(0)); case 67: p.addCurve(to: at(4), control1: at(0), control2: at(2)); case 90: p.closeSubpath(); default: break }
            n.removeAll(keepingCapacity: true)
        }
        for u in s.utf8 { switch u { case 45: neg = true; case 48...57: v = v * 10 + Int(u - 48); any = true; case 32: done(); default: flush(); op = u } }
        flush()
        return p
    }
    /// Regular, semibold and heavy are known; the others lie between.
    private func mix<T: VectorArithmetic>(_ l: [T], _ w: Int) -> T { let t = Double(min(800, max(400, w)) - 400) / 200, i = t < 1 ? 0 : 1; return l[i] + (l[i + 1] - l[i]).scaled(by: t - Double(i)) }
    func size(_ em: CGFloat, _ w: Int) -> CGSize { .init(width: mix(wide, w) * em, height: mix(tall, w) * em) }
    func baseline(_ em: CGFloat, _ w: Int) -> CGFloat { base * em }
    func draw(_ pen: Pen, _ em: CGFloat, _ w: Int, _ look: Paint, many: Bool, layers: [Paint] = [], small: CGRect) {
        let extra = mix(bold, w), a = ink[0], b = CGRect(origin: mix(ink.map(\.origin), w), size: mix(ink.map(\.size), w))
        let t = CGAffineTransform(translationX: b.minX * em, y: b.minY * em).scaledBy(x: b.width / a.width * em, y: b.height / a.height * em).translatedBy(x: -a.minX, y: -a.minY)
        for (c, p) in parts {
            // A to C are the symbol's layers, and D to F what the first layers draw inside the others.
            let inside = "DEF".contains(c)
            if inside, layers.isEmpty { continue }
            let layer = c.asciiValue.map { (Int($0) - 65) % 3 } ?? 0, own = many ? Self.colour(c).map { Paint($0) } : c.isUppercase && !layers.isEmpty ? layers[min(layer, layers.count - 1)] : nil
            let p = p.applying(t), extra = inside ? 0 : extra, look = own ?? look
            pen.fill(p, look, in: small, eo: true)
            if extra * em > 0.05 { pen.stroke(p, StrokeStyle(lineWidth: extra * em, lineJoin: .round), look, in: small) }
        }
    }
    /// As large as fits in a box, in the middle of it.
    func draw(_ pen: Pen, in r: CGRect, _ look: Paint) {
        let one = size(1, 500), em = min(r.width / max(0.01, one.width), r.height / max(0.01, one.height)), s = size(em, 500)
        pen.save(); pen.move(.init(x: r.midX - s.width / 2, y: r.midY - s.height / 2)); draw(pen, em, 500, look, many: false, small: CGRect(origin: .zero, size: s)); pen.restore()
    }
    private static func colour(_ c: Character) -> RGBA? { switch c { case "y": RGBA(1, 0.8, 0); case "b": RGBA(0.35, 0.78, 0.98); case "w": .white; case "m": RGBA(0.86, 0.88, 0.95); default: nil } }
}
enum Icons {
    private static let lines: [Substring: Substring] = Dictionary(iconData.split(separator: "\n").map { ($0.prefix { $0 != "|" }, $0) }, uniquingKeysWith: { a, _ in a })
    private static var made: [String: Icon] = [:]
    static func find(_ n: String) -> Icon? {
        if let i = made[n] { return i }
        guard let l = lines[Substring(n)], let i = Icon(l) else { if !n.isEmpty, missing.insert(n).inserted { print("no icon for", n) }; return nil }
        made[n] = i
        return i
    }
    private static var missing: Set<String> = []
}
