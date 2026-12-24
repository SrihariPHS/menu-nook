#if !canImport(Darwin)
import Foundation

// Settings. Foundation has a UserDefaults off the Mac, but it keeps them out of sight, says nothing when one changes and can't
// be pointed at a folder of its own for a test. This one is a file beside Nook's others.

public typealias UserDefaults = NookDefaults

nonisolated public final class NookDefaults: @unchecked Sendable {
    public static let standard = NookDefaults(folder.appendingPathComponent("settings.json"))
    public static let didChangeNotification = Notification.Name("NookDefaultsDidChange"), argumentDomain = "NSArgumentDomain"

    /// Everything Nook keeps, unless a test says otherwise.
    public static let folder: URL = {
        let env = ProcessInfo.processInfo.environment
        if let d = env["NOOK_DATA"], !d.isEmpty { return URL(fileURLWithPath: d, isDirectory: true) }
        return URL(fileURLWithPath: env["LOCALAPPDATA"] ?? NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("Nook", isDirectory: true)
    }()

    private let file: URL, lock = NSRecursiveLock()
    private var kept: [String: Any] = [:], usual: [String: Any] = [:], given: [String: Any] = [:]
    private var waiting = false

    init(_ f: URL) {
        file = f
        if let d = try? Data(contentsOf: f), let v = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { kept = v.mapValues(Self.back) }
        atexit { NookDefaults.standard.flush() }
    }
    private func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }

    /// Numbers are kept as numbers that can be read as any kind, as on a Mac.
    private static func plain(_ v: Any) -> Any {
        switch v {
        case let v as Bool: NSNumber(value: v)
        case let v as Int: NSNumber(value: v)
        case let v as Double: NSNumber(value: v)
        case let v as CGFloat: NSNumber(value: Double(v))
        case let v as Float: NSNumber(value: Double(v))
        case let v as [Any]: v.map(plain)
        case let v as [String: Any]: v.mapValues(plain)
        default: v
        }
    }
    /// What JSON has no word for is written as something it has.
    private static func out(_ v: Any) -> Any {
        switch v {
        case let v as Data: ["$data": v.base64EncodedString()]
        case let v as Date: ["$date": v.timeIntervalSince1970]
        case let v as URL: v.absoluteString
        case let v as [Any]: v.map(out)
        case let v as [String: Any]: v.mapValues(out)
        default: v
        }
    }
    private static func back(_ v: Any) -> Any {
        if let d = v as? [String: Any] {
            if d.count == 1, let s = d["$data"] as? String, let b = Data(base64Encoded: s) { return b }
            if d.count == 1, let n = d["$date"] as? NSNumber { return Date(timeIntervalSince1970: n.doubleValue) }
            return d.mapValues(back)
        }
        if let a = v as? [Any] { return a.map(back) }
        return v
    }
    private static func words(_ v: Any?) -> String {
        guard let v else { return "" }
        return (try? JSONSerialization.data(withJSONObject: [out(v)], options: [.sortedKeys, .fragmentsAllowed])).map { String(decoding: $0, as: UTF8.self) } ?? "\(v)"
    }

    public func object(forKey k: String) -> Any? { locked { given[k] ?? kept[k] ?? usual[k] } }
    /// The same words for the same value, to see whether it changed.
    func mark(_ k: String) -> NSObject? { object(forKey: k).map { Self.words($0) as NSString } }
    public func set(_ v: Any?, forKey k: String) {
        guard let v = v.map(Self.plain) else { return removeObject(forKey: k) }
        let new = locked { () -> Bool in
            if let was = kept[k], Self.words(was) == Self.words(v) { return false }
            kept[k] = v
            return true
        }
        if new { changed() }
    }
    public func removeObject(forKey k: String) { if locked({ kept.removeValue(forKey: k) != nil }) { changed() } }
    public func register(defaults d: [String: Any]) { locked { usual.merge(d.mapValues(Self.plain)) { $1 } } }
    public func setVolatileDomain(_ d: [String: Any], forName: String) { locked { given = d.mapValues(Self.plain) }; NotificationCenter.default.post(name: Self.didChangeNotification, object: self) }
    public func removePersistentDomain(forName: String) { locked { kept = [:] }; changed() }
    public func dictionaryRepresentation() -> [String: Any] { locked { usual.merging(kept) { $1 }.merging(given) { $1 } } }
    @discardableResult public func synchronize() -> Bool { flush(); return true }

    public func string(forKey k: String) -> String? { switch object(forKey: k) { case let s as String: s; case let n as NSNumber: n.stringValue; default: nil } }
    public func bool(forKey k: String) -> Bool { switch object(forKey: k) { case let n as NSNumber: n.boolValue; case let s as String: ["1", "true", "yes"].contains(s.lowercased()); default: false } }
    public func integer(forKey k: String) -> Int { switch object(forKey: k) { case let n as NSNumber: n.intValue; case let s as String: Int(s) ?? 0; default: 0 } }
    public func double(forKey k: String) -> Double { switch object(forKey: k) { case let n as NSNumber: n.doubleValue; case let s as String: Double(s) ?? 0; default: 0 } }
    public func float(forKey k: String) -> Float { Float(double(forKey: k)) }
    public func data(forKey k: String) -> Data? { object(forKey: k) as? Data }
    public func array(forKey k: String) -> [Any]? { object(forKey: k) as? [Any] }
    public func stringArray(forKey k: String) -> [String]? { (object(forKey: k) as? [Any])?.compactMap { $0 as? String } }
    public func dictionary(forKey k: String) -> [String: Any]? { object(forKey: k) as? [String: Any] }

    private func changed() {
        let first = locked { () -> Bool in defer { waiting = true }; return !waiting }
        // Written once for a flurry of changes, and always on the way out.
        if first { DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.2) { self.flush() } }
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }
    public func flush() {
        locked {
            guard waiting else { return }
            waiting = false
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let d = try? JSONSerialization.data(withJSONObject: Self.out(kept), options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: file, options: .atomic) }
        }
    }
}
#endif
