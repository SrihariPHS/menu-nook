import AppKit
import SwiftUI

/// Borderless, non-activating panel: takes keystrokes (Esc, typing a time) without stealing
/// focus from the app you're working in — the Spotlight trick.
class FloatingPanel: NSPanel {
    var onEscape: (() -> Void)?
    /// ⌘W, when it should differ from Esc (floating windows: Esc belongs to the page).
    var onClose: (() -> Void)?
    /// Keys before anything else sees them (a floating video's space, arrows, M). True: handled.
    var onKey: ((NSEvent) -> Bool)?
    /// ⌘V with no text field focused (Float: a copied link floats at once). True: handled.
    var onPaste: (() -> Bool)?

    init(resizable: Bool = false) {
        var mask: NSWindow.StyleMask = [.borderless, .nonactivatingPanel]
        if resizable { mask.insert(.resizable) }
        super.init(contentRect: .zero, styleMask: mask, backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .statusBar
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Content for a window Nook sizes itself from the content's size (folder, cards). The hosting
    /// view never resizes the window on its own (by default it does, at once and pinned top-left,
    /// fighting Nook's own timing), and the content sits pinned to the window's top in a frame
    /// exactly the window's size. Centred instead, every resize re-centred it: the content jumped
    /// half the change, slid back, and got clipped. Checked by scripts/frame-check.sh.
    func host(_ view: some View) {
        let host = NSHostingView(rootView: view.frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top))
        host.sizingOptions = []
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        contentView = host
    }
    override func cancelOperation(_ sender: Any?) { onEscape?() }

    /// ⌘, opens Settings and ⌘W closes, from any Nook panel (Nook has no app menu to do it).
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        command(event) || super.performKeyEquivalent(with: event)
    }

    /// Nook is never the active app, so AppKit may skip the key-equivalent pass: catch them here too.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKey?(event) == true || command(event) { return }
        super.sendEvent(event)
    }

    private func command(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .option, .shift, .control])
        // Nook has no Edit menu, so cut, copy, paste (dictation apps paste), select all and undo
        // are sent to the focused field here.
        let edit: Selector? = switch (event.charactersIgnoringModifiers?.lowercased(), mods) {
        case ("x", .command): #selector(NSText.cut(_:))
        case ("c", .command): #selector(NSText.copy(_:))
        case ("v", .command): #selector(NSText.paste(_:))
        case ("a", .command): #selector(NSText.selectAll(_:))
        case ("z", .command): Selector(("undo:"))
        case ("z", [.command, .shift]): Selector(("redo:"))
        default: nil
        }
        if (edit == #selector(NSText.paste(_:)) || (mods == .control && event.keyCode == 9)), let onPaste {
            // Keep ordinary paste when the person is editing part of a link.
            let field = firstResponder as? NSTextView
            if (field == nil || field?.string.isEmpty == true || field?.selectedRange().length == field?.string.utf16.count),
               onPaste() { return true }
        }
        if let edit { return NSApp.sendAction(edit, to: nil, from: self) }
        guard mods == .command else { return false }
        switch event.charactersIgnoringModifiers {
        case ",":
            AppModel.shared.folder.close()
            AppModel.shared.settings.show()
        case "w":
            guard let close = onClose ?? onEscape else { return false }
            close()
        default: return false
        }
        return true
    }
}

@Observable
final class FolderModel {
    /// Drives the open/close animation.
    var isOpen = false
    /// Content exists only while open or closing, so nothing (e.g. a countdown) runs when hidden.
    var mounted = false
    /// Tool whose panel shows under the tiles.
    var selected: String?
    /// Bumped to ask the selected tool's panel to focus its text field.
    var focusRequest = 0
    /// Horizontal position of the menu bar icon within the panel (0…1), for origin-aware scaling.
    var anchorX: CGFloat = 0.5
    /// Pages (Settings → General → Pages): the one showing, how many, and how far a two-finger
    /// swipe has dragged it (points, follows the fingers).
    var page = 0
    var pageCount = 1
    var pageDrag: CGFloat = 0
}

/// Opens, positions and closes the folder. The panel is kept (ordered out, content unmounted)
/// rather than rebuilt on every open: same zero idle cost, no rebuild latency.
final class FolderController {
    let model = FolderModel()
    private var panel: FloatingPanel?
    private var monitors: [Any] = []
    /// The pointer has been near the folder since it opened, so moving away may close it.
    private var armed = false
    /// Everywhere the folder has reached since the pointer was last inside it. Away is measured
    /// from this, so the folder shrinking under the pointer (a note deleted or collapsed) isn't
    /// mistaken for the pointer moving away.
    private var reach = NSRect.zero
    /// Nook's own windows made to report pointer moves while the folder is open (put back on close).
    private var movesFrom: [NSWindow] = []
    private var closeWork: DispatchWorkItem?
    /// The latest intent. The deferred open checks it, so a quick open-close can't reopen.
    private var wantsOpen = false
    private var shrinkWork: DispatchWorkItem?
    private var size = CGSize(width: 320, height: 130)
    private static let roomyWidth: CGFloat = 460

    var isOpen: Bool { model.isOpen }

    func toggle() {
        if model.isOpen { return close() }
        // The click that just closed the folder from outside may be this same click on the icon
        // (its top edge at the very top of the screen, or the icon on another display's menu bar
        // falls outside `buttonRect`): don't let it reopen what it closed.
        if let t = closedByClick, Date().timeIntervalSince(t) < 0.3 { return }
        open()
    }

    /// When a click outside last closed the folder.
    private var closedByClick: Date?

    func toggleSelection(_ id: String) {
        let kind = AppModel.shared.tool(id)?.isFolder == true || subfolderOpen ? "subfolder" : "panel"
        probe(model.selected == id ? "\(kind) close" : "\(kind) open")
        // Not animated: the folder takes its new size at once (the tiles are centred, so they don't
        // move) and only the panel animates, in place. Animating the whole layout let the panel
        // drift sideways while the folder widened under it.
        model.selected = model.selected == id ? nil : id
    }

    func open(select: String? = nil, focusInput: Bool = false) {
        closeWork?.cancel()
        closeWork = nil
        wantsOpen = true
        let panel = self.panel ?? makePanel()
        if let select { model.selected = select }
        if focusInput { model.focusRequest += 1 }
        model.mounted = true
        position(panel)
        panel.orderFrontRegardless()
        panel.makeKey()
        installMonitors()
        guard !model.isOpen else { return }
        (AppModel.shared.tool("menubar") as? MenuBarTool)?.folderOpened()
        probe("folder open")
        // Next runloop turn, so the collapsed state has rendered once and the pop animates.
        DispatchQueue.main.async {
            guard self.wantsOpen else { return }
            withAnimation(Motion.pop) { self.model.isOpen = true }
        }
    }

    func releaseForSettings() {
        close()
        panel?.orderOut(nil)
    }

    func close() {
        guard model.mounted else { return }
        wantsOpen = false
        removeMonitors()
        if model.isOpen { probe("folder close") }
        withAnimation(Motion.exit) { model.isOpen = false }
        (AppModel.shared.tool("menubar") as? MenuBarTool)?.folderClosed()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !model.isOpen else { return }
            panel?.orderOut(nil)
            model.mounted = false
            model.selected = nil
        }
        closeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: work)
    }

    /// Frame log for scripts/frame-check.sh: where the window is and how far each part has opened.
    /// For a tile's own motion (Book switching books): log and film the folder for a moment.
    func record(_ label: String) { if model.isOpen { probe(label) } }

    private func probe(_ label: String) {
        let tiles = (0..<AppModel.shared.folderItems.count).map { "t\($0)" }
        FrameProbe.start(label, columns: ["shown", "x", "top", "w", "h", "anchor", "tiletop", "tilex", "folder", "sub", "morph"] + tiles, film: panel) { [weak self] in
            let f = self?.panel?.frame ?? .zero
            let v = FrameProbe.values
            // Where the first tile really is on screen: its click catcher is an NSView SwiftUI moves.
            let catcher = self?.panel?.contentView.flatMap { Self.first(TileCatcher.CatcherView.self, in: $0) }
            let tile = catcher.flatMap { c in c.window.map { $0.convertToScreen(c.convert(c.bounds, to: nil)) } }
            return [self?.panel?.isVisible == true ? 1 : 0, f.minX, f.maxY, f.width, f.height,
                    self?.model.anchorX ?? 0, tile?.maxY ?? -1, tile?.midX ?? -1, v["folder"] ?? -1, v["s0"] ?? -1, v["morph"] ?? -1] + tiles.map { v[$0] ?? -1 }
        }
    }

    private static func first<V: NSView>(_ type: V.Type, in view: NSView) -> V? {
        if let v = view as? V { return v }
        for sub in view.subviews { if let v = first(type, in: sub) { return v } }
        return nil
    }

    private func makePanel() -> FloatingPanel {
        let p = FloatingPanel()
        // Esc closes an open app folder first, then the whole folder.
        p.onEscape = { [weak self] in
            guard let self else { return }
            if subfolderOpen { closeSubfolder() } else { close() }
        }
        p.onPaste = { [weak self] in
            guard ["float", "feeds"].contains(self?.model.selected ?? ""), let link = FloatTool.clipboardLink(),
                  let tool = AppModel.shared.tool("float") as? FloatTool else { return false }
            return tool.open(link, kind: self?.model.selected == "feeds" ? .web : nil)
        }
        let root = FolderView(model: model) { [weak self] size in
            self?.contentSizeChanged(size)
        }
        p.host(root)
        panel = p
        return p
    }

    /// Grow at once; shrink after the collapse animation so nothing is clipped mid-flight.
    /// While open the width only grows: a narrower window lands a frame before SwiftUI re-centres
    /// the content, which flicked the tiles sideways. It narrows again once the folder is closed.
    private func contentSizeChanged(_ new: CGSize) {
        let new = model.isOpen ? CGSize(width: max(new.width, size.width), height: new.height) : new
        shrinkWork?.cancel()
        let apply = { [weak self] in
            guard let self else { return }
            size = new
            if let panel { position(panel) }
        }
        if new.height >= size.height && new.width >= size.width {
            apply()
        } else {
            let work = DispatchWorkItem(block: apply)
            shrinkWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: work)
        }
    }

    private func position(_ panel: NSPanel) {
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let anchor = AppModel.shared.status.buttonRect
            ?? NSRect(x: screen.frame.midX, y: screen.visibleFrame.maxY, width: 0, height: 0)
        let visible = (NSScreen.screens.first { $0.frame.intersects(anchor) } ?? screen).visibleFrame
        // Centred under the icon, kept clear of the screen edge with room for any tool's panel, so
        // opening a wider panel grows the folder evenly instead of pushing it sideways.
        // ponytail: room for panels up to `roomyWidth`; a wider one near the edge still shifts it.
        let room = max(size.width, Self.roomyWidth)
        let center = min(max(anchor.midX, visible.minX + 4 + room / 2), visible.maxX - 4 - room / 2)
        let x = center - size.width / 2
        let top = min(anchor.minY, visible.maxY) + 6 // the panel's padding absorbs the gap
        panel.setFrame(NSRect(x: x, y: top - size.height, width: size.width, height: size.height), display: true)
        reach = reach.isEmpty ? panel.frame : reach.union(panel.frame)
        model.anchorX = size.width > 0 ? (anchor.midX - x) / size.width : 0.5
    }

    // Click elsewhere closes, and so does moving the pointer away (a setting).
    // These monitors exist only while the folder is open.
    private func installMonitors() {
        guard monitors.isEmpty else { return }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated {
                // Nook's own icon reaches this monitor too, before its click toggles: closing here
                // made that click reopen the folder. The icon's click does the closing.
                if AppModel.shared.status.buttonRect?.contains(NSEvent.mouseLocation) == true { return }
                if self?.holdOpen == false, self?.model.isOpen == true {
                    self?.closedByClick = .now
                    self?.close()
                }
            }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] e in
            // Local monitors run on the main thread; the event never leaves it.
            nonisolated(unsafe) let event = e
            let used = MainActor.assumeIsolated { self?.swipe(event) == true }
            return used ? nil : e
        }) { monitors.append(m) }
        guard let limit = FolderAway.current(Pref.folderAway).distance else { return }
        reach = panel?.frame ?? .zero
        // Opened from a shortcut with the pointer elsewhere: wait until it comes near first.
        armed = pointerDistance() <= limit
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerMoved(limit: limit) }
        }) { monitors.append(m) }
        // A global monitor never hears moves over Nook's own windows (Settings, a note, the
        // reader), so with Settings open behind everything the folder never closed. Those
        // windows report moves too while the folder is open, and a local monitor hears them.
        if let m = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.pointerMoved(limit: limit) }
            return e
        }) { monitors.append(m) }
        movesFrom = NSApp.windows.filter { $0.isVisible && !$0.acceptsMouseMovedEvents }
        movesFrom.forEach { $0.acceptsMouseMovedEvents = true }
    }

    private func pointerMoved(limit: CGFloat) {
        if let f = panel?.frame, f.contains(NSEvent.mouseLocation) { reach = f }
        guard pointerDistance() > limit else { return armed = true }
        let typing = (panel?.firstResponder as? NSTextView)?.string.isEmpty == false
        if armed, !typing, !holdOpen, NSEvent.pressedMouseButtons == 0 { close() }
    }

    /// How far the pointer is outside the folder (0 inside).
    private func pointerDistance() -> CGFloat {
        guard let frame = panel?.frame else { return 0 }
        let f = reach.isEmpty ? frame : reach
        let p = NSEvent.mouseLocation
        return hypot(max(f.minX - p.x, 0, p.x - f.maxX), max(f.minY - p.y, 0, p.y - f.maxY))
    }

    // MARK: Two-finger swipe between pages

    private var swiping = false
    private var lastSwipeDelta: CGFloat = 0
    /// A tile that took this swipe (Book), and how far the fingers have gone.
    private var tileSwiper: (any NookTool)?
    private var tileDrag: CGFloat = 0
    /// After a tile's swipe ends, the momentum that follows is swallowed, not paged.
    private var swallowMomentum = false

    /// Follows the fingers 1:1 (with rubber-banding past the first and last page), then springs
    /// to the nearest page; a quick flick turns the page however short it was. Returns true when
    /// it used the event, so vertical scrolls still reach lists inside the panels.
    private func swipe(_ e: NSEvent) -> Bool {
        guard e.window === panel, e.hasPreciseScrollingDeltas else { return false }
        if tileSwipe(e) { return true }
        guard model.pageCount > 1 else { return false }
        if e.momentumPhase != [] { return swiping || abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) }
        // Content follows the fingers whichever way scrolling is set.
        let dx = e.isDirectionInvertedFromDevice ? e.scrollingDeltaX : -e.scrollingDeltaX
        switch e.phase {
        case .began:
            guard abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) else { return false }
            swiping = true
            lastSwipeDelta = 0
        case .changed:
            guard swiping else { return false }
            let atEdge = (model.page == 0 && model.pageDrag + dx > 0) || (model.page == model.pageCount - 1 && model.pageDrag + dx < 0)
            model.pageDrag += atEdge ? dx * 0.3 : dx
            lastSwipeDelta = dx
        case .ended, .cancelled:
            guard swiping else { return false }
            swiping = false
            let flick = abs(lastSwipeDelta) > 5 ? lastSwipeDelta : 0
            let push = abs(model.pageDrag) > 60 ? model.pageDrag : flick
            let target = push < 0 ? model.page + 1 : push > 0 ? model.page - 1 : model.page
            turn(to: target)
        default:
            return swiping
        }
        return true
    }

    /// A sideways swipe that starts on a tile that wants it (Book: switch book) goes to that tile.
    private func tileSwipe(_ e: NSEvent) -> Bool {
        if e.momentumPhase != [] {
            if e.momentumPhase == .ended { defer { swallowMomentum = false }; return swallowMomentum }
            return swallowMomentum
        }
        let dx = e.isDirectionInvertedFromDevice ? e.scrollingDeltaX : -e.scrollingDeltaX
        switch e.phase {
        case .began:
            swallowMomentum = false
            guard !subfolderOpen, abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY),
                  let tool = toolUnderPointer(), tool.swipesOnTile else { return false }
            tileSwiper = tool
            tileDrag = dx
            lastSwipeDelta = dx
            tool.tileSwipe(drag: tileDrag)
        case .changed:
            guard let tool = tileSwiper else { return false }
            tileDrag += dx
            lastSwipeDelta = dx
            tool.tileSwipe(drag: tileDrag)
        case .ended, .cancelled:
            guard let tool = tileSwiper else { return false }
            tileSwiper = nil
            swallowMomentum = true
            tool.tileSwipeEnded(drag: tileDrag, flick: lastSwipeDelta)
        default:
            return tileSwiper != nil
        }
        return true
    }

    /// The tile under the pointer on the page showing.
    private func toolUnderPointer() -> (any NookTool)? {
        let p = NSEvent.mouseLocation
        return AppModel.shared.folderItems.first { $0.swipesOnTile && (tileRect($0.id)?.contains(p) ?? false) }
    }

    func turn(to page: Int) {
        let page = min(max(page, 0), model.pageCount - 1)
        if page != model.page { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        withAnimation(Motion.pop) {
            model.page = page
            model.pageDrag = 0
        }
    }

    /// An app folder (Apps, Menu Bar) is open over the tiles.
    var subfolderOpen: Bool { model.selected.flatMap { AppModel.shared.tool($0) }?.isFolder == true }

    func closeSubfolder() {
        guard subfolderOpen else { return }
        probe("subfolder close")
        model.selected = nil
    }

    /// Where a tile is on screen (for the tour's guide cursor).
    func tileRect(_ id: String) -> NSRect? {
        guard let root = panel?.contentView else { return nil }
        var found: TileCatcher.CatcherView?
        func walk(_ v: NSView) {
            if let c = v as? TileCatcher.CatcherView, c.handlers?.id == id { found = c }
            v.subviews.forEach(walk)
        }
        walk(root)
        return found.flatMap { c in c.window.map { $0.convertToScreen(c.convert(c.bounds, to: nil)) } }
    }

    var frame: NSRect? { panel?.isVisible == true ? panel?.frame : nil }

    /// The tour keeps the folder open while its cursor points things out.
    var holdOpen = false

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        movesFrom.forEach { $0.acceptsMouseMovedEvents = false }
        movesFrom = []
    }
}

// MARK: - Views

struct FolderView: View {
    let model: FolderModel
    var onSize: (CGSize) -> Void

    @AppStorage(Pref.folderLayout) private var layout = FolderLayout.row.rawValue
    @AppStorage(Pref.tileSize) private var tileSizeRaw = TileSize.medium.rawValue
    @AppStorage(Pref.folderPages) private var pagesOn = false
    // Opt-in tiles: reading these re-draws the folder when one is switched on or off.
    @AppStorage(Pref.mirrorShow) private var mirrorShown = false
    @AppStorage(Pref.menuBarTile) private var menuBarShown = true
    @AppStorage(Pref.clipboardShow) private var clipboardShown = true
    @AppStorage(Pref.saverShow) private var saverShown = false
    @AppStorage(Pref.statsShow) private var statsShown = false
    @AppStorage(Pref.floatShow) private var floatShown = true
    @AppStorage(Pref.awakeShow) private var awakeShown = true
    @AppStorage(Pref.feedsShow) private var feedsShown = true
    @AppStorage(Pref.inboxShow) private var inboxShown = true
    @AppStorage(Pref.miniCastShow) private var miniCastShown = false
    /// The app folder whose tiles are on screen (kept while they fly back in), and whether it's open.
    @State private var subID: String?
    @State private var subOpen = false
    @State private var subToken = 0
    /// Height of the tiles (and page dots) above the panel: where a morphing panel's tile is.
    @State private var tilesHeight: CGFloat = 0
    /// The panel morphing out of its tile (kept while it shrinks back), and whether it's out.
    @State private var morphID: String?
    @State private var morphOpen = false
    @State private var morphToken = 0

    /// One page, or (Pages on) your tools first and your apps and menu bar on the next.
    private var pages: [[any NookTool]] {
        _ = (mirrorShown, menuBarShown, clipboardShown, saverShown, statsShown, floatShown, awakeShown, feedsShown, inboxShown, miniCastShown)
        let all = AppModel.shared.folderItems
        guard pagesOn else { return [all] }
        let isApp = { (t: any NookTool) in t is AppTile || t.id == "apps" || t.id == "menubar" }
        let tools = all.filter { !isApp($0) }, apps = all.filter(isApp)
        return [tools, apps].filter { !$0.isEmpty }
    }
    private var side: CGFloat { (TileSize(rawValue: tileSizeRaw) ?? .medium).side }
    private let spacing: CGFloat = 10
    private let pageGap: CGFloat = 40
    /// Every tool's panel is this wide. The folder is at least this wide from the moment it
    /// opens (the space beside the tiles is clear), so opening a panel never widens the window:
    /// a wider window lands a frame before SwiftUI re-centres its content, flicking the tiles.
    static let panelWidth: CGFloat = 372

    var body: some View {
        let pages = pages
        let most = pages.map(\.count).max() ?? 1
        let columns = layout == FolderLayout.grid.rawValue ? min(3, most) : min(8, most)
        let width = CGFloat(columns) * side + CGFloat(columns - 1) * spacing
        let all = pages.flatMap { $0 }
        // The folder of apps you've opened. Its apps take the tiles' place, as tiles themselves.
        // Kept through the whole folder closing (the selection clears once it's gone), so the
        // apps shrink away with it instead of Nook's tiles flashing back in.
        let folderID = model.mounted ? all.first(where: { $0.id == model.selected && $0.isFolder })?.id : nil
        let sub = subID.flatMap { id in all.first { $0.id == id } }
        // No spacing here: each panel brings its own 12 pt gap, so the empty panel layer adds none.
        VStack(spacing: 0) {
            if model.mounted {
                ZStack(alignment: .top) {
                    VStack(spacing: 12) {
                        GlassEffectContainer(spacing: 16) {
                            HStack(alignment: .top, spacing: pageGap) {
                                ForEach(pages.indices, id: \.self) { p in
                                    page(pages[p], columns: columns, enabled: !subOpen)
                                }
                            }
                            .fixedSize()
                            .frame(width: width, alignment: .leading)
                            .offset(x: -CGFloat(model.page) * (width + pageGap) + model.pageDrag)
                            // Neighbouring pages wait just out of sight; the margin leaves room for presses.
                            .mask { Rectangle().padding(-12) }
                        }
                        if pages.count > 1 { dots(pages.count) }
                    }
                    // A folder opening: Nook's tiles step back and fade while its apps come out.
                    .scaleEffect(subOpen && Motion.moves ? 0.9 : 1)
                    .blur(radius: subOpen && Motion.moves ? 6 : 0)
                    .opacity(subOpen ? 0 : 1)
                    // Back at once on close, so the folder's tile is there to take its apps in.
                    .animation(subOpen ? Motion.pop : Motion.exit, value: subOpen)
                    if let sub {
                        // Right under the apps, so a short folder has no gap to cross.
                        VStack(spacing: 14) {
                            subfolder(sub, pages: pages, columns: columns, width: width)
                            folderBar(sub)
                        }
                    }
                }
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { tilesHeight = $0 }
                // Sharing a layer, a panel arriving and one leaving never push each other about.
                ZStack(alignment: .top) {
                if let id = morphID, let tool = all.first(where: { $0.id == id }) {
                    let morph = PanelMorph(progress: 1, tile: tileRect(of: id, in: pages, columns: columns, width: width),
                                           tileRadius: side * 0.3, width: max(width, Self.panelWidth))
                    tool.panel()
                        .frame(width: morph.width)
                        .modifier(MorphDriver(progress: morphOpen || !Motion.moves ? 1 : 0, base: morph))
                        .opacity(morphOpen || Motion.moves ? 1 : 0)
                        .allowsHitTesting(morphOpen)
                        .padding(.top, 12)
                }
                if model.isOpen, let id = model.selected, let tool = all.first(where: { $0.id == id }), tool.hasPanel, !tool.isFolder, !tool.panelMorphs {
                    let from = anchor(of: id, in: pages, columns: columns, width: width)
                    tool.panel()
                        .frame(minWidth: max(width, Self.panelWidth))
                        .nookSurface(radius: 22)
                        .padding(.top, 12)
                        // Grows out of the tile that opened it (Emil: origin-aware).
                        .transition((Motion.moves ? AnyTransition.scale(scale: 0.95, anchor: from).combined(with: .opacity) : .opacity)
                            .animation(Motion.layout))
                }
                }
            }
        }
        .frame(width: max(width, Self.panelWidth), alignment: .top)
        .padding(18)
        .modifier(OpenEffect(progress: model.isOpen ? 1 : 0, from: 0.92, anchor: UnitPoint(x: model.anchorX, y: 0), key: "folder"))
        .fixedSize()
        .onGeometryChange(for: CGSize.self, of: \.size) { onSize($0) }
        .onChange(of: pages.count, initial: true) { _, n in
            model.pageCount = n
            if model.page >= n { model.page = max(0, n - 1) }
        }
        .onChange(of: folderID, initial: true) { _, id in showSubfolder(id) }
        .onChange(of: model.isOpen ? all.first(where: { $0.id == model.selected && $0.hasPanel && $0.panelMorphs })?.id : nil, initial: true) { _, id in
            showMorph(id)
        }
    }

    /// Mounts the folder's tiles collapsed into their folder's tile, then opens them on the next
    /// frame; closing collapses them back and unmounts once they're in. Interruptible: a click
    /// mid-way retargets the same springs, and the token drops a stale unmount.
    private func showSubfolder(_ id: String?) {
        subToken += 1
        let token = subToken
        if let id {
            if subID != id { subOpen = false; subID = id }
            DispatchQueue.main.async {
                guard token == subToken else { return }
                withAnimation(Motion.pop) { subOpen = true }
            }
        } else {
            withAnimation(Motion.exit) { subOpen = false }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                if token == subToken { subID = nil }
            }
        }
    }

    /// Same pattern as `showSubfolder`: mount as the tile, grow on the next frame (so the first
    /// frame drawn is the tile, never the full panel), shrink back, unmount once it's in.
    private func showMorph(_ id: String?) {
        morphToken += 1
        let token = morphToken
        if let id {
            if morphID != id { morphOpen = false; morphID = id }
            DispatchQueue.main.async {
                guard token == morphToken else { return }
                withAnimation(Motion.pop) { morphOpen = true }
            }
        } else {
            withAnimation(Motion.exit) { morphOpen = false }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                if token == morphToken { morphID = nil }
            }
        }
    }

    /// The folder's apps, laid out like Nook's tiles and in their place. Each starts as its little
    /// icon in the folder's tile and springs out to its spot, nearest first; closing, each drops
    /// back into its little icon and fades into it (iOS folders, without the box).
    private func subfolder(_ folder: any NookTool, pages: [[any NookTool]], columns: Int, width: CGFloat) -> some View {
        let items = folder.contents
        let step = side + spacing
        let index = model.page < pages.count ? pages[model.page].firstIndex(where: { $0.id == folder.id }) ?? 0 : 0
        let source = CGPoint(x: CGFloat(index % columns) * step, y: CGFloat(index / columns) * step)
        let previewed = folder.tileIcon == nil ? 0 : items.filter { $0.tileIcon != nil }.count
        let rows = stride(from: 0, to: items.count, by: columns).map { Array($0..<min($0 + columns, items.count)) }
        // No GlassEffectContainer: inside one, glass ignores the fade and stops following the
        // flight near the end, so the apps hung under their folder before vanishing.
        return Grid(horizontalSpacing: spacing, verticalSpacing: spacing) {
                ForEach(rows, id: \.self) { row in
                    GridRow {
                        ForEach(row, id: \.self) { i in
                            let at = CGPoint(x: CGFloat(i % columns) * step, y: CGFloat(i / columns) * step)
                            let home = miniIcon(i, of: previewed)
                            // Scaled about its centre, the app's icon sits above it: allow for that.
                            let lift = home.scale * (iconCenterY(side * 0.46) - side / 2)
                            TileView(item: items[i], index: i,
                                     collapse: CGSize(width: source.x + home.center.x - at.x - side / 2,
                                                      height: source.y + home.center.y - at.y - side / 2 - lift),
                                     side: side, model: model, open: subOpen, key: "s\(i)", enabled: subOpen, from: home.scale, fade: 0.3)
                                .id(items[i].id)
                        }
                    }
                }
        }
        .frame(width: width, alignment: .topLeading)
        // A click between or around the apps goes back, like tapping outside an iOS folder.
        .background {
            Color.clear.contentShape(Rectangle())
                .onTapGesture { AppModel.shared.folder.closeSubfolder() }
                .allowsHitTesting(subOpen)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(folder.name)
    }

    /// Where a tile's icon centre is, down from its top: icon, 5 pt gap, name (11 pt, ~13 tall),
    /// centred together in the tile (see `TileView`).
    private func iconCenterY(_ icon: CGFloat) -> CGFloat { (side - (icon + 5 + 13)) / 2 + icon / 2 }

    /// The little icon an app shows as in its folder's tile (`FolderPreview`): where its centre
    /// is in the tile, and how big it is next to the app's own tile icon. Apps the preview has no
    /// room for (and Add) go into the middle, small.
    private func miniIcon(_ i: Int, of count: Int) -> (center: CGPoint, scale: CGFloat) {
        let w = side * 0.56, app = side * 0.46
        let top = CGPoint(x: (side - w) / 2, y: iconCenterY(w) - w / 2)
        let n = count > 4 ? 3 : 2
        guard i < min(count, n * n) else { return (CGPoint(x: side / 2, y: top.y + w / 2), 0.2) }
        let pad = w * 0.1, gap = w * 0.06, size = (w - pad * 2 - gap * CGFloat(n - 1)) / CGFloat(n)
        let c = CGPoint(x: top.x + pad + CGFloat(i % n) * (size + gap) + size / 2, y: top.y + pad + CGFloat(i / n) * (size + gap) + size / 2)
        return (c, size / app)
    }

    /// Under the open folder: back to Nook's tiles, named for the folder, and its own control.
    private func folderBar(_ folder: any NookTool) -> some View {
        HStack(spacing: 8) {
            FolderPill(title: folder.name, symbol: "chevron.left") { AppModel.shared.folder.closeSubfolder() }
                .help("Back to your tiles (Esc)")
            folder.folderAccessory
        }
        .frame(maxWidth: .infinity)
        .opacity(subOpen ? 1 : 0)
        .blur(radius: subOpen || !Motion.moves ? 0 : 4)
        .offset(y: subOpen || !Motion.moves ? 0 : -6)
        .animation(subOpen ? Motion.pop.delay(0.08) : Motion.exit, value: subOpen)
        .allowsHitTesting(subOpen)
    }

    private func page(_ items: [any NookTool], columns: Int, enabled: Bool) -> some View {
        let rows = stride(from: 0, to: items.count, by: columns).map { Array($0..<min($0 + columns, items.count)) }
        return Grid(horizontalSpacing: spacing, verticalSpacing: spacing) {
            ForEach(rows, id: \.self) { row in
                GridRow {
                    ForEach(row, id: \.self) { i in
                        TileView(item: items[i], index: i, collapse: collapseOffset(i, columns: columns), side: side, model: model, enabled: enabled)
                            .id(items[i].id)
                    }
                }
            }
        }
    }

    /// The tile with this id, in the coordinates of the panel under the tiles (so above it: y < 0).
    private func tileRect(of id: String, in pages: [[any NookTool]], columns: Int, width: CGFloat) -> CGRect {
        guard model.page < pages.count, let i = pages[model.page].firstIndex(where: { $0.id == id }) else { return .zero }
        let step = side + spacing
        let left = (max(width, Self.panelWidth) - width) / 2
        return CGRect(x: left + CGFloat(i % columns) * step, y: CGFloat(i / columns) * step - tilesHeight - 12, width: side, height: side)
    }

    /// The top edge of the panel, under the tile with this id (0…1 across the tiles).
    private func anchor(of id: String, in pages: [[any NookTool]], columns: Int, width: CGFloat) -> UnitPoint {
        guard model.page < pages.count, let i = pages[model.page].firstIndex(where: { $0.id == id }), width > 0 else { return .top }
        let x = CGFloat(i % columns) * (side + spacing) + side / 2
        return UnitPoint(x: x / width, y: 0)
    }

    /// Page dots: the current one stretches into a pill. Click one to go there.
    private func dots(_ count: Int) -> some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(.primary.opacity(i == model.page ? 0.75 : 0.25))
                    .frame(width: i == model.page ? 16 : 6, height: 6)
                    .contentShape(Rectangle().inset(by: -6))
                    .onTapGesture { AppModel.shared.folder.turn(to: i) }
            }
        }
        .animation(Motion.pop, value: model.page)
        .padding(.top, -4)
        .accessibilityElement()
        .accessibilityLabel("Page \(model.page + 1) of \(count)")
        .accessibilityAdjustableAction { dir in
            AppModel.shared.folder.turn(to: model.page + (dir == .increment ? 1 : -1))
        }
    }

    /// Collapsed, every tile sits on the first row's centre: one glass blob that splits apart on open.
    private func collapseOffset(_ i: Int, columns: Int) -> CGSize {
        let col = i % columns, row = i / columns
        let center = CGFloat(columns - 1) / 2
        return CGSize(width: (center - CGFloat(col)) * (side + spacing), height: -CGFloat(row) * (side + spacing) - 10)
    }
}

/// A small capsule under an open app folder: back, or the folder's own control.
struct FolderPill: View {
    let title: String
    let symbol: String
    var on = false
    /// The fill when on: the folder's own colour, so it reads as on with any accent.
    var tint: Color = Accent.current
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            let label = Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .semibold))
                .labelStyle(.titleAndIcon)
                .contentTransition(.interpolate)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            // On: filled, like a switch that's on. Off: the folder's own surface.
            if on {
                label.foregroundStyle(.white).background(tint.gradient, in: .capsule)
            } else {
                label.nookSurface(radius: 14)
            }
        }
        .buttonStyle(PressableStyle(scale: 0.94))
        .animation(Motion.tick, value: on)
    }
}

struct TileView: View {
    let item: any NookTool
    let index: Int
    let collapse: CGSize
    let side: CGFloat
    let model: FolderModel
    /// Open state when it isn't the folder's (an opened app folder's tiles have their own).
    var open: Bool?
    /// Name in the frame log.
    var key: String?
    /// Takes clicks (Nook's tiles don't while an app folder is open over them).
    var enabled = true
    /// Scale it opens from.
    var from: CGFloat = 0.6
    /// See `OpenEffect.fade`.
    var fade: Double = 1
    @State private var pressed = false

    var body: some View {
        let open = self.open ?? model.isOpen
        Group {
          if let face = item.tileFace {
            face
          } else {
            VStack(spacing: 5) {
            if let icon = item.tileIcon {
                icon.frame(width: side * (item.isFolder ? 0.56 : 0.46), height: side * (item.isFolder ? 0.56 : 0.46))
            } else {
                Image(systemName: item.symbol)
                    .font(.system(size: side * 0.32, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
            }
            Text(item.name)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, 4)
            }
          }
        }
        .frame(width: side, height: side)
        // Inside the tile's corner, not hanging past it: interactive glass clips its content to
        // the tile on click and draws its press effect over anything outside, hiding the badge.
        .overlay(alignment: .topTrailing) {
            if let badge = item.badge {
                Text(badge)
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .padding(.horizontal, 5)
                    .frame(minWidth: 16, minHeight: 16)
                    .background(item.tint, in: .capsule)
                    .foregroundStyle(.white)
                    .padding(5)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .nookTile(radius: side * 0.3, tint: item.tint, selected: model.selected == item.id)
        .animation(Motion.layout, value: model.selected == item.id)
        .scaleEffect(pressed && Motion.moves ? 0.94 : 1)
        .animation(Motion.press, value: pressed)
        .overlay { catcher }
        .modifier(OpenEffect(progress: open ? 1 : 0, from: from, offset: collapse, key: key ?? "t\(index)", fade: fade))
        // Staggered by distance from where the tiles burst out, not by index: the nearest first
        // and mirror pairs together, so the group opens as one motion. Capped, so a full folder
        // has landed within a quarter second.
        .animation(open ? Motion.tile.delay(Motion.stagger * min(hypot(collapse.width, collapse.height) / side, 6)) : Motion.exit, value: open)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { item.click(from: nil) }
    }

    private var catcher: some View {
        TileCatcher(
            id: item.id,
            enabled: enabled,
            onPress: { pressed = $0 },
            onClick: item.click,
            menu: item.menu,
            drag: item.makeDrag,
            acceptsDrop: item.acceptsDrop,
            drop: item.drop
        )
    }
}

/// Opening as one animated value (0 closed, 1 open, a little past 1 on a bounce): scales up from
/// `from` and slides in from `offset` while fading in. With Reduce Motion only the fade is left.
/// One value instead of three modifiers so `FrameProbe` can log what is drawn each frame.
/// How far a morphing panel has come out of its tile (0 = the tile, 1 = the panel), and where that
/// tile is, in the panel's own coordinates. Read by panels whose tool sets `panelMorphs`.
struct PanelMorph {
    var progress: Double
    var tile: CGRect
    var tileRadius: CGFloat
    /// The panel's width; its content is centred in it.
    var width: CGFloat

    /// `rect` (the panel's own content) part-way back to the tile. Springs overshoot past 1 a little.
    func rect(for rect: CGRect) -> CGRect {
        let p = progress
        return CGRect(x: tile.minX + (rect.minX - tile.minX) * p, y: tile.minY + (rect.minY - tile.minY) * p,
                      width: tile.width + (rect.width - tile.width) * p, height: tile.height + (rect.height - tile.height) * p)
    }
    func radius(to r: CGFloat) -> CGFloat { max(0, tileRadius + (r - tileRadius) * progress) }
}

extension EnvironmentValues {
    @Entry var panelMorph = PanelMorph(progress: 1, tile: .zero, tileRadius: 0, width: 0)
}

/// Animates `PanelMorph.progress` into the environment, frame by frame (logged as "morph").
struct MorphDriver: ViewModifier, Animatable {
    var progress: Double
    var base: PanelMorph
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }
    func body(content: Content) -> some View {
        if FrameProbe.isRecording { FrameProbe.values["morph"] = progress }
        var morph = base
        morph.progress = progress
        return content.environment(\.panelMorph, morph)
    }
}

struct OpenEffect: ViewModifier, Animatable {
    var progress: Double
    var from: CGFloat
    var offset: CGSize = .zero
    var anchor: UnitPoint = .center
    var key: String
    /// The last part of the way (0…1) over which it fades. 1: fades the whole way.
    var fade: Double = 1

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        if FrameProbe.isRecording { FrameProbe.values[key] = progress }
        let p = Motion.moves ? progress : 1
        return content
            .scaleEffect(from + (1 - from) * p, anchor: anchor)
            .offset(x: offset.width * (1 - p), y: offset.height * (1 - p))
            .opacity(min(max(progress / fade, 0), 1))
    }
}

/// AppKit view over a tile: one place that tells click, drag, right-click and file drop apart.
/// AppKit keeps sending `mouseDragged` to the view that got `mouseDown`, even outside the
/// window, which is what lets a timer drag continue across the whole screen.
struct TileCatcher: NSViewRepresentable {
    var id: String
    var enabled = true
    var onPress: (Bool) -> Void
    var onClick: (NSRect?) -> Void
    var menu: () -> NSMenu?
    var drag: (NSRect) -> (any DragHandler)?
    var acceptsDrop: ([URL]) -> Bool
    var drop: ([URL]) -> Void

    func makeNSView(context: Context) -> CatcherView { CatcherView() }
    func updateNSView(_ view: CatcherView, context: Context) {
        if view.handlers?.id != id {
            view.registerForDraggedTypes(id == "float" ? FloatDrop.types : [.fileURL])
        }
        view.handlers = self
    }

    final class CatcherView: NSView {
        var handlers: TileCatcher?
        private var downAt: NSPoint?
        private var handler: (any DragHandler)?
        private var dragStarted = false

        override init(frame: NSRect) {
            super.init(frame: frame)
            registerForDraggedTypes([.fileURL])
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        private var screenRect: NSRect? { window.map { $0.convertToScreen(convert(bounds, to: nil)) } }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        /// While an app folder is open Nook's tiles under it don't take clicks, and its own don't
        /// while it's closed or closing.
        override func hitTest(_ point: NSPoint) -> NSView? {
            handlers?.enabled == false ? nil : super.hitTest(point)
        }

        override func mouseDown(with event: NSEvent) {
            downAt = NSEvent.mouseLocation
            dragStarted = false
            handlers?.onPress(true)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start = downAt else { return }
            let p = NSEvent.mouseLocation
            if !dragStarted, hypot(p.x - start.x, p.y - start.y) > 4 {
                dragStarted = true
                handlers?.onPress(false)
                if let rect = screenRect { handler = handlers?.drag(rect) }
            }
            handler?.update(to: p)
        }

        override func mouseUp(with event: NSEvent) {
            handlers?.onPress(false)
            if let handler {
                handler.end()
            } else if !dragStarted {
                handlers?.onClick(screenRect)
            }
            handler = nil
            downAt = nil
        }

        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53, let handler { // Esc mid-drag
                handler.cancel()
                self.handler = nil
            } else {
                super.keyDown(with: event)
            }
        }

        override func rightMouseDown(with event: NSEvent) {
            guard let menu = handlers?.menu() else { return }
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }

        private func urls(_ info: NSDraggingInfo) -> [URL] {
            if handlers?.id == "float" { return FloatDrop.links(info.draggingPasteboard) }
            return info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            handlers?.acceptsDrop(urls(sender)) == true ? .copy : []
        }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            let u = urls(sender)
            guard handlers?.acceptsDrop(u) == true else { return false }
            handlers?.drop(u)
            return true
        }
    }
}
