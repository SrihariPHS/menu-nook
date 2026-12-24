import Foundation

// MARK: - JSON state files

public enum LoadResult<Value> {
    case missing
    case loaded(Value)
    /// Unreadable file was moved aside so the tool can start fresh without losing it.
    case corrupt(movedTo: URL)

    public var value: Value? { if case .loaded(let v) = self { v } else { nil } }
}

/// Where Nook keeps everything of yours: `~/Library/Application Support/Nook`, or `%LOCALAPPDATA%\Nook` on Windows.
public enum Kept {
    public static var folder: URL {
        #if canImport(Darwin)
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Nook", isDirectory: true)
        #else
        // `NOOK_DATA` moves it, for tests that mustn't touch anyone's own.
        let env = ProcessInfo.processInfo.environment
        if let d = env["NOOK_DATA"], !d.isEmpty { return URL(fileURLWithPath: d, isDirectory: true) }
        return URL(fileURLWithPath: env["LOCALAPPDATA"] ?? NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("Nook", isDirectory: true)
        #endif
    }
}

/// One small JSON file per tool. Pretty, sorted and ISO-dated so agents can read it directly.
public struct JSONStore<Value: Codable>: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    /// `~/Library/Application Support/Nook/<name>.json`
    public static func appSupport(_ name: String) -> JSONStore {
        JSONStore(url: Kept.folder.appendingPathComponent("\(name).json"))
    }

    public func load() -> LoadResult<Value> {
        guard let data = try? Data(contentsOf: url) else { return .missing }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { [style = Self.dateStyle] d in
            let text = try d.singleValueContainer().decode(String.self)
            if let date = try? style.parse(text) { return date }
            return try Date.ISO8601FormatStyle().parse(text) // tolerate hand-written dates without fractions
        }
        if let value = try? decoder.decode(Value.self, from: data) { return .loaded(value) }
        let stamp = Int(Date().timeIntervalSince1970)
        let dest = url.deletingPathExtension().appendingPathExtension("corrupt-\(stamp).json")
        try? FileManager.default.moveItem(at: url, to: dest)
        return .corrupt(movedTo: dest)
    }

    /// ISO 8601 with milliseconds: plain `.iso8601` drops fractions, which would let a restored
    /// timer fire up to a second early.
    static var dateStyle: Date.ISO8601FormatStyle { .init(includingFractionalSeconds: true) }

    public func save(_ value: Value) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { [style = Self.dateStyle] date, e in
            var c = e.singleValueContainer()
            try c.encode(date.formatted(style))
        }
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}

// MARK: - Formatting

public enum Fmt {
    /// `45s`, `25m`, `1m 30s`, `1h 30m`, `2h`
    public static func short(_ t: TimeInterval) -> String {
        let s = Int(t.rounded())
        if s < 60 { return "\(s)s" }
        let h = s / 3600, m = s % 3600 / 60, sec = s % 60
        if h > 0 { return m > 0 ? "\(h)h \(m)m" : "\(h)h" }
        return sec > 0 && m < 10 ? "\(m)m \(sec)s" : "\(m)m"
    }

    /// Countdown: `12:05`, `1:02:03`. Rounds up so it never shows 0:00 while time is left.
    public static func clock(_ t: TimeInterval) -> String {
        let s = Int(max(0, t).rounded(.up))
        let h = s / 3600, m = s % 3600 / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    /// Menu bar minutes mode: `1m`, `10m`, `1h`, `1h 5m` (rounded up).
    public static func minutes(_ t: TimeInterval) -> String {
        let m = Int((max(0, t) / 60).rounded(.up))
        if m < 60 { return "\(max(1, m))m" }
        return m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m"
    }

    /// `3:42 PM` in the user's locale.
    public static func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
}

// MARK: - Commands (CLI ⇄ nook:// URL)

/// `nook <tool> <action> [args…] [--json]`, carried to the running app as
/// `nook://<tool>/<action>?arg=…&arg=…`.
public struct NookCommand: Equatable, Sendable {
    public var tool: String
    public var action: String
    public var args: [String]
    public var json: Bool

    public init(tool: String, action: String, args: [String] = [], json: Bool = false) {
        self.tool = tool.lowercased()
        self.action = action
        self.args = args
        self.json = json
    }

    public init?(argv: [String]) {
        var rest = argv
        let json = rest.contains("--json")
        rest.removeAll { $0 == "--json" }
        guard let tool = rest.first, !tool.isEmpty else { return nil }
        rest.removeFirst()
        let action = rest.isEmpty ? "" : rest.removeFirst()
        self.init(tool: tool, action: action, args: rest, json: json)
    }

    public init?(url: URL) {
        guard url.scheme == "nook",
              let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = c.host, !host.isEmpty else { return nil }
        self.init(tool: host, action: String(c.path.dropFirst()),
                  args: c.queryItems?.filter { $0.name == "arg" }.compactMap(\.value) ?? [])
    }

    public var url: URL {
        var c = URLComponents()
        c.scheme = "nook"
        c.host = tool
        c.percentEncodedPath = "/" + Self.encode(action)
        if !args.isEmpty { c.percentEncodedQuery = args.map { "arg=" + Self.encode($0) }.joined(separator: "&") }
        return c.url!
    }

    /// Strict encoding: only unreserved characters pass, so `&`, `=`, `+`, `/` and `:` survive.
    private static func encode(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~")))!
    }
}
