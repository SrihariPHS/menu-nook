#if !canImport(Darwin)
// What Apple's Foundation has and Swift's own leaves out.

#if os(Windows)
import WinSDK
public typealias pid_t = Int32
nonisolated public let O_NONBLOCK: Int32 = 0
/// Nought asks whether Nook may end it.
@discardableResult public func kill(_ pid: pid_t, _ signal: Int32) -> Int32 { Windows.values("process.end", ["id": Int(pid), "ask": signal == 0 ? 1 : 0]).yes("ok") ? 0 : -1 }
#endif

/// Ends Nook at once. Windows' usual way takes its libraries away one by one, under threads and drawing that still need them.
nonisolated public func leave(_ code: Int32) -> Never {
    #if os(Windows)
    fflush(nil)
    TerminateProcess(GetCurrentProcess(), UInt32(bitPattern: code))
    #endif
    exit(code)
}

extension ProcessInfo { public var isLowPowerModeEnabled: Bool { MainActor.assumeIsolated { Windows.values("power.read").yes("saver") } } }
extension Notification.Name { public static let NSSystemClockDidChange = Notification.Name("NSSystemClockDidChangeNotification")
    public static let NSProcessInfoPowerStateDidChange = Notification.Name("NSProcessInfoPowerStateDidChangeNotification") }
extension URL {
    private static func folder(_ d: FileManager.SearchPathDirectory, _ name: String) -> URL { FileManager.default.urls(for: d, in: .userDomainMask).first ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(name) }
    /// Windows has no bookmarks that follow a file about, so this is where it was.
    nonisolated public struct BookmarkResolutionOptions: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let withoutUI = Self(rawValue: 1), withoutMounting = Self(rawValue: 2) }
    nonisolated public func bookmarkData() throws -> Data { Data(path.utf8) }
    nonisolated public init(resolvingBookmarkData d: Data, options: BookmarkResolutionOptions = [], bookmarkDataIsStale: inout Bool) throws { self.init(fileURLWithPath: String(decoding: d, as: UTF8.self)) }
    nonisolated public static var downloadsDirectory: URL { folder(.downloadsDirectory, "Downloads") }
}
public typealias CGWindowID = UInt32
public typealias CGDirectDisplayID = UInt32
public func CGDisplayIsBuiltin(_ id: CGDirectDisplayID) -> UInt32 { NSScreen.list.first { $0.id == id }?.builtin == true ? 1 : 0 }
public struct CGEventType { public init?(rawValue: UInt32) {}; public static let keyDown = Self(rawValue: 10)! }
public enum CGEventSource { public enum State { case combinedSessionState }; public static func secondsSinceLastEventType(_ s: State, eventType: CGEventType) -> Double { Windows.values("idle").number("seconds") ?? 0 } }
nonisolated public func autoreleasepool<T>(invoking f: () throws -> T) rethrows -> T { try f() }
extension AttributedString {
    public struct MarkdownParsingOptions { public enum InterpretedSyntax { case full, inlineOnly, inlineOnlyPreservingWhitespace }; public init(interpretedSyntax: InterpretedSyntax = .full) {} }
    /// `**bold**`, `*italic*`, `` `code` `` and links, which is what an answer has in it.
    public init(markdown s: String, options: MarkdownParsingOptions = .init()) throws {
        self.init()
        var bold = false, slant = false, rest = Substring(s), plain = ""
        func flush(_ out: inout AttributedString) { guard !plain.isEmpty else { return }; var a = AttributedString(plain); if bold { a[PortAttributes.BoldKey.self] = true }; if slant { a[PortAttributes.SlantKey.self] = true }; out += a; plain = "" }
        while let c = rest.first {
            if rest.hasPrefix("**") { let r = rest.dropFirst(2); if bold || r.contains("**") { flush(&self); bold.toggle(); rest = r; continue } }
            if c == "*" || c == "_" { let r = rest.dropFirst(); if slant || r.first != " " && r.contains(c) && !(plain.last?.isLetter ?? false) { flush(&self); slant.toggle(); rest = r; continue } }
            if c == "`", let end = rest.dropFirst().firstIndex(of: "`") { flush(&self); var a = AttributedString(String(rest[rest.index(after: rest.startIndex)..<end])); a.font = .system(size: 13, design: .monospaced); self += a; rest = rest[rest.index(after: end)...]; continue }
            if c == "[", let m = rest.firstIndex(of: "]"), rest[m...].hasPrefix("]("), let e = rest[m...].firstIndex(of: ")") { flush(&self); self += AttributedString(String(rest[rest.index(after: rest.startIndex)..<m])); rest = rest[rest.index(after: e)...]; continue }
            if c == "\\", let n = rest.dropFirst().first, "*_`[]\\".contains(n) { plain.append(n); rest = rest.dropFirst(2); continue }
            plain.append(c); rest = rest.dropFirst()
        }
        flush(&self)
    }
}
extension CGRect { nonisolated public func equalTo(_ r: CGRect) -> Bool { self == r } }
#endif
