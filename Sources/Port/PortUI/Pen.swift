#if os(Windows)
import WinSDK
#endif

// Drawing, whatever is underneath: Core Graphics on a Mac (to compare with the real thing), Direct2D on Windows.

/// What a frame is drawn with. Everything is in points, y going down.
public class Pen {
    public let now: Double
    /// Something drawn is still on its way, so there is another frame to come.
    public var moving = false
    var alpha = 1.0
    public init(now: Double) { self.now = now }
    public func save() {}
    public func restore() {}
    /// What is behind the window shows through here, blurred.
    public func backdrop(_ p: Path) {}
    /// The web page of this number shows through here.
    public func page(_ id: Int, _ s: CGSize) {}
    public func concat(_ t: CGAffineTransform) {}
    func fill(_ p: Path, _ paint: Paint, in r: CGRect, eo: Bool) {}
    func stroke(_ p: Path, _ s: StrokeStyle, _ paint: Paint, in r: CGRect) {}
    func clip(_ p: Path) {}
    func begin(opacity: Double, blur: CGFloat, saturation: Double, mask: (Paint, CGRect)?) {}
    func end() {}
    /// One stretch of text in one font. `x` says where each UTF-16 unit starts, and the pen is on the baseline.
    func glyphs(_ s: String, _ x: ArraySlice<CGFloat>, _ f: ResolvedFont, _ paint: Paint, in r: CGRect) {}
    func image(_ i: Picture, _ r: CGRect, tint: Paint?, smooth: Bool) {}
    func shadow(_ p: Path, _ c: RGBA, radius: CGFloat, offset: CGSize) {}
    /// The scale from points to pixels where we are.
    var pixels: CGFloat { 1 }

    final func move(_ p: CGPoint) { concat(CGAffineTransform(translationX: p.x, y: p.y)) }
    /// Draws things fainter, each by itself, as SwiftUI does: what is behind a faded letter shows through it.
    final func faded(_ a: Double, _ draw: () -> Void) { let was = alpha; alpha *= a; draw(); alpha = was }
    /// Draws things together first, then fades, blurs or masks the lot, as a layer does.
    final func together(opacity: Double = 1, blur: CGFloat = 0, saturation: Double = 1, mask: (Paint, CGRect)? = nil, _ draw: () -> Void) {
        let was = alpha
        begin(opacity: opacity, blur: blur, saturation: saturation, mask: mask); draw(); end()
        alpha = was
    }
}

/// A picture ready to draw.
nonisolated public class Picture: @unchecked Sendable {
    public let size: CGSize
    init(size: CGSize) { self.size = size }
}

struct TextRun: Hashable {
    var text: String, font: ResolvedFont, color: RGBA?, underline = false, strike = false, tracking: CGFloat = 0, symbol: String? = nil
}
struct ResolvedFont: Hashable { var size: CGFloat, weight: Int, design: Font.Design, wide: CGFloat, italic: Bool, mono: Bool }
struct TextShape: Hashable { var width: CGFloat, lines: Int, align: TextAlignment, cut: Text.TruncationMode, spacing: CGFloat }

/// What the layer asks of the system it is on.
@MainActor enum _Platform {
    nonisolated(unsafe) static var accent = RGBA(0, 0.478, 1)
    static var stillness = false, solid = false
    static func soon(_ f: @escaping @MainActor () -> Void) { DispatchQueue.main.async { MainActor.assumeIsolated { f() } } }
    static func later(_ s: Double, _ f: @escaping @MainActor () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } } }
    /// The host's frames are timed by the same clock.
    #if os(Windows)
    nonisolated static func clock() -> Double { var now = LARGE_INTEGER(), each = LARGE_INTEGER(); QueryPerformanceCounter(&now); QueryPerformanceFrequency(&each); return Double(now.QuadPart) / Double(each.QuadPart) }
    #else
    nonisolated static func clock() -> Double { ProcessInfo.processInfo.systemUptime }
    #endif
}
