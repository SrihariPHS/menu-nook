import AppKit
import NookCore
#if !PORT
import PDFKit
#endif
import SwiftUI
import UniformTypeIdentifiers

/// Quick Look–style PDF reader that never loses your place (spec §6).
@Observable
final class BookTool: NookTool {
    let id = "book"
    let name = "Book"
    var symbol: String { readerOpen ? "book" : "book.closed" }
    var tint: Color { .mint }

    private(set) var state = BookState()
    /// Mirrors the reader so the tile icon opens and closes with it.
    var readerOpen = false

    // The shelf: a two-finger swipe on the tile moves between up to six books.
    /// How far the fingers are from the book in view, in books, while swiping.
    private(set) var drag: CGFloat = 0
    /// How wide a book is where it is being swiped, and how many this swipe has gone past.
    @ObservationIgnored var tileWidth: CGFloat = 200
    @ObservationIgnored private var passed: CGFloat = 0
    private(set) var dragging = false
    /// Which way the last switch went (+1 on, -1 back): the new book slides in from that side.
    private(set) var direction = 0

    var badge: String? {
        guard let r = state.current, r.pageCount > 0 else { return nil }
        return "\(Int((r.progress * 100).rounded()))%"
    }

    @ObservationIgnored private let store: JSONStore<BookState>
    init(store: JSONStore<BookState> = .appSupport("book")) { self.store = store }
    @ObservationIgnored private var saveWork: DispatchWorkItem?
    @ObservationIgnored private(set) lazy var reader = ReaderController(tool: self)
    /// Folders Nook has already read from in this run, so macOS has settled whether it may.
    @ObservationIgnored private var checkedFolders: Set<String> = []
    @ObservationIgnored private var waiting = false
    @ObservationIgnored private var held: [NookCommand] = []
    @ObservationIgnored private var readIntent: UUID?
    @ObservationIgnored private(set) var pendingShelfReadID: UUID?

    // MARK: Lifecycle

    func start() {
        switch store.load() {
        case .loaded(let saved): state = saved
        case .corrupt(let moved): notice("Nook couldn't read its book file, so it started fresh. The old file is at \(moved.path).")
        case .missing: break
        }
        // Files from before the shelf: fix its order now, so it doesn't shift as books are opened.
        if state.shelf == nil, !state.records.isEmpty { state.shelf = state.shelfIDs }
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
    func resolve(_ record: inout BookRecord, saveChanges: Bool = true) -> URL? {
        if let data = record.bookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale),
               FileManager.default.fileExists(atPath: url.path) {
                if stale || url.path != record.path {
                    record.bookmark = try? url.bookmarkData()
                    record.path = url.path
                    if saveChanges { commit(record) }
                }
                return url
            }
        }
        return FileManager.default.fileExists(atPath: record.path) ? URL(fileURLWithPath: record.path) : nil
    }

    /// Put a PDF in the library without opening it, reusing its record (and place) if Nook has
    /// seen it before. `page` (from 1) moves the saved place to the top of that page.
    @discardableResult
    func add(url: URL, page: Int? = nil) -> BookRecord? {
        let path = url.standardizedFileURL.path
        var record: BookRecord
        if let known = state.records.first(where: { $0.path == path }) {
            record = known
        } else {
            guard let doc = Self.readDocument(at: url) else {
                notice("Couldn't open “\(url.lastPathComponent)”. It may be damaged or not a PDF.")
                return nil
            }
            record = Self.makeRecord(url: url, document: doc)
        }
        if let page {
            record.pageIndex = min(max(page, 1), max(record.pageCount, 1)) - 1
            (record.pointX, record.pointY) = (0, 0) // (0, 0) restores to the top of the page
        }
        record.lastOpened = .now
        state.upsert(record)
        state.shelve(record.id)
        // The first one added is the one Home offers to read.
        if state.current == nil { state.currentID = record.id }
        commit(record)
        if page != nil, record.id == state.currentID, reader.isOpen { reader.go(toPage: record.pageIndex) }
        return record
    }

    /// Open a PDF, reusing its record (and place) if Nook has seen it before.
    func open(url: URL, from origin: NSRect? = nil, animated: Bool = true) {
        let url = url.standardizedFileURL
        let intent = beginRead()
        whenReadable(url.path, whileNeeded: { self.readIntent == intent }) { readable in
            self.cancelPendingRead()
            guard readable else { return }
            guard let doc = Self.readDocument(at: url) else {
                return self.notice("Couldn't open “\(url.lastPathComponent)”. It may be damaged or not a PDF.")
            }
            let record = self.state.records.first { $0.path == url.path } ?? Self.makeRecord(url: url, document: doc)
            self.activate(record, document: doc, origin: origin, animateReader: animated)
        }
    }

    private static func makeRecord(url: URL, document: PDFDocument) -> BookRecord {
        let title = BookRecord.title(metadata: document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String,
                                     fileName: url.deletingPathExtension().lastPathComponent)
        return BookRecord(title: title, path: url.standardizedFileURL.path, bookmark: try? url.bookmarkData(),
                          pageCount: document.pageCount)
    }

    private static func readDocument(at url: URL) -> PDFDocument? {
        guard let doc = PDFDocument(url: url), doc.isLocked || (doc.pageCount > 0 && doc.page(at: 0) != nil) else { return nil }
        return doc
    }

    private func beginRead(shelfID: UUID? = nil) -> UUID {
        let intent = UUID()
        readIntent = intent
        pendingShelfReadID = shelfID
        return intent
    }

    func cancelPendingRead() {
        readIntent = nil
        pendingShelfReadID = nil
    }

    // MARK: File access

    // The first time an app reads from Documents, Desktop, Downloads, iCloud Drive or an external
    // disk, macOS asks the person, and the read waits until they answer. On the main thread that
    // would freeze the menu bar, timers and reader behind the prompt. So the first read from each
    // folder happens on a background thread, and the work that needed it runs once it's back.

    /// Whether reading `path` on the main thread could stall on a macOS privacy prompt.
    func mustWait(for path: String) -> Bool {
        !checkedFolders.contains((path as NSString).deletingLastPathComponent)
    }

    /// Calls `body` on the main thread with whether Nook may read `path`: at once if its folder was
    /// read before, otherwise after a first read on a background thread. A missing file counts as
    /// readable; the caller's own check finds it missing and offers Locate….
    func whenReadable(_ path: String, whileNeeded: @escaping () -> Bool = { true }, _ body: @escaping (Bool) -> Void) {
        let folder = (path as NSString).deletingLastPathComponent
        guard whileNeeded() else { return }
        guard mustWait(for: path) else { return body(true) }
        Task {
            let error = await Self.tryRead(path)
            let denied = error == EPERM || error == EACCES
            if !denied { checkedFolders.insert(folder) }
            guard whileNeeded() else { return }
            if denied {
                // Not remembered: if they turn it on in System Settings, the next try works.
                notice("Nook isn't allowed to read the “\((folder as NSString).lastPathComponent)” folder. "
                       + "Turn it on in System Settings → Privacy & Security → Files & Folders.")
            }
            body(!denied)
        }
    }

    /// Opens the file for reading and reports `errno` (0 when it can be read). Off the main thread on purpose.
    @concurrent nonisolated private static func tryRead(_ path: String) async -> Int32 {
        #if PORT
        return FileManager.default.isReadableFile(atPath: path) ? 0 : FileManager.default.fileExists(atPath: path) ? EACCES : ENOENT
        #else
        let fd = Darwin.open(path, O_RDONLY)
        guard fd >= 0 else { return errno }
        Darwin.close(fd)
        return 0
        #endif
    }

    func remove(_ id: UUID) {
        if pendingShelfReadID == id { cancelPendingRead() }
        if state.currentID == id, reader.isOpen { reader.close(animated: true) }
        let was = state
        state.unshelve(id)
        state.records.removeAll { $0.id == id }
        if state.currentID == id { state.currentID = state.recent.first?.id }
        saveNow()
        guard let record = was.records.first(where: { $0.id == id }) else { return }
        AppModel.shared.notch.removed("Removed") { [weak self] in
            guard let self, !state.records.contains(where: { $0.id == id }) else { return }
            state.records.append(record)
            if was.shelfIDs.contains(id) { state.shelf = was.shelfIDs.filter { one in self.state.records.contains { $0.id == one } } }
            if was.currentID == id { state.currentID = id }
            saveNow()
        }
    }

    // MARK: Shelf

    var shelf: [BookRecord] { state.shelfIDs.compactMap { id in state.records.first { $0.id == id } } }

    var swipesOnTile: Bool { state.shelfIDs.count > 1 }

    func tileSwipe(drag: CGFloat) {
        if !dragging { passed = 0 }
        dragging = true
        // Eased towards the fingers, not set to them: a fast swipe arrives in big jumps, and the
        // spring turns those into one movement whose speed carries on into the release.
        withAnimation(Motion.moves ? .interactiveSpring(duration: 0.12, extraBounce: 0) : nil) {
            self.drag = drag / max(80, tileWidth) + passed
            // With the reader open, the next book has to load first, so a swipe moves one at a time.
            if readerOpen { self.drag = min(1, max(-1, self.drag)); return }
            let by = ShelfStrip.passing(self.drag)
            if by != 0 { step(by); passed += CGFloat(by); self.drag += CGFloat(by) }
        }
    }

    /// A release commits the selection and clears the drag in the same update.
    func tileSwipeEnded(drag: CGFloat, flick: CGFloat) {
        // Having gone past a book, it rests on whichever is nearest; otherwise a short flick is enough.
        let push = passed != 0 ? 0 : abs(drag) > 36 ? drag : abs(flick) > 4 ? flick : 0
        withAnimation(Motion.moves ? .spring(duration: 0.5, bounce: 0) : Motion.notchSection) {
            dragging = false
            self.drag = 0
            passed = 0
            if push != 0 { step(push < 0 ? 1 : -1) }
        }
    }

    /// Moves along the shelf. With the reader open, it switches to that book in place.
    func step(_ by: Int, animated: Bool = true) {
        var from = state
        from.currentID = pendingShelfReadID ?? state.currentID
        guard let id = from.stepped(by) else { return }
        if state.shelf == nil { state.shelf = state.shelfIDs }
        direction = by < 0 ? -1 : 1
        select(id, reading: readerOpen, animated: animated, fromShelf: true)
        Haptic.tick(major: false)
    }

    /// Select by record ID so bookmarks can resolve PDFs that moved since the last read.
    private func select(_ id: UUID, reading: Bool, animated: Bool, animateReader: Bool = false, fromShelf: Bool = false) {
        guard state.records.contains(where: { $0.id == id }) else { return }
        if reading {
            prepareRead(id, animateReader: animateReader, shelfAnimation: animated, fromShelf: fromShelf)
            return
        }
        cancelPendingRead()
        withAnimation(animated ? (fromShelf && Motion.moves ? .spring(duration: 0.5, bounce: 0) : Motion.notchSection) : nil) {
            if !fromShelf { direction = 0 }
            state.currentID = id
        }
        saveNow()
    }

    func read(_ id: UUID) { select(id, reading: true, animated: false, animateReader: true) }

    func openCurrent(from origin: NSRect?, animated: Bool, keyboard: Bool) {
        guard let id = state.currentID else { return }
        prepareRead(id, origin: origin, animateReader: animated, keyboard: keyboard)
    }

    private func prepareRead(
        _ id: UUID, origin: NSRect? = nil, animateReader: Bool, keyboard: Bool = false,
        shelfAnimation: Bool = false, fromShelf: Bool = false
    ) {
        guard let target = state.records.first(where: { $0.id == id }) else { return }
        let intent = beginRead(shelfID: fromShelf ? id : nil)
        let stillNeeded = { self.readIntent == intent }
        whenReadable(target.path, whileNeeded: stillNeeded) { readable in
            guard readable, var record = self.state.records.first(where: { $0.id == id }),
                  !fromShelf || self.state.shelfIDs.contains(id) else { return self.cancelPendingRead() }
            let resolved = self.resolve(&record, saveChanges: false)
            guard let url = resolved ?? self.locate(record) else {
                if stillNeeded() { self.cancelPendingRead() }
                return
            }
            // Locate… runs a modal loop. A newer switch or close may arrive before it returns.
            guard stillNeeded() else { return }
            self.whenReadable(url.path, whileNeeded: stillNeeded) { readable in
                self.cancelPendingRead()
                guard readable, var latest = self.state.records.first(where: { $0.id == id }),
                      !fromShelf || self.state.shelfIDs.contains(id) else { return }
                latest.path = url.standardizedFileURL.path
                latest.bookmark = resolved == nil ? try? url.bookmarkData() : record.bookmark
                guard let doc = self.reader.cachedDocument(for: id, at: url) ?? Self.readDocument(at: url) else {
                    return self.notice("Couldn't open “\(latest.title)”. The file may be damaged.")
                }
                self.activate(latest, document: doc, origin: origin, animateReader: animateReader,
                              keyboard: keyboard, shelfAnimation: shelfAnimation, fromShelf: fromShelf)
            }
        }
    }

    private func activate(
        _ record: BookRecord, document: PDFDocument, origin: NSRect?, animateReader: Bool,
        keyboard: Bool = false, shelfAnimation: Bool = false, fromShelf: Bool = false
    ) {
        if reader.isOpen { reader.capture() }
        var updated = state.records.first { $0.id == record.id } ?? record
        updated.path = record.path
        updated.bookmark = record.bookmark
        updated.lastOpened = .now
        reader.present(document, record: &updated, from: origin, animated: animateReader, keyboard: keyboard)
        withAnimation(shelfAnimation ? Motion.notchSection : nil) {
            if !fromShelf { direction = 0 }
            state.upsert(updated)
            state.shelve(updated.id)
            state.currentID = updated.id
        }
        saveNow()
    }

    func moveOnShelf(_ id: UUID, to position: Int) {
        withAnimation(Motion.layout) { state.move(id, to: position) }
        saveNow()
    }

    func setShelved(_ id: UUID, _ on: Bool) {
        withAnimation(Motion.layout) { on ? state.shelve(id) : state.unshelve(id) }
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

    private func locate(_ record: BookRecord) -> URL? {
        let alert = NSAlert()
        alert.messageText = "Can't find “\(record.title)”"
        alert.informativeText = "It was at \(record.path). Point Nook to it and your place is kept."
        alert.addButton(withTitle: "Locate…")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        return panel.runModal() == .OK ? panel.url : nil
    }

    func notice(_ message: String) {
        (AppModel.shared.tool("timer") as? TimerTool)?.alerts.notice(message)
    }

    // MARK: Tool surface

    func click(from origin: NSRect?) {
        AppModel.shared.notch.putAway()
        guard state.current != nil else { return chooseFile(from: origin) }
        reader.toggle(from: origin, animated: true)
    }

    func acceptsDrop(_ urls: [URL]) -> Bool { urls.contains(where: isPDF) }

    private func isPDF(_ url: URL) -> Bool { url.isFileURL && url.pathExtension.lowercased() == "pdf" }

    /// Every dropped PDF joins the library; the first one opens.
    func drop(_ urls: [URL]) {
        importDroppedPDFs(urls, openingFirst: true)
    }

    func importDroppedPDFs(_ urls: [URL], openingFirst: Bool = false) {
        let pdfs = urls.filter(isPDF)
        // Open the first URL last so a full shelf keeps the PDF the person is about to read.
        let ordered = openingFirst ? Array(pdfs.reversed()) : pdfs
        let intent = openingFirst && !ordered.isEmpty ? beginRead() : nil
        Task {
            for (index, url) in ordered.enumerated() {
                let readable = await withCheckedContinuation { continuation in
                    whenReadable(url.path) { continuation.resume(returning: $0) }
                }
                guard readable else { continue }
                if let intent, readIntent == intent, index == ordered.count - 1 {
                    open(url: url, from: AppModel.shared.status.buttonRect)
                } else { _ = add(url: url) }
            }
            if let intent, readIntent == intent { cancelPendingRead() }
        }
    }

    func menu() -> NSMenu? {
        var items: [NSMenuItem] = state.recent.prefix(8).map { r in
            let item = ClosureMenuItem(r.title, checked: r.id == state.currentID) {
                self.read(r.id)
            }
            item.toolTip = "Page \(r.pageIndex + 1) of \(r.pageCount)"
            return item
        }
        if !items.isEmpty { items.append(.separator()) }
        if swipesOnTile {
            items.append(ClosureMenuItem("Previous Book", symbol: "chevron.left") { self.step(-1) })
            items.append(ClosureMenuItem("Next Book", symbol: "chevron.right") { self.step(1) })
        }
        items.append(ClosureMenuItem("Open PDF…", symbol: "doc.badge.plus") { self.chooseFile() })
        items.append(ClosureMenuItem("Manage Shelf…", symbol: "books.vertical") { AppModel.shared.settings.show(self.id) })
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

    func toggleFromKeyboard() {
        perform(NookCommand(tool: id, action: "toggle", args: ["hotkey"]))
    }

    func perform(_ cmd: NookCommand) {
        // Commands that arrive while a first read waits run afterwards, in order (`add` then `page`).
        if waiting { return held.append(cmd) }
        let action = cmd.action.lowercased()
        // The file this command reads: the one named, or the current book's.
        let file = ["open", "add"].contains(action) ? cmd.args.first
            : ["toggle", "", "show", "page"].contains(action) ? state.current?.path : nil
        if let file, mustWait(for: file) {
            waiting = true
            return whenReadable(file) { readable in
                self.waiting = false
                if readable { self.perform(cmd) }
                let queued = self.held
                self.held = []
                queued.forEach(self.perform) // one that waits again re-queues the rest behind it
            }
        }

        switch action {
        case "toggle":
            let keyboard = cmd.args.first == "hotkey"
            let animated = !keyboard || Pref.bool(Pref.bookAnimateShortcut)
            if state.current == nil { chooseFile() }
            else { reader.toggle(from: AppModel.shared.status.buttonRect, animated: animated, keyboard: keyboard) }
        case "", "show":
            if !reader.isOpen { reader.open(from: AppModel.shared.status.buttonRect, animated: true) }
        case "close": reader.close(animated: true)
        case "next": step(1)
        case "prev", "previous": step(-1)
        case "shelf":
            guard cmd.args.count >= 2, let id = UUID(uuidString: cmd.args[1]) else { break }
            switch cmd.args[0] {
            case "add": setShelved(id, true)
            case "remove": setShelved(id, false)
            case "move": moveOnShelf(id, to: (cmd.args.dropFirst(2).first.flatMap(Int.init) ?? 1) - 1)
            default: break
            }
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
        case "next", "prev", "previous":
            guard saved.shelfIDs.count > 1 else { return .failure("The shelf needs two books to switch between. Add one: nook book add <file.pdf>") }
            return .forward("")
        case "shelf":
            let shelf = saved.shelfIDs.compactMap { id in saved.records.first { $0.id == id } }
            guard let verb = cmd.args.first, verb != "list" else {
                if cmd.json { return .output("[" + shelf.map { Self.json($0, locked: false) }.joined(separator: ",\n") + "]") }
                return .output(shelf.isEmpty ? "The shelf is empty." : shelf.enumerated().map {
                    "\($0.offset + 1). \($0.element.id == saved.currentID ? "▸" : " ") \($0.element.title)"
                }.joined(separator: "\n"))
            }
            let usage = "Usage: nook book shelf [list] | add|remove <title> | move <title> <position 1-6>"
            guard ["add", "remove", "move"].contains(verb), cmd.args.count >= 2 else { return .failure(usage) }
            var words = Array(cmd.args.dropFirst())
            var position: String?
            if verb == "move" {
                guard let last = words.last, let n = Int(last), (1...BookState.shelfSize).contains(n), words.count >= 2 else { return .failure(usage) }
                position = last
                words.removeLast()
            }
            let query = words.joined(separator: " ").lowercased()
            guard let hit = saved.recent.first(where: { $0.title.lowercased().contains(query) || $0.id.uuidString.lowercased().hasPrefix(query) }) else {
                return .failure("No book matches '\(query)'. See: nook book list")
            }
            return .forward("\(verb.capitalized): \(hit.title)", NookCommand(tool: id, action: "shelf", args: [verb, hit.id.uuidString] + (position.map { [$0] } ?? [])))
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
            "nook book next|prev                       switch to the next book on the shelf (or swipe the tile)",
            "nook book shelf [list] [--json]           the up-to-6 books a swipe moves between",
            "nook book shelf add|remove <title>        put a book on the shelf, or take it off",
            "nook book shelf move <title> <1-6>        change its place",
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
