import MetalKit
import SwiftUI

/// The dial's lines with a pill of liquid glass over them. The glass is the lens from
/// Muggleee/liquid-glass (MIT), rewritten for Metal and stretched from a circle to a pill: how far
/// each point looks from where it is grows with its closeness to the rim, so the middle magnifies
/// and lines curve and crowd as they slide under the edge. No colour splitting, highlight or
/// shadow. Drawn only when a line, or the glass, moves.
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

private struct GlassUniforms {
    var size: SIMD2<Float> = .zero, middle: SIMD2<Float> = .zero, pill: SIMD2<Float> = .zero
    var scale: Float = 2
    var count: Int32 = 0
}

private struct GlassLine { var place: SIMD4<Float>; var colour: SIMD4<Float> }

private enum GlassPipeline {
    static let device = MTLCreateSystemDefaultDevice()
    static let queue = device?.makeCommandQueue()
    static var state: MTLRenderPipelineState?
    private static var waiting: [@MainActor () -> Void] = []
    private static var started = false

    static func ready(_ done: @escaping @MainActor () -> Void) {
        waiting.append(done)
        guard !started, let device else { return }
        started = true
        Task {
            state = await build(device)
            waiting.forEach { $0() }
            waiting.removeAll()
        }
    }

    @concurrent nonisolated private static func build(_ device: MTLDevice) async -> MTLRenderPipelineState? {
        guard let library = try? await device.makeLibrary(source: glassShader, options: nil) else { return nil }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "glassVertex")
        d.fragmentFunction = library.makeFunction(name: "glassFragment")
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        return try? await device.makeRenderPipelineState(descriptor: d)
    }
}

final class DialGlassView: NSView {
    private var uniforms = GlassUniforms()
    private var lines: [GlassLine] = []
    private var asked = false
    private let metal = CAMetalLayer()
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        metal.device = GlassPipeline.device
        metal.pixelFormat = .bgra8Unorm
        metal.framebufferOnly = true
        metal.isOpaque = false
        metal.backgroundColor = .clear
        metal.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull()]
        layer?.addSublayer(metal)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); draw() }
    override func layout() {
        super.layout()
        let scale = window?.backingScaleFactor ?? 2
        metal.contentsScale = scale
        metal.frame = CGRect(x: 0, y: 0, width: bounds.width, height: DialGlass.tall)
        metal.drawableSize = CGSize(width: max(1, bounds.width * scale), height: DialGlass.tall * scale)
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
        lines = new.map { GlassLine(place: SIMD4(Float($0.x), Float($0.width / 2), Float($0.height / 2), 0), colour: $0.colour) }
        write(words)
        uniforms.middle = SIMD2(Float(bounds.width / 2), Float(base))
        uniforms.pill = SIMD2(Float(pill.width / 2), Float(pill.height / 2))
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
        guard window != nil, bounds.width > 1, !lines.isEmpty else { return }
        guard let pipeline = GlassPipeline.state else {
            if !asked { asked = true; GlassPipeline.ready { [weak self] in self?.draw() } }
            return
        }
        guard let drawable = metal.nextDrawable(), let buffer = GlassPipeline.queue?.makeCommandBuffer() else { return }
        uniforms.size = SIMD2(Float(drawable.texture.width), Float(drawable.texture.height))
        uniforms.scale = Float(metal.contentsScale)
        uniforms.middle.x = Float(bounds.width / 2)
        uniforms.count = Int32(lines.count)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<GlassUniforms>.stride, index: 0)
        encoder.setFragmentBytes(lines, length: MemoryLayout<GlassLine>.stride * lines.count, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }
}

nonisolated private let glassShader = """
#include <metal_stdlib>
using namespace metal;
struct U { float2 size, middle, pill; float scale; int count; };
struct Line { float4 place, colour; };
struct V { float4 p [[position]]; };
vertex V glassVertex(uint i [[vertex_id]]) {
  float2 q = float2((i << 1) & 2, i & 2); V o; o.p = float4(q * 2 - 1, 0, 1); return o;
}
// Everything behind the glass, premultiplied. `soft` is the width of an edge in points.
static float4 behind(float2 p, float soft, constant U &u, constant Line *lines) {
  float4 sum = 0;
  for (int i = 0; i < u.count; i++) {
    float2 half_ = lines[i].place.yz, q = abs(p - float2(lines[i].place.x, u.middle.y));
    if (q.x > half_.x + soft + 1) continue;
    float d = length(float2(q.x, max(0.0, q.y - (half_.y - half_.x)))) - half_.x;
    float a = lines[i].colour.a * (1 - smoothstep(-soft, soft, d));
    sum = float4(lines[i].colour.rgb * a, a) + sum * (1 - a);
  }
  return sum;
}
static float edge(float2 p, constant U &u) {
  float r = u.pill.y; return length(float2(max(abs(p.x) - (u.pill.x - r), 0.0), p.y)) - r;
}
// What the glass shows at `st` from its middle: the middle a touch larger,
// and more and more of what lies beyond squeezed in under the rim.
static float4 seen(float2 st, constant U &u, constant Line *lines) {
  float near = saturate(1 + edge(st, u) / u.pill.y);
  float bend = .94 + .30 * near * near * near;
  float4 ink = behind(u.middle + st * bend, .5 / u.scale, u, lines);
  // Clear: barely lighter than what it lies on, a little more towards its foot. No glow.
  float light = .035 + .045 * saturate(.5 + .5 * st.y / u.pill.y);
  return ink + float4(light) * (1 - ink.a);
}
fragment float4 glassFragment(V in [[stage_in]], constant U &u [[buffer(0)]], constant Line *lines [[buffer(1)]]) {
  float2 p = in.p.xy / u.scale, st = p - u.middle;
  float px = .5 / u.scale, sd = edge(st, u);
  float4 plain = behind(p, px, u, lines);
  if (sd > px) return plain;
  float q = px * .5;
  float4 glass = (seen(st + float2(-q, -q), u, lines) + seen(st + float2(q, -q), u, lines)
                + seen(st + float2(-q, q), u, lines) + seen(st + float2(q, q), u, lines)) * .25;
  return mix(plain, glass, 1 - smoothstep(-px, px, sd));
}
"""
