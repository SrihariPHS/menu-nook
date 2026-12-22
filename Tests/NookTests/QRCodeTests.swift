import Foundation
import NookCore
import Testing
#if canImport(Vision)
import CoreGraphics
import Vision

/// Read back by the Mac's own reader, at every size it can be.
@Suite struct QRCodeTests {
    @Test(arguments: [5, 14, 20, 40, 60, 80, 105, 120, 150, 178, 200, 213]) func reads(_ length: Int) throws {
        let text = String(("https://nook.test/pair?key=" + String(repeating: "aB3-x_9", count: 40)).prefix(length))
        let rows = try #require(QRCode.make(text)), n = rows.count, k = 6, side = (n + 8) * k
        let c = try #require(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: side, height: side)); c.setFillColor(gray: 0, alpha: 1)
        for r in 0..<n { for x in 0..<n where rows[r][x] { c.fill(CGRect(x: (x + 4) * k, y: side - (r + 5) * k, width: k, height: k)) } }
        let look = VNDetectBarcodesRequest(); look.symbologies = [.qr]
        try VNImageRequestHandler(cgImage: try #require(c.makeImage())).perform([look])
        #expect(look.results?.first?.payloadStringValue == text)
    }
    @Test func tooLong() { #expect(QRCode.make(String(repeating: "a", count: 214)) == nil) }
}
#endif
