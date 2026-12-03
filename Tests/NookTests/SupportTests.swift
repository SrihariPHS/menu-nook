import Foundation
import Testing
@testable import NookCore

struct BookTests {
    func record(page: Int = 9, count: Int = 20) -> BookRecord {
        BookRecord(title: "Dune", path: "/tmp/dune.pdf", pageIndex: page, pageCount: count)
    }

    @Test func titleSkipsJunkMetadata() {
        #expect(BookRecord.title(metadata: "Elon Musk", fileName: "x") == "Elon Musk")
        #expect(BookRecord.title(metadata: "Eric-Jorgenson_The-Almanack.indd", fileName: "Almanack") == "Almanack")
        #expect(BookRecord.title(metadata: "Microsoft Word - notes", fileName: "Notes") == "Notes")
        #expect(BookRecord.title(metadata: "  ", fileName: "Dune") == "Dune")
        #expect(BookRecord.title(metadata: nil, fileName: "Dune") == "Dune")
    }

    @Test func timeLeftNeedsThreeTimedPages() {
        var r = record()
        r.recordPage(seconds: 60)
        r.recordPage(seconds: 60)
        #expect(r.timeLeft == nil)
        r.recordPage(seconds: 60)
        #expect(r.timeLeft == 600) // 10 pages left × 60 s
    }

    @Test func paceIgnoresSkimsAndIdlePages() {
        var r = record()
        r.recordPage(seconds: 2)
        r.recordPage(seconds: 1000)
        #expect(r.pagesTimed == 0)
    }

    @Test func bookmarksToggleAndStaySorted() {
        var r = record()
        r.toggleBookmark(30); r.toggleBookmark(4); r.toggleBookmark(12)
        #expect(r.bookmarks == [4, 12, 30])
        r.toggleBookmark(12)
        #expect(r.bookmarks == [4, 30])
    }

    @Test func stateRecentIsNewestFirst() {
        var a = record(); a.lastOpened = Date(timeIntervalSince1970: 1)
        var b = record(); b.lastOpened = Date(timeIntervalSince1970: 2)
        var s = BookState()
        s.upsert(a); s.upsert(b)
        #expect(s.recent.map(\.id) == [b.id, a.id])
        a.pageIndex = 3
        s.upsert(a)
        #expect(s.records.count == 2)
        #expect(s.records.first { $0.id == a.id }?.pageIndex == 3)
    }
}

struct JSONStoreTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nook-tests-\(UUID().uuidString)")

    @Test func roundTripAndMissing() throws {
        let store = JSONStore<BookState>(url: dir.appendingPathComponent("book.json"))
        guard case .missing = store.load() else { Issue.record("expected missing"); return }
        var s = BookState()
        // Millisecond-exact date: the file keeps milliseconds, not nanoseconds.
        s.upsert(BookRecord(title: "A", path: "/a.pdf", pageIndex: 2, pageCount: 9,
                            lastOpened: Date(timeIntervalSince1970: 1_796_306_400.125)))
        s.locked = true
        try store.save(s)
        guard case .loaded(let back) = store.load() else { Issue.record("expected loaded"); return }
        #expect(back == s)
    }

    @Test func corruptFileIsQuarantined() throws {
        let url = dir.appendingPathComponent("timer.json")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: url)
        let store = JSONStore<[NookTimer]>(url: url)
        guard case .corrupt(let moved) = store.load() else { Issue.record("expected corrupt"); return }
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(FileManager.default.fileExists(atPath: moved.path))
    }
}

struct FormatTests {
    @Test(arguments: zip([45.0, 1500, 5400, 7200, 90, 4500], ["45s", "25m", "1h 30m", "2h", "1m 30s", "1h 15m"]))
    func short(seconds: Double, text: String) { #expect(Fmt.short(seconds) == text) }

    @Test(arguments: zip([725.0, 3723, 59.2, 0], ["12:05", "1:02:03", "1:00", "0:00"]))
    func clock(seconds: Double, text: String) { #expect(Fmt.clock(seconds) == text) }

    @Test(arguments: zip([30.0, 3600, 3900, 600], ["1m", "1h", "1h 5m", "10m"]))
    func minutes(seconds: Double, text: String) { #expect(Fmt.minutes(seconds) == text) }
}

struct CommandTests {
    @Test func parsesArgv() throws {
        let c = try #require(NookCommand(argv: ["timer", "25m", "tea", "--json"]))
        #expect(c == NookCommand(tool: "timer", action: "25m", args: ["tea"], json: true))
        #expect(NookCommand(argv: []) == nil)
        #expect(NookCommand(argv: ["Book"])?.tool == "book")
        #expect(NookCommand(argv: ["book"])?.action == "")
    }

    @Test func urlRoundTripKeepsAwkwardCharacters() throws {
        let c = NookCommand(tool: "timer", action: "3:30pm", args: ["tea time", "a&b=c+d", "née/✓"])
        let back = try #require(NookCommand(url: c.url))
        #expect(back == c)
        #expect(c.url.scheme == "nook")
    }

    @Test func rejectsForeignURLs() {
        #expect(NookCommand(url: URL(string: "https://example.com/timer")!) == nil)
        #expect(NookCommand(url: URL(string: "nook:///nohost")!) == nil)
    }
}
