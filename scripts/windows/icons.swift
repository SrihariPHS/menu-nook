// Writes Sources/Port/PortUI/IconData.swift: the open icons Windows shows in place of SF Symbols, each fitted to the
// size, place and weight SwiftUI gives the symbol it stands for, so everything around them lands where it does on a Mac.
//   swiftc scripts/windows/icons.swift -o icons && ./icons <names.txt> <framework7 svg dir> <phosphor assets dir>
import AppKit
import SwiftUI

let args = CommandLine.arguments
let names = try! String(contentsOfFile: args[1], encoding: .utf8).split(separator: "\n").map(String.init)
var map: [String: [String]] = [:]
for l in try! String(contentsOfFile: "scripts/windows/icon-map.txt", encoding: .utf8).split(separator: "\n") where !l.hasPrefix("#") {
    let i = l.firstIndex(of: " ")!, rest = String(l[l.index(after: i)...])
    if rest.hasPrefix("draw:") { map[String(l[..<i])] = [rest] } else if let own = rest.range(of: "own:") { map[String(l[..<i])] = [rest[..<own.lowerBound].trimmingCharacters(in: .whitespaces), String(rest[own.lowerBound...])].filter { !$0.isEmpty } } else { map[String(l[..<i])] = [rest] }
}

func parse(_ d: String) -> CGPath {
    let p = CGMutablePath(), u = Array(d.utf8)
    var i = 0, c = CGPoint.zero, start = CGPoint.zero, last = CGPoint.zero, cmd: UInt8 = 0
    func skip() { while i < u.count, u[i] == 32 || u[i] == 44 || u[i] == 10 || u[i] == 13 || u[i] == 9 { i += 1 } }
    func num() -> CGFloat {
        skip(); let s = i
        if i < u.count, u[i] == 45 || u[i] == 43 { i += 1 }
        var dot = false
        while i < u.count { let x = u[i]; if x >= 48, x <= 57 { i += 1 } else if x == 46, !dot { dot = true; i += 1 } else if x == 101 || x == 69 { i += 1; if u[i] == 45 { i += 1 } } else { break } }
        return CGFloat(Double(String(decoding: u[s..<i], as: UTF8.self)) ?? 0)
    }
    func flag() -> Bool { skip(); defer { i += 1 }; return u[i] == 49 }
    while true {
        skip()
        guard i < u.count else { break }
        if u[i] >= 65, u[i] != 101, !(u[i] >= 48 && u[i] <= 57) { cmd = u[i]; i += 1 }
        let rel = cmd >= 97
        func pt() -> CGPoint { let x = num(), y = num(); return rel ? .init(x: c.x + x, y: c.y + y) : .init(x: x, y: y) }
        switch cmd & 0xDF {
        case 77: c = pt(); start = c; p.move(to: c); cmd = rel ? 108 : 76; last = c
        case 76: c = pt(); p.addLine(to: c); last = c
        case 72: let x = num(); c.x = rel ? c.x + x : x; p.addLine(to: c); last = c
        case 86: let y = num(); c.y = rel ? c.y + y : y; p.addLine(to: c); last = c
        case 67: let a = pt(), b = pt(), e = pt(); p.addCurve(to: e, control1: a, control2: b); c = e; last = b
        case 83: let a = CGPoint(x: 2 * c.x - last.x, y: 2 * c.y - last.y), b = pt(), e = pt(); p.addCurve(to: e, control1: a, control2: b); c = e; last = b
        case 81: let a = pt(), e = pt(); p.addQuadCurve(to: e, control: a); c = e; last = a
        case 65:
            let rx = abs(num()), ry = abs(num()); _ = num(); let big = flag(), sweep = flag(), e = pt()
            arc(p, c, e, rx, ry, big, sweep); c = e; last = c
        case 90: p.closeSubpath(); c = start; last = c
        default: fatalError("path \(d)")
        }
    }
    return p
}
func arc(_ p: CGMutablePath, _ a: CGPoint, _ b: CGPoint, _ rx0: CGFloat, _ ry0: CGFloat, _ big: Bool, _ sweep: Bool) {
    guard a != b, rx0 > 0, ry0 > 0 else { return p.addLine(to: b) }
    var rx = rx0, ry = ry0
    let dx = (a.x - b.x) / 2, dy = (a.y - b.y) / 2, l = dx * dx / (rx * rx) + dy * dy / (ry * ry)
    if l > 1 { rx *= sqrt(l); ry *= sqrt(l) }
    let k = sqrt(max(0, (rx * rx * ry * ry - rx * rx * dy * dy - ry * ry * dx * dx) / (rx * rx * dy * dy + ry * ry * dx * dx))) * (big == sweep ? -1 : 1)
    let cx = k * rx * dy / ry, cy = -k * ry * dx / rx, m = CGPoint(x: cx + (a.x + b.x) / 2, y: cy + (a.y + b.y) / 2)
    let t0 = atan2((dy - cy) / ry, (dx - cx) / rx); var dt = atan2((-dy - cy) / ry, (-dx - cx) / rx) - t0
    if sweep, dt < 0 { dt += 2 * .pi }; if !sweep, dt > 0 { dt -= 2 * .pi }
    let n = max(1, Int(ceil(abs(dt) / (.pi / 2) - 1e-6))), s = dt / CGFloat(n), q = 4 / 3 * tan(s / 4)
    var t = t0
    for _ in 0..<n {
        let u = t + s
        func at(_ t: CGFloat, _ k: CGFloat) -> CGPoint { .init(x: m.x + rx * (cos(t) - k * sin(t)), y: m.y + ry * (sin(t) + k * cos(t))) }
        p.addCurve(to: at(u, 0), control1: at(t, q), control2: at(u, -q)); t = u
    }
}
/// An icon drawn here from simple shapes, one after another, each added to what is there or, after a minus, cut out of it.
/// p: a line, with round ends. b: square ends. F: filled and rounded by a line. f: filled. S, R: a round-cornered box, as a line or filled.
/// o, O: a circle, as a line or filled. e, E: an oval, as a line or filled. The number after the letter is how thick the line is.
func drawing(_ s: String) -> CGPath {
    var out: CGPath = CGMutablePath()
    for part in s.split(separator: ";") {
        var t = part.trimmingCharacters(in: .whitespaces)
        let cut = t.hasPrefix("-"); if cut { t.removeFirst() }
        let kind = t.removeFirst(), gap = t.firstIndex(of: " ")!, w = CGFloat(Double(t[..<gap]) ?? 0), rest = String(t[gap...])
        let n = rest.split(separator: " ").compactMap { Double($0).map { CGFloat($0) } }
        func line(_ p: CGPath, _ cap: CGLineCap = .round) -> CGPath { p.copy(strokingWithWidth: w, lineCap: cap, lineJoin: cap == .round ? .round : .miter, miterLimit: 10) }
        func box() -> CGPath { CGPath(roundedRect: CGRect(x: n[0], y: n[1], width: n[2], height: n[3]), cornerWidth: min(n[4], n[2] / 2), cornerHeight: min(n[4], n[3] / 2), transform: nil) }
        func oval(_ rx: CGFloat, _ ry: CGFloat) -> CGPath { CGPath(ellipseIn: CGRect(x: n[0] - rx, y: n[1] - ry, width: 2 * rx, height: 2 * ry), transform: nil) }
        let shape: CGPath = switch kind {
        case "p": line(parse(rest)).normalized(using: .winding)
        case "b": line(parse(rest), .butt).normalized(using: .winding)
        case "f": parse(rest)
        case "F": parse(rest).union(line(parse(rest)).normalized(using: .winding))
        case "S": line(box()).normalized(using: .winding)
        case "R": box()
        case "o": line(oval(n[2], n[2])).normalized(using: .winding)
        case "O": oval(n[2], n[2])
        case "e": line(oval(n[2], n[3])).normalized(using: .winding)
        case "E": oval(n[2], n[3])
        default: fatalError("shape \(part)")
        }
        out = out.isEmpty ? shape : cut ? out.subtracting(shape) : out.union(shape)
    }
    return out
}
func load(_ ref: String) -> CGPath {
    let f = CGMutablePath()
    if ref.hasPrefix("draw:") { return drawing(String(ref.dropFirst(5))) }
    if ref.hasPrefix("own:") { return parse(String(ref.dropFirst(4))) }
    let file = ref.hasPrefix("ph:") ? args[3] + "/" + ref.dropFirst(3).replacingOccurrences(of: "fill/", with: "fill/") + (ref.contains("fill/") ? "-fill" : "") + ".svg" : args[2] + "/" + ref.dropFirst(3) + ".svg"
    guard let s = try? String(contentsOfFile: file, encoding: .utf8) else { fatalError("no \(file)") }
    for m in s.matches(of: #/ d="([^"]+)"/#) { f.addPath(parse(String(m.1))) }
    return f
}
func pieces(_ p: CGPath) -> [CGPath] { p.componentsSeparated(using: .evenOdd) }

@MainActor func look<V: View>(_ v: V) -> CGImage { let r = ImageRenderer(content: v); r.scale = 1; return r.cgImage! }
let em: CGFloat = 200, pad: CGFloat = 80
/// Where there is ink, and how much of it.
func ink(_ i: CGImage) -> (CGRect, Double) {
    let w = i.width, h = i.height
    var d = [UInt8](repeating: 0, count: w * h)
    let c = CGContext(data: &d, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)!
    c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
    var x0 = w, x1 = 0, y0 = h, y1 = 0, sum = 0.0
    for y in 0..<h { for x in 0..<w { let v = d[y * w + x]; if v > 0 { sum += Double(v) / 255 }; if v > 96 { x0 = min(x0, x); x1 = max(x1, x + 1); y0 = min(y0, y); y1 = max(y1, y + 1) } } }
    return (CGRect(x: x0, y: y0, width: max(1, x1 - x0), height: max(1, y1 - y0)), sum)
}
func area(_ p: CGPath, _ extra: CGFloat) -> Double {
    let w = Int(em + 2 * pad) * 2, c = CGContext(data: nil, width: w, height: w, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.translateBy(x: pad, y: pad); c.setFillColor(.white); c.setStrokeColor(.white); c.setLineJoin(.round); c.setLineWidth(extra)
    c.addPath(p); extra > 0 ? c.drawPath(using: .eoFillStroke) : c.fillPath(using: .evenOdd)
    return ink(c.makeImage()!).1
}
/// Which layer of the symbol each part belongs to, for places that give the layers their own strengths: the first is A, then B and C. What
/// the symbol draws inside a hole of ours, like the tick in a filled circle, is D, E or F, and only drawn there.
@MainActor func layered(_ name: String, _ art: CGPath, _ size: CGSize, _ text: (CGPath) -> String) -> String {
    let i = look(Image(systemName: name).font(.system(size: em)).symbolRenderingMode(.palette).foregroundStyle(Color(red: 1, green: 0, blue: 0), Color(red: 0, green: 1, blue: 0), Color(red: 0, green: 0, blue: 1)).frame(width: size.width, height: size.height).padding(pad))
    let w = i.width, h = i.height
    var d = [UInt8](repeating: 0, count: w * h * 4)
    CGContext(data: &d, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
    /// The commonest layer in a shape, and how much of the shape has any.
    func layer(_ p: CGPath) -> (Int, Double) {
        let b = p.boundingBoxOfPath; var n = [0, 0, 0], all = 0
        for y in stride(from: b.minY + 0.5, to: b.maxY, by: 1.5) { for x in stride(from: b.minX + 0.5, to: b.maxX, by: 1.5) where p.contains(CGPoint(x: x, y: y), using: .evenOdd) {
            all += 1
            let k = (Int(y + pad) * w + Int(x + pad)) * 4
            guard k >= 0, k + 3 < d.count, d[k + 3] > 128 else { continue }
            n[(0..<3).max { d[k + $0] < d[k + $1] }!] += 1
        } }
        return (n.firstIndex(of: n.max()!)!, all == 0 ? 0 : Double(n.reduce(0, +)) / Double(all))
    }
    let parts = pieces(art).map { ($0, layer($0).0) }
    var holes: [(CGPath, Int)] = []
    for (p, own) in parts {
        // Its outer edge alone, then what it leaves empty inside that.
        var edges: [CGMutablePath] = []
        p.applyWithBlock { e in let e = e.pointee; switch e.type { case .moveToPoint: edges.append(CGMutablePath()); edges.last!.move(to: e.points[0]); case .addLineToPoint: edges.last!.addLine(to: e.points[0]); case .addQuadCurveToPoint: edges.last!.addQuadCurve(to: e.points[1], control: e.points[0]); case .addCurveToPoint: edges.last!.addCurve(to: e.points[2], control1: e.points[0], control2: e.points[1]); case .closeSubpath: edges.last!.closeSubpath(); @unknown default: break } }
        guard edges.count > 1, let outer = edges.max(by: { $0.boundingBoxOfPath.width * $0.boundingBoxOfPath.height < $1.boundingBoxOfPath.width * $1.boundingBoxOfPath.height }) else { continue }
        for q in edges where q !== outer { let (l, full) = layer(q); if full > 0.6, l != own { holes.append((q, l)) } }
    }
    guard holes.count > 0 || Set(parts.map(\.1)).count > 1 || parts.contains(where: { $0.1 != 0 }) else { return text(art) }
    return (parts.map { "ABC".map(String.init)[$0.1] + text($0.0) } + holes.map { "DEF".map(String.init)[$0.1] + text($0.0) }).joined(separator: ";")
}
struct Base: View { let name: String, w: Font.Weight; let told: (CGFloat) -> Void; var body: some View { Image(systemName: name).font(.system(size: em, weight: w)).alignmentGuide(.firstTextBaseline) { d in told(d[.firstTextBaseline]); return d[.firstTextBaseline] } } }

@MainActor func run() {
    var out: [String] = []
    let weights: [Font.Weight] = [.regular, .semibold, .heavy]
    for name in names {
        let refs = map[name] ?? (FileManager.default.fileExists(atPath: args[2] + "/" + name.replacingOccurrences(of: ".", with: "_") + ".svg") ? ["f7:" + name.replacingOccurrences(of: ".", with: "_")] : [])
        guard !refs.isEmpty else { print("skipped", name); continue }
        var first = CGSize.zero, wide: [Int] = [], tall: [Int] = [], bold: [Int] = [], base = 0, art = CGMutablePath(), rects: [String] = []
        for (n, w) in weights.enumerated() {
            let v = Image(systemName: name).font(.system(size: em, weight: w)).symbolRenderingMode(.monochrome).foregroundStyle(.black), s = NSHostingView(rootView: v).fittingSize
            let (r, a) = ink(look(v.frame(width: s.width, height: s.height).padding(pad)))
            let to = r.offsetBy(dx: -pad, dy: -pad)
            let h = NSHostingView(rootView: HStack(alignment: .firstTextBaseline, spacing: 0) { Base(name: name, w: w) { base = Int(($0 / em * 1000).rounded()) }; Text("x").font(.system(size: 40)) }); _ = h.fittingSize; h.frame.size = CGSize(width: 900, height: 900); h.layoutSubtreeIfNeeded()
            func fitted(_ extra: CGFloat) -> CGPath {
                let raw = CGMutablePath()
                for (k, ref) in refs.enumerated() { let p = load(ref); if k == 0 { raw.addPath(p) } else { let b = raw.boundingBoxOfPath, u = b.width / 100; raw.addPath(p, transform: .init(a: u, b: 0, c: 0, d: u, tx: b.minX, ty: b.minY)) } }
                let b = raw.boundingBoxOfPath, t = to.insetBy(dx: extra / 2, dy: extra / 2)
                // Kept in proportion unless the two are close enough for a small stretch to go unseen.
                var kx = t.width / b.width, ky = t.height / b.height
                if max(kx, ky) / min(kx, ky) > (refs[0].hasPrefix("draw:") ? 100 : 1.14) { let k = min(kx, ky); (kx, ky) = (k, k) }
                var m = CGAffineTransform(translationX: t.midX, y: t.midY).scaledBy(x: kx, y: ky).translatedBy(x: -b.midX, y: -b.midY)
                return raw.copy(using: &m)!
            }
            // As much heavier as it takes to put down the same amount of ink.
            var lo: CGFloat = 0, hi = em * 0.09
            if n == 0 && refs[0].hasPrefix("draw:") || area(fitted(0), 0) >= a { hi = 0 } else { for _ in 0..<7 { let m = (lo + hi) / 2; if area(fitted(m), m) < a { lo = m } else { hi = m } } }
            let e = hi == 0 ? 0 : (lo + hi) / 2
            if n == 0 { art = fitted(e).mutableCopy()!; first = s }
            let f = fitted(e).boundingBoxOfPath
            rects.append([f.minX, f.minY, f.width, f.height].map { String(Int(($0 / em * 1000).rounded())) }.joined(separator: " "))
            wide.append(Int((s.width / em * 1000).rounded())); tall.append(Int((s.height / em * 1000).rounded())); bold.append(Int((e / em * 1000).rounded()))
        }
        func text(_ p: CGPath) -> String {
            var s = ""
            func q(_ c: CGPoint) -> String { "\(Int((c.x / em * 1000).rounded())) \(Int((c.y / em * 1000).rounded()))" }
            p.applyWithBlock { e in
                let e = e.pointee
                switch e.type { case .moveToPoint: s += "M" + q(e.points[0]); case .addLineToPoint: s += "L" + q(e.points[0]); case .addQuadCurveToPoint: s += "Q" + q(e.points[0]) + " " + q(e.points[1]); case .addCurveToPoint: s += "C" + q(e.points[0]) + " " + q(e.points[1]) + " " + q(e.points[2]); case .closeSubpath: s += "Z"; @unknown default: break }
            }
            return s
        }
        var drawn = layered(name, art, first, text)
        // Weather comes in its own colours: a white cloud, a yellow sun, blue rain.
        if name.hasPrefix("cloud.") || name.hasPrefix("sun.") || name.hasPrefix("moon.") {
            let l = pieces(art).sorted { $0.boundingBoxOfPath.width > $1.boundingBoxOfPath.width }, cloud = name.hasPrefix("cloud.") ? l[0].boundingBoxOfPath : nil
            drawn = l.enumerated().map { i, p in
                let b = p.boundingBoxOfPath, c = cloud == nil ? (name.hasPrefix("sun") ? "y" : "m") : i == 0 ? "w" : b.midY > cloud!.maxY - cloud!.height * 0.12 ? (name.contains("bolt") && b.width > cloud!.width * 0.16 && b.height > cloud!.height * 0.4 ? "y" : name.contains("snow") || name.contains("fog") ? "w" : "b") : name.contains("moon") ? "m" : "y"
                return c + text(p)
            }.joined(separator: ";")
        }
        out.append("\(name)|\(wide.map(String.init).joined(separator: " "))|\(tall.map(String.init).joined(separator: " "))|\(base)|\(bold.map(String.init).joined(separator: " "))|\(rects.joined(separator: ","))|\(drawn)")
    }
    var s = "// Made by scripts/windows/icons.swift. Framework7 Icons (MIT, Vladimir Kharlampidi) and Phosphor Icons (MIT), fitted to SF Symbols' sizes.\n// name | widths | heights | baseline | extra weight | where the ink is | path, all in thousandths of the font size.\nlet iconData = \"\"\"\n"
    s += out.joined(separator: "\n") + "\n\"\"\"\n"
    try! s.write(toFile: "Sources/Port/PortUI/IconData.swift", atomically: true, encoding: .utf8)
    print(out.count, "icons,", s.utf8.count / 1024, "KB")
}
_ = NSApplication.shared
MainActor.assumeIsolated { run() }
