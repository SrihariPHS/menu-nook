#if !canImport(Darwin)
// Windows underneath. `nookhost.dll` (WindowsHost/) owns the windows, draws what `ListPen` writes down, and answers
// `Windows.call`. Everything it has to say comes in through `WinEvents`.
#if os(Windows)
import WinSDK
#endif

/// The way in and out of nookhost.dll.
nonisolated struct HostDLL: @unchecked Sendable {
    typealias Heard = @convention(c) (UnsafePointer<UInt8>?, Int, UnsafePointer<UInt8>?, Int) -> Int32
    typealias Paint = @convention(c) (Int32, Double) -> Void
    typealias Solid = @convention(c) (Int32, Double, Double) -> Int32
    var start: (@convention(c) (Heard, Paint, Solid) -> Int32)?
    var call: (@convention(c) (UnsafePointer<UInt8>?, Int, UnsafePointer<UInt8>?, Int, UnsafeMutablePointer<Int>?) -> UnsafeMutablePointer<UInt8>?)?
    var free: (@convention(c) (UnsafeMutablePointer<UInt8>?, Int) -> Void)?
    var measure: (@convention(c) (UnsafePointer<UInt16>?, Int, UnsafePointer<Float>?, UnsafeMutablePointer<Float>?) -> Void)?
    var frame: (@convention(c) (Int32, UnsafePointer<UInt8>?, Int, Int32) -> Void)?
    var picture: (@convention(c) (UnsafePointer<UInt8>?, Int, Int32, Int32, UnsafeMutablePointer<Int32>?, UnsafeMutablePointer<Int32>?) -> Int64)?
    var pixels: (@convention(c) (Int64, UnsafeMutablePointer<UInt8>?, Int) -> Int32)?
    var drop: (@convention(c) (Int64) -> Void)?
    var run: (@convention(c) () -> Void)?

    static let it: HostDLL = {
        var h = HostDLL()
        #if os(Windows)
        guard let lib = "nookhost.dll".withCString(encodedAs: UTF16.self, { LoadLibraryW($0) }) else { fatalError("nookhost.dll belongs beside Nook.exe") }
        func door<T>(_ name: String) -> T? { GetProcAddress(lib, name).map { unsafeBitCast($0, to: T.self) } }
        h.start = door("nook_start"); h.call = door("nook_call"); h.free = door("nook_free"); h.measure = door("nook_measure"); h.frame = door("nook_frame")
        h.picture = door("nook_picture"); h.pixels = door("nook_pixels"); h.drop = door("nook_drop"); h.run = door("nook_run")
        #elseif os(Linux)
        Pretend.host(&h)
        #endif
        _ = h.start?({ name, n, json, m in
            let name = String(decoding: UnsafeBufferPointer(start: name, count: n), as: UTF8.self)
            let v = m > 0 ? try? JSONSerialization.jsonObject(with: Data(bytes: json!, count: m), options: .fragmentsAllowed) : nil
            nonisolated(unsafe) let value = v
            return MainActor.assumeIsolated { WinEvents.heard(name, value) }
        }, { id, now in MainActor.assumeIsolated { WinBacking.paint(id, now) } }, { id, x, y in MainActor.assumeIsolated { WinBacking.solid(id, x, y) ? 1 : 0 } })
        return h
    }()

    func ask(_ name: String, _ v: [String: Any]) -> Any? {
        guard let call else { return nil }
        let n = Array(name.utf8), j = v.isEmpty ? [] : [UInt8]((try? JSONSerialization.data(withJSONObject: v)) ?? Data())
        var size = 0
        guard let p = call(n, n.count, j, j.count, &size) else { return nil }
        defer { free?(p, size) }
        return try? JSONSerialization.jsonObject(with: Data(bytes: p, count: size), options: .fragmentsAllowed)
    }
}

// MARK: Screens

/// Windows counts pixels down from the top left of the main screen, each screen at its own scale. Nook counts points up from
/// its bottom left, as on a Mac. Screens side by side in pixels stay side by side in points, whatever their scales.
nonisolated struct Desk {
    struct Display { var id: UInt32, px: CGRect, work: CGRect, scale: CGFloat, name: String, hertz: Int, builtin: Bool }
    private(set) var displays: [Display], at: [CGRect] = []

    /// The main screen comes first.
    init(_ d: [Display]) {
        displays = d
        for (i, s) in d.enumerated() {
            let size = CGSize(width: s.px.width / s.scale, height: s.px.height / s.scale)
            var p = CGPoint(x: s.px.minX / (d[0].scale), y: s.px.minY / (d[0].scale))
            // Against the edge of one already placed.
            for j in 0..<i {
                let o = d[j].px, q = at[j], k = d[j].scale
                if abs(s.px.minX - o.maxX) < 2 { p = .init(x: q.maxX, y: q.minY + (s.px.minY - o.minY) / k); break }
                if abs(s.px.maxX - o.minX) < 2 { p = .init(x: q.minX - size.width, y: q.minY + (s.px.minY - o.minY) / k); break }
                if abs(s.px.minY - o.maxY) < 2 { p = .init(x: q.minX + (s.px.minX - o.minX) / k, y: q.maxY); break }
                if abs(s.px.maxY - o.minY) < 2 { p = .init(x: q.minX + (s.px.minX - o.minX) / k, y: q.minY - size.height); break }
            }
            at.append(CGRect(origin: p, size: size))
        }
    }
    private var tall: CGFloat { at.first?.height ?? 0 }
    private func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: tall - r.maxY, width: r.width, height: r.height) }
    func frame(_ i: Int) -> CGRect { flip(at[i]) }
    func work(_ i: Int) -> CGRect { let d = displays[i], q = at[i]; return flip(CGRect(x: q.minX + (d.work.minX - d.px.minX) / d.scale, y: q.minY + (d.work.minY - d.px.minY) / d.scale, width: d.work.width / d.scale, height: d.work.height / d.scale)) }

    func points(_ p: CGPoint) -> CGPoint {
        guard let i = nearest(p, displays.map(\.px)) else { return p }
        let d = displays[i], q = at[i]
        return CGPoint(x: q.minX + (p.x - d.px.minX) / d.scale, y: tall - (q.minY + (p.y - d.px.minY) / d.scale))
    }
    func points(_ r: CGRect, scale: CGFloat) -> CGRect { let p = points(CGPoint(x: r.minX, y: r.minY)); return CGRect(x: p.x, y: p.y - r.height / scale, width: r.width / scale, height: r.height / scale) }
    /// Where a window goes, and at what scale: that of the screen most of it is on.
    func pixels(_ r: CGRect) -> (CGRect, CGFloat) {
        let q = flip(r)
        guard !displays.isEmpty else { return (q, 1) }
        func on(_ i: Int) -> CGFloat { let x = at[i].intersection(q); return x.isNull ? 0 : x.width * x.height }
        let best = at.indices.max { on($0) < on($1) }!, i = on(best) > 0 ? best : nearest(CGPoint(x: q.midX, y: q.midY), at) ?? 0, d = displays[i]
        func whole(_ v: CGFloat) -> CGFloat { v.rounded() }
        let x = whole(d.px.minX + (q.minX - at[i].minX) * d.scale), y = whole(d.px.minY + (q.minY - at[i].minY) * d.scale)
        return (CGRect(x: x, y: y, width: max(1, whole(q.width * d.scale)), height: max(1, whole(q.height * d.scale))), d.scale)
    }
    private func nearest(_ p: CGPoint, _ l: [CGRect]) -> Int? {
        func away(_ r: CGRect) -> CGFloat { hypot(max(r.minX - p.x, 0, p.x - r.maxX + 0.001), max(r.minY - p.y, 0, p.y - r.maxY + 0.001)) }
        return l.indices.min { away(l[$0]) < away(l[$1]) }
    }
    func scale(at r: CGRect) -> CGFloat { nearest(CGPoint(x: r.midX, y: r.midY), displays.map(\.px)).map { displays[$0].scale } ?? 1 }
    @MainActor static var now = Desk([])
    /// Asks Windows what screens there are.
    @MainActor static func look() {
        func rect(_ v: [Any]?) -> CGRect { let n = (v ?? []).compactMap { ($0 as? NSNumber)?.doubleValue }; return n.count == 4 ? CGRect(x: n[0], y: n[1], width: n[2], height: n[3]) : .zero }
        let l = Windows.list("screens").map { Display(id: UInt32(truncatingIfNeeded: $0.whole("id") ?? 1), px: rect($0["px"] as? [Any]), work: rect($0["work"] as? [Any]), scale: CGFloat($0.number("scale") ?? 1), name: $0.text("name") ?? "Display", hertz: $0.whole("hertz") ?? 60, builtin: $0.yes("builtin")) }
        guard !l.isEmpty else { return }
        now = Desk(l)
        NSScreen.list = l.indices.map { NSScreen(frame: now.frame($0), visible: now.work($0), scale: l[$0].scale, id: l[$0].id, name: l[$0].name, hertz: l[$0].hertz, builtin: l[$0].builtin) }
    }
}

// MARK: Windows on screen

final class WinBacking: Backing {
    private static var all: [Int32: WinBacking] = [:]
    static subscript(_ id: Int32) -> NSWindow? { all[id]?.window }
    private weak var window: NSWindow?
    private let id: Int32
    private(set) var scale: CGFloat = 1
    private var px = CGRect.zero, told: [String: Int] = [:]
    /// The system moved it, so it needn't be told.
    private var following = false

    init(_ w: NSWindow) {
        window = w; id = Int32(w.windowNumber)
        Self.all[id] = self
        let m = w.styleMask
        Windows.call("window.new", ["id": Int(id), "titled": m.contains(.titled), "resizable": m.contains(.resizable), "quiet": m.contains(.nonactivatingPanel) || !m.contains(.titled)])
    }
    func frame(_ r: NSRect) {
        let (p, k) = Desk.now.pixels(r)
        scale = k
        guard !following, p != px || told["scale"] != Int(k * 1000) else { px = p; return }
        px = p; told["scale"] = Int(k * 1000)
        Windows.call("window.frame", ["id": Int(id), "x": Int(p.minX), "y": Int(p.minY), "w": Int(p.width), "h": Int(p.height), "scale": Double(k)])
    }
    func letGo() { Windows.call("window.letgo", ["id": Int(id)]) }
    func show(_ o: NSWindow.OrderingMode, key: Bool) {
        if let window { style(window) }
        Windows.call("window.show", ["id": Int(id), "how": o == .out ? "out" : o == .below ? "below" : "above", "key": key])
    }
    func style(_ w: NSWindow) {
        // Nothing see-through to press past: it can have the pointer without anyone following it.
        let plain = w.isOpaque || w.styleMask.contains(.titled) || w.frame.width * w.frame.height < 60_000
        var v = ["level": w.level.rawValue, "through": w.ignoresMouseEvents ? 1 : 0, "plain": plain ? 1 : 0, "shadow": w.hasShadow && (w.styleMask.contains(.titled) || w.isOpaque) ? 1 : 0, "private": w.sharingType == .none ? 1 : 0]
        for (k, n) in [("minW", w.minSize.width), ("minH", w.minSize.height), ("maxW", w.maxSize.width), ("maxH", w.maxSize.height), ("ratioW", w.contentAspectRatio.width), ("ratioH", w.contentAspectRatio.height)] { v[k] = Int((n * (k.hasPrefix("ratio") ? 1000 : scale)).rounded()) }
        guard v.contains(where: { told[$0.key] != $0.value }) else { return }
        told.merge(v) { $1 }
        var out: Windows.Values = v; out["id"] = Int(id)
        Windows.call("window.style", out)
    }
    func dirty() { Windows.call("window.dirty", ["id": Int(id)]) }
    func close() { Windows.call("window.close", ["id": Int(id)]); Self.all[id] = nil }
    func drag() { Windows.call("window.drag", ["id": Int(id)]) }
    func title(_ s: String) { Windows.call("window.title", ["id": Int(id), "title": s]) }
    func size(_ how: String) { Windows.call("window.size", ["id": Int(id), "how": how]) }

    /// Moved or resized by hand, or by Windows.
    static func moved(_ id: Int32, _ r: CGRect) {
        guard let b = all[id], let w = b.window, r != b.px else { return }
        b.px = r
        let (_, k) = Desk.now.pixels(Desk.now.points(r, scale: b.scale))
        b.scale = k
        b.following = true; w.setFrame(Desk.now.points(r, scale: k), display: true); b.following = false
        if b.told["scale"] != Int(k * 1000) { b.told["scale"] = Int(k * 1000); Windows.call("window.scale", ["id": Int(id), "scale": Double(k)]) }
    }
    static func paint(_ id: Int32, _ now: Double) {
        guard let b = all[id], let w = b.window else { return }
        let pen = ListPen(now: now, scale: b.scale), more = w._paint(pen)
        pen.out.withUnsafeBufferPointer { HostDLL.it.frame?(id, $0.baseAddress, $0.count, more ? 1 : 0) }
    }
    /// Whether there is something there to press. Everything else lets the pointer through to what is behind.
    static func solid(_ id: Int32, _ x: Double, _ y: Double) -> Bool {
        guard let b = all[id], let w = b.window else { return false }
        return w._solid(CGPoint(x: x / b.scale, y: w.frame.height - y / b.scale))
    }
    static func place(_ id: Int32, _ x: Double, _ y: Double) -> (NSWindow, CGPoint)? {
        guard let b = all[id], let w = b.window else { return nil }
        return (w, CGPoint(x: x / b.scale, y: w.frame.height - y / b.scale))
    }
    static func scaled(_ id: Int32) -> CGFloat { all[id]?.scale ?? 1 }
    static func restyle() { all.values.forEach { b in if let w = b.window { b.told["scale"] = nil; b.frame(w.frame) } } }
}

// MARK: Drawing

/// Writes a frame down for the host to draw: one byte for what to do, then its numbers.
final class ListPen: Pen {
    private(set) var out: [UInt8] = []
    private var t = CGAffineTransform.identity, kept: [CGAffineTransform] = []
    private let scale: CGFloat
    init(now: Double, scale: CGFloat) { self.scale = scale; super.init(now: now); out.reserveCapacity(1 << 15) }
    private var near: CGFloat { hypot(t.a, t.b) }
    override var pixels: CGFloat { near * scale }

    private func byte(_ v: UInt8) { out.append(v) }
    private func raw<T>(_ v: T) { withUnsafeBytes(of: v) { out.append(contentsOf: $0) } }
    private func num(_ v: CGFloat) { raw(Float(v)) }
    private func nums(_ v: CGFloat...) { for x in v { num(x) } }
    private func rect(_ r: CGRect) { nums(r.minX, r.minY, r.width, r.height) }
    private func colour(_ c: RGBA) { nums(c.r, c.g, c.b, c.a * alpha) }
    private func path(_ p: Path, eo: Bool = false) {
        byte(eo ? 1 : 0); raw(UInt32(p.parts.count))
        for e in p.parts {
            switch e {
            case .move(let a): byte(0); nums(a.x, a.y)
            case .line(let a): byte(1); nums(a.x, a.y)
            case .quadCurve(let a, let c): byte(2); nums(c.x, c.y, a.x, a.y)
            case .curve(let a, let c, let d): byte(3); nums(c.x, c.y, d.x, d.y, a.x, a.y)
            case .closeSubpath: byte(4)
            }
        }
    }
    private func paint(_ p: Paint, _ r: CGRect) {
        switch p.kind {
        case .solid: byte(0); colour(p.stops[0].color); return
        case .linear(let a, let b): byte(1); rect(r); nums(a.x, a.y, b.x, b.y)
        case .radial(let m, let a, let b): byte(2); rect(r); nums(m.x, m.y, a, b)
        case .angular(let m, let a, let b): byte(3); rect(r); nums(m.x, m.y, a, b)
        }
        raw(UInt16(p.stops.count))
        for s in p.stops { num(s.at); colour(s.color) }
    }
    private func font(_ f: ResolvedFont) { num(f.size); raw(UInt16(f.weight)); byte([.default: 0, .rounded: 1, .serif: 2, .monospaced: 3][f.design]!); byte((f.italic ? 1 : 0) | (f.mono ? 2 : 0)); num(f.wide) }

    override func save() { byte(1); kept.append(t) }
    override func restore() { byte(2); if let k = kept.popLast() { t = k } }
    override func concat(_ m: CGAffineTransform) { byte(3); nums(m.a, m.b, m.c, m.d, m.tx, m.ty); t = m.concatenating(t) }
    override func fill(_ p: Path, _ c: Paint, in r: CGRect, eo: Bool) { guard c.visible, !p.isEmpty else { return }; byte(4); path(p, eo: eo); paint(c, r) }
    override func stroke(_ p: Path, _ s: StrokeStyle, _ c: Paint, in r: CGRect) {
        guard c.visible, !p.isEmpty else { return }
        byte(5); path(p); paint(c, r); nums(s.lineWidth, s.miterLimit, s.dashPhase); byte(UInt8(s.lineCap.rawValue)); byte(UInt8(s.lineJoin.rawValue)); byte(UInt8(min(16, s.dash.count))); s.dash.prefix(16).forEach(num)
    }
    override func clip(_ p: Path) { byte(6); path(p) }
    override func begin(opacity: Double, blur: CGFloat, saturation: Double, mask: (Paint, CGRect)?) {
        byte(7); nums(opacity * alpha, blur * near, saturation); alpha = 1
        if let (p, r) = mask { byte(1); paint(p, r) } else { byte(0) }
    }
    override func end() { byte(8); alpha = 1 }
    override func glyphs(_ s: String, _ x: ArraySlice<CGFloat>, _ f: ResolvedFont, _ c: Paint, in r: CGRect) {
        guard c.visible else { return }
        let u = Array(s.utf16), x0 = x.first ?? 0
        guard !u.isEmpty, x.count == u.count + 1, u.count < 65536 else { return }
        byte(9); font(f); paint(c, r); raw(UInt16(u.count)); u.withUnsafeBytes { out.append(contentsOf: $0) }; x.forEach { num($0 - x0) }
    }
    override func image(_ i: Picture, _ r: CGRect, tint: Paint?, smooth: Bool) {
        guard let p = i as? WinPicture else { return }
        byte(10); raw(p.handle); rect(r); byte(smooth ? 1 : 0); num(alpha)
        if let tint { byte(1); paint(tint, CGRect(origin: .zero, size: r.size)) } else { byte(0) }
    }
    override func shadow(_ p: Path, _ c: RGBA, radius: CGFloat, offset: CGSize) { guard c.a > 0.002 else { return }; byte(11); path(p); colour(c); nums(radius * near, offset.width, offset.height) }
    override func backdrop(_ p: Path) { byte(12); path(p); num(alpha) }
    override func page(_ id: Int, _ s: CGSize) { byte(13); raw(Int32(id)); nums(s.width, s.height) }
}

/// A picture the host keeps, for as long as this does.
nonisolated final class WinPicture: Picture, @unchecked Sendable {
    let handle: Int64
    init(_ h: Int64, _ s: CGSize) { handle = h; super.init(size: s) }
    deinit { HostDLL.it.drop?(handle) }
    static func made(_ d: Data, _ w: Int = 0, _ h: Int = 0) -> WinPicture? {
        var a: Int32 = 0, b: Int32 = 0
        let n = d.withUnsafeBytes { HostDLL.it.picture?($0.bindMemory(to: UInt8.self).baseAddress, d.count, Int32(w), Int32(h), &a, &b) } ?? 0
        return n == 0 ? nil : WinPicture(n, CGSize(width: Int(a), height: Int(b)))
    }
}

// MARK: Measuring

/// How wide words are on a Mac, from a table made there, so everything breaks and lines up as it does there.
enum Widths {
    private static let index: [UInt32: Int] = Dictionary(widthLetters.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
    /// Rows by kind and weight, one after another for each size.
    private static let rows: [String: Int] = { var d: [String: Int] = [:]; for (i, l) in lines.enumerated() { let k = String(l.prefix { $0 != "|" }); if d[k] == nil { d[k] = i } }; return d }()
    private static let lines = widthData.split(separator: "\n")
    private static func unpack(_ a: UInt8, _ b: UInt8) -> Double { func c(_ x: UInt8) -> Int { x == 33 ? 57 : Int(x) - 35 }; return Double(c(a) * 90 + c(b)) }
    private static func row(_ i: Int) -> [Double] { let u = Array(lines[i].utf8), n = u.firstIndex(of: 124)! + 1; return stride(from: n, to: u.count - 1, by: 2).map { unpack(u[$0], u[$0 + 1]) } }
    private static func pairs(_ s: String) -> [UInt64: Double] {
        var out: [UInt64: Double] = [:]; let u = Array(s.unicodeScalars); var i = 0
        while i + 3 < u.count { out[UInt64(u[i].value) << 32 | UInt64(u[i + 1].value)] = unpack(UInt8(u[i + 2].value), UInt8(u[i + 3].value)) - 1000; i += 4 }
        return out
    }
    private static let small = pairs(widthPairs), large = pairs(widthPairsLarge)
    private static var kept: [ResolvedFont: [Double]] = [:]
    /// Every letter's width in one font, in points.
    private static func table(_ f: ResolvedFont) -> [Double] {
        if let t = kept[f] { return t }
        let kind = f.design == .serif ? "s" : f.design == .rounded ? "r" : f.design == .monospaced ? "m" : f.wide > 1.05 ? "dw" : "d", low = kind == "d" ? 200 : 400, high = kind == "d" ? 800 : 700
        let w = min(high, max(low, f.weight)), a = w / 100 * 100, b = min(high, a + 100), k = Double(w - a) / 100, size = min(80, max(9, Double(f.size)))
        let i = max(0, (widthSizes.lastIndex { $0 <= size } ?? 0)), j = min(widthSizes.count - 1, i + 1), z = i == j ? 0 : (size - widthSizes[i]) / (widthSizes[j] - widthSizes[i])
        func at(_ w: Int) -> [Double] { let r = rows["\(kind)\(w)"]!, p = row(r + i); guard z > 0.001 else { return p }; let q = row(r + j); return zip(p, q).map { $0 + ($1 - $0) * z } }
        var t = at(a); if k > 0 { t = zip(t, at(b)).map { $0 + ($1 - $0) * k } }
        t = t.map { $0 * Double(f.size) / 1000 }
        if kept.count > 160 { kept = [:] }
        kept[f] = t
        return t
    }
    static func measure(_ s: String, _ f: ResolvedFont) -> [CGFloat] {
        let t = table(f), kern = f.design != .monospaced, z = min(1, max(0, (Double(f.size) - 13) / 15)), figure = f.mono && f.design != .monospaced
        var x: [CGFloat] = [0], at = 0.0, before: UInt32 = 0, odd: [UInt16] = []
        x.reserveCapacity(s.utf16.count + 1)
        func others() {
            guard !odd.isEmpty else { return }
            // Emoji, and letters of other scripts, are as wide as the font Windows has for them.
            var w = [Float](repeating: Float(f.size) * 0.6, count: odd.count + 1), look: [Float] = [Float(f.size), Float(f.weight), 0, f.italic ? 1 : 0, Float(f.wide)]
            if let m = HostDLL.it.measure { m(odd, odd.count, &look, &w) } else { for i in w.indices { w[i] = Float(i) * Float(f.size) * 0.6 } }
            for i in 1...odd.count { x.append(CGFloat(at + Double(w[i]))) }
            at += Double(w[odd.count]); odd = []; before = 0
        }
        for c in s {
            let u = c.unicodeScalars
            if u.count == 1, let i = index[u.first!.value] {
                others()
                let v = u.first!.value
                if kern, before != 0 { let k = UInt64(before) << 32 | UInt64(v), a = small[k] ?? 0, b = large[k] ?? 0; at += (a + (b - a) * z) * Double(f.size) / 1000; x[x.count - 1] = CGFloat(at) }
                at += figure && v >= 48 && v <= 57 ? t[t.count - 1] : t[i]
                x.append(CGFloat(at)); before = v
            } else if c == "\n" || c == "\r\n" { others(); for _ in String(c).utf16 { x.append(CGFloat(at)) }; before = 0 }
            else { odd += Array(String(c).utf16) }
        }
        others()
        return x
    }
}

// MARK: The system

extension _Platform {
    static var hosted: Bool { true }
    static func call(_ name: String, _ v: Windows.Values) -> Any? { HostDLL.it.ask(name, v) }
    static func measure(_ s: String, _ f: ResolvedFont) -> [CGFloat] { Widths.measure(s, f) }
    nonisolated static func picture(_ d: Data) -> Picture? { WinPicture.made(d) }
    nonisolated static func picture(_ i: CGImage) -> Picture? { WinPicture.made(i.pixels, i.width, i.height) }
    static func taken(_ handle: Int) -> Picture? { let v = Windows.values("picture.size", ["picture": handle]); return v.whole("w").map { WinPicture(Int64(handle), CGSize(width: $0, height: v.whole("h") ?? 0)) } }
    static func window(_ w: NSWindow) -> Backing { WinBacking(w) }
    static func open(_ u: URL) { Windows.call("app.go", ["to": u.isFileURL ? u.path : u.absoluteString]) }
    static func reveal(_ u: URL) { Windows.call("file.reveal", ["file": u.path]) }
    private static var shape: PointerStyle?
    static func cursor(_ p: PointerStyle?) {
        let p = p ?? .default
        guard p != shape else { return }
        shape = p
        let n = switch p.kind { case .arrow: "arrow"; case .link: "link"; case .text: "text"; case .grab: "grab"; case .grabbing: "grabbing"; case .across: "across"; case .upDown: "upDown"; case .slant: "slant"; case .slantBack: "slantBack" }
        Windows.call("cursor", ["shape": n])
    }
    static func menu(_ m: NSMenu, _ at: NSPoint, _ done: @escaping (NSMenuItem?) -> Void) { MenuPanel.open(m, at, done) }
    static func closeMenus() { MenuPanel.closeAll() }
    static func perform(_ t: AnyObject, _ a: Selector, _ with: Any?) { (t as? _Performs)?._perform(a, with) }
    static func tip(_ s: String?, _ at: NSPoint) { TipPanel.show(s, at) }
    private static weak var typed: FieldNode?
    static func typing(_ f: FieldNode?) { typed = f; caret() }
    /// Where characters being composed belong.
    static func caret() {
        guard let f = typed, let v = f.host.view, let w = v.window else { Windows.call("typing", ["id": 0]); return }
        let r = f.caretRect, p = v.convert(CGPoint(x: r.minX, y: r.maxY), to: nil), k = WinBacking.scaled(Int32(w.windowNumber))
        Windows.call("typing", ["id": w.windowNumber, "x": Double(p.x * k), "y": Double((w.frame.height - p.y) * k), "h": Double(r.height * k)])
    }
    static func watchPointer(_ on: Bool) { Windows.call("pointer.watch", ["on": on]) }
    static func sound(_ n: String) { Windows.call("sound.play", ["name": n]) }
    static func quit() { Windows.call("app.quit"); leave(0) }
    static func run() {
        if Windows.values("app.first")["first"] as? Bool == false { leave(0) }
        Desk.look()
        NSApp.delegate?.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: NSApp))
        if let v = Windows.call("app.begun") as? String, let u = URL(string: v) { NSApp.delegate?.application(NSApp, open: [u]) }
        HostDLL.it.run?()
    }
    static func clipCount() -> Int { Windows.call("clip.count") as? Int ?? 0 }
    static func clipClear() { Windows.call("clip.clear") }
    static func clipSet(text: String) -> Bool { Windows.call("clip.set", ["text": text]) != nil }
    static func clipSet(png: Data) -> Bool { Windows.call("clip.set", ["png": png.base64EncodedString()]) != nil }
    static func clipSet(files: [URL]) -> Bool { Windows.call("clip.set", ["files": files.map(\.path)]) != nil }
    static func clipText() -> String? { Windows.call("clip.text") as? String }
    static func clipPNG() -> Data? { (Windows.call("clip.png") as? String).flatMap { Data(base64Encoded: $0) } }
    static func clipFiles() -> [URL] { (Windows.call("clip.files") as? [String] ?? []).map { URL(fileURLWithPath: $0) } }
    static func clipTypes() -> [NSPasteboard.PasteboardType] { (Windows.call("clip.kinds") as? [String] ?? []).map { NSPasteboard.PasteboardType($0) } }
    static func app(_ id: String) -> URL? { Windows.values("app.where", ["id": id]).text("path").map { URL(fileURLWithPath: $0) } }
    static func browser() -> URL? { Windows.values("app.browser").text("path").map { URL(fileURLWithPath: $0) } }
    private static var icons: [String: NSImage] = [:]
    static func icon(_ p: String) -> NSImage? {
        if let i = icons[p] { return i }
        let v = Windows.values("file.icon", ["file": p, "side": 128])
        guard let h = v.whole("picture") else { return nil }
        // A slow one is drawn once it is here.
        let q = taken(h) ?? WinPicture(Int64(h), CGSize(width: 128, height: 128))
        if icons.count > 200 { icons = [:] }
        let i = NSImage(picture: q, size: .init(width: 32, height: 32))
        icons[p] = i
        return i
    }
    /// One that took Windows a while is here, or there is none after all.
    static func iconCame(_ p: String, _ ok: Bool) { if !ok { icons[p] = nil }; NSWindow.all.forEach { $0._dirty() } }
    private static func kinds(_ l: [UTType]) -> [[String: Any]] { l.map { ["name": $0._name, "files": $0._files] } }
    static func openFiles(title: String, many: Bool, folders: Bool, kinds k: [UTType], at: URL?) -> [URL] { (Windows.call("pick.open", ["title": title, "many": many, "folders": folders, "kinds": kinds(k), "at": at?.path ?? ""]) as? [String] ?? []).map { URL(fileURLWithPath: $0) } }
    static func saveFile(title: String, name: String, kinds k: [UTType]) -> URL? { (Windows.call("pick.save", ["title": title, "name": name, "kinds": kinds(k)]) as? String).map { URL(fileURLWithPath: $0) } }
    static func ask(_ title: String, _ words: String, _ buttons: [String]) -> Int { AskPanel.run(title, words, buttons) }
    static func share(_ f: [URL]) { Windows.call("file.share", ["files": f.map(\.path)]) }
    static func say(_ s: String) { Windows.call("say", ["text": s]) }
    private static func app(_ v: Windows.Values) -> NSRunningApplication? {
        guard let pid = v.whole("id"), let path = v.text("path") else { return nil }
        let u = URL(fileURLWithPath: path)
        return NSRunningApplication(id: Int32(pid) == ProcessInfo.processInfo.processIdentifier ? "app.nook.Nook" : v.text("known") ?? path, name: v.text("name") ?? u.deletingPathExtension().lastPathComponent, pid: Int32(pid), url: u)
    }
    static func running() -> [NSRunningApplication] { Windows.list("app.running").compactMap(app) }
    static func front() -> NSRunningApplication? { app(Windows.values("app.front")) }
    static func activate(_ pid: Int32) -> Bool { Windows.values("app.activate", ["id": Int(pid)]).yes("ok") }
}
extension UTType {
    var _name: String { switch identifier { case "com.adobe.pdf": "PDF"; case "public.image", "public.png": "Pictures"; case "public.movie": "Videos"; case "public.audio": "Sounds"; case "app": "Apps"; default: "Files" } }
    var _files: String { switch identifier { case "com.adobe.pdf": "*.pdf"; case "public.image", "public.png": "*.png;*.jpg;*.jpeg;*.gif;*.webp;*.bmp;*.tif;*.tiff;*.heic"; case "public.movie": "*.mp4;*.mov;*.m4v;*.mkv;*.webm;*.avi"; case "public.audio": "*.mp3;*.m4a;*.wav;*.flac;*.aac"; case "public.json": "*.json"; case "app": "*.exe;*.lnk"; default: "*.*" } }
}
/// What a target does when a menu line or a button names an action, where there is no Objective-C to look it up.
public protocol _Performs: AnyObject { func _perform(_ a: Selector, _ sender: Any?) }

// MARK: What happens

enum WinEvents {
    private static var clicks = 0
    private static func mods(_ n: Int) -> NSEvent.ModifierFlags { var m: NSEvent.ModifierFlags = []; if n & 1 != 0 { m.insert(.shift) }; if n & 2 != 0 { m.insert(.command) }; if n & 4 != 0 { m.insert(.option) }; if n & 8 != 0 { m.insert(.control) }; if n & 16 != 0 { m.insert(.capsLock) }; return m }
    private static func note(_ n: Notification.Name, _ info: [AnyHashable: Any]? = nil) { NSWorkspace.shared.notificationCenter.post(name: n, object: NSWorkspace.shared, userInfo: info) }

    static func heard(_ name: String, _ value: Any?) -> Int32 {
        let v = value as? Windows.Values ?? [:], id = Int32(truncatingIfNeeded: v.whole("id") ?? 0)
        switch name {
        case "mouse", "wheel": pointer(id, v)
        case "key": return key(id, v) ? 1 : 0
        case "global": elsewhere(v)
        case "window": window(id, v)
        case "compose": (WinBacking[id]?.firstResponder as? FieldEditor)?.field?.compose(v.text("text") ?? ""); _Platform.caret()
        case "commit":
            let words = v.text("text") ?? ""
            if let f = (WinBacking[id]?.firstResponder as? FieldEditor)?.field { f.insert(words) }
            else if let w = WinBacking[id] ?? NSApp.keyWindow {
                // Written by something other than keys (a pen, the emoji panel, dictation) with no field yet: as good as typed.
                let e = NSEvent(.keyDown)
                e.window = w; e.windowNumber = w.windowNumber; e.keyCode = 0xFFFF; e.characters = words; e.charactersIgnoringModifiers = words
                NSEvent.modifierFlags = []; e.modifierFlags = []
                send(e, to: w)
            }
            _Platform.caret()
        case "drop": return Dropping.heard(id, v)
        case "screens":
            Desk.look(); WinBacking.restyle()
            NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        case "front":
            guard let a = NSWorkspace.shared.frontmostApplication else { return 0 }
            let mine = a.processIdentifier == ProcessInfo.processInfo.processIdentifier
            if NSApp.isActive != mine { NSApp.isActive = mine; NotificationCenter.default.post(name: mine ? NSApplication.didBecomeActiveNotification : NSApplication.didResignActiveNotification, object: NSApp) }
            Opened.seen(a)
            note(NSWorkspace.didActivateApplicationNotification, [NSWorkspace.applicationUserInfoKey: a])
        case "app.gone": Opened.gone(id)
        case "icon": _Platform.iconCame(v.text("file") ?? "", v.yes("ok"))
        case "sleep": note(NSWorkspace.willSleepNotification)
        case "wake": note(NSWorkspace.didWakeNotification)
        case "screen.off": note(NSWorkspace.screensDidSleepNotification)
        case "screen.on": note(NSWorkspace.screensDidWakeNotification)
        case "session": note(v.yes("here") ? NSWorkspace.sessionDidBecomeActiveNotification : NSWorkspace.sessionDidResignActiveNotification)
        case "look": look(v); note(NSWorkspace.accessibilityDisplayOptionsDidChangeNotification); NSWindow.all.forEach { $0._dirty() }
        case "link": if let u = v.text("url").flatMap({ URL(string: $0) }) { NSApp.delegate?.application(NSApp, open: [u]) }
        case "quit": NSApp.terminate(nil)
        default: Windows.heard(name, value)
        }
        return 0
    }
    static func look(_ v: Windows.Values) {
        if let r = v.number("r"), let g = v.number("g"), let b = v.number("b") { _Platform.accent = RGBA(r, g, b) }
        _Platform.stillness = v.yes("still"); _Platform.solid = v.yes("solid")
    }
    private static func track(_ v: Windows.Values) {
        if let x = v.number("sx"), let y = v.number("sy") { NSEvent.mouseLocation = Desk.now.points(CGPoint(x: x, y: y)) }
        NSEvent.pressedMouseButtons = v.whole("buttons") ?? 0
        NSEvent.modifierFlags = mods(v.whole("mods") ?? 0)
    }
    private static let kinds: [String: NSEvent.EventType] = ["down": .leftMouseDown, "up": .leftMouseUp, "drag": .leftMouseDragged, "move": .mouseMoved, "leave": .mouseExited, "right": .rightMouseDown, "rightUp": .rightMouseUp, "rightDrag": .rightMouseDragged, "other": .otherMouseDown, "otherUp": .otherMouseUp, "otherDrag": .otherMouseDragged, "wheel": .scrollWheel, "pinch": .magnify]
    private static func event(_ v: Windows.Values) -> NSEvent? {
        guard let t = kinds[v.text("kind") ?? "wheel"] else { return nil }
        let e = NSEvent(t)
        e.modifierFlags = NSEvent.modifierFlags; e.clickCount = v.whole("clicks") ?? 0; e.buttonNumber = v.whole("button") ?? 0
        e.deltaX = CGFloat(v.number("dx") ?? 0); e.deltaY = CGFloat(v.number("dy") ?? 0); e.scrollingDeltaX = e.deltaX; e.scrollingDeltaY = e.deltaY
        e.hasPreciseScrollingDeltas = v.yes("fine"); e.phase = .init(rawValue: UInt(v.whole("phase") ?? 0)); e.magnification = CGFloat(v.number("by") ?? 0)
        return e
    }
    private static func pointer(_ id: Int32, _ v: Windows.Values) {
        track(v)
        guard let e = event(v), let (w, p) = WinBacking.place(id, v.number("x") ?? 0, v.number("y") ?? 0) else { return }
        e.window = w; e.windowNumber = w.windowNumber; e.locationInWindow = p
        send(e, to: w)
    }
    private static func send(_ e: NSEvent, to w: NSWindow) {
        NSApp.currentEvent = e
        if let e = e.offered() { w.sendEvent(e) }
        NSApp.currentEvent = nil
    }
    private static func elsewhere(_ v: Windows.Values) {
        track(v)
        guard let e = event(v) else { return }
        e.locationInWindow = NSEvent.mouseLocation
        NSApp.currentEvent = e; e.toldElsewhere(); NSApp.currentEvent = nil
    }
    private static func key(_ id: Int32, _ v: Windows.Values) -> Bool {
        NSEvent.modifierFlags = mods(v.whole("mods") ?? 0)
        guard let w = WinBacking[id] ?? NSApp.keyWindow else { return false }
        let e = NSEvent(v.yes("down") ? .keyDown : .keyUp), vk = v.whole("vk") ?? 0
        e.window = w; e.windowNumber = w.windowNumber; e.modifierFlags = NSEvent.modifierFlags
        if [16, 17, 18, 91, 92, 160, 161, 162, 163, 164, 165].contains(vk) { e.type = .flagsChanged }
        e.keyCode = Keys.mac[vk] ?? 0xFFFF; e.isARepeat = v.yes("repeat")
        e.characters = v.text("text"); e.charactersIgnoringModifiers = v.text("plain") ?? v.text("text")
        if (123...126).contains(Int(e.keyCode)) || e.keyCode >= 115 && e.keyCode <= 121 { e.modifierFlags.insert(.function) }
        send(e, to: w)
        _Platform.caret()
        return true
    }
    private static func window(_ id: Int32, _ v: Windows.Values) {
        guard let w = WinBacking[id] else { return }
        switch v.text("what") {
        case "moved": WinBacking.moved(id, CGRect(x: v.number("x") ?? 0, y: v.number("y") ?? 0, width: v.number("w") ?? 1, height: v.number("h") ?? 1))
        case "close": w.performClose(nil)
        case "focus": if w.canBecomeKey { w._key(true) }
        case "unfocus": w._key(false)
        case "sizing": w.inLiveResize = true
        case "sized": w.inLiveResize = false; NotificationCenter.default.post(name: NSWindow.didEndLiveResizeNotification, object: w)
        default: break
        }
    }
}

/// Windows says when an app comes to the front, not when it opens, so the first time is taken for that.
enum Opened {
    private static var known: [Int32: NSRunningApplication] = [:]
    static func seen(_ a: NSRunningApplication) {
        guard known[a.processIdentifier] == nil else { return }
        if known.isEmpty { for r in _Platform.running() where r.processIdentifier != a.processIdentifier { known[r.processIdentifier] = r; follow(r) } }
        known[a.processIdentifier] = a; follow(a)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didLaunchApplicationNotification, object: NSWorkspace.shared, userInfo: [NSWorkspace.applicationUserInfoKey: a])
    }
    /// Only the ones Nook knows by name are worth being told about when they close.
    private static func follow(_ a: NSRunningApplication) { if a.bundleIdentifier?.contains("\\") == false { Windows.call("app.follow", ["id": Int(a.processIdentifier)]) } }
    static func gone(_ pid: Int32) {
        guard let a = known.removeValue(forKey: pid) else { return }
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didTerminateApplicationNotification, object: NSWorkspace.shared, userInfo: [NSWorkspace.applicationUserInfoKey: a])
    }
}

#endif
