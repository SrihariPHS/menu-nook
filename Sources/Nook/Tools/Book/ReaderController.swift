import AppKit
import NookCore
#if !PORT
import PDFKit
#endif
import SwiftUI

@Observable
final class ReaderModel {
    var title = ""
    var page = 0
    var pageCount = 0
    var timeLeft: TimeInterval?
    var bookmarks: [Int] = []
    var hovering = false
    var locked = false
    var expanded = false
    var finding = false
    var findText = ""
    var findMiss = false
    var goingTo = false
    var needsPassword = false
    var documentRevision = 0
    /// Brief "Kept as wisdom" confirmation after ⌘K.
    var kept = false
    var passwordFailed = false

    var bookmarked: Bool { bookmarks.contains(page) }
    var showChrome: Bool { hovering || finding || goingTo || needsPassword }
}

/// Reader window: key-capable without activating Nook, so you keep your place in your own app.
final class ReaderPanel: FloatingPanel {
    var keyHandler: ((NSEvent) -> Bool)?
    var pointerHandler: ((NSEvent) -> Bool)?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        keyHandler?(event) == true || super.performKeyEquivalent(with: event)
    }

    /// Nook is never the active app, so AppKit may skip the key-equivalent pass and SwiftUI may
    /// claim gestures. Everything aimed at this window passes through here, so catch it here too.
    override func sendEvent(_ event: NSEvent) {
        let handled = switch event.type {
        case .keyDown: keyHandler?(event) == true
        case .magnify, .smartMagnify, .scrollWheel: pointerHandler?(event) == true
        default: false
        }
        if !handled { super.sendEvent(event) }
    }
}

/// Tracks the pointer with an always-active tracking area. Nook is never the active app, and
/// SwiftUI's `onHover` only fires in the active app, so hover state comes from here.
final class HoverView: NSView {
    var onHover: ((Bool) -> Void)?
    var onClick: (() -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
    override func mouseDown(with event: NSEvent) { onClick?() }
}

/// Shows, hides and remembers the PDF. Costs nothing while closed: no timers, no monitors.
/// The document stays loaded for two minutes after closing so a quick peek back is instant,
/// then it's released (PDFKit's page cache is ~150 MB for a big window) and reloads on demand.
final class ReaderController: NSObject, NSWindowDelegate {
    private unowned let tool: BookTool
    let model = ReaderModel()
    private(set) var pdfView = PDFView()
    /// What the window shows: the current `pdfView`, which is replaced each time a book is freed.
    let desk = NSView()
    private var panel: ReaderPanel?
    private var backdrop: NSPanel?
    private var loadedID: UUID?
    private var monitor: Any?
    private var transition: ZoomTransition?
    private var pageStart = Date.now
    /// Time already spent on the current page in earlier sessions (closing isn't turning a page).
    private var pageCarry: TimeInterval = 0
    private var captureWork: DispatchWorkItem?
    private var restoringPosition = false
    private var placing = false
    private var defaultsObserver: NSObjectProtocol?
    private var unloadWork: DispatchWorkItem?
    private var pageSwipe: SectionSwipe?
    private var pagingMomentum = false
    private var visibilityRevision = 0
    private(set) var isOpen = false

    static let radius: CGFloat = 18

    init(tool: BookTool) {
        self.tool = tool
        super.init()
        model.locked = tool.state.locked
        setUpPDFView()
    }

    private func setUpPDFView() {
        pdfView.autoScales = true
        pdfView.backgroundColor = .clear
        pdfView.displaysPageBreaks = true
        // A little glass around every page, so it reads as a page in a viewer, not a wall of text.
        pdfView.pageBreakMargins = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        pdfView.wantsLayer = true
        pdfView.layerUsesCoreImageFilters = true
        #if PORT
        pdfView.onPage = { [weak self] in self?.pageChanged() }
        pdfView.onMove = { [weak self] in self?.scrolled() }
        #else
        NotificationCenter.default.addObserver(self, selector: #selector(pageChanged), name: .PDFViewPageChanged, object: pdfView)
        NotificationCenter.default.addObserver(self, selector: #selector(scaleChanged), name: .PDFViewScaleChanged, object: pdfView)
        #endif
        pdfView.frame = desk.bounds
        pdfView.autoresizingMask = [.width, .height]
        desk.addSubview(pdfView)
    }

    /// Frees a closed book. Clearing the document isn't enough: PDFView keeps the last page and
    /// where you've been, and each of those holds the whole file. So the view goes too.
    private func unload() {
        autoreleasepool {
            #if !PORT
            NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: nil)
            NotificationCenter.default.removeObserver(self, name: .PDFViewPageChanged, object: pdfView)
            NotificationCenter.default.removeObserver(self, name: .PDFViewScaleChanged, object: pdfView)
            #endif
            if let panel, let first = panel.firstResponder as? NSView, first.isDescendant(of: pdfView) {
                panel.makeFirstResponder(nil)
            }
            pdfView.document = nil
            pdfView.removeFromSuperview()
            pdfView = PDFView()
            setUpPDFView()
            // Its window, and the picture it closed with, are as big as the screen is sharp.
            transition?.finish()
            transition = nil
            if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
            defaultsObserver = nil
            panel?.orderOut(nil)
            panel?.contentView = nil
            panel = nil
        }
        loadedID = nil
        DispatchQueue.main.async { Memory.giveBack() }
    }

    private var style: ReaderStyle { ReaderStyle.current(Pref.bookStyle) }
    private var record: BookRecord? { loadedID.flatMap { id in tool.state.records.first { $0.id == id } } }

    // MARK: Open and close

    func toggle(from origin: NSRect?, animated: Bool, keyboard: Bool = false) {
        isOpen ? close(animated: animated, keyboard: keyboard) : open(from: origin, animated: animated, keyboard: keyboard)
    }

    func open(from origin: NSRect?, animated: Bool, keyboard: Bool = false) {
        guard !isOpen else { return }
        tool.openCurrent(from: origin, animated: animated, keyboard: keyboard)
    }

    func cachedDocument(for id: UUID, at url: URL) -> PDFDocument? {
        guard loadedID == id, let doc = pdfView.document,
              doc.documentURL?.standardizedFileURL == url.standardizedFileURL else { return nil }
        return doc
    }

    /// The requested file has already been opened successfully. Keep the window and its
    /// geometry fixed when replacing the document in an existing reading session.
    func present(_ doc: PDFDocument, record: inout BookRecord, from origin: NSRect?, animated: Bool, keyboard: Bool) {
        unloadWork?.cancel()
        unloadWork = nil
        if isOpen, let panel {
            guard pdfView.document !== doc || loadedID != record.id else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                updateDocument(doc, record: &record)
                restore(record)
            }
            panel.makeFirstResponder(pdfView)
            // An explicit close and reopen have their own transitions. If a switch comes during
            // the initial open, show the live replacement as the old opening snapshot comes off.
            if let transition, !transition.isDone {
                panel.alphaValue = targetAlpha
                transition.finish()
            }
            return
        }

        visibilityRevision += 1
        let inFlight = transition?.current
        if pdfView.document !== doc || loadedID != record.id { updateDocument(doc, record: &record) }
        transition?.finish()
        AppModel.shared.notch.putAway()
        let panel = self.panel ?? makePanel()
        let frame = targetFrame()
        place(panel, frame)
        isOpen = true
        tool.readerOpen = true
        model.hovering = frame.contains(NSEvent.mouseLocation)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.contentView?.layoutSubtreeIfNeeded()
        restore(record)
        panel.makeKey()
        panel.makeFirstResponder(pdfView)
        pageStart = .now
        installMonitor()
        if style == .focus { showBackdrop(animated: animated) }

        if animated && Motion.moves {
            let start = flightRect(origin: origin, target: frame)
            transition = ZoomTransition(content: snapshotLayer(), from: start, to: frame, start: inFlight?.rect, radius: Self.radius,
                                        startOpacity: inFlight?.opacity ?? (style == .drawer ? 1 : (origin == nil ? 0 : 0.5)),
                                        opening: true, level: .statusBar, keyboard: keyboard) { [weak self] in
                guard let self, isOpen else { return }
                panel.alphaValue = targetAlpha   // instantly, under the card; the card then fades off it
            }
            probeFrames("open", frame: frame)
        } else if animated {
            fadeAlpha(to: targetAlpha, duration: 0.15)
        } else {
            panel.alphaValue = targetAlpha
        }
    }

    func close(animated: Bool, keyboard: Bool = false) {
        tool.cancelPendingRead()
        guard isOpen, let panel else { return }
        capture()
        tool.saveNow()
        cancelCapture()
        visibilityRevision += 1
        let revision = visibilityRevision
        isOpen = false
        tool.readerOpen = false
        model.finding = false
        model.goingTo = false
        pageSwipe = nil
        pagingMomentum = false
        removeMonitor()
        let inFlight = transition?.current
        transition?.finish()
        hideBackdrop(animated: animated)
        let work = DispatchWorkItem { [weak self] in
            guard let self, visibilityRevision == revision else { return }
            self.unload()
        }
        unloadWork = work
        let keep: Double = ReaderMemory.current(Pref.readerMemory) == .keep ? 120 : 1
        DispatchQueue.main.asyncAfter(deadline: .now() + keep, execute: work)

        // Closing mid-open: the window isn't visible yet, so fly back from where the card is.
        if animated && Motion.moves && (panel.alphaValue > 0 || inFlight != nil) {
            let content = snapshotLayer()
            let frame = panel.frame
            let end = flightRect(origin: AppModel.shared.status.buttonRect, target: frame)
            transition = ZoomTransition(content: content, from: end, to: frame, start: inFlight?.rect, radius: Self.radius,
                                        startOpacity: style == .drawer ? 1 : 0, opening: false, level: .statusBar, keyboard: keyboard) {}
            // Hide the reader only once the card has drawn over it, so no frame shows neither.
            ZoomTransition.afterDrawn { [weak self] in
                if self?.visibilityRevision == revision { panel.orderOut(nil) }
            }
            probeFrames("close", frame: frame)
        } else if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                panel.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                MainActor.assumeIsolated { if self?.visibilityRevision == revision { panel.orderOut(nil) } }
            }
        } else {
            panel.orderOut(nil)
        }
    }

    private func makePanel() -> ReaderPanel {
        let p = ReaderPanel(resizable: true)
        p.level = .floating
        p.hasShadow = true
        p.minSize = NSSize(width: 280, height: 260)
        p.delegate = self
        p.onEscape = { [weak self] in self?.escape() }
        p.keyHandler = { [weak self] in self?.key($0) ?? false }
        p.pointerHandler = { [weak self] in self?.pointerZoom($0) ?? false }

        let hover = HoverView()
        hover.onHover = { [weak self] in self?.hoverChanged($0) }
        let host = NSHostingView(rootView: ReaderView(model: model, controller: self))
        #if PORT
        host.autoresizingMask = [.width, .height]
        hover.addSubview(host)
        #else
        host.translatesAutoresizingMaskIntoConstraints = false
        hover.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: hover.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: hover.trailingAnchor),
            host.topAnchor.constraint(equalTo: hover.topAnchor),
            host.bottomAnchor.constraint(equalTo: hover.bottomAnchor),
        ])
        #endif
        p.contentView = hover
        panel = p

        // Settings changes (page look, layout, ghost) apply live. Fires only when a default changes.
        defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil,
                                                                  queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.displayPrefsChanged() }
        }
        return p
    }

    private func updateDocument(_ doc: PDFDocument, record: inout BookRecord) {
        cancelCapture()
        restoringPosition = true
        // PDFKit can emit page and scroll notifications while changing documents. They describe
        // its interim position and must not overwrite the saved place in either book.
        defer { restoringPosition = false }
        #if !PORT
        NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: nil)
        #endif
        loadedID = record.id
        pdfView.document = doc
        pdfView.setCurrentSelection(nil, animate: false)
        pageStart = .now
        pageCarry = 0
        pageSwipe = nil
        pagingMomentum = false
        keptToken += 1
        model.kept = false
        model.finding = false
        model.findText = ""
        model.findMiss = false
        model.goingTo = false
        if !doc.isLocked {
            record.pageCount = doc.pageCount
            let page = min(max(0, record.pageIndex), max(0, doc.pageCount - 1))
            if page != record.pageIndex {
                record.pageIndex = page
                (record.pointX, record.pointY) = (0, 0)
            }
        }
        model.needsPassword = doc.isLocked
        model.passwordFailed = false
        model.title = record.title
        model.documentRevision += 1
        sync(record)
        applyDisplay()
        #if !PORT
        // Watch scrolling within a page too, so the exact spot (not just the page) is kept.
        if let clip = pdfView.documentView?.enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification,
                                                   object: clip)
        }
        #endif
    }

    func unlock(_ password: String) {
        guard let doc = pdfView.document else { return }
        restoringPosition = true
        defer { restoringPosition = false }
        if doc.unlock(withPassword: password) {
            if var r = record {
                updateDocument(doc, record: &r)
                restore(r)
                tool.commit(r)
            }
            panel?.makeFirstResponder(pdfView)
        } else {
            model.passwordFailed = true
        }
    }

    // MARK: Place

    private func restore(_ r: BookRecord) {
        guard let doc = pdfView.document, !doc.isLocked, doc.pageCount > 0,
              let page = doc.page(at: min(max(0, r.pageIndex), doc.pageCount - 1)) else { return }
        restoringPosition = true
        defer { restoringPosition = false }
        if let s = r.scale {
            pdfView.autoScales = false
            pdfView.scaleFactor = s
        } else {
            pdfView.autoScales = true
        }
        pdfView.layoutDocumentView()
        // A book never scrolled has no point yet: start at the top of its page, not the bottom.
        if r.pointX == 0 && r.pointY == 0 {
            pdfView.go(to: page)
        } else {
            pdfView.go(to: PDFDestination(page: page, at: NSPoint(x: r.pointX, y: r.pointY)))
        }
    }

    /// Read the exact position from the view and store it (debounced to disk).
    func capture() {
        guard !restoringPosition, var r = record, let doc = pdfView.document, !doc.isLocked,
              let dest = pdfView.currentDestination, let page = dest.page else { return }
        let index = doc.index(for: page)
        guard index >= 0, index < doc.pageCount, dest.point.x.isFinite, dest.point.y.isFinite else { return }
        if isOpen {
            let spent = pageCarry + Date.now.timeIntervalSince(pageStart)
            pageStart = .now
            if index != r.pageIndex {
                r.recordPage(seconds: spent)
                pageCarry = 0
            } else {
                pageCarry = spent
            }
        }
        r.pageIndex = index
        r.pointX = dest.point.x
        r.pointY = dest.point.y
        r.scale = pdfView.autoScales ? nil : pdfView.scaleFactor
        tool.commit(r, soon: true)
        sync(r)
    }

    private func sync(_ r: BookRecord) {
        model.page = r.pageIndex
        model.pageCount = r.pageCount
        model.bookmarks = r.bookmarks
        model.timeLeft = r.timeLeft
    }

    #if !PORT
    @objc
    #endif
    private func pageChanged() { if isOpen { capture() } }
    #if !PORT
    @objc
    #endif
    private func scaleChanged() { scrolled() }

    /// At most one capture per second while scrolling.
    #if !PORT
    @objc
    #endif
    private func scrolled() {
        guard isOpen, !restoringPosition, captureWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            captureWork = nil
            capture()
        }
        captureWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    private func cancelCapture() {
        captureWork?.cancel()
        captureWork = nil
    }

    // MARK: Actions

    func go(toPage index: Int) {
        guard let doc = pdfView.document, doc.pageCount > 0 else { return }
        if let page = doc.page(at: min(max(0, index), doc.pageCount - 1)) { pdfView.go(to: page) }
        model.goingTo = false
        panel?.makeFirstResponder(pdfView)
    }

    func turnPage(_ direction: Int) {
        guard !model.needsPassword else { return }
        if direction < 0 { pdfView.goToPreviousPage(nil) }
        else { pdfView.goToNextPage(nil) }
    }

    func toggleBookmark() {
        guard var r = record else { return }
        r.toggleBookmark(model.page)
        tool.commit(r)
        withAnimation(Motion.tick) { sync(r) }
    }

    /// ⌘K: the selected text becomes a line of wisdom, credited to this book and page.
    func keepSelection() {
        guard let selection = pdfView.currentSelection, let text = selection.string, !text.isEmpty,
              let wisdom = AppModel.shared.tool("wisdom") as? WisdomTool else { return NSSound.beep() }
        let page = selection.pages.first.flatMap { p in pdfView.document.map { $0.index(for: p) + 1 } }
        wisdom.add(text, source: model.title, page: page)
        Haptic.tick(major: true)
        keptToken += 1
        let token = keptToken
        withAnimation(Motion.pop) { model.kept = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self, keptToken == token else { return }
            withAnimation(Motion.exit) { self.model.kept = false }
        }
    }

    private var keptToken = 0

    func setLocked(_ locked: Bool) {
        tool.setLocked(locked)
        model.locked = locked
        installMonitor()
        fadeAlpha(to: targetAlpha, duration: 0.15)
    }

    func toggleExpanded() {
        guard let panel else { return }
        model.expanded.toggle()
        let frame = targetFrame()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.moves ? 0.32 : 0
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1)
            placing = true
            panel.animator().setFrame(frame, display: true)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.placing = false }
        }
    }

    func find(backwards: Bool = false) {
        guard let doc = pdfView.document, !model.findText.isEmpty else { return }
        var options: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        if backwards { options.insert(.backwards) }
        let hit = doc.findString(model.findText, fromSelection: pdfView.currentSelection, withOptions: options)
            ?? doc.findString(model.findText, fromSelection: nil, withOptions: options) // wrap around
        model.findMiss = hit == nil
        if let hit {
            pdfView.setCurrentSelection(hit, animate: Motion.moves)
            pdfView.go(to: hit)
        }
    }

    func zoom(_ direction: Int) {
        switch direction {
        case 0: pdfView.autoScales = true
        case 1: pdfView.zoomIn(nil)
        default: pdfView.zoomOut(nil)
        }
    }

    /// Pinch goes straight to PDFKit's own scroll view (it zooms around the pointer).
    /// ⌘-scroll zooms too, for mice and in case macOS keeps pinches from an inactive app.
    private func pointerZoom(_ e: NSEvent) -> Bool {
        switch e.type {
        case .magnify, .smartMagnify:
            pageSwipe = nil
            #if PORT
            pdfView.magnify(with: e)
            #else
            guard let scroll = pdfView.documentView?.enclosingScrollView else { return false }
            e.type == .magnify ? scroll.magnify(with: e) : scroll.smartMagnify(with: e)
            #endif
        case .scrollWheel where e.modifierFlags.contains(.command):
            pageSwipe = nil
            #if PORT
            pdfView.zoom(by: exp(e.scrollingDeltaY * 0.004), at: pdfView.convert(e.locationInWindow, from: nil))
            #else
            let step = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY * 0.01 : e.scrollingDeltaY * 0.1
            pdfView.autoScales = false
            pdfView.scaleFactor = min(max(pdfView.scaleFactor * exp(step), pdfView.minScaleFactor), pdfView.maxScaleFactor)
            #endif
        case .scrollWheel: return swipePage(e)
        default: return false
        }
        return true
    }

    private func swipePage(_ e: NSEvent) -> Bool {
        guard e.hasPreciseScrollingDeltas else { return false }
        if !e.momentumPhase.isEmpty {
            defer { if e.momentumPhase == .ended { pagingMomentum = false } }
            return pagingMomentum
        }
        if e.phase == .began {
            pagingMomentum = false
            pageSwipe = SectionSwipe()
        }
        guard var movement = pageSwipe else { return false }
        // Leave horizontal panning to PDFKit whenever the document is wider than the viewport.
        guard isOpen, !model.needsPassword, model.pageCount > 1,
              !model.finding, !model.goingTo, NSEvent.pressedMouseButtons == 0,
              e.modifierFlags.intersection([.shift, .control, .option]).isEmpty,
              pdfView.currentSelection?.string?.isEmpty != false,
              pdfView.bounds.contains(pdfView.convert(e.locationInWindow, from: nil)), fitsAcross else {
            pageSwipe = nil
            return false
        }
        switch e.phase {
        case .began, .changed:
            let dx = e.isDirectionInvertedFromDevice ? e.scrollingDeltaX : -e.scrollingDeltaX
            movement.move(x: dx, y: e.scrollingDeltaY)
            pageSwipe = movement
        case .ended, .cancelled:
            pageSwipe = nil
            pagingMomentum = movement.horizontal
            if e.phase == .ended, movement.step != 0 { turnPage(movement.step) }
        default: return false
        }
        return movement.horizontal
    }

    /// The whole width of the document is in view.
    private var fitsAcross: Bool {
        #if PORT
        pdfView.fitsAcross
        #else
        guard let document = pdfView.documentView, let clip = document.enclosingScrollView?.contentView else { return false }
        return document.frame.width <= clip.bounds.width + 2
        #endif
    }

    private func escape() {
        if model.finding || model.goingTo {
            model.finding = false
            model.goingTo = false
            panel?.makeFirstResponder(pdfView)
        } else {
            close(animated: true) // Esc zooms the reader away, like Quick Look
        }
    }

    private func key(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .option, .shift, .control])
        if [UInt16(123), 124].contains(e.keyCode), !model.finding, !model.goingTo {
            let direction = e.keyCode == 123 ? -1 : 1
            if mods == .option, !model.needsPassword {
                turnPage(direction)
                return true
            }
            if mods == [.command, .option], tool.swipesOnTile {
                tool.step(direction, animated: false)
                return true
            }
        }
        guard mods.contains(.command), let k = e.charactersIgnoringModifiers?.lowercased() else { return false }
        switch (k, mods.subtracting(.command)) {
        case ("f", []): model.finding = true
        case ("f", [.control]): toggleExpanded()
        case ("g", []): find()
        case ("g", [.shift]): find(backwards: true)
        case ("g", [.option]): model.goingTo = true
        case ("d", []): toggleBookmark()
        case ("k", []): keepSelection()
        case ("l", []): setLocked(!model.locked)
        case ("w", []): close(animated: true)
        case ("0", []): zoom(0)
        case ("=", []), ("+", []), ("+", [.shift]): zoom(1)
        case ("-", []): zoom(-1)
        default: return false
        }
        return true
    }

    // MARK: Pointer

    private var targetAlpha: CGFloat {
        model.locked && Pref.bool(Pref.bookGhost) && !model.hovering ? max(0.12, Pref.double(Pref.bookGhostOpacity)) : 1
    }

    private func hoverChanged(_ inside: Bool) {
        withAnimation(.easeOut(duration: 0.15)) { model.hovering = inside }
        if isOpen, transition == nil || transition?.isDone == true { fadeAlpha(to: targetAlpha, duration: inside ? 0.12 : 0.3) }
    }

    private func fadeAlpha(to alpha: CGFloat, duration: Double) {
        guard let panel, panel.alphaValue != alpha else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = alpha
        }
    }

    /// Unlocked, a click anywhere else puts the book away, like Quick Look. Locked, it stays.
    /// The global monitor exists only while the reader is open and unlocked.
    private func installMonitor() {
        removeMonitor()
        guard isOpen, !model.locked else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close(animated: true) }
        }
    }

    private func removeMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    // MARK: Look

    /// Any defaults write lands here; resetting PDFView's filters redraws every page, so only
    /// when a reader setting changed.
    private var lastDisplay: [String] = []
    private func displayPrefsChanged() {
        let now = [Pref.bookLayout, Pref.bookPageLook, Pref.bookGhost, Pref.bookGhostOpacity].map(Pref.string)
        guard now != lastDisplay else { return }
        lastDisplay = now
        applyDisplay()
        if isOpen { fadeAlpha(to: targetAlpha, duration: 0.15) }
    }

    private func applyDisplay() {
        switch PageLayout.current(Pref.bookLayout) {
        case .continuous:
            pdfView.displayMode = .singlePageContinuous
            pdfView.displaysAsBook = false
        case .single:
            pdfView.displayMode = .singlePage
            pdfView.displaysAsBook = false
        case .twoUp:
            pdfView.displayMode = .twoUpContinuous
            pdfView.displaysAsBook = true
        }
        let look = PageLook.current(Pref.bookPageLook)
        pdfView.pageShadowsEnabled = look != .dark
        pdfView.contentFilters = Self.filters(look)
    }

    /// Dark pages: invert, then rotate hue back so photos and colours stay recognisable.
    static func filters(_ look: PageLook) -> [CIFilter] {
        switch look {
        case .original: return []
        case .dark:
            return [CIFilter(name: "CIColorInvert"), CIFilter(name: "CIHueAdjust", parameters: [kCIInputAngleKey: Double.pi])]
                .compactMap { $0 }
        case .sepia: return [CIFilter(name: "CISepiaTone", parameters: [kCIInputIntensityKey: 0.55])].compactMap { $0 }
        }
    }

    // MARK: Frames

    private func targetFrame() -> NSRect {
        let screen = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        if model.expanded { return screen.insetBy(dx: 32, dy: 20) }
        var aspect = 0.75
        if let page = pdfView.currentPage ?? pdfView.document?.page(at: 0) {
            let b = page.bounds(for: .cropBox)
            let rotated = page.rotation % 180 != 0
            if b.width > 0, b.height > 0 { aspect = rotated ? b.height / b.width : b.width / b.height }
        }
        if PageLayout.current(Pref.bookLayout) == .twoUp { aspect *= 2 }
        switch style {
        case .quickLook:
            if let f = tool.state.frame, f.count == 4 {
                let saved = NSRect(x: f[0], y: f[1], width: f[2], height: f[3])
                if NSScreen.screens.contains(where: { $0.visibleFrame.intersection(saved).width > 100 }) { return saved }
            }
            let h = screen.height * 0.8
            let w = min(screen.width * 0.9, h * aspect + 24)
            return NSRect(x: screen.midX - w / 2, y: screen.midY - h / 2, width: w, height: h)
        case .drawer:
            let w = min(max(screen.width * 0.36, 420), screen.width - 40)
            return NSRect(x: screen.maxX - w - 10, y: screen.minY + 10, width: w, height: screen.height - 20)
        case .focus:
            let h = screen.height - 40
            let w = min(screen.width - 80, h * aspect + 24)
            return NSRect(x: screen.midX - w / 2, y: screen.minY + 20, width: w, height: h)
        }
    }

    private func probeFrames(_ label: String, frame: NSRect) {
        FrameProbe.start(label, columns: ["window", "card", "seen", "scale"]) { [weak self] in
            let panel = self?.panel
            let window = panel?.isVisible == true ? Double(panel?.alphaValue ?? 0) : 0
            let card = self?.transition?.current
            let opacity = Double(card?.opacity ?? 0)
            return [window, opacity, 1 - (1 - window) * (1 - opacity), Double((card?.rect.width ?? frame.width) / frame.width)]
        }
    }

    /// Where the flight starts (opening) or ends (closing).
    private func flightRect(origin: NSRect?, target: NSRect) -> NSRect {
        switch style {
        case .drawer: return target.offsetBy(dx: target.width + 30, dy: 0)
        case .quickLook:
            if let origin, origin.width > 0, origin.height > 0,
               NSScreen.screens.contains(where: { $0.frame.intersects(origin) && $0.frame.intersects(target) }) { return origin }
        case .focus: break
        }
        // Not anchored to anything: scale from its own centre, like a modal (Emil).
        return target.insetBy(dx: target.width * 0.055, dy: target.height * 0.055)
    }

    private func place(_ panel: NSPanel, _ frame: NSRect) {
        placing = true
        panel.setFrame(frame, display: false)
        placing = false
    }

    func windowDidMove(_ notification: Notification) { rememberFrame() }
    func windowDidEndLiveResize(_ notification: Notification) { rememberFrame() }

    private func rememberFrame() {
        guard isOpen, !placing, !model.expanded, style == .quickLook, let panel else { return }
        tool.setFrame(panel.frame)
    }

    // MARK: Focus backdrop

    private func showBackdrop(animated: Bool) {
        let screen = (NSScreen.main ?? NSScreen.screens[0]).frame
        let b = backdrop ?? {
            let w = NSPanel(contentRect: screen, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            w.level = .floating
            w.isOpaque = false
            w.hasShadow = false
            w.backgroundColor = NSColor.black.withAlphaComponent(0.45)
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            w.animationBehavior = .none
            let click = HoverView()
            click.onClick = { [weak self] in if self?.model.locked == false { self?.close(animated: true) } }
            w.contentView = click
            backdrop = w
            return w
        }()
        b.setFrame(screen, display: false)
        b.alphaValue = 0
        if let panel { b.order(.below, relativeTo: panel.windowNumber) } else { b.orderFrontRegardless() }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = animated ? 0.25 : 0
            b.animator().alphaValue = 1
        }
    }

    private func hideBackdrop(animated: Bool) {
        guard let b = backdrop, b.isVisible else { return }
        let revision = visibilityRevision
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = animated ? 0.18 : 0
            b.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { if self?.visibilityRevision == revision { b.orderOut(nil) } }
        }
    }

    // MARK: Snapshot for the zoom

    /// PDFKit only reports visible pages once it has drawn; on a first open it hasn't yet, so
    /// take the current page and the next two (off-screen ones are dropped by the caller).
    private func pagesOnScreen() -> [PDFPage] {
        if !pdfView.visiblePages.isEmpty { return pdfView.visiblePages }
        guard let doc = pdfView.document, let current = pdfView.currentPage else { return [] }
        let i = doc.index(for: current)
        return (i..<min(i + 3, doc.pageCount)).compactMap { doc.page(at: $0) }
    }

    /// The visible pages as layers, laid out exactly as the reader shows them. Built from
    /// PDFKit page thumbnails, so it works whatever the view's internal rendering is.
    private func snapshotLayer() -> CALayer {
        let size = pdfView.bounds.size
        let card = CALayer()
        card.frame = CGRect(origin: .zero, size: size)
        card.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.92).cgColor
        let pages = CALayer()
        pages.frame = card.bounds
        #if !PORT
        pages.filters = pdfView.contentFilters
        #endif
        card.addSublayer(pages)
        let scale = panel?.backingScaleFactor ?? 2
        for page in pagesOnScreen() {
            var r = pdfView.convert(page.bounds(for: pdfView.displayBox), from: page)
            if pdfView.isFlipped { r.origin.y = size.height - r.maxY }
            let visible = r.intersection(card.bounds)
            guard visible.width > 1, visible.height > 1 else { continue }
            let rasterScale = min(scale, 3072 / max(r.width, r.height))
            let thumb = page.thumbnail(of: NSSize(width: r.width * rasterScale, height: r.height * rasterScale), for: pdfView.displayBox)
            let l = CALayer()
            l.frame = r
            l.contents = thumb
            l.contentsGravity = .resize
            pages.addSublayer(l)
        }
        return card
    }
}
