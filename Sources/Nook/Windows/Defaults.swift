#if !canImport(Darwin)
import AppKit

#if os(Windows)
/// Said here too, for the files that ask for nothing but Foundation.
typealias pid_t = Int32
func exit(_ code: Int32) -> Never { leave(code) }
#endif

/// Settings are kept in Nook's own folder: see `PortUI/Defaults.swift`.
typealias UserDefaults = NookDefaults

/// What a Mac app's bundle says about it, for a program and the files beside it.
struct Bundle {
    static let main = Bundle()
    let bundleIdentifier: String?, bundleURL: URL
    private init() { (bundleIdentifier, bundleURL) = ("app.nook.Nook", Foundation.Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])) }
    /// Another app, by the name Nook knows it by or where it is.
    init?(url: URL) { (bundleIdentifier, bundleURL) = (Windows.call("app.identity", ["file": url.path]) as? String, url) }
    var bundlePath: String { bundleURL.path }
    var executablePath: String? { bundleURL.path }
    var isApp: Bool { true }
    func object(forInfoDictionaryKey k: String) -> Any? { k == "CFBundleShortVersionString" ? Updater.current : nil }
    func url(forResource n: String, withExtension e: String?) -> URL? {
        let f = bundleURL.deletingLastPathComponent().appendingPathComponent(e.map { "\(n).\($0)" } ?? n)
        return FileManager.default.fileExists(atPath: f.path) ? f : nil
    }
}
#endif
