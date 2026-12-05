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

    public init(text: String? = nil, files: [String]? = nil, image: String? = nil, app: String? = nil, bundle: String? = nil, at now: Date) {
        self.text = text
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

    /// Pinned first (in their order), then the rest, newest first.
    public var ordered: [Clip] { clips.filter(\.pinned) + clips.filter { !$0.pinned } }

    public func matching(_ query: String) -> [Clip] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return ordered }
        return ordered.filter { ($0.text ?? $0.title).localizedCaseInsensitiveContains(q) || ($0.app ?? "").localizedCaseInsensitiveContains(q) }
    }
}
