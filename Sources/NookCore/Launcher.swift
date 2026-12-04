import Foundation

// MARK: - Apps you add to the folder

/// How an app you added is drawn on its tile.
public enum LaunchIcon: Codable, Equatable, Sendable {
    /// The app's own icon.
    case app
    /// The app's icon, see-through and colourless, so it sits in the glass like the built-in tiles.
    case translucent
    /// An SF Symbol, by name (the icon library).
    case symbol(String)
    /// Your own image: SVG, PNG, PDF or ICNS, copied into Nook's folder.
    case file(String)

    /// `app`, `translucent`, `symbol star.fill`, `file ~/icon.svg` (CLI words).
    public init?(words: [String]) {
        guard let kind = words.first?.lowercased() else { return nil }
        let rest = words.dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespaces)
        switch kind {
        case "app", "own", "original": self = .app
        case "translucent", "clear", "glass": self = .translucent
        case "symbol", "sf": if rest.isEmpty { return nil } else { self = .symbol(rest) }
        case "file", "image", "svg": if rest.isEmpty { return nil } else { self = .file(rest) }
        default: return nil
        }
    }

    public var words: String {
        switch self {
        case .app: "app"
        case .translucent: "translucent"
        case .symbol(let name): "symbol \(name)"
        case .file(let path): "file \(path)"
        }
    }
}

public struct LaunchItem: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// An app, or any file or folder: opened as if double-clicked.
    public var path: String
    public var icon: LaunchIcon
    /// Its own tile in the folder; otherwise it lives in the Apps tile's folder.
    public var tile: Bool

    public init(id: UUID = UUID(), name: String, path: String, icon: LaunchIcon = .app, tile: Bool = false) {
        self.id = id
        self.name = name
        self.path = path
        self.icon = icon
        self.tile = tile
    }

    /// "Visual Studio Code.app" → "Visual Studio Code".
    public static func name(for path: String) -> String {
        let file = (path as NSString).lastPathComponent
        return file.hasSuffix(".app") ? String(file.dropLast(4)) : file
    }
}

public struct LauncherState: Codable, Equatable, Sendable {
    public var items: [LaunchItem]

    public init(items: [LaunchItem] = []) { self.items = items }

    /// By id prefix, exact name, then name prefix, ignoring case.
    public func find(_ query: String) -> LaunchItem? {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return nil }
        return items.first { $0.id.uuidString.lowercased().hasPrefix(q) && q.count >= 4 }
            ?? items.first { $0.name.lowercased() == q }
            ?? items.first { $0.name.lowercased().hasPrefix(q) }
    }
}

// MARK: - Updates

public enum AppVersion {
    /// "v1.2.0" > "1.1.9"; missing parts count as 0, so "1.2" == "1.2.0".
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = parts(candidate), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    static func parts(_ v: String) -> [Int] {
        v.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")).split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
    }
}
