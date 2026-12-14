import AppKit
import NookCore
import SwiftUI

extension NSWindow.Level {
    // Above status items, below real menus. A persistent popup-level target blocks automatic rehiding.
    static let nookShelf = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
}

/// A visibleFrame constraint would move the camera wings below the menu bar.
final class EdgePanel: FloatingPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        level == .nookShelf ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }
}

extension NSScreen {
    /// The physical gap remains a safe click and drop target in either presentation.
    var nookConnection: NSRect? {
        NotchLayout.join(visible: visibleFrame, camera: nookCutout, floating: Pref.bool(Pref.preferIsland))
    }

    var nookCutout: NSRect? {
        NotchLayout.cutout(screen: frame, left: auxiliaryTopLeftArea, right: auxiliaryTopRightArea, top: safeAreaInsets.top)
    }
}

/// No window or display link while closed. The small tracking area on the camera gap is shared
/// with Float's drop destination, so it neither covers a menu nor observes global mouse movement.
final class NotchController {
    enum Entry: String { case timer, float, task, note }
    enum Page: String, CaseIterable, Identifiable {
        case home = "Home", today = "Today", media = "Media", tray = "Tray", more = "All Tools", focus = "Focus"
        var id: Self { self }
        var tint: Color {
            switch self {
            case .home: Color(red: 0.63, green: 0.73, blue: 1)
            case .today: .mint
            case .media: .pink
            case .tray: .cyan
            case .more: .orange
            case .focus: .orange
            }
        }
    }

    @Observable final class Presentation {
        var page = Page.home
        var highlighted: String?
        var hovered: String?
        var skyMinutes: Int?
        var trayDrop = false
        var search: String?
        var copiedAnswer: String?
        var answer: String? { search.flatMap(QuickAnswer.result) }
        var timerInput = ""
        var focusDraft: Int?
        var draft: QuickDraft? { search.flatMap(QuickDraft.init) }
        var draftTask = ""
        var draftNote = ""
        var notice: String?
        var entry: Entry?
        // Each visit owns its field and focus, even when a previous exit is still animating.
        var entryID = UUID()
        var open = false
        var acceptsDrop: Bool?
    }

    private var panel: FloatingPanel?
    private(set) var islands: IslandShelf?

    func configureIslands(on screens: [NSScreen], mode: String, integrateCamera: Bool = false) {
        islands?.stop()
        let effective = screens.filter { integrateCamera && $0.nookCutout != nil ? Pref.bool(Pref.notchActivity) : mode != "never" }
        islands = effective.isEmpty ? nil : IslandShelf(screens: effective, always: mode == "always", integrateCamera: integrateCamera)
        edge?.updateBridge()
    }

    private var pending: DispatchWorkItem?
    private var exitWork: DispatchWorkItem?
    let state = Presentation()
    @Observable final class Tray { var items = FileTray() }
    let tray = Tray()
    private var noticeWork: DispatchWorkItem?
    private var explicitlyOpened = false
    private var timerDrag: PullDragSession?
    private var outside: Any?
    private var inside: Any?

    var isOpen: Bool { state.open }
    var screen: NSScreen? { panel?.screen }
    func owns(_ window: NSWindow?) -> Bool { window != nil && window === panel }
    private var edge: FloatDrop? { (AppModel.shared.tool("float") as? FloatTool)?.edge }
    var anchor: NSRect? {
        guard let frame = panel?.frame else { return nil }
        return NSRect(x: frame.midX - 23, y: frame.maxY - 57, width: 46, height: 40)
    }

    private var dwell: (screen: NSScreen, island: Bool)?

    func cancelHover() {
        pending?.cancel()
        dwell = nil
    }

    func entered(_ screen: NSScreen, fromIsland: Bool = false,
                 pointer: @escaping @MainActor () -> NSPoint = { NSEvent.mouseLocation }) {
        guard Pref.string(Pref.notchOpen) == "hover", timerDrag == nil,
              NSEvent.pressedMouseButtons == 0 else { return }
        if state.open {
            if self.screen == screen { cancelHover() }
            return
        }
        // Repeated mouseMoved events should rescue a missed entry, never restart the delay.
        if dwell?.screen == screen, dwell?.island == fromIsland { return }
        dwell = (screen, fromIsland)
        after(min(1, max(0, Pref.double(Pref.notchHoverDelay)))) { [weak self] in
            guard let self else { return }
            dwell = nil
            let target = fromIsland ? islands?.frame(on: screen) : screen.nookCutout ?? AppModel.shared.status.buttonRect
            guard NotchLayout.hoverHit(pointer(), in: target),
                  Pref.string(Pref.notchOpen) == "hover", NSEvent.pressedMouseButtons == 0,
                  timerDrag == nil, !AppModel.shared.folder.isOpen else { return }
            show(on: screen, atMenuButton: !fromIsland && screen.nookCutout == nil)
        }
    }

    func left() {
        cancelHover()
        guard state.open else { return }
        after(0.21) { [weak self] in self?.hideIfOutside() }
    }

    func startTimerDrag(_ timer: TimerTool, from origin: NSRect) -> PullDragSession {
        cancelHover()
        let session = PullDragSession.timer(timer, origin: origin, showFolder: false)
        timerDrag = session
        return session
    }

    func endTimerDrag() {
        timerDrag = nil
        fitContent()
        after(1.6) { [weak self] in self?.hideIfOutside() }
    }

    private func hideIfOutside(click: Bool = false) {
        guard timerDrag == nil, click || (!explicitlyOpened && state.entry == nil) else { return }
        let p = NSEvent.mouseLocation
        guard let panel, !panel.frame.contains(p), !NotchLayout.hoverHit(p, in: panel.screen?.nookCutout),
              islands?.activityButtonRect?.contains(p) != true,
              AppModel.shared.status.buttonRect?.contains(p) != true else { return }
        hide()
    }

    private func after(_ delay: Double, _ action: @escaping @MainActor () -> Void) {
        pending?.cancel()
        let work = DispatchWorkItem { action() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func clickTopEdge(on screen: NSScreen?, modifiers: NSEvent.ModifierFlags) {
        let model = AppModel.shared
        if modifiers.contains(.option), let bar = model.tool("menubar") as? MenuBarTool, bar.sections.isOn {
            hide(animated: false)
            model.folder.close()
            bar.toggle(all: true, reason: .click)
        } else {
            clickLauncher(on: screen)
        }
    }

    /// A click takes keyboard ownership of a hover preview. A second click dismisses it.
    func clickLauncher(on screen: NSScreen?) {
        AppModel.shared.folder.close()
        if isOpen, self.screen == screen, !owns(NSApp.keyWindow) {
            show(on: screen, keyboard: true)
        } else {
            toggle(on: screen, keyboard: true)
        }
    }

    func toggle(on screen: NSScreen? = nil, keyboard: Bool = false) {
        if state.open && (screen == nil || self.screen == screen) { hide() }
        else { show(on: screen, keyboard: keyboard) }
    }

    static var availableTools: [any NookTool] {
        let model = AppModel.shared
        return model.tools.filter(\.showsTile) + enabledApps
    }

    private static var enabledApps: [AppTile] {
        let apps = AppModel.shared.apps
        return apps.showsTile ? apps.allTiles : []
    }

    /// Destinations that stay inside Quick Actions, even when pinned to Home.
    struct Shortcut: Identifiable {
        let id: String
        let name: String
        let icon: String
        let page: Page
        var entry: Entry? = nil
    }
    static let destinations = [
        Shortcut(id: "focus", name: "Focus", icon: "scope", page: .focus),
        Shortcut(id: "today", name: "Today", icon: "calendar", page: .today),
        Shortcut(id: "media", name: "Media", icon: "play.circle.fill", page: .media),
        Shortcut(id: "tray", name: "Tray", icon: "tray.fill", page: .tray),
        Shortcut(id: "task", name: "New task", icon: "plus.circle", page: .today, entry: .task),
        Shortcut(id: "note", name: "New note", icon: "square.and.pencil", page: .today, entry: .note)
    ]
    static func destination(_ id: String) -> Shortcut? { destinations.first { $0.id == id } }
    static func shortcutName(_ id: String) -> String { destination(id)?.name ?? tool(id)?.name ?? "Folder" }
    static var shortcutIDs: Set<String> { Set(availableTools.map(\.id) + destinations.map(\.id) + ["folder"]) }

    static func tool(_ id: String) -> (any NookTool)? {
        if id.hasPrefix("app.") { return enabledApps.first { $0.id == id } }
        return AppModel.shared.tool(id)
    }

    static func homeTools(_ value: String) -> [String] {
        let row = QuickLayout.row(value, available: shortcutIDs)
        return row.contains("folder") ? row : row + ["folder"]
    }

    static var directory: [String] {
        let tools = AppModel.shared.tools
        let ordered = QuickLayout.directory(registered: tools.map(\.id),
                                     enabled: Set(tools.filter(\.showsTile).map(\.id)),
                                     apps: enabledApps.map(\.id))
        let fast = ["timer", "task", "note", "focus", "book", "tray", "media", "today"]
        let all = ordered + destinations.map(\.id)
        return fast.filter(all.contains) + all.filter { !fast.contains($0) }
    }

    static func directory(matching text: String?) -> [String] {
        let ids = directory
        guard let text, !text.isEmpty else { return ids }
        let names = Dictionary(uniqueKeysWithValues: ids.map { ($0, shortcutName($0)) })
        let results = QuickLayout.matches(text, ids: ids, names: names)
        // “Task” and “note” are also Plan aliases. Prefer direct capture for an exact request.
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard destination(key)?.entry != nil, results.contains(key) else { return results }
        return [key] + results.filter { $0 != key }
    }

    func findTools(_ text: String = "") {
        // Commit the search field and the page in one transaction. An intermediate
        // directory can otherwise mount without its editor when the frame stays the same.
        if state.page != .more || state.entry != nil {
            select(.more, keyboard: true, search: text)
            explicitlyOpened = true
            return
        }
        panel?.makeKey()
        explicitlyOpened = true
        state.hovered = nil
        state.copiedAnswer = nil
        state.search = text
        state.highlighted = Self.directory(matching: text).first
    }

    func openDraft(_ draft: QuickDraft) {
        switch draft {
        case .timer:
            select(.home)
            edit(.timer, keyboard: true, timerInput: draft.text)
        case .task, .note:
            let note = if case .note = draft { true } else { false }
            let previous = note ? state.draftNote : state.draftTask
            let combined = previous.isEmpty ? draft.text : previous + " " + draft.text
            if note { state.draftNote = combined } else { state.draftTask = combined }
            activate(note ? "note" : "task", keyboard: true)
        }
    }

    func copyAnswer() {
        guard let answer = state.answer else { return }
        let board = NSPasteboard.general
        board.clearContents()
        if board.setString(answer, forType: .string) {
            withAnimation(Motion.tick) { state.copiedAnswer = answer }
        }
    }

    func select(_ page: Page, keyboard: Bool = false, search: String? = nil, minutes: Int? = nil) {
        cancelHover()
        noticeWork?.cancel()
        panel?.makeKey()
        panel?.makeFirstResponder(nil)
        withAnimation(keyboard ? nil : Motion.layout) {
            state.notice = nil
            state.highlighted = keyboard ? (page == .more ? Self.directory(matching: search).first :
                page == .home ? Self.homeTools(Pref.string(Pref.quickTools)).first : nil) : nil
            state.hovered = nil
            state.entry = nil
            state.copiedAnswer = nil
            state.search = search
            state.skyMinutes = nil
            state.focusDraft = minutes
            state.page = page
        }
        fitContent()
    }

    func prepareFocus(_ minutes: Int) {
        select(.focus, minutes: minutes)
    }

    func confirm(_ message: String) {
        noticeWork?.cancel()
        withAnimation(Motion.tick) { state.notice = message }
        let work = DispatchWorkItem { [weak self] in
            withAnimation(Motion.tick) { self?.state.notice = nil }
        }
        noticeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
    }

    func receiveFiles(_ urls: [URL], on screen: NSScreen?) {
        tray.items.add(urls)
        if !isOpen || screen != nil && self.screen != screen { show(on: screen) }
        select(.tray)
        confirm(urls.count == 1 ? "File added" : "\(urls.count) files added")
        after(5) { [weak self] in self?.hideIfOutside() }
    }

    func activate(_ id: String, keyboard: Bool = false) {
        let model = AppModel.shared
        let origin = anchor
        let tool = model.tool("float") as? FloatTool
        if let item = Self.tool(id), !item.showsTile {
            hide()
            model.settings.show(id)
            return
        }
        if let target = Self.destination(id) {
            if state.page != target.page || state.search != nil { select(target.page, keyboard: keyboard) }
            if let entry = target.entry { edit(entry, keyboard: keyboard) }
            return
        }
        switch id {
        case "timer": edit(.timer, keyboard: keyboard)
        case "float":
            if NSEvent.modifierFlags.contains(.option), let url = FloatTool.clipboardLink(), tool?.open(url, from: origin) == true {
                hide()
            } else if let saved = tool?.floatWindows.last(where: { $0.hidden }) {
                hide()
                tool?.setHidden(saved.id, false, from: origin)
            } else {
                edit(.float, keyboard: keyboard)
            }
        case "feeds":
            hide()
            tool?.toggleFeed(FeedsTool.clickedSite, from: origin)
        case "folder" where state.page == .home:
            findTools()
        case "folder":
            model.folder.openFromNotch()
        case "wisdom" where WisdomClick.current(Pref.wisdomClick) != .card:
            model.folder.openFromNotch(select: id)
        case "book", "wisdom":
            hide()
            model.tool(id)?.click(from: origin)
        default:
            guard let item = Self.tool(id) else { return }
            if item.hasPanel || item.isFolder { model.folder.openFromNotch(select: id) }
            else { hide(); item.click(from: origin) }
        }
    }

    func back() {
        cancelHover()
        withAnimation(Motion.layout) {
            state.highlighted = nil
            state.hovered = nil
            state.entry = nil
        }
        panel?.makeFirstResponder(nil)
    }

    private func edit(_ entry: Entry, keyboard: Bool, timerInput: String = "") {
        cancelHover()
        noticeWork?.cancel()
        state.notice = nil
        panel?.makeKey()
        state.search = nil
        if state.entry == entry {
            if let field = panel?.firstResponder as? NSTextView { field.selectAll(nil) }
            else { state.entryID = UUID() }
            return
        }
        // End the old field editor before SwiftUI mounts its replacement. Otherwise
        // the departing field can resign after the new one has requested focus.
        if state.entry != nil { panel?.makeFirstResponder(nil) }
        withAnimation(keyboard ? nil : Motion.layout) {
            state.highlighted = nil
            state.hovered = nil
            state.timerInput = timerInput
            state.skyMinutes = nil
            state.entryID = UUID()
            state.entry = entry
        }
    }

    private func navigate(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 53 {
            if state.search != nil { select(.more, keyboard: true) }
            else if state.entry != nil { back() }
            else if state.page != .home { select(.home, keyboard: true) }
            else { hide() }
            return true
        }
        // Nonactivating panels can skip SwiftUI’s shortcut pass. Handle tray edits
        // before the generic Edit commands, but never take Undo from an editor.
        if state.page == .tray, state.entry == nil {
            if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "z" {
                if !event.isARepeat { tray.items.undoRemoval() }
                return true
            }
            if flags.isEmpty, let file = tray.items.selected {
                switch event.keyCode {
                case 51, 117:
                    if !event.isARepeat { tray.items.remove(file) }
                    return true
                case 123, 124:
                    tray.items.moveSelection(by: event.keyCode == 123 ? -1 : 1)
                    return true
                default: break
                }
            }
        }
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "l", Pref.bool(Pref.floatShow) {
            edit(.float, keyboard: true)
            return true
        }
        if flags == .command, let key = event.charactersIgnoringModifiers {
            if key == "," {
                hide()
                AppModel.shared.settings.show("notch")
                return true
            }
            if key.lowercased() == "f", state.entry == nil {
                if state.search == nil { findTools() }
                else { (panel?.firstResponder as? NSTextView)?.selectAll(nil) }
                return true
            }
            if let n = Int(key), (1...Page.allCases.count).contains(n) {
                select(Page.allCases[n - 1], keyboard: true)
                return true
            }
            if key.lowercased() == "n" || key.lowercased() == "t" {
                activate(key.lowercased() == "n" ? "note" : "task", keyboard: true)
                return true
            }
        }
        guard state.entry == nil, state.page == .home || state.page == .more else { return false }
        if state.search == nil, flags.isSubset(of: [.shift]), let key = event.characters,
           !key.isEmpty, key.allSatisfy({ $0.isLetter || $0.isNumber }) {
            findTools(key)
            return true
        }
        guard flags.isEmpty else { return false }
        let home = state.page == .home
        let tools = home ? Self.homeTools(Pref.string(Pref.quickTools)) : Self.directory(matching: state.search)
        if state.search != nil {
            // Preserve text editing, including composition, caret movement and spaces.
            if let field = panel?.firstResponder as? NSTextView, field.hasMarkedText() { return false }
            switch event.keyCode {
            case 125, 126:
                state.hovered = nil
                state.highlighted = QuickLayout.next(in: tools, after: state.highlighted,
                    direction: event.keyCode == 125 ? .right : .left, columns: 1)
                return true
            case 36, 76:
                if let draft = state.draft {
                    if !event.isARepeat { openDraft(draft) }
                    return true
                }
                if state.answer != nil {
                    if !event.isARepeat { copyAnswer() }
                    return true
                }
                if !event.isARepeat, let id = state.highlighted, tools.contains(id) { activate(id, keyboard: true) }
                return true
            default: return false
            }
        }
        if [36, 49, 76].contains(event.keyCode) {
            guard let id = state.hovered ?? state.highlighted, tools.contains(id) else { return false }
            if !event.isARepeat { activate(id, keyboard: true) }
            return true
        }
        let direction: FolderGrid.Direction
        switch event.keyCode {
        case 123: direction = .left
        case 124: direction = .right
        case 125 where !home: direction = .down
        case 126 where !home: direction = .up
        default: return false
        }
        let columns = home ? tools.count : 1
        let current = state.hovered ?? state.highlighted
        state.hovered = nil
        state.highlighted = QuickLayout.next(in: tools, after: current, direction: direction, columns: columns)
        return state.highlighted != nil
    }

    var hasActivity: Bool {
        let model = AppModel.shared
        return (model.tool("timer") as? TimerTool)?.soonest != nil ||
            (Pref.bool(Pref.floatShow) && (model.tool("float") as? FloatTool)?.activeVideo != nil)
    }

    func fitContent() {
        guard let panel, let screen = panel.screen, timerDrag == nil else { return }
        let compact = Pref.bool(Pref.notchCompact)
        let desired = state.page == .home ? NotchLayout.homeHeight(compact: compact, active: hasActivity)
            : (compact ? NotchLayout.compactHeight : NotchLayout.height)
        var frame = panel.frame
        let top = frame.maxY
        frame.size.height = min(desired, max(0, top - screen.visibleFrame.minY))
        frame.origin.y = top - frame.height
        if frame != panel.frame { panel.setFrame(frame, display: true) }
    }

    func show(on screen: NSScreen? = nil, keyboard: Bool = false, atMenuButton: Bool = false) {
        guard let s = screen ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let compact = Pref.bool(Pref.notchCompact)
        let island = atMenuButton ? nil : islands?.frame(on: s)
        let cutout = island == nil ? s.nookConnection : islands?.connection(on: s)
        let frame = NotchLayout.frame(visible: s.visibleFrame, cutout: cutout, compact: compact,
                                      button: island == nil && (atMenuButton || s.nookCutout == nil) ? AppModel.shared.status.buttonRect : nil,
                                      homeActivity: !isOpen || state.page == .home ? hasActivity : nil)
        guard frame.width > 0, frame.height > 0 else { return }
        if panel?.frame != frame { hide(animated: false) }
        explicitlyOpened = keyboard
        cancelHover()
        exitWork?.cancel()
        exitWork = nil
        if !state.open {
            state.entry = nil
            state.highlighted = nil
            state.hovered = nil
            state.notice = nil
            state.search = nil
            state.page = .home
        }
        if panel == nil {
            let w = EdgePanel()
            w.setFrame(frame, display: false)
            w.onKey = { [weak self] event in self?.navigate(event) == true }
            w.onEscape = { [weak self] in self?.hide() }
            w.onPaste = { [weak self] in
                guard let self, state.entry == nil, state.search == nil, Pref.bool(Pref.floatShow),
                      let url = FloatTool.clipboardLink(), let float = AppModel.shared.tool("float") as? FloatTool,
                      float.open(url, from: anchor) else { return false }
                hide()
                return true
            }
            w.level = .nookShelf
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            w.animationBehavior = .none
            w.hidesOnDeactivate = false
            w.hasShadow = false
            w.isOpaque = false
            w.backgroundColor = .clear
            w.title = "Nook Notch"
            let content = NotchContent(state: state, neck: cutout?.width ?? 0, cameraHeight: cutout?.height ?? 0, compact: compact,
                                       fromIsland: island != nil, neckOffset: (cutout?.midX ?? frame.midX) - frame.midX)
            let host = NotchHost(rootView: content)
            host.sizingOptions = []
            host.autoresizingMask = [.width, .height]
            host.frame = NSRect(origin: .zero, size: frame.size)
            if Pref.bool("float.edgeDrop") { host.registerForDraggedTypes(FloatDrop.types) }
            host.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, .activeAlways], owner: host, userInfo: nil))
            w.contentView = host
            panel = w
            w.orderFrontRegardless()
            edge?.updateBridge()
            host.layoutSubtreeIfNeeded()
        }
        panel?.ignoresMouseEvents = false
        if keyboard {
            panel?.makeKey()
            if state.entry == nil && state.page == .home { state.highlighted = Self.homeTools(Pref.string(Pref.quickTools)).first }
        }
        if outside == nil {
            outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { self?.hideIfOutside(click: true) }
            }
            inside = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                MainActor.assumeIsolated {
                    if event.window !== self?.panel { self?.hideIfOutside(click: true) }
                }
                return event
            }
        }
        withAnimation(Motion.spring(0.38, bounce: 0.04)) { state.open = true }
        // Keyboard and menu invocations may start with the pointer on a different display.
        if !keyboard { after(6) { [weak self] in self?.hideIfOutside() } }
    }

    func hide(animated: Bool = true) {
        cancelHover()
        if let outside { NSEvent.removeMonitor(outside); self.outside = nil }
        if let inside { NSEvent.removeMonitor(inside); self.inside = nil }
        timerDrag?.cancel()
        timerDrag = nil
        guard panel != nil else { return }
        noticeWork?.cancel()
        state.acceptsDrop = nil
        state.trayDrop = false
        withAnimation(animated ? Motion.exit : nil) { state.open = false }
        panel?.ignoresMouseEvents = true
        exitWork?.cancel()
        if animated {
            let work = DispatchWorkItem { [weak self] in self?.unmount() }
            exitWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + (Motion.moves ? 0.22 : 0.14), execute: work)
        } else { unmount() }
    }

    private func unmount() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        state.entry = nil
        state.skyMinutes = nil
        state.highlighted = nil
        state.hovered = nil
        state.page = .home
        state.search = nil
        state.notice = nil
        exitWork = nil
        edge?.updateBridge()
    }

    private final class NotchHost: NSHostingView<NotchContent> {
        private var owner: NotchController { AppModel.shared.notch }
        private var drop: FloatDrop? { (AppModel.shared.tool("float") as? FloatTool)?.edge }

        private var swipe = NotchSwipe()
        private var shelfGesture = false

        // A gesture that began on the book belongs to the shelf for its full lifetime.
        private func turnBook(_ event: NSEvent) -> Bool {
            guard let book = AppModel.shared.tool("book") as? BookTool,
                  event.momentumPhase.isEmpty else { return false }
            if event.phase.contains(.began) {
                shelfGesture = owner.state.page == .home && owner.state.entry == nil &&
                    owner.state.hovered == "book" && book.swipesOnTile
                if shelfGesture { swipe = NotchSwipe() }
            }
            guard shelfGesture else { return false }
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                shelfGesture = false
            } else if let step = swipe.consume(x: event.scrollingDeltaX, y: event.scrollingDeltaY),
                      owner.state.page == .home {
                book.step(step)
            }
            return true
        }

        override func scrollWheel(with event: NSEvent) {
            if turnBook(event) { return }
            guard Pref.bool(Pref.notchSwipe), event.hasPreciseScrollingDeltas,
                  !event.phase.isEmpty, event.momentumPhase.isEmpty,
                  owner.state.entry == nil, owner.state.search == nil, owner.timerDrag == nil else {
                super.scrollWheel(with: event)
                return
            }
            if event.phase.contains(.began) { swipe = NotchSwipe() }
            if let delta = swipe.consume(x: event.scrollingDeltaX, y: event.scrollingDeltaY),
               let index = Page.allCases.firstIndex(of: owner.state.page),
               Page.allCases.indices.contains(index + delta) {
                owner.select(Page.allCases[index + delta])
            } else {
                super.scrollWheel(with: event)
            }
        }

        override func mouseEntered(with event: NSEvent) {
            if owner.isOpen { owner.pending?.cancel() }
        }
        override func mouseExited(with event: NSEvent) { owner.left() }
        override func wantsPeriodicDraggingUpdates() -> Bool { false }
        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            let op = drop?.draggingEntered(sender) ?? []
            owner.state.acceptsDrop = op.isEmpty ? nil : true
            return op
        }
        override func draggingExited(_ sender: NSDraggingInfo?) {
            owner.state.acceptsDrop = nil
            drop?.draggingExited(sender)
            owner.left()
        }
        override func draggingEnded(_ sender: NSDraggingInfo) {
            owner.state.acceptsDrop = nil
            drop?.draggingEnded(sender)
        }
        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            owner.state.acceptsDrop = nil
            return drop?.performDragOperation(sender) == true
        }
    }
}
