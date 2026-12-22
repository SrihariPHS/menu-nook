import CoreGraphics
import Foundation
import Testing
@testable import NookCore

struct PaintTests {
    private func average(_ i: CGImage) -> (r: Double, g: Double, b: Double, a: Double) {
        #if canImport(Darwin)
        let d = i.dataProvider!.data! as Data
        #else
        let d = i.pixels
        #endif
        var s = [0.0, 0, 0, 0]
        for p in stride(from: 0, to: d.count, by: 4) { for k in 0..<4 { s[k] += Double(d[p + k]) } }
        let n = Double(d.count / 4) * 255
        return (s[2] / n, s[1] / n, s[0] / n, s[3] / n)
    }

    @Test func skiesLookLikeTheirWeather() throws {
        let size = CGSize(width: 60, height: 40)
        let noon = average(try #require(SkyPaint.paint(SkyScene(cloud: 0.08, sun: 0.9), size: size)).sky)
        let night = average(try #require(SkyPaint.paint(SkyScene(cloud: 0.08, sun: -0.8), size: size)).sky)
        let dusk = average(try #require(SkyPaint.paint(SkyScene(cloud: 0.08, sun: 0.05), size: size)).sky)
        #expect(noon.b > noon.r && noon.b > night.b * 3 && dusk.r > dusk.b * 0.9)
        let few = try #require(SkyPaint.paint(SkyScene(cloud: 0.25), size: size)), many = try #require(SkyPaint.paint(SkyScene(cloud: 0.95), size: size))
        #expect(average(try #require(many.clouds)).a > average(try #require(few.clouds)).a + 0.2)
    }
    @Test func onlyWetOrWhiteSkiesFall() throws {
        let size = CGSize(width: 60, height: 40)
        #expect(try #require(SkyPaint.paint(SkyScene(), size: size)).fall == nil)
        let rain = try #require(SkyPaint.paint(SkyScene(cloud: 0.9, rain: 0.8), size: size)?.fall), snow = try #require(SkyPaint.paint(SkyScene(cloud: 0.9, snow: 0.8), size: size)?.fall)
        #expect(rain.height > 100 && average(rain).a > 0.002 && average(snow).a > 0.002)
        #expect(SkyPaint.paint(SkyScene(), size: .zero) == nil)
    }

    private func drawn(_ lens: GlassLens, _ w: Int, _ h: Int) -> [UInt32] {
        var out = [UInt32](repeating: 0xFFFF_FFFF, count: w * h)
        out.withUnsafeMutableBufferPointer { lens.draw(into: $0, width: w, height: h, stride: w, scale: 2) }
        return out
    }
    @Test func marksAreWhereTheyShouldBeAndTheGlassMagnifies() {
        let marks = [10, 50, 90].map { GlassLens.Mark(x: $0, half: SIMD2(1, 8), colour: SIMD4(1, 1, 1, 1)) }
        let out = drawn(GlassLens(marks: marks, middle: SIMD2(50, 20), pill: SIMD2(20, 15)), 200, 80)
        func alpha(_ x: Int, _ y: Int) -> UInt32 { out[y * 200 + x] >> 24 }
        #expect(alpha(20, 40) == 255 && alpha(30, 40) == 0 && alpha(0, 0) == 0)
        // Under the glass: the mark, then clear glass that is barely there.
        #expect(alpha(100, 40) > 250 && (5...30).contains(alpha(110, 40)))
    }
    @Test func nothingIsDrawnOutside() {
        let lens = GlassLens(marks: [.init(x: -3, half: SIMD2(1, 8), colour: .one), .init(x: 400, half: SIMD2(1, 80), colour: .one)], middle: SIMD2(0, 0), pill: SIMD2(40, 30))
        #expect(drawn(lens, 60, 20).count == 1200)
        #expect(drawn(GlassLens(), 8, 8).allSatisfy { $0 == 0 })
    }
}
