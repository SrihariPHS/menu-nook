import CoreGraphics
import Foundation

/// The sky as pictures: the sky itself, its clouds, and what falls from them. They are painted once, eight
/// pixels at a time, and moved about by Core Animation. Drawing them on the GPU from inside Nook
/// would cost it more memory than everything else it does.
public enum SkyPaint {
    public struct Pictures: @unchecked Sendable { public let sky: CGImage, clouds: CGImage?, fall: CGImage? }
    /// How far the clouds reach past the right edge, in points, so they have somewhere to drift from.
    public static let drift = 18.0
    /// How many times taller than the sky the rain or snow is.
    public static let fallen = 2.0
    /// How far it leans as it falls its own height.
    public static let lean = 0.16

    private typealias F = SIMD8<Float>
    private typealias C = SIMD3<Float>

    public static func paint(_ s: SkyScene, size: CGSize, scale: Double = 1.4, seed: Float = 0) -> Pictures? {
        let w = Int((size.width * scale).rounded()), h = Int((size.height * scale).rounded())
        guard w > 1, h > 1, w * h < 4_000_000, let sky = still(s, w, h) else { return nil }
        let clouds = s.cloud > 0.02 ? clouds(s, w + Int(drift * scale), h, across: Float(w) / Float(h), seed: seed) : nil
        let fall = s.rain > 0.01 ? rain(Float(s.rain), w, h) : s.snow > 0.01 ? snow(Float(s.snow), w, h) : nil
        return Pictures(sky: sky, clouds: clouds, fall: fall)
    }

    // MARK: The sky, its stars and the sun or moon

    /// The colours everything shares.
    private struct Light {
        let day: Float, dusk: Float, grey: Float, orb: SIMD2<Float>, sun: Bool
        init(_ s: SkyScene, across: Float) {
            let height = Float(s.sun)
            day = smooth(-0.12, 0.42, height); dusk = exp(-pow(height * 3.1, 2)); grey = smooth(0.55, 1, Float(s.cloud)); sun = height >= 0
            orb = SIMD2((0.14 + 0.72 * Float(s.travel)) * across, 0.88 - 0.66 * abs(height))
        }
        /// The words over it stay legible: it darkens towards the foot.
        static func shade(_ y: Float) -> Float { 1 - 0.34 * smooth(0.42, 1, y) }
    }

    private static func still(_ s: SkyScene, _ w: Int, _ h: Int) -> CGImage? {
        let across = Float(w) / Float(h), l = Light(s, across: across), cloud = Float(s.cloud)
        var top = mix(C(0.018, 0.026, 0.085), C(0.07, 0.27, 0.62), l.day), low = mix(C(0.07, 0.10, 0.25), C(0.47, 0.72, 0.93), l.day)
        top = mix(top, C(0.13, 0.10, 0.34), l.dusk * 0.85); low = mix(low, C(0.98, 0.50, 0.31), l.dusk * 0.9)
        top = mix(top, C(repeating: (top * 0.33).sum()) * C(0.78, 0.88, 1.06), l.grey * 0.72)
        low = mix(low, C(repeating: (low * 0.33).sum()) * C(0.82, 0.90, 1.02), l.grey * 0.72)
        let sunTint = mix(C(1, 0.95, 0.82), C(1, 0.62, 0.34), l.dusk), moonTint = C(0.86, 0.90, 1), veil = 1 - l.grey * 0.82
        let glow = l.sun ? sunTint * 0.42 : moonTint * 0.16, body = l.sun ? sunTint * 1.08 : moonTint, reach: Float = l.sun ? 3.6 : 7.5
        let faint = 1 - smooth(0.2, 0.5, cloud), night = (1 - l.day) * (1 - l.grey)
        return picture(w, h, opaque: true) { y, x in
            let v = (Float(y) + 0.5) / Float(h), base = mix(top, low, smooth(0, 1.06, v)), p = x / Float(h)
            var r = F(repeating: base.x), g = F(repeating: base.y), b = F(repeating: base.z)
            if night > 0.02 {
                let gx = p * 34, gy = v * 34, s = hash(gx.rounded(.down), F(repeating: gy.rounded(.down)))
                let dx = gx - gx.rounded(.down) - 0.5, dy = gy - gy.rounded(.down) - 0.5
                let star = (1 - smooth(0, 0.13, (dx * dx + dy * dy).squareRoot())) * night * (1 - v * 0.7) * 0.8
                let lit = star.replacing(with: 0, where: s .< 0.955)
                r += lit; g += lit; b += lit
            }
            let ox = p - l.orb.x, oy = v - l.orb.y, d = (ox * ox + oy * oy).squareRoot()
            var halo = F.zero
            for i in 0..<8 { halo[i] = exp(-d[i] * reach) * veil }
            r += halo * glow.x; g += halo * glow.y; b += halo * glow.z
            var disc = (1 - smooth(0.088, 0.098, d)) * faint
            if !l.sun {
                let cx = ox - 0.045, cy = oy + 0.022
                disc *= smooth(0.086, 0.098, (cx * cx + cy * cy).squareRoot())
            }
            disc *= veil
            r += (body.x - r) * disc; g += (body.y - g) * disc; b += (body.z - b) * disc
            // A fine grain, so the gradient never bands.
            let k = Light.shade(v), grain = (hash(x, F(repeating: Float(y))) - 0.5) * 0.022
            return (r * k + grain, g * k + grain, b * k + grain, F(repeating: 1))
        }
    }

    // MARK: Two layers of cloud, lit from the sun's side

    private static func clouds(_ s: SkyScene, _ w: Int, _ h: Int, across: Float, seed: Float) -> CGImage? {
        let l = Light(s, across: across), edge: Float = 0.74 - 0.44 * Float(s.cloud)
        var lit = mix(C(0.17, 0.20, 0.34), C(1, 1, 1), l.day), dark = mix(C(0.07, 0.08, 0.17), C(0.56, 0.66, 0.80), l.day)
        lit = mix(lit, C(1, 0.70, 0.58), l.dusk * 0.75); dark = mix(dark, C(0.40, 0.27, 0.46), l.dusk * 0.75)
        let span = dark - lit
        return picture(w, h) { y, x in
            let v = (Float(y) + 0.5) / Float(h), p = x / Float(h), k = Light.shade(v)
            var r = F.zero, g = F.zero, b = F.zero, a = F.zero
            let ox = l.orb.x - p + 0.001, oy = l.orb.y - v + 0.001, far = (ox * ox + oy * oy).squareRoot()
            for i in 0..<2 {
                let i = Float(i), size = 1.5 + i * 1.3, qx = p * size + seed * (0.022 + i * 0.016), qy = F(repeating: (v * size + i * 9.7) * 1.75)
                let inner = fbm(qx * 1.4, qy * 1.4) * 0.55, n = fbm(qx + inner, qy + inner)
                let m = smooth(edge, edge + 0.26, n + (v - 0.5) * 0.12) * (0.82 - i * 0.18)
                if m.max() <= 0 { continue }
                let lift = fbm(qx + ox / far * 0.16, qy + oy / far * 0.16), t = smooth(-0.10, 0.20, lift - n + 0.07) * 0.8 + l.grey * 0.25, rest = 1 - m
                r = r * rest + (lit.x + span.x * t) * m; g = g * rest + (lit.y + span.y * t) * m; b = b * rest + (lit.z + span.z * t) * m
                a = a * rest + m
            }
            return (r * k, g * k, b * k, a)
        }
    }

    // MARK: Rain and snow, taller than the sky so it has somewhere to fall from

    private static func rain(_ much: Float, _ w: Int, _ h: Int) -> CGImage? {
        picture(w + Int(Double(h) * lean * fallen), Int(Double(h) * fallen)) { y, x in
            let v = (Float(y) + 0.5) / Float(h), p = x / Float(h)
            var a = F.zero
            for i in 0..<3 {
                let k = Float(i), qx = (p + v * Float(lean)) * (26 + k * 17), cell = qx.rounded(.down), qy = v * (2.1 + k * 0.8) + hash(cell, F(repeating: k * 7)) * 9
                let row = qy.rounded(.down), fx = qx - cell - 0.5, fy = qy - row, side = fx.replacing(with: -fx, where: fx .< 0)
                let streak = (1 - smooth(0, 0.09, side)) * smooth(0, 0.55, fy) * (1 - smooth(0.86, 1, fy)) * (0.36 - k * 0.07)
                a += streak.replacing(with: 0, where: hash(cell, row + k * 31) .< 1 - much * 0.62)
            }
            return (a * 0.72, a * 0.84, a, a)
        }
    }
    private static func snow(_ much: Float, _ w: Int, _ h: Int) -> CGImage? {
        picture(w + Int(Double(h) * lean * fallen), Int(Double(h) * fallen)) { y, x in
            let v = (Float(y) + 0.5) / Float(h), p = x / Float(h)
            var a = F.zero
            for i in 0..<3 {
                let k = Float(i), qx = p * (7 + k * 4), qy = F(repeating: v * (7 + k * 4)), cx = qx.rounded(.down), cy = qy.rounded(.down)
                let dx = qx - cx - 0.5 - (hash(cx + k, cy + k) - 0.5) * 0.32, dy = qy - cy - 0.5 - (hash(cy + k + 4, cx + k + 4) - 0.5) * 0.32
                let flake = (1 - smooth(0.04, 0.16, (dx * dx + dy * dy).squareRoot())) * (0.72 - k * 0.16)
                a += flake.replacing(with: 0, where: hash(cx + k * 13, cy + k * 13) .< 1 - much * 0.5)
            }
            return (a, a, a, a)
        }
    }

    // MARK: Sums

    private static func picture(_ w: Int, _ h: Int, opaque: Bool = false, _ colour: (Int, F) -> (F, F, F, F)) -> CGImage? {
        var data = Data(count: w * h * 4), stopped = false
        data.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) in
            let pixels = out.bindMemory(to: UInt32.self), lanes = F(0.5, 1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5)
            for y in 0..<h {
                // A sky nobody will see any more (its size changed, or the page went) stops being painted.
                if y % 16 == 0, Task.isCancelled { stopped = true; return }
                var x = 0
                while x < w {
                    let (r, g, b, a) = colour(y, lanes + Float(x))
                    let full = opaque ? SIMD8<UInt32>(repeating: 255) : bytes(a)
                    let made = bytes(b) | bytes(g) &<< 8 | bytes(r) &<< 16 | full &<< 24
                    for i in 0..<min(8, w - x) { pixels[y * w + x + i] = made[i] }
                    x += 8
                }
            }
        }
        #if canImport(CoreImage)
        guard !stopped, let provider = CGDataProvider(data: data as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let kind: CGImageAlphaInfo = opaque ? .noneSkipFirst : .premultipliedFirst
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space, bitmapInfo: [.byteOrder32Little, CGBitmapInfo(rawValue: kind.rawValue)], provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        #else
        return stopped ? nil : CGImage(width: w, height: h, pixels: data)
        #endif
    }
    @inline(__always) private static func bytes(_ v: F) -> SIMD8<UInt32> { SIMD8<UInt32>(truncatingIfNeeded: SIMD8<Int32>(v.clamped(lowerBound: .zero, upperBound: F(repeating: 1)) * 255 + 0.5)) }
    @inline(__always) private static func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float { let t = min(1, max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t) }
    @inline(__always) private static func smooth(_ a: Float, _ b: Float, _ x: F) -> F { let t = ((x - a) / (b - a)).clamped(lowerBound: .zero, upperBound: F(repeating: 1)); return t * t * (3 - 2 * t) }
    @inline(__always) private static func mix(_ a: C, _ b: C, _ t: Float) -> C { a + (b - a) * t }
    @inline(__always) private static func fract(_ x: F) -> F { x - x.rounded(.down) }
    @inline(__always) private static func hash(_ x: F, _ y: F) -> F {
        let a = fract(x * 123.34), b = fract(y * 456.21), d = a * (a + 45.32) + b * (b + 45.32)
        return fract((a + d) * (b + d))
    }
    @inline(__always) private static func noise(_ x: F, _ y: F) -> F {
        let ix = x.rounded(.down), iy = y.rounded(.down), dx = x - ix, dy = y - iy, fx = dx * dx * (3 - 2 * dx), fy = dy * dy * (3 - 2 * dy)
        let a = hash(ix, iy), b = hash(ix + 1, iy), c = hash(ix, iy + 1), d = hash(ix + 1, iy + 1), up = a + (b - a) * fx
        return up + (c + (d - c) * fx - up) * fy
    }
    @inline(__always) private static func fbm(_ x: F, _ y: F) -> F {
        var (x, y, s, a) = (x, y, F.zero, Float(0.5))
        for _ in 0..<5 { s += noise(x, y) * a; x = x * 2.03 + 17.1; y = y * 2.03 + 17.1; a *= 0.5 }
        return s
    }
}
