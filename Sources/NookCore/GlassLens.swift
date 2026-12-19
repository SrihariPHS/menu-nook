import Foundation

/// The dial's marks, and the pill of clear glass over them. The lens is from Muggleee/liquid-glass (MIT),
/// stretched from a circle to a pill: how far each point looks from where it is grows with its closeness to
/// the rim, so the middle magnifies and marks curve and crowd as they slide under the edge.
public struct GlassLens: Sendable {
    public struct Mark: Sendable {
        /// In points. `half` is half its width and half its height; its ends are round.
        public var x: Float, half: SIMD2<Float>, colour: SIMD4<Float>
        public init(x: Float, half: SIMD2<Float>, colour: SIMD4<Float>) { (self.x, self.half, self.colour) = (x, half, colour) }
    }
    public let marks: [Mark]
    /// Middle of the marks and of the glass, and half the glass's size.
    public var middle: SIMD2<Float>, pill: SIMD2<Float>
    /// The marks that could show at each whole point across.
    private let near: [Range<Int>]

    public init(marks: [Mark] = [], middle: SIMD2<Float> = .zero, pill: SIMD2<Float> = .zero) {
        let marks = marks.sorted { $0.x < $1.x }
        (self.marks, self.middle, self.pill) = (marks, middle, pill)
        // Both ends only ever move along.
        var first = 0, last = 0
        near = (0..<Int(max(0, (marks.last?.x ?? 0) + 8))).map { p in
            let p = Float(p)
            while first < marks.count, marks[first].x + marks[first].half.x + 1.6 < p { first += 1 }
            last = max(first, last)
            while last < marks.count, marks[last].x - marks[last].half.x - 1.6 <= p + 1 { last += 1 }
            return first..<last
        }
    }

    /// Fills `out`, premultiplied, `width` by `height` pixels with `scale` pixels to a point.
    public func draw(into out: UnsafeMutableBufferPointer<UInt32>, width: Int, height: Int, stride: Int, scale: Float) {
        let soft = 0.5 / scale, step = 1 / scale
        for y in 0..<height { out[(y * stride)..<(y * stride + width)].update(repeating: 0) }
        // The marks, each in its own small box.
        for mark in marks {
            let x0 = max(0, Int((mark.x - mark.half.x - 1) * scale)), x1 = min(width, Int((mark.x + mark.half.x + 1) * scale) + 1)
            let y0 = max(0, Int((middle.y - mark.half.y - 1) * scale)), y1 = min(height, Int((middle.y + mark.half.y + 1) * scale) + 1)
            guard x0 < x1, y0 < y1 else { continue }
            for y in y0..<y1 { for x in x0..<x1 {
                let p = SIMD2((Float(x) + 0.5) * step, (Float(y) + 0.5) * step), a = cover(mark, p, soft)
                if a > 0.002 { out[y * stride + x] = Self.pack(behind(p, soft)) }
            } }
        }
        // And the glass over them.
        let x0 = max(0, Int((middle.x - pill.x - 1) * scale)), x1 = min(width, Int((middle.x + pill.x + 1) * scale) + 1)
        let y0 = max(0, Int((middle.y - pill.y - 1) * scale)), y1 = min(height, Int((middle.y + pill.y + 1) * scale) + 1)
        guard x0 < x1, y0 < y1 else { return }
        let q = soft * 0.5
        for y in y0..<y1 { for x in x0..<x1 {
            let p = SIMD2((Float(x) + 0.5) * step, (Float(y) + 0.5) * step), st = p - middle, rim = edge(st)
            if rim > soft { continue }
            // Only under the rim is so much squeezed in that one look isn't enough.
            let glass = rim < -pill.y * 0.4 ? seen(st, soft) : (seen(st + SIMD2(-q, -q), soft) + seen(st + SIMD2(q, -q), soft) + seen(st + SIMD2(-q, q), soft) + seen(st + SIMD2(q, q), soft)) * 0.25
            let t = 1 - Self.smooth(-soft, soft, rim)
            out[y * stride + x] = Self.pack(t > 0.999 ? glass : behind(p, soft) * (1 - t) + glass * t)
        } }
    }

    @inline(__always) private func cover(_ m: Mark, _ p: SIMD2<Float>, _ soft: Float) -> Float {
        let dx = abs(p.x - m.x)
        guard dx <= m.half.x + soft + 1 else { return 0 }
        let dy = max(0, abs(p.y - middle.y) - (m.half.y - m.half.x))
        return m.colour.w * (1 - Self.smooth(-soft, soft, (dx * dx + dy * dy).squareRoot() - m.half.x))
    }
    @inline(__always) private func behind(_ p: SIMD2<Float>, _ soft: Float) -> SIMD4<Float> {
        var sum = SIMD4<Float>.zero
        let at = Int(p.x)
        guard p.x >= 0, at < near.count else { return sum }
        for i in near[at] {
            let a = cover(marks[i], p, soft)
            if a > 0 { let c = marks[i].colour; sum = SIMD4(c.x * a, c.y * a, c.z * a, a) + sum * (1 - a) }
        }
        return sum
    }
    @inline(__always) private func edge(_ p: SIMD2<Float>) -> Float {
        let x = max(abs(p.x) - (pill.x - pill.y), 0)
        return (x * x + p.y * p.y).squareRoot() - pill.y
    }
    /// What the glass shows at `st` from its middle: the middle a touch larger, and more and more of what
    /// lies beyond squeezed in under the rim.
    @inline(__always) private func seen(_ st: SIMD2<Float>, _ soft: Float) -> SIMD4<Float> {
        let near = min(1, max(0, 1 + edge(st) / pill.y)), bend = 0.94 + 0.30 * near * near * near
        let ink = behind(middle + st * bend, soft)
        // Clear: barely lighter than what it lies on, a little more towards its foot. No glow.
        let light = 0.035 + 0.045 * min(1, max(0, 0.5 + 0.5 * st.y / pill.y))
        return ink + SIMD4(repeating: light) * (1 - ink.w)
    }
    @inline(__always) private static func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float { let t = min(1, max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t) }
    @inline(__always) private static func pack(_ c: SIMD4<Float>) -> UInt32 {
        let v = SIMD4<UInt32>(c.clamped(lowerBound: .zero, upperBound: .one) * 255 + 0.5)
        return v.z | v.y << 8 | v.x << 16 | v.w << 24
    }
}
