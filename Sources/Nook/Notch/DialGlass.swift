import MetalKit
import SwiftUI

/// The dial's lines with a pill of liquid glass over them. The glass is the lens from
/// Muggleee/liquid-glass (MIT), rewritten for Metal and stretched from a circle to a pill: how far
/// each point looks from where it is grows with its closeness to the rim, so the middle magnifies
/// and lines curve and crowd as they slide under the edge. No colour splitting, highlight or
/// shadow. Drawn only when a line, or the glass, moves.
struct DialGlass: NSViewRepresentable {
    struct Line { var x: CGFloat, width: CGFloat, height: CGFloat, colour: SIMD4<Float> }
    let lines: [Line]
    /// Middle of the lines, from the top.
    let base: CGFloat
    let pill: CGSize

    func makeNSView(context: Context) -> DialGlassView { DialGlassView() }
    func updateNSView(_ view: DialGlassView, context: Context) { view.show(lines, base: base, pill: pill) }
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
    private var metal: CAMetalLayer? { layer as? CAMetalLayer }

    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer {
        let l = CAMetalLayer()
        l.device = GlassPipeline.device
        l.pixelFormat = .bgra8Unorm
        l.framebufferOnly = true
        l.isOpaque = false
        l.backgroundColor = .clear
        return l
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); draw() }
    override func layout() {
        super.layout()
        let scale = window?.backingScaleFactor ?? 2
        metal?.contentsScale = scale
        metal?.drawableSize = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
        draw()
    }

    func show(_ new: [DialGlass.Line], base: CGFloat, pill: CGSize) {
        lines = new.map { GlassLine(place: SIMD4(Float($0.x), Float($0.width / 2), Float($0.height / 2), 0), colour: $0.colour) }
        uniforms.middle = SIMD2(Float(bounds.width / 2), Float(base))
        uniforms.pill = SIMD2(Float(pill.width / 2), Float(pill.height / 2))
        draw()
    }

    private func draw() {
        guard window != nil, bounds.width > 1, !lines.isEmpty else { return }
        guard let pipeline = GlassPipeline.state else {
            if !asked { asked = true; GlassPipeline.ready { [weak self] in self?.draw() } }
            return
        }
        guard let drawable = metal?.nextDrawable(), let buffer = GlassPipeline.queue?.makeCommandBuffer() else { return }
        uniforms.size = SIMD2(Float(drawable.texture.width), Float(drawable.texture.height))
        uniforms.scale = Float(metal?.contentsScale ?? 2)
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
