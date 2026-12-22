// The way to everything Windows itself does for Nook: the sound, the battery, web pages, the camera. Each is asked for by
// name, with plain values, and answered the same way. Where there is no Windows (a Mac, comparing pictures) nothing answers.

public enum Windows {
    public typealias Values = [String: Any]
    /// Asks and gets the answer at once.
    @discardableResult public static func call(_ name: String, _ v: Values = [:]) -> Any? { _Platform.call(name, v) }
    public static func values(_ name: String, _ v: Values = [:]) -> Values { call(name, v) as? Values ?? [:] }
    public static func list(_ name: String, _ v: Values = [:]) -> [Values] { call(name, v) as? [Values] ?? [] }

    /// Whether there is a Windows to ask.
    public static var isHere: Bool { _Platform.hosted }
    private static var waiting: [Int: (Any?) -> Void] = [:], last = 0
    /// Asks for something that takes a while. The answer comes later, here.
    public static func ask(_ name: String, _ v: Values = [:], _ done: @escaping (Any?) -> Void) {
        last += 1; waiting[last] = done
        var v = v; v["ask"] = last
        if call(name, v) == nil, !_Platform.hosted { waiting[last] = nil; done(nil) }
    }
    public static func ask(_ name: String, _ v: Values = [:]) async -> Any? { await withCheckedContinuation { c in ask(name, v) { nonisolated(unsafe) let r = $0; c.resume(returning: r) } } }

    /// Another app's window: the one at a place, or one seen before.
    public static func other(at p: NSPoint? = nil, id: Int = 0) -> (id: Int, pid: Int32, frame: NSRect)? {
        #if canImport(Darwin)
        return nil
        #else
        var ask: Values = ["id": id]
        if let p { let q = Desk.now.pixels(NSRect(x: p.x, y: p.y, width: 1, height: 1)).0; ask = ["x": Int(q.minX), "y": Int(q.minY)] }
        let v = values("window.other", ask)
        guard let id = v.whole("id"), let pid = v.whole("pid"), let x = v.number("x"), let y = v.number("y"), let w = v.number("w"), let h = v.number("h") else { return nil }
        let r = CGRect(x: x, y: y, width: w, height: h)
        return (id, Int32(pid), Desk.now.points(r, scale: Desk.now.scale(at: r)))
        #endif
    }

    public final class Ear { let name: String, act: (Values) -> Void; init(_ n: String, _ a: @escaping (Values) -> Void) { (name, act) = (n, a) } }
    private static var ears: [Ear] = []
    /// Says when anything in a folder changes.
    public final class Folder {
        private static var last = 0
        private let id: Int, ear: Ear
        public init(_ u: URL, _ act: @escaping () -> Void) { Self.last += 1; let id = Self.last; self.id = id; ear = Windows.on("folder") { if $0.whole("id") == id { act() } }; Windows.call("folder.watch", ["id": id, "path": u.path]) }
        public func cancel() { Windows.stop(ear); Windows.call("folder.leave", ["id": id]) }
        isolated deinit { cancel() }
    }
    /// Hears something whenever it happens, until `stop`.
    public static func on(_ name: String, _ act: @escaping (Values) -> Void) -> Ear { let e = Ear(name, act); ears.append(e); return e }
    public static func stop(_ e: Ear?) { ears.removeAll { $0 === e } }

    /// Windows has something to say.
    static func heard(_ name: String, _ v: Any?) {
        if name == "answer", let v = v as? Values, let id = v["ask"] as? Int { waiting.removeValue(forKey: id)?(v["value"]); return }
        for e in ears where e.name == name { e.act(v as? Values ?? [:]) }
    }
}
extension Dictionary where Key == String, Value == Any {
    public func text(_ k: String) -> String? { self[k] as? String }
    public func number(_ k: String) -> Double? { (self[k] as? NSNumber)?.doubleValue ?? self[k] as? Double }
    public func whole(_ k: String) -> Int? { (self[k] as? NSNumber)?.intValue ?? self[k] as? Int }
    public func yes(_ k: String) -> Bool { (self[k] as? NSNumber)?.boolValue ?? self[k] as? Bool ?? false }
}

/// Pictures arriving one after another: the camera's.
public enum _Frames {
    private static var ear: Windows.Ear?
    public static func follow(_ heard: ((Picture) -> Void)?) {
        Windows.stop(ear); ear = nil
        if let heard { ear = Windows.on("camera.frame") { v in if let i = v.whole("picture").flatMap(_Platform.taken) { heard(i) } } }
    }
}
