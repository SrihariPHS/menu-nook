import Foundation

/// One thing you copied: text, files, or an image (kept as a PNG beside the history file).
public struct Clip: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var text: String?
    public var files: [String]?
    public var image: String?
    /// The app it was copied from.
    public var app: String?
    public var bundle: String?
    public var first: Date
    public var last: Date
    public var count = 1
    public var pinned = false
    /// The text in a picture, once Nook has looked: empty when there is none.
    public var words: String?

    public init(text: String? = nil, files: [String]? = nil, image: String? = nil, app: String? = nil, bundle: String? = nil, at now: Date) {
        self.text = text
        // The clipboard's own strings are slow to look through, and this one will be on every key press.
        self.text?.makeContiguousUTF8()
        self.files = files
        self.image = image
        self.app = app
        self.bundle = bundle
        first = now
        last = now
    }

    /// One line for the list.
    public var title: String {
        if let text {
            let line = text.prefix(300).trimmingCharacters(in: .whitespacesAndNewlines)
            return line.isEmpty ? "(spaces)" : line.replacingOccurrences(of: "\n", with: " ⏎ ")
        }
        if let files { return files.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ") }
        return "Image"
    }

    /// Same content, whatever the app or time.
    public func sameContent(_ other: Clip) -> Bool {
        text == other.text && files == other.files && image == nil && other.image == nil
    }
}

public struct ClipHistory: Codable, Equatable, Sendable {
    public var clips: [Clip] = []
    public init(clips: [Clip] = []) { self.clips = clips }

    /// Newest first. Copying something already here moves it to the top and counts it again
    /// (keeping where it first came from). Past `keep`, the oldest unpinned clips go; returns them
    /// so their image files can be removed.
    @discardableResult
    public mutating func add(_ clip: Clip, keep: Int) -> [Clip] {
        if let i = clips.firstIndex(where: { $0.sameContent(clip) }) {
            var old = clips.remove(at: i)
            old.last = clip.last
            old.count += 1
            clips.insert(old, at: 0)
        } else {
            clips.insert(clip, at: 0)
        }
        var dropped: [Clip] = []
        while clips.count > keep, let i = clips.lastIndex(where: { !$0.pinned }) {
            dropped.append(clips.remove(at: i))
        }
        return dropped
    }

    /// Something copied a while ago on another device goes in at its own time. What is here already stays as it is.
    @discardableResult
    public mutating func insert(_ clip: Clip, keep: Int) -> [Clip] {
        guard !clips.contains(where: { $0.sameContent(clip) }) else { return [] }
        clips.insert(clip, at: clips.firstIndex { $0.last <= clip.last } ?? clips.count)
        var dropped: [Clip] = []
        while clips.count > keep, let i = clips.lastIndex(where: { !$0.pinned }) { dropped.append(clips.remove(at: i)) }
        return dropped
    }

    /// Pinned first (in their order), then the rest, newest first.
    public var ordered: [Clip] { clips.filter(\.pinned) + clips.filter { !$0.pinned } }

    public func matching(_ query: String) -> [Clip] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return ordered }
        let search = TextSearch(q)
        return ordered.filter { search.finds(in: $0.text ?? $0.title) || $0.app.map(search.finds) ?? false || $0.words.map(search.finds) ?? false }
    }

    /// The apps things came from, the most used first.
    public var apps: [(bundle: String, name: String)] {
        var count: [String: Int] = [:], names: [String: String] = [:]
        for clip in clips { if let b = clip.bundle { count[b, default: 0] += 1; names[b] = clip.app ?? b } }
        return count.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { ($0.key, names[$0.key]!) }
    }

    /// Several as one, oldest first: the order you copied them in. Nil when there is no text among them.
    public func joined(_ ids: Set<UUID>) -> String? {
        let parts = clips.filter { ids.contains($0.id) }.sorted { $0.last < $1.last }.compactMap { $0.text ?? $0.files?.joined(separator: "\n") ?? $0.words.flatMap { $0.isEmpty ? nil : $0 } }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    /// Longer than this isn't kept: it would be read and written again with every copy.
    public static let longest = 1_000_000
}

/// The same words, written another way.
public enum TextStyle: String, CaseIterable, Sendable {
    case upper, lower, title, line
    public var label: String {
        switch self {
        case .upper: "UPPER CASE"
        case .lower: "lower case"
        case .title: "Capitalise Each Word"
        case .line: "On one line"
        }
    }
    public func apply(_ text: String) -> String {
        switch self {
        case .upper: text.localizedUppercase
        case .lower: text.localizedLowercase
        // Not `capitalized`, which lowers the rest of a word: "NASA" and "don’t" stay as they are.
        case .title: text.split(separator: " ", omittingEmptySubsequences: false).map { $0.prefix(1).localizedUppercase + $0.dropFirst() }.joined(separator: " ")
        case .line: text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
    }
}
