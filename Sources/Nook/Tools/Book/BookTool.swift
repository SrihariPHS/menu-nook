import AppKit
import NookCore
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Quick Look–style PDF reader that never loses your place (spec §6).
@Observable
final class BookTool: NookTool {
    let id = "book"
    let name = "Book"
    var symbol: String { readerOpen ? "book" : "book.closed" }
    var tint: Color { .indigo }

    private(set) var state = BookState()
    /// Mirrors the reader so the tile icon opens and closes with it.
    var readerOpen = false

    var badge: String? {
        guard let r = state.current, r.pageCount > 0 else { return nil }
        return "\(Int((r.progress * 100).rounded()))%"
    }

    @ObservationIgnored private let store = JSONStore<BookState>.appSupport("book")
    @ObservationIgnored private var saveWork: DispatchWorkItem?
    @ObservationIgnored private(set) lazy var reader = ReaderController(tool: self)

    // MARK: Lifecycle

    func start() {
        switch store.load() {
        case .loaded(let saved): state = saved
        case .corrupt(let moved): notice("Nook couldn't read its book file, so it started fresh. The old file is at \(moved.path).")
        case .missing: break
        }
    }

    func willTerminate() {
        reader.capture()
        saveNow()
    }

    // MARK: State

    /// Store a changed record. `soon` debounces disk writes while scrolling.
    func commit(_ record: BookRecord, soon: Bool = false) {
        state.upsert(record)
        soon ? saveSoon() : saveNow()
    }

    func setLocked(_ locked: Bool) {
        state.locked = locked
        saveNow()
    }

    func setFrame(_ frame: NSRect) {
        state.frame = [frame.minX, frame.minY, frame.width, frame.height]
        saveSoon()
    }

    private func saveSoon() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        do { try store.save(state) } catch { notice("Couldn't save your place: \(error.localizedDescription)") }
    }

    /// The file for a record. Bookmarks follow moves and renames; refresh them when stale.
    func resolve(_ record: inout BookRecord) -> URL? {
        if let data = record.bookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale),
               FileManager.default.fileExists(atPath: url.path) {
                if stale || url.path != record.path {
                    record.bookmark = try? url.bookmarkData()
                    record.path = url.path
                    commit(record)
                }
                return url
            }
        }
        return FileManager.default.fileExists(atPath: record.path) ? URL(fileURLWithPath: record.path) : nil
    }

    /// Put a PDF in the library without opening it, reusing its record (and place) if Nook has
    /// seen it before. `page` (from 1) moves the saved place to the top of that page.
    @discardableResult
    func add(url: URL, page: Int? = nil) -> BookRecord {
        let path = url.standardizedFileURL.path
        var record = state.records.first { $0.path == path } ?? {
            let doc = PDFDocument(url: url)
            let title = BookRecord.title(metadata: doc?.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String,
                                         fileName: url.deletingPathExtension().lastPathComponent)
            return BookRecord(title: title, path: path, bookmark: try? url.bookmarkData(), pageCount: doc?.pageCount ?? 0)
        }()
        if let page {
            record.pageIndex = min(max(page, 1), max(record.pageCount, 1)) - 1
            (record.pointX, record.pointY) = (0, 0) // (0, 0) restores to the top of the page
        }
        record.lastOpened = .now
        commit(record)
        if page != nil, record.id == state.currentID, reader.isOpen { reader.go(toPage: record.pageIndex) }
        return record
    }

    /// Open a PDF, reusing its record (and place) if Nook has seen it before.
    func open(url: URL, from origin: NSRect? = nil, animated: Bool = true) {
        state.currentID = add(url: url).id
        saveNow()
        if reader.isOpen { reader.close(animated: false) }
        reader.open(from: origin, animated: animated)
    }

    func remove(_ id: UUID) {
        if state.currentID == id, reader.isOpen { reader.close(animated: true) }
        state.records.removeAll { $0.id == id }
        if state.currentID == id { state.currentID = state.recent.first?.id }
        saveNow()
    }

    // MARK: Pickers

    func chooseFile(from origin: NSRect? = nil) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.message = "Choose a PDF to read in Nook"
        panel.prompt = "Read"
        NSApp.activate()
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            self.open(url: url, from: origin)
        }
    }

    func locate(_ record: BookRecord) {
        let alert = NSAlert()
        alert.messageText = "Can't find “\(record.title)”"
        alert.informativeText = "It was at \(record.path). Point Nook to it and your place is kept."
        alert.addButton(withTitle: "Locate…")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var r = record
        r.path = url.standardizedFileURL.path
        r.bookmark = try? url.bookmarkData()
        commit(r)
        reader.open(from: nil, animated: true)
    }

    func notice(_ message: String) {
        (AppModel.shared.tool("timer") as? TimerTool)?.alerts.notice(message)
    }

    // MARK: Tool surface

    func click(from origin: NSRect?) {
        AppModel.shared.folder.close()
        guard state.current != nil else { return chooseFile(from: origin) }
        reader.toggle(from: origin, animated: true)
    }

    func acceptsDrop(_ urls: [URL]) -> Bool { urls.contains { $0.pathExtension.lowercased() == "pdf" } }

    /// Every dropped PDF joins the library; the first one opens.
    func drop(_ urls: [URL]) {
        let pdfs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
        guard let first = pdfs.first else { return }
        pdfs.dropFirst().reversed().forEach { add(url: $0) }
        AppModel.shared.folder.close()
        open(url: first, from: AppModel.shared.status.buttonRect)
    }

    func menu() -> NSMenu? {
        var items: [NSMenuItem] = state.recent.prefix(8).map { r in
            let item = ClosureMenuItem(r.title, checked: r.id == state.currentID) {
                self.state.currentID = r.id
                self.open(url: URL(fileURLWithPath: r.path))
            }
            item.toolTip = "Page \(r.pageIndex + 1) of \(r.pageCount)"
            return item
        }
        if !items.isEmpty { items.append(.separator()) }
        items.append(ClosureMenuItem("Open PDF…", symbol: "doc.badge.plus") { self.chooseFile() })
        if let current = state.current {
            items.append(ClosureMenuItem("Lock reader open", symbol: "lock", checked: state.locked) {
                self.reader.setLocked(!self.state.locked)
            })
            items.append(ClosureMenuItem("Show in Finder", symbol: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: current.path)])
            })
            items.append(ClosureMenuItem("Remove “\(current.title)” from list", symbol: "minus.circle") { self.remove(current.id) })
        }
        return NSMenu(items: items)
    }

    func settings() -> AnyView { AnyView(BookSettingsPage()) }

    // MARK: Commands

    func perform(_ cmd: NookCommand) {
        switch cmd.action.lowercased() {
        case "toggle":
            // Keyboard-opened UI appears instantly unless the user opts in (Emil: don't animate
            // things you trigger from the keyboard many times a day).
            let animated = cmd.args.first != "hotkey" || Pref.bool(Pref.bookAnimateShortcut)
            if state.current == nil { chooseFile() } else { reader.toggle(from: AppModel.shared.status.buttonRect, animated: animated) }
        case "", "show":
            if !reader.isOpen { reader.open(from: AppModel.shared.status.buttonRect, animated: true) }
        case "close": reader.close(animated: true)
        case "open":
            if let path = cmd.args.first { open(url: URL(fileURLWithPath: path), from: AppModel.shared.status.buttonRect) }
        case "add":
            if let path = cmd.args.first { add(url: URL(fileURLWithPath: path), page: cmd.args.dropFirst().first.flatMap(Int.init)) }
        case "page":
            if let n = cmd.args.first.flatMap(Int.init) {
                if !reader.isOpen { reader.open(from: AppModel.shared.status.buttonRect, animated: false) }
                reader.go(toPage: n - 1)
                reader.capture()
                saveNow() // agents read the state file right after; don't make them wait for the debounce
            }
        default: break
        }
    }

    func cli(_ cmd: NookCommand) -> CLIResult {
        let saved = store.load().value ?? BookState()
        switch cmd.action.lowercased() {
        case "", "status":
            guard let r = saved.current else { return .output(cmd.json ? "null" : "No book yet. Try: nook book open ~/Books/book.pdf") }
            if cmd.json { return .output(Self.json(r, locked: saved.locked)) }
            let left = r.timeLeft.map { " · ~\(Fmt.minutes($0)) left" } ?? ""
            return .output("\(r.title) — page \(r.pageIndex + 1) of \(r.pageCount) (\(Int((r.progress * 100).rounded()))%)\(left)\(saved.locked ? " · locked" : "")")
        case "list":
            if cmd.json { return .output("[" + saved.recent.map { Self.json($0, locked: false) }.joined(separator: ",\n") + "]") }
            return .output(saved.recent.isEmpty ? "No books yet." : saved.recent.map {
                "\($0.id == saved.currentID ? "▸" : " ") \($0.title) — p.\($0.pageIndex + 1)/\($0.pageCount)  \($0.path)"
            }.joined(separator: "\n"))
        case "open", "add":
            let action = cmd.action.lowercased()
            let usage = action == "add" ? "nook book add <file.pdf> [page]" : "nook book open <file.pdf>"
            guard let raw = cmd.args.first else { return .failure("Usage: \(usage)") }
            let url = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath).standardizedFileURL
            guard FileManager.default.fileExists(atPath: url.path) else { return .failure("No file at \(url.path)") }
            guard url.pathExtension.lowercased() == "pdf" else { return .failure("Nook reads PDFs only.") }
            var args = [url.path]
            if action == "add", let page = cmd.args.dropFirst().first {
                guard let n = Int(page), n > 0 else { return .failure("Usage: \(usage)") }
                args.append("\(n)")
            }
            // The app doesn't share this shell's working directory, so send the absolute path.
            return .forward(action == "add" ? "Added \(url.lastPathComponent)" : "Opening \(url.lastPathComponent)",
                            NookCommand(tool: id, action: action, args: args))
        case "page":
            guard let n = cmd.args.first.flatMap(Int.init), n > 0 else { return .failure("Usage: nook book page <number>") }
            return .forward("Going to page \(n)")
        case "toggle", "show", "close": return .forward("")
        default: return .failure("Unknown book command '\(cmd.action)'. Run `nook help`.")
        }
    }

    var cliUsage: [String] {
        [
            "nook book [status] [--json]               current book and page",
            "nook book list [--json]                   recent books",
            "nook book open <file.pdf>                 read a PDF (keeps its place)",
            "nook book add <file.pdf> [page]           add to the library without opening",
            "nook book toggle|show|close               show or hide the reader",
            "nook book page <n>                        jump to a page",
        ]
    }

    private static func json(_ r: BookRecord, locked: Bool) -> String {
        var d: [String: Any] = ["id": r.id.uuidString, "title": r.title, "path": r.path, "page": r.pageIndex + 1,
                                "pageCount": r.pageCount, "progress": (r.progress * 1000).rounded() / 1000,
                                "bookmarks": r.bookmarks.map { $0 + 1 }, "locked": locked,
                                "lastOpened": r.lastOpened.formatted(.iso8601)]
        if let t = r.timeLeft { d["timeLeftSeconds"] = Int(t) }
        let data = try! JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }
}
