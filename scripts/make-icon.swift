// Draws Nook's app icon (a folder with a timer tick, no SF Symbols: their licence forbids icons).
// Usage: swift scripts/make-icon.swift Resources/AppIcon.icns
import AppKit

let out = CommandLine.arguments.dropFirst().first ?? "Resources/AppIcon.icns"

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px) / 1024
    // macOS icon grid: 824pt rounded square inside 1024.
    let tile = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let squircle = NSBezierPath(roundedRect: tile, xRadius: 185 * s, yRadius: 185 * s)
    NSGradient(colors: [NSColor(srgbRed: 0.36, green: 0.42, blue: 0.98, alpha: 1),
                        NSColor(srgbRed: 0.55, green: 0.33, blue: 0.93, alpha: 1)])!
        .draw(in: squircle, angle: -60)

    // Folder: back with tab, then a lighter front flap.
    let back = NSBezierPath()
    back.move(to: NSPoint(x: 250 * s, y: 300 * s))
    back.line(to: NSPoint(x: 250 * s, y: 690 * s))
    back.curve(to: NSPoint(x: 290 * s, y: 730 * s), controlPoint1: NSPoint(x: 250 * s, y: 712 * s), controlPoint2: NSPoint(x: 268 * s, y: 730 * s))
    back.line(to: NSPoint(x: 440 * s, y: 730 * s))
    back.line(to: NSPoint(x: 490 * s, y: 680 * s))
    back.line(to: NSPoint(x: 734 * s, y: 680 * s))
    back.curve(to: NSPoint(x: 774 * s, y: 640 * s), controlPoint1: NSPoint(x: 756 * s, y: 680 * s), controlPoint2: NSPoint(x: 774 * s, y: 662 * s))
    back.line(to: NSPoint(x: 774 * s, y: 300 * s))
    back.close()
    NSColor.white.withAlphaComponent(0.55).setFill()
    back.fill()

    let front = NSBezierPath(roundedRect: NSRect(x: 230 * s, y: 270 * s, width: 564 * s, height: 360 * s), xRadius: 44 * s, yRadius: 44 * s)
    NSColor.white.setFill()
    front.fill()

    // Timer ring on the flap.
    let c = NSPoint(x: 512 * s, y: 450 * s)
    let ring = NSBezierPath()
    ring.appendArc(withCenter: c, radius: 96 * s, startAngle: 90, endAngle: -200, clockwise: true)
    ring.lineWidth = 34 * s
    ring.lineCapStyle = .round
    NSColor(srgbRed: 0.45, green: 0.38, blue: 0.96, alpha: 1).setStroke()
    ring.stroke()
    let hand = NSBezierPath()
    hand.move(to: c)
    hand.line(to: NSPoint(x: c.x + 48 * s, y: c.y + 48 * s))
    hand.lineWidth = 30 * s
    hand.lineCapStyle = .round
    hand.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Nook.iconset")
try? FileManager.default.removeItem(at: dir)
try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! draw(base).write(to: dir.appendingPathComponent("icon_\(base)x\(base).png"))
    try! draw(base * 2).write(to: dir.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", dir.path, "-o", out]
try! p.run()
p.waitUntilExit()
print(p.terminationStatus == 0 ? "Wrote \(out)" : "iconutil failed")
