// Books. A document, its pages and the view that shows them, by the names PDFKit gives them, so the reader is the Mac's.
// The host opens the file and draws its pages; where they stand, scrolling, zooming, selecting and finding happen here.

public struct PDFDocumentAttribute: Hashable, Sendable { let s: String; public static let titleAttribute = Self(s: "title"), authorAttribute = Self(s: "author") }
public enum PDFDisplayBox: Sendable { case mediaBox, cropBox }
public enum PDFDisplayMode: Sendable { case singlePage, singlePageContinuous, twoUp, twoUpContinuous }

nonisolated public final class PDFDocument: NSObject, @unchecked Sendable {
    public let documentURL: URL?
    public private(set) var isLocked = false, pageCount = 0
    public private(set) var documentAttributes: [PDFDocumentAttribute: Any]?
    private(set) var pages: [PDFPage] = []
    let id: Int
    public init?(url: URL) {
        guard let v = Self.ask("pdf.open", ["file": url.path]), let id = v.whole("id") else { return nil }
        documentURL = url; self.id = id
        super.init()
        take(v)
    }
    deinit { let id = id; if Thread.isMainThread { MainActor.assumeIsolated { _ = Windows.call("pdf.close", ["id": id]) } } else { DispatchQueue.main.async { MainActor.assumeIsolated { _ = Windows.call("pdf.close", ["id": id]) } } } }
    static func ask(_ n: String, _ v: [String: Any]) -> [String: Any]? {
        nonisolated(unsafe) let v = v
        if Thread.isMainThread { return MainActor.assumeIsolated { Windows.call(n, v) as? [String: Any] } }
        return DispatchQueue.main.sync { nonisolated(unsafe) let r = MainActor.assumeIsolated { Windows.call(n, v) as? [String: Any] }; return r }
    }
    private func take(_ v: [String: Any]) {
        isLocked = v.yes("locked")
        documentAttributes = v.text("title").map { [.titleAttribute: $0] }
        pages = (v["pages"] as? [[NSNumber]] ?? []).enumerated().map { i, s in PDFPage(self, i, CGSize(width: s[0].doubleValue, height: s[1].doubleValue)) }
        pageCount = isLocked ? 0 : pages.count
    }
    public func unlock(withPassword p: String) -> Bool { guard let v = Self.ask("pdf.open", ["file": documentURL?.path ?? "", "id": id, "password": p]), !v.yes("locked") else { return false }; take(v); return true }
    public func page(at i: Int) -> PDFPage? { pages.indices.contains(i) ? pages[i] : nil }
    public func index(for p: PDFPage) -> Int { p.number }
    /// The next place some words are, from a selection on (or from the start), without wrapping round.
    public func findString(_ s: String, fromSelection: PDFSelection?, withOptions o: NSString.CompareOptions) -> PDFSelection? {
        let back = o.contains(.backwards), opts = o.subtracting(.backwards), start = fromSelection.map { back ? ($0.first.page, $0.first.at) : ($0.last.page, $0.last.at) } ?? (back ? (pages.count - 1, Int.max) : (0, 0))
        for i in back ? Array(stride(from: start.0, through: 0, by: -1)) : Array(stride(from: start.0, to: pages.count, by: 1)) {
            let t = NSString(string: pages[i].string ?? ""), here = i == start.0
            let r = back ? NSRange(location: 0, length: here ? min(t.length, start.1) : t.length) : NSRange(location: here ? min(t.length, start.1) : 0, length: t.length - (here ? min(t.length, start.1) : 0))
            let f = t.range(of: s, options: back ? opts.union(.backwards) : opts, range: r)
            if f.length > 0 { return PDFSelection(self, (i, f.location), (i, f.location + f.length)) }
        }
        return nil
    }
}
nonisolated public final class PDFPage: NSObject, @unchecked Sendable {
    public private(set) weak var document: PDFDocument?
    let number: Int, size: CGSize
    private var read: (text: String, boxes: [CGRect])?
    init(_ d: PDFDocument, _ n: Int, _ s: CGSize) { (document, number, size) = (d, n, s) }
    public func bounds(for: PDFDisplayBox) -> CGRect { CGRect(origin: .zero, size: size) }
    public var rotation: Int { 0 }
    /// Its words, and where each UTF-16 unit of them is, from the top left.
    var words: (text: String, boxes: [CGRect]) {
        if let read { return read }
        let v = document.flatMap { PDFDocument.ask("pdf.text", ["id": $0.id, "page": number]) } ?? [:]
        let b = v["boxes"] as? [NSNumber] ?? []
        read = (v.text("text") ?? "", stride(from: 0, to: b.count - 3, by: 4).map { CGRect(x: b[$0].doubleValue, y: b[$0 + 1].doubleValue, width: b[$0 + 2].doubleValue, height: b[$0 + 3].doubleValue) })
        return read!
    }
    public var string: String? { words.text }
    @MainActor public func thumbnail(of s: NSSize, for: PDFDisplayBox) -> NSImage { NSImage(picture: PageShelf.now(self, Int(s.width)), size: s) }
}
nonisolated public struct PDFDestination { public let page: PDFPage?, point: NSPoint; public init(page: PDFPage, at p: NSPoint) { (self.page, point) = (page, p) } }
nonisolated public final class PDFSelection: NSObject {
    let document: PDFDocument, first: (page: Int, at: Int), last: (page: Int, at: Int)
    init(_ d: PDFDocument, _ a: (Int, Int), _ b: (Int, Int)) { document = d; if a < b { (first, last) = (a, b) } else { (first, last) = (b, a) } }
    func range(_ p: Int) -> Range<Int>? { guard p >= first.page, p <= last.page else { return nil }; let n = document.pages[p].words.boxes.count, a = p == first.page ? min(n, first.at) : 0, b = p == last.page ? min(n, last.at) : n; return a < b ? a..<b : nil }
    public var pages: [PDFPage] { (first.page...last.page).map { document.pages[$0] } }
    public var string: String? { (first.page...last.page).compactMap { p in range(p).map { NSString(string: document.pages[p].words.text).substring(with: NSRange($0)) } }.joined(separator: "\n") }
    /// One box for each line of it on a page.
    func lines(_ p: Int) -> [CGRect] {
        guard let r = range(p) else { return [] }
        var out: [CGRect] = []
        for b in document.pages[p].words.boxes[r] where b.width > 0 {
            if let l = out.last, abs(l.midY - b.midY) < max(l.height, b.height) * 0.6, b.minX > l.minX - 1 { out[out.count - 1] = l.union(b) } else { out.append(b) }
        }
        return out
    }
}
/// How the pages are coloured, by the names Core Image gives it.
public let kCIInputAngleKey = "angle", kCIInputIntensityKey = "intensity"
public final class CIFilter: NSObject { public let name: String; public init?(name: String, parameters: [String: Any]? = nil) { self.name = name } }

/// Pages already drawn, the last few of them.
enum PageShelf {
    private struct Key: Hashable { let doc: Int, page: Int, wide: Int, look: String }
    private static var made: [(Key, Picture)] = [], asked: Set<Key> = []
    static func get(_ p: PDFPage, _ wide: Int, look: String = "", _ then: @escaping () -> Void) -> Picture? {
        guard let d = p.document else { return nil }
        let k = Key(doc: d.id, page: p.number, wide: wide, look: look)
        if let i = made.firstIndex(where: { $0.0 == k }) { let x = made.remove(at: i); made.append(x); return x.1 }
        if asked.insert(k).inserted {
            Windows.ask("pdf.draw", ["id": d.id, "page": p.number, "wide": wide, "look": look]) { v in
                asked.remove(k)
                guard let v = v as? [String: Any], let h = v.whole("picture"), let i = _Platform.taken(h) else { return }
                made.append((k, i)); if made.count > 8 { made.removeFirst() }
                then()
            }
        }
        // The same page at another size will do until then.
        return made.last { $0.0.doc == k.doc && $0.0.page == k.page && $0.0.look == look }?.1
    }
    static func now(_ p: PDFPage, _ wide: Int) -> Picture? { get(p, wide) {} }
    static func clear(_ doc: Int) { made.removeAll { $0.0.doc == doc } }
}

public final class PDFView: NSView {
    public var document: PDFDocument? { didSet { if let o = oldValue, o !== document { PageShelf.clear(o.id) }; selection = nil; (at, across) = (Moving(0), 0); shown = -1; lay() } }
    public var autoScales = true { didSet { if autoScales != oldValue { hold { lay() }; scaled() } } }
    public var scaleFactor: CGFloat { get { autoScales ? fitting : scale } set { let v = min(maxScaleFactor, max(minScaleFactor, newValue)); guard v != scale || autoScales else { return }; hold { scale = v; autoScales = false; lay() }; scaled() } }
    public var minScaleFactor: CGFloat { max(0.1, fitting * 0.3) }
    public var maxScaleFactor: CGFloat { 8 }
    public var displayMode = PDFDisplayMode.singlePageContinuous { didSet { if displayMode != oldValue { hold { lay() } } } }
    public var displaysAsBook = false, displaysPageBreaks = true, pageBreakMargins = NSEdgeInsets(), backgroundColor: NSColor = .clear, displayBox = PDFDisplayBox.cropBox, pageShadowsEnabled = true
    public var contentFilters: [CIFilter] = [] { didSet { needsDisplay = true } }
    /// The page, the place on it or its size is different.
    public var onMove: (() -> Void)?, onPage: (() -> Void)?
    public var currentSelection: PDFSelection? { selection }
    public var documentView: NSView? { nil }
    /// Everything fits across, so two fingers sideways can turn the page.
    public var fitsAcross: Bool { wide <= bounds.width + 2 }

    private var scale: CGFloat = 1, boxes: [CGRect] = [], tall: CGFloat = 0, wide: CGFloat = 0, at = Moving(CGFloat(0)), across: CGFloat = 0, shown = -1, single = 0
    private var selection: PDFSelection?, from: (page: Int, at: Int)?
    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }
    private var twoUp: Bool { displayMode == .twoUp || displayMode == .twoUpContinuous }
    private var fitting: CGFloat {
        guard let d = document, let w = d.pages.map(\.size.width).max(), w > 0, bounds.width > 0 else { return 1 }
        let m = pageBreakMargins, room = bounds.width - (m.left + m.right) * (twoUp ? 2 : 1), k = room / (w * (twoUp ? 2 : 1))
        if displayMode == .singlePage, let h = d.page(at: single)?.size.height, h > 0 { return max(0.05, min(k, (bounds.height - m.top - m.bottom) / h)) }
        return max(0.05, k)
    }
    /// Where every page is, from the top left of the first.
    private func lay() {
        boxes = []; tall = 0; wide = 0
        guard let d = document, !d.pages.isEmpty else { needsDisplay = true; return }
        let k = scaleFactor, m = pageBreakMargins, sizes = d.pages.map { CGSize(width: $0.size.width * k, height: $0.size.height * k) }
        wide = max(bounds.width, (sizes.map(\.width).max()! + m.left + m.right) * (twoUp ? 2 : 1))
        if displayMode == .singlePage {
            boxes = sizes.map { CGRect(x: (wide - $0.width) / 2, y: max(m.top, (bounds.height - $0.height) / 2), width: $0.width, height: $0.height) }
            tall = max(bounds.height, sizes[min(single, sizes.count - 1)].height + m.top + m.bottom)
        } else {
            var y: CGFloat = 0, i = 0
            while i < sizes.count {
                // As a book, the first page stands alone on the right.
                let pair = twoUp && !(displaysAsBook && i == 0) && i + 1 < sizes.count, h = max(sizes[i].height, pair ? sizes[i + 1].height : 0)
                y += m.top
                if twoUp {
                    let left = pair || !displaysAsBook
                    boxes.append(CGRect(x: left ? wide / 2 - sizes[i].width - m.left / 2 : wide / 2 + m.right / 2, y: y, width: sizes[i].width, height: sizes[i].height))
                    if pair { boxes.append(CGRect(x: wide / 2 + m.right / 2, y: y, width: sizes[i + 1].width, height: sizes[i + 1].height)) }
                } else { boxes.append(CGRect(x: (wide - sizes[i].width) / 2, y: y, width: sizes[i].width, height: sizes[i].height)) }
                y += h + m.bottom; i += pair ? 2 : 1
            }
            tall = y
        }
        put(at.target)
    }
    private func limit(_ y: CGFloat) -> CGFloat { min(max(0, y), max(0, tall - bounds.height)) }
    private func put(_ y: CGFloat, _ a: Animation? = nil) {
        across = min(max(0, across), max(0, wide - bounds.width))
        let t = limit(y)
        if a == nil { at.jump(t) } else { at.go(t, a, _Platform.clock()) }
        let p = currentPage?.number ?? -1
        if p != shown { shown = p; onPage?() } else { onMove?() }
        needsDisplay = true
    }
    /// Changes how pages are laid out without losing the place.
    private func hold(_ f: () -> Void) { guard !holding else { return f() }; holding = true; let was = currentDestination; f(); if let was { go(to: was) }; holding = false }
    private var holding = false
    private func scaled() { onMove?() }
    public override func setFrameSize(_ s: NSSize) { let was = holding ? nil : currentDestination; super.setFrameSize(s); lay(); if let was { go(to: was) } }

    public var currentPage: PDFPage? {
        if displayMode == .singlePage { return document?.page(at: single) }
        let y = at.target + min(bounds.height * 0.35, 200)
        return boxes.firstIndex { y < $0.maxY + pageBreakMargins.bottom }.flatMap { document?.page(at: $0) } ?? document?.pages.last
    }
    public var visiblePages: [PDFPage] {
        guard let d = document else { return [] }
        if displayMode == .singlePage { return d.page(at: single).map { [$0] } ?? [] }
        let seen = CGRect(x: across, y: at.target, width: bounds.width, height: bounds.height)
        return boxes.indices.filter { boxes[$0].intersects(seen) }.compactMap(d.page)
    }
    /// The top left of what is in view, as a place on its page (from the bottom left of it, in points).
    public var currentDestination: PDFDestination? {
        guard let p = currentPage, boxes.indices.contains(p.number) else { return nil }
        let b = boxes[p.number], k = scaleFactor
        return PDFDestination(page: p, at: NSPoint(x: (across - b.minX) / k, y: p.size.height - (at.target - b.minY) / k))
    }
    public func layoutDocumentView() { lay() }
    public func go(to p: PDFPage) { go(to: PDFDestination(page: p, at: NSPoint(x: 0, y: p.size.height + pageBreakMargins.top / scaleFactor))) }
    public func go(to d: PDFDestination) {
        guard let p = d.page, boxes.indices.contains(p.number) else { return }
        if displayMode == .singlePage, single != p.number { single = p.number; lay(); put(0); return }
        let b = boxes[p.number], k = scaleFactor
        across = max(0, b.minX + d.point.x * k)
        put(b.minY + (p.size.height - d.point.y) * k)
    }
    public func go(to s: PDFSelection) {
        guard let l = s.lines(s.first.page).first, boxes.indices.contains(s.first.page) else { return }
        if displayMode == .singlePage, single != s.first.page { single = s.first.page; lay() }
        let r = l.applying(.init(scaleX: scaleFactor, y: scaleFactor)).offsetBy(dx: boxes[s.first.page].minX, dy: boxes[s.first.page].minY)
        if r.minY < at.target + 40 || r.maxY > at.target + bounds.height - 60 { put(r.midY - bounds.height * 0.4, .spring(duration: 0.3, bounce: 0)) }
    }
    public func goToNextPage(_ s: Any?) { turn(1) }
    public func goToPreviousPage(_ s: Any?) { turn(-1) }
    private func turn(_ d: Int) { guard let p = currentPage, let n = document?.page(at: p.number + d) else { return }; go(to: n) }
    public func zoomIn(_ s: Any?) { scaleFactor *= 1.25 }
    public func zoomOut(_ s: Any?) { scaleFactor /= 1.25 }
    public func setCurrentSelection(_ s: PDFSelection?, animate: Bool) { selection = s; needsDisplay = true }
    public func convert(_ r: NSRect, from p: PDFPage) -> NSRect { guard boxes.indices.contains(p.number) else { return .zero }; let b = boxes[p.number], k = scaleFactor; return CGRect(x: b.minX - across + r.minX * k, y: b.minY - at.target + (p.size.height - r.maxY) * k, width: r.width * k, height: r.height * k) }

    public override func portDraw(_ pen: Pen) {
        guard let d = document else { return }
        let y = at.value(pen.now), k = scaleFactor, pixels = window?.backingScaleFactor ?? 1, look = contentFilters.first?.name ?? ""
        if at.isMoving { pen.moving = true }
        pen.save(); defer { pen.restore() }
        pen.clip(Path(CGRect(origin: .zero, size: bounds.size)))
        pen.move(.init(x: -across, y: -y))
        for (i, b) in boxes.enumerated() where displayMode == .singlePage ? i == single : b.maxY > y && b.minY < y + bounds.height {
            if pageShadowsEnabled { pen.shadow(Path(b), .init(0, 0, 0, 0.28), radius: 4, offset: .init(width: 0, height: 1)) }
            let paper = look == "CIColorInvert" ? RGBA(0, 0, 0) : look == "CISepiaTone" ? RGBA(1, 0.965, 0.87) : RGBA(1, 1, 1)
            pen.fill(Path(b), Paint(paper), in: b, eo: false)
            if let p = PageShelf.get(d.pages[i], min(4096, Int((b.width * pixels).rounded())), look: look, { [weak self] in self?.needsDisplay = true }) { pen.image(p, b, tint: nil, smooth: true) }
            for l in selection?.lines(i) ?? [] { let r = l.applying(.init(scaleX: k, y: k)).offsetBy(dx: b.minX, dy: b.minY).insetBy(dx: 0, dy: -1); pen.fill(Path(r), Paint(_Platform.accent.faded(0.35)), in: r, eo: false) }
        }
    }

    // Pointer and keys
    private func place(_ e: NSEvent) -> (page: Int, at: Int, on: Bool)? {
        let q = convert(e.locationInWindow, from: nil), p = CGPoint(x: q.x + across, y: q.y + at.target)
        let list = displayMode == .singlePage ? [single] : Array(boxes.indices)
        guard let i = list.first(where: { boxes[$0].contains(p) }) ?? list.min(by: { gap(boxes[$0], p) < gap(boxes[$1], p) }), let d = document else { return nil }
        let k = scaleFactor, at = CGPoint(x: (p.x - boxes[i].minX) / k, y: (p.y - boxes[i].minY) / k), w = d.pages[i].words.boxes
        var best = 0, off = CGFloat.infinity, on = false
        for (n, b) in w.enumerated() where b.width > 0 { let g = gap(b, at) + (at.y < b.minY || at.y > b.maxY ? 4 : 0) * abs(b.midY - at.y); if g < off { off = g; best = at.x > b.midX ? n + 1 : n; on = b.insetBy(dx: -3, dy: -3).contains(at) } }
        return (i, best, on)
    }
    private func gap(_ r: CGRect, _ p: CGPoint) -> CGFloat { hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY)) }
    public override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        guard let p = place(e), let d = document else { return }
        from = (p.page, p.at); selection = nil
        if e.clickCount >= 2 {
            let u = Array(d.pages[p.page].words.text.utf16), ends = e.clickCount == 2 ? CharacterSet.alphanumerics.inverted : CharacterSet.newlines
            func edge(_ i: Int) -> Bool { Unicode.Scalar(u[i]).map(ends.contains) ?? false }
            var a = min(p.at, u.count), b = a
            while a > 0, !edge(a - 1) { a -= 1 }; while b < u.count, !edge(b) { b += 1 }
            if a < b { selection = PDFSelection(d, (p.page, a), (p.page, b)) }
        }
        needsDisplay = true
    }
    public override func mouseDragged(with e: NSEvent) {
        guard let a = from, let b = place(e), let d = document else { return }
        selection = (a.page, a.at) == (b.page, b.at) ? nil : PDFSelection(d, a, (b.page, b.at))
        let q = convert(e.locationInWindow, from: nil)
        if q.y < 12 { put(at.target - 24) } else if q.y > bounds.height - 12 { put(at.target + 24) }
        needsDisplay = true
    }
    public override func mouseUp(with e: NSEvent) { from = nil }
    public override func mouseMoved(with e: NSEvent) { _Platform.cursor(place(e)?.on == true ? .horizontalText : nil) }
    public override func rightMouseDown(with e: NSEvent) {
        guard let s = selection?.string, !s.isEmpty else { return }
        let m = NSMenu(); m.addItem(NSMenuItem("Copy") { Self.copy(s) }); m.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
    private static func copy(_ s: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string) }
    public override func scrollWheel(with e: NSEvent) {
        across -= e.scrollingDeltaX
        if displayMode == .singlePage, tall <= bounds.height + 1, !e.hasPreciseScrollingDeltas { if e.scrollingDeltaY != 0 { turn(e.scrollingDeltaY < 0 ? 1 : -1) }; return }
        put(at.target - e.scrollingDeltaY, e.hasPreciseScrollingDeltas ? nil : .spring(duration: 0.22, bounce: 0))
    }
    public override func magnify(with e: NSEvent) { zoom(by: 1 + e.magnification, at: convert(e.locationInWindow, from: nil)) }
    /// Around the pointer, so what is under it stays there.
    public func zoom(by f: CGFloat, at p: NSPoint) {
        let k = scaleFactor, x = across + p.x, y = at.target + p.y
        holding = true; scale = min(maxScaleFactor, max(minScaleFactor, k * f)); autoScales = false; lay(); holding = false
        let g = scale / k
        across = x * g - p.x; put(y * g - p.y); scaled()
    }
    public override func keyDown(with e: NSEvent) {
        let page = bounds.height * 0.9, a = Animation.spring(duration: 0.28, bounce: 0)
        switch e.keyCode {
        case 125: put(at.target + 60, a)
        case 126: put(at.target - 60, a)
        case 123: turn(-1)
        case 124: turn(1)
        case 121, 49: if displayMode == .singlePage { turn(e.modifierFlags.contains(.shift) ? -1 : 1) } else { put(at.target + (e.modifierFlags.contains(.shift) ? -page : page), a) }
        case 116: put(at.target - page, a)
        case 115: put(0, a)
        case 119: put(tall, a)
        default:
            if e.modifierFlags.contains(.command), let s = selection?.string, e.charactersIgnoringModifiers?.lowercased() == "c" { Self.copy(s) } else if e.modifierFlags.contains(.command), e.charactersIgnoringModifiers?.lowercased() == "a", let d = document, let n = currentPage?.number { selection = PDFSelection(d, (n, 0), (n, d.pages[n].words.boxes.count)); needsDisplay = true } else { super.keyDown(with: e) }
        }
    }
}
