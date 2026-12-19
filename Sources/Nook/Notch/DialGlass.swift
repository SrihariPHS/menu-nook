import IOSurface
import NookCore
import SwiftUI

/// The dial's lines with a pill of liquid glass over them, drawn by `GlassLens`. No colour splitting,
/// highlight or shadow. Drawn only when a line, or the glass, moves.
struct DialGlass: NSViewRepresentable {
    struct Line { var x: CGFloat, width: CGFloat, height: CGFloat, colour: SIMD4<Float> }
    /// What is written under a mark.
    struct Word { var minutes: Int, x: CGFloat, size: CGFloat, shown: CGFloat }
    let lines: [Line], words: [Word]
    static let tall: CGFloat = 66
    /// Middle of the lines, from the top.
    let base: CGFloat
    let pill: CGSize

    func makeNSView(context: Context) -> DialGlassView { DialGlassView() }
    func updateNSView(_ view: DialGlassView, context: Context) { view.show(lines, words, base: base, pill: pill) }
}

final class DialGlassView: NSView {
    private var lens = GlassLens()
    private let glass = CALayer()
    /// Two or three to take turns, so the screen never reads the one being drawn.
    private var sheets: [IOSurface] = []
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        glass.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull()]
        layer?.addSublayer(glass)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); draw() }
    override func layout() {
        super.layout()
        let scale = window?.backingScaleFactor ?? 2
        glass.contentsScale = scale
        glass.frame = CGRect(x: 0, y: 0, width: bounds.width, height: DialGlass.tall)
        draw()
    }

    // MARK: Words

    /// Each is drawn once, at its largest, and from then on only moved: no text is laid out while the dial turns.
    private var written: [Int: CALayer] = [:]
    private static let largest: CGFloat = 13
    private static var drawn: [Int: CGImage] = [:]

    private static func picture(_ m: Int) -> CGImage? {
        if let done = drawn[m] { return done }
        let text = NSAttributedString(string: m < 60 ? "\(m)" : m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)½h", attributes: [.font: NSFont.systemFont(ofSize: largest, weight: .semibold), .foregroundColor: NSColor.white])
        let size = text.size(), wide = Int(ceil(size.width + 2)) * 2, tall = Int(ceil(size.height)) * 2
        guard let made = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: wide, pixelsHigh: tall, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        made.size = NSSize(width: wide / 2, height: tall / 2)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: made)
        text.draw(at: NSPoint(x: 1, y: 0))
        drawn[m] = made.cgImage
        return made.cgImage
    }

    private func write(_ words: [DialGlass.Word]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (m, layer) in written where !words.contains(where: { $0.minutes == m }) { layer.removeFromSuperlayer(); written[m] = nil }
        for word in words {
            let layer = written[word.minutes] ?? {
                let new = CALayer(), image = Self.picture(word.minutes)
                new.contents = image
                new.contentsScale = 2
                new.bounds = CGRect(x: 0, y: 0, width: CGFloat(image?.width ?? 0) / 2, height: CGFloat(image?.height ?? 0) / 2)
                self.layer?.addSublayer(new)
                written[word.minutes] = new
                return new
            }()
            layer.position = CGPoint(x: word.x, y: 75)
            layer.transform = CATransform3DMakeScale(word.size / Self.largest, word.size / Self.largest, 1)
            layer.opacity = Float(word.shown)
        }
        CATransaction.commit()
    }

    func show(_ new: [DialGlass.Line], _ words: [DialGlass.Word], base: CGFloat, pill: CGSize) {
        lens = GlassLens(marks: new.map { .init(x: Float($0.x), half: SIMD2(Float($0.width / 2), Float($0.height / 2)), colour: $0.colour) },
                         middle: SIMD2(Float(bounds.width / 2), Float(base)), pill: SIMD2(Float(pill.width / 2), Float(pill.height / 2)))
        write(words)
        soon()
    }

    // MARK: Drawing

    /// The trackpad can report faster than the screen refreshes, and asking for a frame too many makes the
    /// whole app wait for one. So it draws with the screen, only while something changed, then stops listening.
    private var link: CADisplayLink?
    private var changed = false
    private func soon() {
        changed = true
        guard link == nil, window != nil else { return }
        draw()
        changed = false
        link = displayLink(target: self, selector: #selector(refreshed))
        link?.add(to: .main, forMode: .common)
    }
    @objc private func refreshed() {
        if changed { changed = false; draw() } else { link?.invalidate(); link = nil }
    }
    override func viewWillMove(toWindow new: NSWindow?) { super.viewWillMove(toWindow: new); if new == nil { link?.invalidate(); link = nil } }

    private func draw() {
        guard window != nil, bounds.width > 1, !lens.marks.isEmpty, let sheet = sheet() else { return }
        lens.middle.x = Float(bounds.width / 2)
        sheet.lock(options: [], seed: nil)
        let stride = sheet.bytesPerRow / 4
        lens.draw(into: UnsafeMutableBufferPointer(start: sheet.baseAddress.assumingMemoryBound(to: UInt32.self), count: stride * sheet.height), width: sheet.width, height: sheet.height, stride: stride, scale: Float(glass.contentsScale))
        sheet.unlock(options: [], seed: nil)
        glass.contents = sheet
    }
    private func sheet() -> IOSurface? {
        let wide = Int((bounds.width * glass.contentsScale).rounded()), tall = Int(DialGlass.tall * glass.contentsScale)
        if sheets.first.map({ $0.width != wide || $0.height != tall }) ?? false { sheets = [] }
        if let free = sheets.first(where: { !$0.isInUse && glass.contents as AnyObject? !== $0 }) { return free }
        guard sheets.count < 4, let new = IOSurface(properties: [.width: wide, .height: tall, .bytesPerElement: 4, .pixelFormat: 0x42475241]) else { return nil }
        sheets.append(new)
        return new
    }
}
