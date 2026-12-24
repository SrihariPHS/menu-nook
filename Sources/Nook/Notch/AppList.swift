import AppKit
import NookCore

/// The apps on this Mac, by the names Finder shows, so typing one opens it. The folders are read
/// again only when something has been added or taken away since.
@Observable
final class AppList {
    struct App: Sendable, Identifiable { let name: String, path: String; var id: String { path } }
    static let shared = AppList()
    private(set) var apps: [App] = []
    @ObservationIgnored private var seen: [Date?] = []
    @ObservationIgnored private var reading = false
    @ObservationIgnored private var art: [String: NSImage] = [:]

    private nonisolated static var folders: [URL] {
        #if PORT
        ["APPDATA", "ProgramData"].compactMap { ProcessInfo.processInfo.environment[$0] }.map { URL(fileURLWithPath: $0 + "/Microsoft/Windows/Start Menu/Programs", isDirectory: true) }
        #else
        ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities", "/System/Library/CoreServices/Applications", NSHomeDirectory() + "/Applications"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        #endif
    }

    func refresh() {
        guard !reading else { return }
        reading = true
        let seen = seen
        Task {
            let (dates, found) = await Self.read(unless: seen)
            reading = false
            self.seen = dates
            if let found { apps = found }
        }
    }

    @concurrent private nonisolated static func read(unless seen: [Date?]) async -> ([Date?], [App]?) {
        let files = FileManager.default
        let dates = folders.map { (try? files.attributesOfItem(atPath: $0.path))?[.modificationDate] as? Date }
        guard dates != seen else { return (dates, nil) }
        #if PORT
        // What is in the Start menu, by the names it shows.
        let names = await listed()
        return (dates, names.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        #else
        var out: [App] = [], had = Set<String>()
        func add(_ url: URL) {
            guard url.pathExtension == "app", had.insert(url.resolvingSymlinksInPath().path).inserted else { return }
            out.append(App(name: files.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""), path: url.path))
        }
        for folder in folders {
            for item in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [] {
                if item.pathExtension == "app" { add(item) }
                // Suites keep theirs one folder down.
                else if item.hasDirectoryPath, item.lastPathComponent != "Utilities" { ((try? files.contentsOfDirectory(at: item, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []).forEach(add) }
            }
        }
        add(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"))
        return (dates, out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        #endif
    }
    #if PORT
    private static func listed() async -> [App] { (await Windows.ask("app.list") as? [Windows.Values] ?? []).compactMap { v in v.text("name").flatMap { n in v.text("path").map { App(name: n, path: $0) } } } }
    #endif

    func icon(_ app: App) -> NSImage {
        if let hit = art[app.path] { return hit }
        let image = NSWorkspace.shared.icon(forFile: app.path)
        art[app.path] = image
        return image
    }
    /// Icons are only worth keeping while the notch is in use.
    func rest() { art = [:] }

    func open(_ app: App) {
        AppModel.shared.notch.hide()
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app.path), configuration: .init())
    }
}
