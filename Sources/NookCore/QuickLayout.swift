import Foundation

/// The row has stable slots even if a tool is switched off or an app is removed.
public enum QuickLayout {
    public static let home = ["folder", "float", "feeds", "book", "timer"]
    public static let defaults = home.joined(separator: ",")
    public static let extras = ["apps", "inbox", "mirror", "clipboard", "awake", "plan", "speak", "wisdom", "stats", "saver", "minicast", "menubar"]

    public static func row(_ stored: String, available: Set<String>) -> [String] {
        let choices = stored.split(separator: ",", omittingEmptySubsequences: false).prefix(home.count).map(String.init)
        var seen = Set<String>()
        var slots = home.indices.map { i -> String? in
            guard i < choices.count, available.contains(choices[i]), seen.insert(choices[i]).inserted else { return nil }
            return choices[i]
        }
        for i in home.indices where slots[i] == nil {
            if let id = ([home[i]] + home + extras).first(where: { available.contains($0) && !seen.contains($0) }) {
                slots[i] = id
                seen.insert(id)
            }
        }
        return slots.compactMap { $0 }
    }

    public static func directory(registered: [String], enabled: Set<String>, apps: [String]) -> [String] {
        ["folder"] + registered.filter { enabled.contains($0) } +
            (enabled.contains("apps") ? apps : []) + registered.filter { !enabled.contains($0) }
    }

    /// Keep Home and All Tools in their saved order. Search is transient and local.
    public static func matches(_ query: String, ids: [String], names: [String: String]) -> [String] {
        let terms = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !terms.isEmpty else { return ids }
        let aliases = [
            "float": "video youtube player link", "feeds": "twitter timeline feed",
            "inbox": "mail gmail notifications", "timer": "countdown alarm",
            "plan": "task note reminder calendar", "book": "pdf reader",
            "awake": "keep awake caffeine sleep", "minicast": "android phone tandem remote",
            "clipboard": "clipsync copy paste", "menubar": "icons menu bar",
            "focus": "pomodoro break session", "wisdom": "quotes", "mirror": "camera", "saver": "battery"
        ]
        let results = ids.filter { id in
            let text = [names[id] ?? "", aliases[id] ?? ""].joined(separator: " ")
            return terms.allSatisfy { text.localizedStandardContains($0) }
        }
        // Prefer X over Inbox and exact app names over incidental matches.
        let phrase = terms.joined(separator: " ")
        func exact(_ id: String) -> Bool { names[id]?.localizedCaseInsensitiveCompare(phrase) == .orderedSame }
        return results.filter(exact) + results.filter { !exact($0) }
    }

    public static func next(in ids: [String], after current: String?, direction: FolderGrid.Direction, columns: Int) -> String? {
        let index = current.flatMap { ids.firstIndex(of: $0) }
        return FolderGrid.next(from: index, direction: direction, count: ids.count, columns: columns).map { ids[$0] }
    }

    public static func replacing(_ stored: String, available: Set<String>, at index: Int, with id: String) -> String {
        let visible = row(stored, available: available)
        guard visible.indices.contains(index), available.contains(id), !id.isEmpty, !id.contains(",") else { return stored }
        if visible[index] == id { return stored }
        let storedSlots = stored.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        var updated = replacing(visible, at: index, with: id).components(separatedBy: ",")
        // Keep saved, temporarily hidden tools in slots the user did not edit or swap.
        let swappedIndex = visible.firstIndex(of: id)
        for slot in updated.indices where slot != index && slot != swappedIndex && storedSlots.indices.contains(slot) {
            let saved = storedSlots[slot]
            if !saved.isEmpty && !available.contains(saved) { updated[slot] = saved }
        }
        return updated.joined(separator: ",")
    }

    public static func replacing(_ slots: [String], at index: Int, with id: String) -> String {
        var row = slots
        if row.indices.contains(index), !id.isEmpty, !id.contains(",") {
            if let other = row.firstIndex(of: id) { row.swapAt(index, other) }
            else { row[index] = id }
        }
        return row.joined(separator: ",")
    }
}

/// A temporary shelf of references, never a staging directory or a move destination.
public struct FileTray: Equatable, Sendable {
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
