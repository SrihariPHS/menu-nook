import MetalKit
import NookCore
import SwiftUI

/// A small live sky. It moves while the pointer is about and for a few seconds after, then its
/// drift eases to a stop and the GPU is left alone. The glass that follows the pointer is the lens
/// from Muggleee/liquid-glass (MIT), rewritten for Metal: a distance field that bends the scene
/// behind it, with red, green and blue bent by slightly different amounts.
struct SkyView: NSViewRepresentable {
    let scene: SkyScene
    /// Pointer in unit coordinates, or nil when it is elsewhere.
    let pointer: CGPoint?
    var moves = true

    func makeNSView(context: Context) -> SkyMetalView { SkyMetalView() }
    func updateNSView(_ view: SkyMetalView, context: Context) { view.update(scene, pointer: pointer, moves: moves) }
    static func dismantleNSView(_ view: SkyMetalView, coordinator: ()) { view.stop() }
}

private struct SkyUniforms {
    var size: SIMD2<Float> = .zero
    var pointer: SIMD2<Float> = .init(0.7, 0.4)
    var time: Float = 0, lens: Float = 0, sun: Float = 1, travel: Float = 0.5
    var cloud: Float = 0.2, rain: Float = 0, snow: Float = 0, flash: Float = 0
}

/// Compiled once, the first time a sky is shown.
private enum SkyPipeline {
    static let device = MTLCreateSystemDefaultDevice()
    static let queue = device?.makeCommandQueue()
    static var state: MTLRenderPipelineState?
    private static var waiting: [@MainActor () -> Void] = []
    private static var started = false

    static func ready(_ done: @escaping @MainActor () -> Void) {
        if state != nil { return done() }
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
        guard let library = try? await device.makeLibrary(source: skyShader, options: nil) else { return nil }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "skyVertex")
        d.fragmentFunction = library.makeFunction(name: "skyFragment")
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        return try? await device.makeRenderPipelineState(descriptor: d)
    }
}

final class SkyMetalView: NSView {
    private var uniforms = SkyUniforms()
    private var target = SkyScene()
    private var goal: SIMD2<Float>?
    private var moves = true
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var awakeUntil: CFTimeInterval = 0
    private var speed: Float = 1
    private var settled = false
    private var metal: CAMetalLayer? { layer as? CAMetalLayer }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        uniforms.time = Float.random(in: 0...200)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer {
        let l = CAMetalLayer()
        l.device = SkyPipeline.device
        l.pixelFormat = .bgra8Unorm
        l.framebufferOnly = true
        l.maximumDrawableCount = 2
        l.isOpaque = true
        l.backgroundColor = .clear
        return l
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(_ scene: SkyScene, pointer: CGPoint?, moves: Bool) {
        let aim = pointer.map { SIMD2(Float($0.x), Float($0.y)) }
        let changed = scene != target || aim != goal || moves != self.moves
        (target, goal, self.moves) = (scene, aim, moves)
        if !settled { apply(1) }
        if changed || link == nil { wake() }
    }

    private func apply(_ k: Float) {
        func ease(_ v: inout Float, _ to: Double) { v += (Float(to) - v) * k }
        ease(&uniforms.sun, target.sun); ease(&uniforms.travel, target.travel); ease(&uniforms.cloud, target.cloud)
        ease(&uniforms.rain, target.rain); ease(&uniforms.snow, target.snow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window == nil ? stop() : wake()
    }
    override func layout() {
        super.layout()
        let scale = window?.backingScaleFactor ?? 2
        metal?.contentsScale = scale
        metal?.drawableSize = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
        wake()
    }

    private func wake() {
        guard window != nil else { return }
        awakeUntil = CACurrentMediaTime() + 7
        SkyPipeline.ready { [weak self] in self?.run() }
    }

    private func run() {
        guard link == nil, window != nil else { return }
        last = CACurrentMediaTime()
        let l = displayLink(target: self, selector: #selector(step(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 60)
        l.add(to: .main, forMode: .common)
        link = l
    }

    func stop() { link?.invalidate(); link = nil }

    @objc private func step(_ l: CADisplayLink) {
        let now = CACurrentMediaTime()
        let dt = Float(min(0.05, now - last))
        last = now
        let live = moves && (goal != nil || now < awakeUntil)
        speed += ((live ? 1 : 0) - speed) * min(1, dt * 1.6)
        uniforms.time += dt * speed
        if let goal { uniforms.pointer += (goal - uniforms.pointer) * min(1, dt * 9) }
        uniforms.lens += ((goal != nil ? 1 : 0) - uniforms.lens) * min(1, dt * 7)
        apply(settled ? min(1, dt * 2) : 1)
        settled = true
        let beat = fmodf(uniforms.time * 0.21, 1)
        uniforms.flash = target.storm && moves ? max(0, 1 - beat * 22) * 0.8 : 0
        draw()
        if !live, speed < 0.02, uniforms.lens < 0.01 { stop() }
        // Drifting cloud needs no more than 30 frames; the lens follows a hand.
        l.preferredFrameRateRange = goal != nil ? .init(minimum: 30, maximum: 60, preferred: 60) : .init(minimum: 20, maximum: 30, preferred: 30)
    }

    private func draw() {
        guard let metal, bounds.width > 1, let pipeline = SkyPipeline.state, let drawable = metal.nextDrawable(),
              let buffer = SkyPipeline.queue?.makeCommandBuffer() else { return }
        uniforms.size = SIMD2(Float(drawable.texture.width), Float(drawable.texture.height))
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<SkyUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }
}

nonisolated private let skyShader = """
#include <metal_stdlib>
using namespace metal;
struct U { float2 size, pointer; float time, lens, sun, travel, cloud, rain, snow, flash; };
struct V { float4 p [[position]]; float2 uv; };
vertex V skyVertex(uint i [[vertex_id]]) {
  float2 q = float2((i << 1) & 2, i & 2); V o; o.p = float4(q * 2 - 1, 0, 1); o.uv = float2(q.x, 1 - q.y); return o;
}
static float hash(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
static float noise(float2 p) {
  float2 i = floor(p), f = fract(p); f = f * f * (3 - 2 * f);
  return mix(mix(hash(i), hash(i + float2(1,0)), f.x), mix(hash(i + float2(0,1)), hash(i + 1), f.x), f.y);
}
static float fbm(float2 p) { float s = 0, a = .5; for (int i = 0; i < 5; i++) { s += a * noise(p); p = p * 2.03 + 17.1; a *= .5; } return s; }
static float3 sky(float2 uv, constant U &u) {
  float aspect = u.size.x / u.size.y;
  float2 p = float2(uv.x * aspect, uv.y);
  float day = smoothstep(-.12, .42, u.sun), dusk = exp(-pow(u.sun * 3.1, 2.0));
  float3 top = mix(float3(.018,.026,.085), float3(.07,.27,.62), day), low = mix(float3(.07,.10,.25), float3(.47,.72,.93), day);
  top = mix(top, float3(.13,.10,.34), dusk * .85); low = mix(low, float3(.98,.50,.31), dusk * .9);
  float grey = smoothstep(.55, 1.0, u.cloud);
  top = mix(top, float3(dot(top, float3(.33))) * float3(.78,.88,1.06), grey * .72);
  low = mix(low, float3(dot(low, float3(.33))) * float3(.82,.90,1.02), grey * .72);
  float3 c = mix(top, low, smoothstep(0.0, 1.06, uv.y));
  // Stars, then the sun or moon on its arc.
  float2 g = p * 34; float s = hash(floor(g));
  float star = smoothstep(.13, 0.0, length(fract(g) - .5)) * step(.955, s) * (.55 + .45 * sin(u.time * (1 + s * 2) + s * 40));
  c += star * (1 - day) * (1 - grey) * (1 - uv.y * .7);
  float2 orb = float2((.14 + .72 * u.travel) * aspect, .88 - .66 * abs(u.sun));
  float d = length(p - orb);
  float3 sunTint = mix(float3(1,.95,.82), float3(1,.62,.34), dusk), moonTint = float3(.86,.90,1);
  float isDay = step(0.0, u.sun);
  float veil = 1 - grey * .82;
  c += mix(moonTint * .16, sunTint * .42, isDay) * exp(-d * mix(7.5, 3.6, isDay)) * veil;
  float disc = smoothstep(.098, .088, d);
  float crescent = disc * (1 - smoothstep(.098, .086, length(p - orb - float2(.045, -.022))));
  c = mix(c, mix(moonTint, sunTint * 1.08, isDay), mix(crescent, disc, isDay) * veil);
  // Two layers of cloud at different depths, lit from the orb's side.
  for (int i = 0; i < 2; i++) {
    float k = float(i);
    float2 q = p * (1.5 + k * 1.3) + float2(u.time * (.022 + k * .016), k * 9.7);
    q.y *= 1.75;
    float n = fbm(q + fbm(q * 1.4) * .55);
    float edge = mix(.74, .30, u.cloud);
    float m = smoothstep(edge, edge + .26, n + (uv.y - .5) * .12);
    float lift = fbm(q + normalize(orb - p + .001) * .16);
    float3 lit = mix(float3(.17,.20,.34), float3(1,1,1), day); lit = mix(lit, float3(1,.70,.58), dusk * .75);
    float3 shade = mix(float3(.07,.08,.17), float3(.56,.66,.80), day); shade = mix(shade, float3(.40,.27,.46), dusk * .75);
    float3 body = mix(lit, shade, smoothstep(-.10, .20, lift - n + .07) * .8 + grey * .25);
    c = mix(c, body, m * (.82 - k * .18));
  }
  if (u.rain > .01) for (int i = 0; i < 3; i++) {
    float k = float(i);
    float2 q = float2(p.x + uv.y * .16, uv.y) * float2(26 + k * 17, 2.1 + k * .8); q.y -= u.time * (3.1 + k);
    float id = hash(float2(floor(q.x), k * 7)); q.y += id * 9;
    float2 f = fract(q);
    float on = step(1 - u.rain * .62, hash(float2(floor(q.x), floor(q.y) + k * 31)));
    c += on * smoothstep(.09, .0, abs(f.x - .5)) * smoothstep(0.0, .55, f.y) * smoothstep(1.0, .86, f.y) * float3(.60,.72,.88) * (.34 - k * .07);
  }
  if (u.snow > .01) for (int i = 0; i < 3; i++) {
    float k = float(i);
    float2 q = p * (7 + k * 4); q.y -= u.time * (.5 + k * .16); q.x += sin(u.time * .6 + q.y * .7 + k) * .28;
    float2 cell = floor(q), o = .5 + .32 * (float2(hash(cell + k), hash(cell.yx + k + 4)) - .5);
    c += step(1 - u.snow * .5, hash(cell + k * 13)) * smoothstep(.16, .04, length(fract(q) - o)) * (.72 - k * .16);
  }
  return c + u.flash * float3(.55,.62,.85) * (1 - uv.y * .5);
}
fragment float4 skyFragment(V in [[stage_in]], constant U &u [[buffer(0)]]) {
  float aspect = u.size.x / u.size.y;
  float2 uv = in.uv;
  float3 c = sky(uv, u);
  // Muggleee's lens: st / sd grows towards the rim, so the edge bends hard and the middle barely.
  float2 st = (uv - u.pointer) * float2(aspect, 1) / .692;
  float r = .30 * u.lens, sd = length(st) - r;
  if (u.lens > .01 && sd < .004) {
    float2 bend = mix(float2(0), normalize(st + 1e-5) / min(sd, -.006), length(st)) * .0062;
    bend = clamp(bend, -.34, .34);
    float3 glass = float3(sky(uv + bend * 1.22, u).r, sky(uv + bend, u).g, sky(uv + bend * .78, u).b);
    c = mix(c, glass, smoothstep(.0, .010, -sd));
  } else if (u.lens > .01) { c *= 1 - .20 * u.lens * smoothstep(.15, 0.0, sd); }
  // Keep the words legible, then a fine grain so the gradient never bands.
  c *= 1 - .34 * smoothstep(.42, 1.0, uv.y);
  c += (hash(in.p.xy + fract(u.time)) - .5) * .022;
  return float4(saturate(c), 1);
}
"""
