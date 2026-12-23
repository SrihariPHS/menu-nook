import Foundation

/// Persist references only. Undo history belongs to the current session.
public struct FileTray: Equatable, Sendable, Codable {
    private enum CodingKeys: CodingKey { case files, selected }

    public init(from decoder: Decoder) throws {
        self.init()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        add(try container.decode([URL].self, forKey: .files))
        if let file = try container.decodeIfPresent(URL.self, forKey: .selected) { select(file) }
    }

    private struct Removal: Equatable, Sendable {
        var files: [URL]
        let next: URL?
        let selection: URL?
    }

    public private(set) var files: [URL] = []
    public private(set) var selected: URL?
    private var removal: Removal?
    public var canUndoRemoval: Bool { removal != nil }

    public init() {}

    public mutating func add(_ incoming: [URL]) {
        var seen = Set<URL>()
        files = (incoming + files).compactMap { url in
            guard url.isFileURL else { return nil }
            let file = url.standardizedFileURL
            return seen.insert(file).inserted ? file : nil
        }
        if selected == nil { selected = files.first }
        // A new drop can restore some or all of the last removal on its own.
        removal?.files.removeAll { seen.contains($0) }
        if removal?.files.isEmpty == true { removal = nil }
    }

    public mutating func select(_ file: URL) {
        guard files.contains(file) else { return }
        selected = file
    }

    public mutating func moveSelection(by offset: Int) {
        guard let selected, let index = files.firstIndex(of: selected), files.count > 1 else { return }
        let next = (index + offset % files.count + files.count) % files.count
        self.selected = files[next]
    }

    public mutating func remove(_ file: URL) {
        let file = file.standardizedFileURL
        guard let index = files.firstIndex(of: file) else { return }
        let wasSelected = selected == file
        files.remove(at: index)
        let next = files.indices.contains(index) ? files[index] : nil
        removal = Removal(files: [file], next: next, selection: wasSelected ? file : nil)
        if wasSelected { selected = next ?? files.last }
    }

    /// Gone because it was taken off on another device. Nothing you did, so there is nothing here to undo.
    public mutating func lose(_ file: URL) {
        let was = removal
        remove(file)
        removal = was
    }

    public mutating func clear() {
        guard !files.isEmpty else { return }
        removal = Removal(files: files, next: nil, selection: selected)
        files.removeAll()
        selected = nil
    }

    public mutating func undoRemoval() {
        guard let removal else { return }
        let index = removal.next.flatMap { files.firstIndex(of: $0) } ?? files.endIndex
        files.insert(contentsOf: removal.files, at: index)
        if let previous = removal.selection, removal.files.contains(previous) {
            selected = previous
        } else if selected == nil {
            selected = files.first
        }
        self.removal = nil
    }
}

/// Explicitly copy one file into a user-selected share. Never replace another
/// device's copy or create a local directory where a volume used to be mounted.
public enum SharedTray {
    public static func copy(_ source: URL, into folder: URL) throws {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey]
        let info = try source.resourceValues(forKeys: keys)
        let target = try folder.resourceValues(forKeys: keys)
        guard info.isRegularFile == true, info.isSymbolicLink != true,
              target.isDirectory == true, target.isSymbolicLink != true else {
            throw CocoaError(.fileWriteUnsupportedScheme)
        }
        let staging = folder.appendingPathComponent(".nook-\(UUID().uuidString).partial")
        let fm = FileManager.default
        try fm.copyItem(at: source, to: staging)
        defer { try? fm.removeItem(at: staging) }
        try fm.moveItem(at: staging, to: folder.appendingPathComponent(source.lastPathComponent))
    }
}
