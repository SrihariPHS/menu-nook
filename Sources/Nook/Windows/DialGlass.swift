import NookCore
import SwiftUI

/// The dial's lines with a pill of liquid glass over them, drawn by `GlassLens`: the Mac's `Notch/DialGlass.swift`, over here.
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
    private var lens = GlassLens(), words: [DialGlass.Word] = [], made: (image: CGImage, scale: CGFloat)?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); made = nil }

    func show(_ new: [DialGlass.Line], _ words: [DialGlass.Word], base: CGFloat, pill: CGSize) {
        lens = GlassLens(marks: new.map { .init(x: Float($0.x), half: SIMD2(Float($0.width / 2), Float($0.height / 2)), colour: $0.colour) },
                         middle: SIMD2(Float(bounds.width / 2), Float(base)), pill: SIMD2(Float(pill.width / 2), Float(pill.height / 2)))
        self.words = words
        made = nil; needsDisplay = true
    }
    override func portDraw(_ pen: Pen) {
        guard bounds.width > 1, !lens.marks.isEmpty else { return }
        let scale = window?.backingScaleFactor ?? 2
        if made?.scale != scale { made = render(scale).map { ($0, scale) } }
        if let made { pen.draw(made.image, in: CGRect(x: 0, y: 0, width: bounds.width, height: DialGlass.tall)) }
        for w in words where w.shown > 0.01 {
            let text = w.minutes < 60 ? "\(w.minutes)" : w.minutes % 60 == 0 ? "\(w.minutes / 60)h" : "\(w.minutes / 60)½h"
            pen.write(text, size: 13, weight: .semibold, at: CGPoint(x: w.x, y: 75), scale: w.size / 13, opacity: w.shown)
        }
    }
    private func render(_ scale: CGFloat) -> CGImage? {
        lens.middle.x = Float(bounds.width / 2)
        let wide = Int((bounds.width * scale).rounded()), tall = Int(DialGlass.tall * scale)
        var pixels = [UInt32](repeating: 0, count: wide * tall)
        pixels.withUnsafeMutableBufferPointer { lens.draw(into: $0, width: wide, height: tall, stride: wide, scale: Float(scale)) }
        return Pen.picture(bgra: pixels.withUnsafeBytes { Data($0) }, width: wide, height: tall)
    }
}
