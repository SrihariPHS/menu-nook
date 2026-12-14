import AppKit
import NookCore
import SwiftUI

/// Borderless, non-activating panel: takes keystrokes (Esc, typing a time) without stealing
/// focus from the app you're working in — the Spotlight trick.
class FloatingPanel: NSPanel {
    var onEscape: (() -> Void)?
    /// ⌘W, when it should differ from Esc (floating windows: Esc belongs to the page).
    var onClose: (() -> Void)?
    /// Keys before anything else sees them (a floating video's space, arrows, M). True: handled.
    var onKey: ((NSEvent) -> Bool)?
    var onModifiersChanged: ((NSEvent.ModifierFlags) -> Void)?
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
        if event.type == .flagsChanged { onModifiersChanged?(event.modifierFlags) }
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
    // A shortcut already expands the tool from its tile. Avoid scaling a focused
    // text view twice when the tray and its panel arrive in the same frame.
    var opensWithPanel = false
    /// Tool whose panel shows under the tiles.
    var selected: String?
    /// Bumped to ask the selected tool's panel to focus its text field.
    var focusRequest = 0
    /// Horizontal position of the menu bar icon within the panel (0…1), for origin-aware scaling.
    var anchorX: CGFloat = 0.5
    var fromNotch = false
    var notchNeck: CGFloat = 0
    var cameraHeight: CGFloat = 0
    /// Pages (Settings → General → Pages): the one showing, how many, and how far a two-finger
    /// swipe has dragged it (points, follows the fingers).
    var page = 0
    var pageCount = 1
    var pageDrag: CGFloat = 0
    var focusedTile: String?
    @ObservationIgnored var keyboardItems: [any NookTool] = []
    @ObservationIgnored var columns = 1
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
    private var notchScreen: NSScreen?
    private var notchConnection: NSRect?
    private var notchPage: NotchController.Page = .home
    private var screenObserver: NSObjectProtocol?
    private var size = CGSize(width: 320, height: 130)
    private static let roomyWidth: CGFloat = 460

    var isOpen: Bool { model.isOpen }

    func toggle() {
        if wantsOpen { close() } else { open() }
    }

    private func navigate(_ event: NSEvent) -> Bool {
        // Hosting views can consume Escape before cancelOperation reaches the window.
        // Give a focused field editor its usual Escape (including text composition).
        if model.isOpen, event.keyCode == 53,
           event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty,
           !(panel?.firstResponder is NSTextView) {
            if !event.isARepeat { escape() }
            return true
        }
        if model.isOpen, model.selected == nil,
           event.modifierFlags.intersection([.command, .option, .shift, .control]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "l", Pref.bool(Pref.floatShow) {
            open(select: "float", focusInput: true, fromNotch: model.fromNotch)
            return true
        }
        guard model.isOpen, model.selected == nil || subfolderOpen,
              !(panel?.firstResponder is NSTextView),
              event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty else { return false }
        let items = model.keyboardItems
        let index = items.firstIndex { $0.id == model.focusedTile }
        let direction: FolderGrid.Direction
        switch event.keyCode {
        case 123: direction = .left
        case 124: direction = .right
        case 125: direction = .down
        case 126: direction = .up
        case 36, 49, 76:
            guard let index else { return false }
            if !event.isARepeat {
                let tool = items[index]
                tool.click(from: tileRect(tool.id))
            }
            return true
        default: return false
        }
        guard let next = FolderGrid.next(from: index, direction: direction, count: items.count, columns: model.columns) else { return false }
        model.focusedTile = items[next].id
        return true
    }

    func toggleSelection(_ id: String) {
        let kind = AppModel.shared.tool(id)?.isFolder == true || subfolderOpen ? "subfolder" : "panel"
        probe(model.selected == id ? "\(kind) close" : "\(kind) open")
        // Not animated: the folder takes its new size at once (the tiles are centred, so they don't
        // move) and only the panel animates, in place. Animating the whole layout let the panel
        // drift sideways while the folder widened under it.
        model.selected = model.selected == id ? nil : id
    }

    func open(select: String? = nil, focusInput: Bool = false) {
        let insideFolder = panel != nil && NSApp.currentEvent?.window === panel
        open(select: select, focusInput: focusInput, fromNotch: model.fromNotch && wantsOpen && insideFolder)
    }

    func openFromNotch(select: String? = nil, focusInput: Bool = false) {
        let notch = AppModel.shared.notch
        notchScreen = notch.screen ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        notchConnection = notchScreen?.nookConnection
        notchPage = notch.state.page
        if select == nil { model.selected = nil }
        notch.hide(animated: false)
        open(select: select, focusInput: focusInput, fromNotch: true)
    }

    private func open(select: String?, focusInput: Bool, fromNotch: Bool) {
        if !fromNotch {
            AppModel.shared.notch.cancelHover()
            if AppModel.shared.notch.isOpen { AppModel.shared.notch.hide(animated: false) }
            if model.fromNotch, wantsOpen { AppModel.shared.notch.islands?.cover(on: nil) }
            notchScreen = nil
            notchConnection = nil
        }
        closeWork?.cancel()
        closeWork = nil
        if !wantsOpen { shrinkWork?.cancel() }
        if wantsOpen && model.fromNotch != fromNotch { removeMonitors() }
        let starting = !wantsOpen
        wantsOpen = true
        model.fromNotch = fromNotch
        model.notchNeck = notchConnection?.width ?? 0
        model.cameraHeight = notchConnection?.height ?? 0
        let panel = self.panel ?? makePanel()
        panel.level = fromNotch ? .nookShelf : .statusBar
        if fromNotch { AppModel.shared.notch.islands?.cover(on: currentNotchScreen) }
        if let select {
            // A shortcut can arrive while the apps page is showing.
            if Pref.bool(Pref.folderPages) {
                model.page = select == "apps" || select == "menubar" ? max(0, model.pageCount - 1) : 0
                model.pageDrag = 0
            }
            model.selected = select
        }
        if focusInput { model.focusRequest += 1 }
        if !model.mounted {
            model.opensWithPanel = select.flatMap { AppModel.shared.tool($0) }?.hasPanel == true
        }
        model.mounted = true
        position(panel)
        panel.orderFrontRegardless()
        panel.makeKey()
        installMonitors()
        guard starting else { return }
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

    func backToQuickActions() {
        guard wantsOpen, model.fromNotch else { return }
        let screen = currentNotchScreen
        let page = notchPage
        close()
        panel?.orderOut(nil)
        let notch = AppModel.shared.notch
        notch.show(on: screen, keyboard: true)
        if page != .home { notch.select(page, keyboard: true) }
    }

    private func escape() {
        if subfolderOpen { closeSubfolder() }
        else if model.fromNotch { backToQuickActions() }
        else { close() }
    }

    func close() {
        guard wantsOpen else { return }
        wantsOpen = false
        if model.fromNotch { AppModel.shared.notch.islands?.cover(on: nil) }
        model.focusedTile = nil
        swiping = false
        swallowMomentum = false
        if let tileSwiper { tileSwiper.tileSwipeEnded(drag: 0, flick: 0) }
        tileSwiper = nil
        model.pageDrag = 0
        closeWork?.cancel()
        shrinkWork?.cancel()
        removeMonitors()
        if model.isOpen { probe("folder close") }
        withAnimation(Motion.exit) { model.isOpen = false }
        (AppModel.shared.tool("menubar") as? MenuBarTool)?.folderClosed()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !wantsOpen else { return }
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
        let p = EdgePanel()
        p.onEscape = { [weak self] in self?.escape() }
        p.onClose = { [weak self] in self?.close() }
        p.onKey = { [weak self] event in self?.navigate(event) == true }
        p.onPaste = { [weak self] in
            guard let self, let tool = AppModel.shared.tool("float") as? FloatTool,
                  (model.selected == nil && tool.showsTile) || model.selected == "float" || model.selected == "feeds",
                  let link = FloatTool.clipboardLink() else { return false }
            guard tool.open(link, kind: model.selected == "feeds" ? .web : nil, from: tileRect(model.selected ?? "float")) else { return false }
            close()
            return true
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
        let new = wantsOpen && model.isOpen ? CGSize(width: max(new.width, size.width), height: new.height) : new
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

    private var currentNotchScreen: NSScreen? {
        guard let notchScreen else { return nil }
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let display = notchScreen.deviceDescription[key] as? NSNumber
        return NSScreen.screens.first { ($0.deviceDescription[key] as? NSNumber) == display }
    }

    private func position(_ panel: NSPanel) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        if model.fromNotch {
            let source = currentNotchScreen
            let target = source ?? screen
            var visible = target.visibleFrame
            let barHeight = max(NSStatusBar.system.thickness, target.safeAreaInsets.top)
            visible.size.height = max(0, min(visible.maxY, target.frame.maxY - barHeight) - visible.minY)
            let connection = source == nil ? nil : notchConnection
            panel.setFrame(FolderPresentation.frame(size: size, visible: visible, connection: connection), display: true)
            reach = reach.isEmpty ? panel.frame : reach.union(panel.frame)
            model.anchorX = 0.5
            return
        }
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
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.dismissOnOutsideClick() }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            MainActor.assumeIsolated {
                if event.window !== self?.panel && event.window !== AppModel.shared.status.buttonWindow {
                    self?.dismissOnOutsideClick()
                }
            }
            return event
        }) { monitors.append(m) }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: NSApp, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenChanged() }
        }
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

    private func screenChanged() {
        guard let panel, wantsOpen else { return }
        if model.fromNotch {
            guard let screen = currentNotchScreen else { return close() }
            notchConnection = screen.nookConnection
            model.notchNeck = notchConnection?.width ?? 0
            model.cameraHeight = notchConnection?.height ?? 0
        }
        reach = .zero
        position(panel)
    }

    private func dismissOnOutsideClick() {
        let p = NSEvent.mouseLocation
        guard wantsOpen, !holdOpen, panel?.frame.contains(p) != true,
              notchConnection?.contains(p) != true,
              AppModel.shared.status.containsButton(at: p) == false else { return }
        close()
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
        if page != model.page {
            model.selected = nil
            model.focusedTile = nil
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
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
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        movesFrom.forEach { $0.acceptsMouseMovedEvents = false }
        movesFrom = []
    }
}

// MARK: - Views

struct FolderView: View {
    @AppStorage("notch.sky") private var palette = Sky.automatic.rawValue
    private var sky: Sky { (Sky(rawValue: palette) ?? .automatic).resolved(at: .now) }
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
    @AppStorage("feeds.primary") private var feed = "x"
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
        _ = (mirrorShown, menuBarShown, clipboardShown, saverShown, statsShown, floatShown, awakeShown, feedsShown, inboxShown, miniCastShown, feed)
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
    nonisolated static let panelWidth: CGFloat = 372

    var body: some View {
        let pages = pages
        let most = pages.map(\.count).max() ?? 1
        let limit = layout == FolderLayout.grid.rawValue ? 3 : 8
        let columns = FolderGrid.columns(count: most, limit: limit)
        let width = CGFloat(columns) * side + CGFloat(columns - 1) * spacing
        let all = pages.flatMap { $0 }
        // The folder of apps you've opened. Its apps take the tiles' place, as tiles themselves.
        // Kept through the whole folder closing (the selection clears once it's gone), so the
        // apps shrink away with it instead of Nook's tiles flashing back in.
        let selection = model.mounted ? all.first(where: { $0.id == model.selected }) : nil
        let folderID = selection?.isFolder == true ? selection?.id : nil
        // A direct shortcut can lay out its field during the collapsed pass, before the spring starts.
        let panelID = selection?.hasPanel == true && folderID == nil ? selection?.id : nil
        let sub = subID.flatMap { id in all.first { $0.id == id } }
        let shown = pages.indices.contains(model.page) ? pages[model.page] : []
        let destinations = model.mounted ? (folderID.flatMap { id in all.first { $0.id == id }?.contents } ?? shown) : []
        // No spacing here: each panel brings its own 12 pt gap, so the empty panel layer adds none.
        let notch = model.fromNotch
        let body = VStack(spacing: 0) {
            if model.mounted {
                if notch {
                    Button {
                        AppModel.shared.folder.backToQuickActions()
                    } label: {
                        Label("Quick Actions", systemImage: "chevron.left")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(SoftPress())
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                ZStack(alignment: .top) {
                    VStack(spacing: 12) {
                        Group {
                            if pages.count == 1 {
                                page(pages[0], columns: columns, enabled: !subOpen)
                            } else {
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
                .environment(\.colorScheme, .dark)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { tilesHeight = $0 }
                // Sharing a layer, a panel arriving and one leaving never push each other about.
                ZStack(alignment: .top) {
                if let id = morphID ?? panelID, let tool = all.first(where: { $0.id == id }) {
                    let morph = PanelMorph(progress: 1, tile: tileRect(of: id, in: pages, columns: columns, width: width),
                                           tileRadius: side * 0.3, width: max(width, Self.panelWidth))
                    Group {
                        if tool.panelMorphs { tool.panel() }
                        else { tool.panel().morphCard() }
                    }
                        .id(id)
                        .frame(width: morph.width)
                        .modifier(MorphDriver(progress: morphOpen || !Motion.moves ? 1 : 0, base: morph))
                        .opacity(morphOpen || Motion.moves ? 1 : 0)
                        .allowsHitTesting(morphOpen)
                        .padding(.top, 12)
                }
                }
            }
        }
        .frame(width: max(width, Self.panelWidth), alignment: .top)
        .padding(18)

        Group {
            if notch {
                body
                    .padding(.top, model.cameraHeight)
                    .modifier(NotchSurface(neck: model.notchNeck, cameraHeight: model.cameraHeight, expanded: model.isOpen, ready: false,
                                           accent: sky.light, sky: sky, depth: 0.85, fromIsland: model.notchNeck > 0))
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
                    .environment(\.colorScheme, .dark)
            } else {
                body
                    .background {
                        HorizonScene(sky: sky, position: 0.64, depth: 0.62, drift: 0)
                            .overlay(.black.opacity(0.54))
                            .clipShape(.rect(cornerRadius: 30))
                            .overlay { RoundedRectangle(cornerRadius: 30).strokeBorder(.white.opacity(0.16)) }
                            .padding(6)
                    }
                    .environment(\.colorScheme, .dark)
                    .modifier(OpenEffect(progress: model.isOpen ? 1 : 0, from: model.opensWithPanel ? 1 : 0.92,
                                         anchor: UnitPoint(x: model.anchorX, y: 0), key: "folder", fade: model.opensWithPanel ? 0.48 : 1))
            }
        }
        .allowsHitTesting(model.isOpen)
        .fixedSize()
        .onGeometryChange(for: CGSize.self, of: \.size) { onSize($0) }
        .onChange(of: pages.count, initial: true) { _, n in
            model.pageCount = n
            if let id = model.selected, let index = pages.firstIndex(where: { $0.contains { $0.id == id } }) {
                model.page = index
            } else if model.page >= n { model.page = max(0, n - 1) }
        }
        .onChange(of: destinations.map(\.id), initial: true) { _, _ in
            model.keyboardItems = destinations
            model.focusedTile = nil
        }
        .onChange(of: columns, initial: true) { _, count in model.columns = count }
        .onChange(of: folderID, initial: true) { _, id in showSubfolder(id) }
        .onChange(of: model.isOpen ? panelID : nil, initial: true) { _, id in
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
        let count = pages.indices.contains(model.page) ? pages[model.page].count : columns
        let source = CGPoint(x: FolderGrid.column(of: index, count: count, columns: columns) * step, y: CGFloat(index / columns) * step)
        let previewed = folder.tileIcon == nil ? 0 : items.filter { $0.tileIcon != nil }.count
        let rows = stride(from: 0, to: items.count, by: columns).map { Array($0..<min($0 + columns, items.count)) }
        return VStack(spacing: spacing) {
                ForEach(rows, id: \.self) { row in
                    HStack(spacing: spacing) {
                        ForEach(row, id: \.self) { i in
                            let at = CGPoint(x: FolderGrid.column(of: i, count: items.count, columns: columns) * step, y: CGFloat(i / columns) * step)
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
        .frame(width: width, alignment: .top)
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
        return VStack(spacing: spacing) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: spacing) {
                    ForEach(row, id: \.self) { i in
                        TileView(item: items[i], index: i, collapse: collapseOffset(i, count: items.count, columns: columns), side: side, model: model, enabled: enabled)
                            .id(items[i].id)
                    }
                }
            }
        }
        .frame(width: CGFloat(columns) * (side + spacing) - spacing)
    }

    /// The tile with this id, in the coordinates of the panel under the tiles (so above it: y < 0).
    private func tileRect(of id: String, in pages: [[any NookTool]], columns: Int, width: CGFloat) -> CGRect {
        guard model.page < pages.count, let i = pages[model.page].firstIndex(where: { $0.id == id }) else { return .zero }
        let step = side + spacing
        let left = (max(width, Self.panelWidth) - width) / 2
        return CGRect(x: left + FolderGrid.column(of: i, count: pages[model.page].count, columns: columns) * step, y: CGFloat(i / columns) * step - tilesHeight - 12, width: side, height: side)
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
    private func collapseOffset(_ i: Int, count: Int, columns: Int) -> CGSize {
        let col = FolderGrid.column(of: i, count: count, columns: columns), row = i / columns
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
    @State private var hovering = false

    var body: some View {
        let open = self.open ?? model.isOpen
        let focused = enabled && model.focusedTile == item.id
        let lit = enabled && (hovering || focused)
        let selected = model.selected == item.id
        Group {
          if let face = item.tileFace {
            face
          } else {
            VStack(spacing: 5) {
                Group {
                    if let icon = item.tileIcon {
                        let iconSide = side * (item.isFolder ? 0.49 : 0.43)
                        icon.frame(width: iconSide, height: iconSide)
                    } else {
                        item.glyph(size: side * 0.32)
                            .symbolRenderingMode(.monochrome)
                    }
                }
                .frame(height: side * 0.4)
                Text(item.name)
                    .font(.system(size: side < 70 ? 10 : 11.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .padding(.horizontal, 4)
            }
          }
        }
        .frame(width: side, height: side)
        .overlay(alignment: .topTrailing) {
            if let badge = item.badge {
                Text(badge)
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .padding(.horizontal, 5)
                    .frame(minWidth: 16, minHeight: 16)
                    .background(item.tint, in: .capsule)
                    .foregroundStyle(.white)
                    .padding(5)
                    .transition(Motion.moves ? .scale(scale: 0.6).combined(with: .opacity) : .opacity)
            }
        }
        .nookTile(tint: item.tint, selected: selected, radius: side * 0.3)
        .overlay {
            if lit {
                let shape = RoundedRectangle(cornerRadius: side * 0.3, style: .continuous)
                shape.fill(item.tint.opacity(0.15))
                    .overlay(shape.strokeBorder(focused ? Color.accentColor : .white.opacity(0.15), lineWidth: focused ? 2 : 0.8))
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .animation(Motion.layout, value: selected)
        .scaleEffect(Motion.moves ? (pressed ? 0.93 : lit ? 1.065 : 1) : 1)
        .offset(y: lit && !pressed && Motion.moves ? -2 : 0)
        .animation(Motion.press, value: pressed)
        .animation(Motion.tile, value: lit)
        .overlay { catcher }
        .onHover { entering in
            hovering = entering
            if entering && enabled { model.focusedTile = nil }
        }
        .modifier(OpenEffect(progress: open ? 1 : 0, from: from, offset: collapse, key: key ?? "t\(index)", fade: fade))
        // Staggered by distance from where the tiles burst out, not by index: the nearest first
        // and mirror pairs together, so the group opens as one motion. Capped, so a full folder
        // has landed within a quarter second.
        .animation(open ? Motion.tile.delay(Motion.stagger * min(hypot(collapse.width, collapse.height) / side, 3.5)) : Motion.exit, value: open)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name)
        .help(item.tileHint)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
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
    private let moves = Motion.moves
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
        let p = moves ? progress : 1
        return content
            .scaleEffect(from + (1 - from) * p, anchor: anchor)
            .offset(x: offset.width * (1 - p), y: offset.height * (1 - p))
            .opacity(min(max(progress / (fade * 0.92), 0), 1))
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
    var receivesDrops = true
    var dragEnded: (() -> Void)?

    func makeNSView(context: Context) -> CatcherView { CatcherView() }
    func updateNSView(_ view: CatcherView, context: Context) {
        if view.handlers?.id != id || view.handlers?.receivesDrops != receivesDrops {
            if receivesDrops { view.registerForDraggedTypes(id == "float" ? FloatDrop.types : [.fileURL]) }
            else { view.unregisterDraggedTypes() }
        }
        view.handlers = self
    }

    final class CatcherView: NSView {
        var handlers: TileCatcher?
        private var press: (point: NSPoint, tile: NSRect)?
        private var handler: (any DragHandler)?
        private var moved = false
        private var dragStarted = false
        private let dragThreshold: CGFloat = 4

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
            guard let window, let tile = screenRect else { return }
            press = (window.convertPoint(toScreen: event.locationInWindow), tile)
            moved = false
            dragStarted = false
            handlers?.onPress(true)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let press, let point = window?.convertPoint(toScreen: event.locationInWindow) else { return }
            let dx = point.x - press.point.x
            let down = press.point.y - point.y
            if !moved, hypot(dx, down) > dragThreshold {
                moved = true
                handlers?.onPress(false)
            }
            // A sideways move cancels a Timer click, but only a downward pull starts the ruler.
            // Once pulling, sideways movement can still adjust the timer's scale.
            if moved, !dragStarted,
               handlers?.id != "timer" || (down > dragThreshold && down >= abs(dx)) {
                dragStarted = true
                handler = handlers?.drag(press.tile)
            }
            handler?.update(to: point)
        }

        override func mouseUp(with event: NSEvent) {
            guard let press, let point = window?.convertPoint(toScreen: event.locationInWindow) else { return }
            self.press = nil
            let handler = self.handler
            self.handler = nil
            handlers?.onPress(false)
            if let handler {
                handler.update(to: point)
                handler.end()
                handlers?.dragEnded?()
            } else if !moved, hypot(point.x - press.point.x, point.y - press.point.y) <= dragThreshold {
                handlers?.onClick(screenRect)
            }
        }

        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53, let handler { // Esc mid-drag
                handler.cancel()
                self.handler = nil
                handlers?.dragEnded?()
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
