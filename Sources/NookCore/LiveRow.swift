import CoreGraphics

/// What sits beside the camera while the notch is closed: how wide each thing may be.
public enum LiveRow {
    /// Each wanted width, or a dot's where that would run out of room, starting from the last. What
    /// still doesn't fit is left out, but the first always shows.
    public static func fit(_ wanted: [CGFloat], dot: CGFloat, gap: CGFloat, room: CGFloat) -> [CGFloat] {
        var widths = wanted.map { max(dot, $0) }
        func total() -> CGFloat { widths.reduce(0) { $0 + $1 + gap } }
        for i in widths.indices.reversed() where total() > room { widths[i] = dot }
        while widths.count > 1, total() > room { widths.removeLast() }
        return widths
    }

    /// Near edges, counted outward from the camera.
    public static func starts(_ widths: [CGFloat], gap: CGFloat) -> [CGFloat] {
        var at = gap
        return widths.map { w in defer { at += w + gap }; return at }
    }
}
