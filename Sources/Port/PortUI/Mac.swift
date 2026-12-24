#if canImport(Darwin)
// The same layer on a Mac, drawing into pictures. Nothing people use: it is how what Windows will show is compared with
// the real thing, and how the layer is tested without a Windows machine.
import Combine
import CoreImage
import CoreText
import ImageIO

extension ResolvedFont {
    private static var made: [ResolvedFont: CTFont] = [:]
    var ct: CTFont {
        if let f = Self.made[self] { return f }
        let w: CGFloat = [200: -0.6, 300: -0.4, 400: 0, 500: 0.23, 600: 0.3, 700: 0.4, 800: 0.56, 900: 0.62][weight] ?? 0
        var traits: [CFString: Any] = [kCTFontWeightTrait: w]
        if design != .default { traits["NSCTFontUIFontDesignTrait" as CFString] = design == .rounded ? "NSCTFontUIFontDesignRounded" : design == .serif ? "NSCTFontUIFontDesignSerif" : "NSCTFontUIFontDesignMonospaced" }
        if wide != 1 { traits[kCTFontWidthTrait] = wide > 1 ? 0.2 : -0.2 }
        if italic { traits[kCTFontSymbolicTrait] = CTFontSymbolicTraits.traitItalic.rawValue }
        var a: [CFString: Any] = [kCTFontTraitsAttribute: traits]
        if mono { a[kCTFontFeatureSettingsAttribute] = [[kCTFontFeatureTypeIdentifierKey: 6, kCTFontFeatureSelectorIdentifierKey: 0]] }
        let base = CTFontCreateUIFontForLanguage(.system, size, nil)!, d = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(base), a as CFDictionary), f = CTFontCreateWithFontDescriptor(d, size, nil)
        Self.made[self] = f
        return f
    }
}

public final class MacPen: Pen {
    private var stack: [(CGContext, Double, CGFloat, Double, (Paint, CGRect)?)] = []
    private var c: CGContext
    private let scale: CGFloat, size: CGSize
    public init?(size: CGSize, scale: CGFloat, now: Double) {
        guard let c = Self.canvas(size, scale) else { return nil }
        (self.c, self.scale, self.size) = (c, scale, size)
        super.init(now: now)
    }
    private static func canvas(_ s: CGSize, _ k: CGFloat) -> CGContext? {
        guard let c = CGContext(data: nil, width: Int((s.width * k).rounded(.up)), height: Int((s.height * k).rounded(.up)), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.translateBy(x: 0, y: CGFloat(c.height)); c.scaleBy(x: k, y: -k)
        return c
    }
    public var image: CGImage? { c.makeImage() }
    public override func save() { c.saveGState() }
    public override func restore() { c.restoreGState() }
    /// A dark wallpaper seen through the system's blur, near enough to compare what stands on it.
    public override func backdrop(_ p: Path) { fill(p, Paint(.init(0.16, 0.17, 0.2, 0.96)), in: p.boundingRect, eo: false) }
    public override func concat(_ t: CGAffineTransform) { c.concatenate(t) }
    override var pixels: CGFloat { let t = c.ctm; return hypot(t.a, t.b) }
    private func cg(_ p: Path) -> CGPath { p.cgPath }
    private func colour(_ x: RGBA) -> CGColor { CGColor(srgbRed: x.r, green: x.g, blue: x.b, alpha: x.a * alpha) }
    /// Paints whatever is clipped to.
    private func pour(_ p: Paint, _ r: CGRect) {
        func at(_ u: UnitPoint) -> CGPoint { .init(x: r.minX + u.x * r.width, y: r.minY + u.y * r.height) }
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: p.stops.map { colour($0.color) } as CFArray, locations: p.stops.map(\.at)), o: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        switch p.kind {
        case .solid: c.setFillColor(colour(p.stops[0].color)); c.fill(c.boundingBoxOfClipPath)
        case .linear(let a, let b): c.drawLinearGradient(g!, start: at(a), end: at(b), options: o)
        case .radial(let m, let r0, let r1): c.drawRadialGradient(g!, startCenter: at(m), startRadius: r0, endCenter: at(m), endRadius: r1, options: o)
        case .angular(let m, let a, let b): c.saveGState(); c.translateBy(x: at(m).x, y: at(m).y); c.rotate(by: a); let k = (b - a) / (2 * .pi); CGContextDrawConicGradient(c, CGGradient(colorsSpace: nil, colors: p.stops.map { colour($0.color) } as CFArray, locations: p.stops.map { min(1, $0.at * k) })!, .zero, 0); c.restoreGState()
        }
    }
    override func fill(_ p: Path, _ paint: Paint, in r: CGRect, eo: Bool) {
        if paint.kind == .solid { c.setFillColor(colour(paint.stops[0].color)); c.addPath(cg(p)); c.fillPath(using: eo ? .evenOdd : .winding); return }
        c.saveGState(); c.addPath(cg(p)); c.clip(using: eo ? .evenOdd : .winding); pour(paint, r); c.restoreGState()
    }
    override func stroke(_ p: Path, _ s: StrokeStyle, _ paint: Paint, in r: CGRect) {
        c.saveGState()
        c.setLineWidth(s.lineWidth); c.setLineCap(s.lineCap); c.setLineJoin(s.lineJoin); c.setMiterLimit(s.miterLimit); if !s.dash.isEmpty { c.setLineDash(phase: s.dashPhase, lengths: s.dash) }
        c.addPath(cg(p))
        if paint.kind == .solid { c.setStrokeColor(colour(paint.stops[0].color)); c.strokePath() } else { c.replacePathWithStrokedPath(); c.clip(); pour(paint, r) }
        c.restoreGState()
    }
    override func clip(_ p: Path) { c.addPath(cg(p)); c.clip() }
    override func begin(opacity: Double, blur: CGFloat, saturation: Double, mask: (Paint, CGRect)?) {
        let n = Self.canvas(size, scale)!
        n.concatenate(n.ctm.inverted()); n.concatenate(c.ctm)
        stack.append((c, opacity * alpha, blur * pixels, saturation, mask)); alpha = 1; c = n
    }
    override func end() {
        let (under, opacity, blur, saturation, mask) = stack.removeLast()
        if let (p, r) = mask { c.setBlendMode(.destinationIn); c.beginTransparencyLayer(auxiliaryInfo: nil); pour(p, r); c.endTransparencyLayer() }
        guard var i = c.makeImage() else { return }
        if blur > 0.2 || saturation != 1 {
            var x = CIImage(cgImage: i)
            if blur > 0.2 { x = x.clampedToExtent().applyingGaussianBlur(sigma: blur).cropped(to: CGRect(x: 0, y: 0, width: i.width, height: i.height)) }
            if saturation != 1 { x = x.applyingFilter("CIColorControls", parameters: ["inputSaturation": saturation]) }
            i = Self.filters.createCGImage(x, from: CGRect(x: 0, y: 0, width: i.width, height: i.height)) ?? i
        }
        c = under
        c.saveGState(); c.concatenate(c.ctm.inverted()); c.setAlpha(opacity); c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height)); c.restoreGState()
        alpha = 1
    }
    private static let filters = CIContext()
    override func glyphs(_ s: String, _ x: ArraySlice<CGFloat>, _ f: ResolvedFont, _ paint: Paint, in r: CGRect) {
        let u = Array(s.utf16), x0 = x.first ?? 0
        c.saveGState()
        c.scaleBy(x: 1, y: -1); c.textMatrix = .identity
        var plain = true
        let a = NSMutableAttributedString(string: s, attributes: [.init(kCTFontAttributeName as String): f.ct, .init(kCTForegroundColorFromContextAttributeName as String): true]), l = CTLineCreateWithAttributedString(a)
        for i in 0...u.count where abs(CTLineGetOffsetForStringIndex(l, i, nil) - (x[x.startIndex + i] - x0)) > 0.02 { plain = false; break }
        func one(_ l: CTLine, _ at: CGFloat) {
            c.textPosition = CGPoint(x: at, y: 0)
            if paint.kind == .solid { c.setFillColor(colour(paint.stops[0].color)); c.setTextDrawingMode(.fill); CTLineDraw(l, c) } else { c.saveGState(); c.setTextDrawingMode(.clip); CTLineDraw(l, c); c.scaleBy(x: 1, y: -1); pour(paint, r); c.restoreGState() }
        }
        if plain || paint.kind != .solid { one(l, 0) } else {
            var i = 0
            for ch in s { let k = String(ch).utf16.count; one(CTLineCreateWithAttributedString(a.attributedSubstring(from: NSRange(location: i, length: k))), x[x.startIndex + i] - x0); i += k }
        }
        c.restoreGState()
    }
    override func image(_ i: Picture, _ r: CGRect, tint: Paint?, smooth: Bool) {
        guard let g = (i as? MacPicture)?.cg else { return }
        c.saveGState(); c.interpolationQuality = smooth ? .high : .none; c.translateBy(x: r.minX, y: r.maxY); c.scaleBy(x: 1, y: -1)
        let b = CGRect(origin: .zero, size: r.size)
        if let tint { c.clip(to: b, mask: g); pour(tint, b) } else { c.setAlpha(alpha); c.draw(g, in: b) }
        c.restoreGState()
    }
    override func shadow(_ p: Path, _ x: RGBA, radius: CGFloat, offset: CGSize) {
        // The shadow alone: the shape itself is drawn far out of sight.
        c.saveGState()
        let far: CGFloat = 20000, k = pixels
        c.setShadow(offset: CGSize(width: far * k + offset.width * k, height: -offset.height * k), blur: radius * 2 * k, color: colour(x))
        c.addPath(cg(p.offsetBy(dx: -far, dy: 0))); c.setFillColor(CGColor(gray: 0, alpha: 1)); c.fillPath()
        c.restoreGState()
    }
}
nonisolated final class MacPicture: Picture, @unchecked Sendable { let cg: CGImage; init(_ i: CGImage) { cg = i; super.init(size: .init(width: i.width, height: i.height)) } }

/// A window nobody sees.
final class Unseen: Backing {
    var scale: CGFloat { NSScreen.screens.first?.backingScaleFactor ?? 2 }
    func frame(_ r: NSRect) {}; func show(_ o: NSWindow.OrderingMode, key: Bool) {}; func style(_ w: NSWindow) {}; func dirty() {}; func close() {}; func drag() {}; func letGo() {}; func title(_ s: String) {}; func size(_ how: String) {}
}
extension View {
    public func onReceive<P: Publisher>(_ p: P, perform: @escaping (P.Output) -> Void) -> some View where P.Failure == Never {
        onReceive(Heard(p: p), perform: perform)
    }
}
private struct Heard<P: Publisher>: _Publisher where P.Failure == Never {
    let p: P
    func listen(_ f: @escaping @MainActor (P.Output) -> Void) -> () -> Void { let c = p.sink { v in nonisolated(unsafe) let v = v; MainActor.assumeIsolated { f(v) } }; return { c.cancel() } }
}
extension _Platform {
    static var hosted: Bool { false }
    static func call(_ name: String, _ v: Windows.Values) -> Any? { nil }
    static func measure(_ s: String, _ f: ResolvedFont) -> [CGFloat] {
        let l = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.init(kCTFontAttributeName as String): f.ct])), n = s.utf16.count
        guard n > 0 else { return [0] }
        return (0...n).map { $0 == n ? CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil)) : CTLineGetOffsetForStringIndex(l, $0, nil) }
    }
    nonisolated static func picture(_ d: Data) -> Picture? { CGImageSourceCreateWithData(d as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }.map(MacPicture.init) }
    nonisolated static func picture(_ i: CGImage) -> Picture? { MacPicture(i) }
    static func taken(_ handle: Int) -> Picture? { nil }
    static func window(_ w: NSWindow) -> Backing { Unseen() }
    static func open(_ u: URL) {}
    static func reveal(_ u: URL) {}
    static func cursor(_ p: PointerStyle?) {}
    static func menu(_ m: NSMenu, _ at: NSPoint, _ done: @escaping (NSMenuItem?) -> Void) { done(nil) }
    static func closeMenus() {}
    static func perform(_ t: AnyObject, _ a: Selector, _ with: Any?) { _ = (t as? NSObject)?.perform(a, with: with) }
    static func tip(_ s: String?, _ at: NSPoint) {}
    static func typing(_ f: FieldNode?) {}
    static func watchPointer(_ on: Bool) {}
    static func sound(_ n: String) {}
    static func quit() { exit(0) }
    static func run() { RunLoop.main.run() }
    static var clip = "", clips = 0
    static func clipCount() -> Int { clips }
    static func clipClear() { clip = ""; clips += 1 }
    static func clipSet(text: String) -> Bool { clip = text; clips += 1; return true }
    static func clipSet(png: Data) -> Bool { clips += 1; return true }
    static func clipSet(files: [URL]) -> Bool { clips += 1; return true }
    static func clipText() -> String? { clip.isEmpty ? nil : clip }
    static func clipPNG() -> Data? { nil }
    static func clipFiles() -> [URL] { [] }
    static func clipTypes() -> [NSPasteboard.PasteboardType] { clip.isEmpty ? [] : [.string] }
    static func app(_ id: String) -> URL? { nil }
    static func browser() -> URL? { nil }
    static func icon(_ p: String) -> NSImage? { nil }
    static func openFiles(title: String, many: Bool, folders: Bool, kinds: [UTType], at: URL?) -> [URL] { [] }
    static func saveFile(title: String, name: String, kinds: [UTType]) -> URL? { nil }
    static func ask(_ title: String, _ words: String, _ buttons: [String]) -> Int { 0 }
    static func share(_ f: [URL]) {}
    static func say(_ s: String) {}
    static func running() -> [NSRunningApplication] { [] }
    static func front() -> NSRunningApplication? { nil }
    static func activate(_ pid: Int32) -> Bool { false }
}
#endif

#if canImport(Darwin)
extension NSWindow {
    /// What it shows this instant, over a plain backdrop.
    public func _picture(scale: CGFloat = 2, behind: NSColor? = nil) -> CGImage? {
        guard let pen = MacPen(size: frame.size, scale: scale, now: CACurrentMediaTime()) else { return nil }
        if let behind { let r = CGRect(origin: .zero, size: frame.size); pen.fill(Path(r), Paint(behind.rgba), in: r, eo: false) }
        _ = _paint(pen)
        return pen.image
    }
}
#endif
