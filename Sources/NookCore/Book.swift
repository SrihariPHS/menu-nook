import Foundation

/// Everything Nook remembers about one PDF.
public struct BookRecord: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    /// Last known path, for display and as a fallback when the bookmark can't resolve.
    public var path: String
    /// URL bookmark data: survives the file being moved or renamed.
    public var bookmark: Data?
    public var pageIndex: Int
    /// Point in page space at the top-left of the view (PDFDestination).
    public var pointX: Double
    public var pointY: Double
    /// nil = fit to window.
    public var scale: Double?
    public var pageCount: Int
    public var bookmarks: [Int]
    public var secondsRead: Double
    public var pagesTimed: Int
    public var lastOpened: Date

    public init(id: UUID = UUID(), title: String, path: String, bookmark: Data? = nil, pageIndex: Int = 0,
                pageCount: Int, lastOpened: Date = .now) {
        self.id = id
        self.title = title
        self.path = path
        self.bookmark = bookmark
        self.pageIndex = pageIndex
        self.pointX = 0
        self.pointY = 0
        self.pageCount = pageCount
        self.bookmarks = []
        self.secondsRead = 0
        self.pagesTimed = 0
        self.lastOpened = lastOpened
    }

    /// 0…1 through the book, counting the current page as read.
    public var progress: Double { pageCount > 0 ? Double(pageIndex + 1) / Double(pageCount) : 0 }

    public var secondsPerPage: Double? { pagesTimed >= 3 ? secondsRead / Double(pagesTimed) : nil }

    public var timeLeft: TimeInterval? {
        secondsPerPage.map { $0 * Double(max(0, pageCount - pageIndex - 1)) }
    }

    /// Time spent on one page. Skims (< 5 s) and walk-aways (> 10 min) don't count toward pace.
    public mutating func recordPage(seconds: Double) {
        guard (5...600).contains(seconds) else { return }
        secondsRead += seconds
        pagesTimed += 1
    }

    public mutating func toggleBookmark(_ page: Int) {
        if let i = bookmarks.firstIndex(of: page) { bookmarks.remove(at: i) } else { bookmarks.append(page) }
        bookmarks.sort()
    }

    /// The PDF's own title, unless it's empty or a leftover source-file name
    /// ("Book_Final.indd", "Microsoft Word - draft.docx"); then the file name.
    public static func title(metadata: String?, fileName: String) -> String {
        let t = metadata?.trimmingCharacters(in: .whitespaces) ?? ""
        let junk = t.isEmpty || t.hasPrefix("Microsoft Word - ")
            || t.range(of: #"\.(indd|docx?|pdf|qxd|qxp|pages|rtf|txt|pptx?|tex|dvi)$"#,
                       options: [.regularExpression, .caseInsensitive]) != nil
        return junk ? fileName : t
    }
}

public struct BookState: Codable, Equatable, Sendable {
    public var currentID: UUID?
    public var records: [BookRecord] = []
    /// Reader window frame: x, y, width, height.
    public var frame: [Double]?
    public var locked = false
    /// The books a two-finger swipe on the Book tile moves between, in the order you set.
    /// nil in files from before the shelf: it starts as the most recent books.
    public var shelf: [UUID]?

    public static let shelfSize = 6

    public init() {}

    /// The shelf as it stands: only books still in the library, at most six.
    public var shelfIDs: [UUID] {
        let known = Set(records.map(\.id))
        let ids = shelf ?? recent.map(\.id)
        return Array(ids.filter(known.contains).prefix(Self.shelfSize))
    }

    /// A book you open or add goes on the shelf. When it's full, it takes the place of the book
    /// you've gone longest without opening (never the one you're reading).
    public mutating func shelve(_ id: UUID) {
        var ids = shelfIDs
        guard !ids.contains(id) else { return shelf = ids }
        if ids.count < Self.shelfSize {
            ids.append(id)
        } else if let oldest = ids.filter({ $0 != currentID })
                    .min(by: { lastOpened($0) < lastOpened($1) }), let i = ids.firstIndex(of: oldest) {
            ids[i] = id
        }
        shelf = ids
    }

    public mutating func unshelve(_ id: UUID) { shelf = shelfIDs.filter { $0 != id } }

    /// Moves a book to `position` (0-based) on the shelf.
    public mutating func move(_ id: UUID, to position: Int) {
        var ids = shelfIDs
        guard let from = ids.firstIndex(of: id) else { return }
        ids.remove(at: from)
        ids.insert(id, at: min(max(position, 0), ids.count))
        shelf = ids
    }

    /// The book `by` steps along the shelf from the current one, wrapping round. Nil with fewer than two.
    public func stepped(_ by: Int) -> UUID? {
        let ids = shelfIDs
        guard ids.count > 1 else { return nil }
        let i = currentID.flatMap { ids.firstIndex(of: $0) } ?? (by > 0 ? -1 : 0)
        return ids[((i + by) % ids.count + ids.count) % ids.count]
    }

    private func lastOpened(_ id: UUID) -> Date { records.first { $0.id == id }?.lastOpened ?? .distantPast }

    public var current: BookRecord? { records.first { $0.id == currentID } }
    public var recent: [BookRecord] { records.sorted { $0.lastOpened > $1.lastOpened } }

    public mutating func upsert(_ record: BookRecord) {
        if let i = records.firstIndex(where: { $0.id == record.id }) { records[i] = record } else { records.append(record) }
    }
}
