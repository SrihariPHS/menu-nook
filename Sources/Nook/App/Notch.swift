import AppKit
import NookCore
import SwiftUI

extension NSWindow.Level {
    // Above status items, below real menus. A persistent popup-level target blocks automatic rehiding.
    static let nookShelf = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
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
        case home = "Home", today = "Today", media = "Media", tray = "Tray", more = "All Tools"
        var id: Self { self }
        var tint: Color {
            switch self {
            case .home: Color(red: 0.63, green: 0.73, blue: 1)
            case .today: .mint
            case .media: .pink
            case .tray: .cyan
            case .more: .orange
            }
        }
    }

    @Observable final class Presentation {
        var page = Page.home
        var highlighted: String?
        var hovered: String?
        var trayDrop = false
        var search: String?
        var draftTask = ""
        var draftNote = ""
        var notice: String?
        var entry: Entry?
        // Each visit owns its field and focus, even when a previous exit is still animating.
        var entryID = UUID()
        var open = false
        var expanded = false
        var contentHeight: CGFloat?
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
    private var presentationID = 0
    private var resizeID = 0
    let state = Presentation()
    @Observable final class Tray { var items = FileTray() }
    let tray = Tray()
    private var noticeWork: DispatchWorkItem?
    private let horizontal = NotchSwipe()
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

    private var dwell: (screen: NSScreen, island: Bool, start: TimeInterval, arrival: NotchGesture.HoverArrival?)?
    private var hoverBlockedIn: NSRect?

    func cancelHover() {
        pending?.cancel()
        dwell = nil
    }

    private func hoverTarget(on screen: NSScreen, fromIsland: Bool) -> NSRect? {
        fromIsland ? islands?.launcherFrame(on: screen) : screen.nookCutout ?? AppModel.shared.status.buttonRect
    }

    func entered(_ screen: NSScreen, fromIsland: Bool = false, motion event: NSEvent? = nil,
                 pointer: @escaping @MainActor () -> NSPoint = { NSEvent.mouseLocation }) {
        guard Pref.string(Pref.notchOpen) == "hover", timerDrag == nil,
              NSEvent.pressedMouseButtons == 0 else { return }
        if state.open {
            if self.screen == screen { cancelHover() }
            return
        }
        let point = pointer()
        guard NotchLayout.hoverHit(point, in: hoverTarget(on: screen, fromIsland: fromIsland)),
              !hoverIsBlocked(at: point) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let arrival = event.flatMap { event in
            event.type == .mouseMoved ? NotchGesture.hoverArrival(deltaX: event.deltaX, deltaY: event.deltaY) : nil
        }
        var elapsed = 0.0
        if let current = dwell, current.screen == screen, current.island == fromIsland {
            // Entry events carry no motion. The first useful moved event can refine
            // the deadline, measured from arrival even if move events keep coming.
            elapsed = now - current.start
            guard current.arrival == nil, let arrival, elapsed <= 0.045 else { return }
            dwell?.arrival = arrival
        } else {
            dwell = (screen, fromIsland, now, arrival)
        }
        after(max(0, NotchGesture.hoverDelay(Pref.double(Pref.notchHoverDelay), arrival: arrival) - elapsed)) { [weak self] in
            guard let self else { return }
            dwell = nil
            let point = pointer()
            guard NotchLayout.hoverHit(point, in: hoverTarget(on: screen, fromIsland: fromIsland)),
                  !hoverIsBlocked(at: point),
                  Pref.string(Pref.notchOpen) == "hover", NSEvent.pressedMouseButtons == 0,
                  timerDrag == nil, !AppModel.shared.folder.isOpen else { return }
            show(on: screen, atMenuButton: !fromIsland && screen.nookCutout == nil)
        }
    }

    private func hoverIsBlocked(at point: NSPoint) -> Bool {
        if NotchLayout.hoverHit(point, in: hoverBlockedIn) { return true }
        hoverBlockedIn = nil
        return false
    }

    func left(_ screen: NSScreen? = nil, fromIsland: Bool = false) {
        _ = hoverIsBlocked(at: NSEvent.mouseLocation)
        if let screen, let dwell, dwell.screen != screen || dwell.island != fromIsland { return }
        cancelHover()
        guard state.open else { return }
        after(0.21) { [weak self] in self?.hideIfOutside() }
    }

    private var swipeAvailable: Bool {
        timerDrag == nil && NSEvent.pressedMouseButtons == 0 &&
            edge?.hasActiveDrop != true && !AppModel.shared.folder.isOpen
    }

    var canSwipeOpen: Bool { !state.open && swipeAvailable && Pref.string(Pref.notchOpen) == "hover" }

    func openBySwipe(on screen: NSScreen) {
        guard canSwipeOpen else { return }
        show(on: screen)
    }

    private func closeBySwipe() {
        let point = NSEvent.mouseLocation
        if let screen {
            hoverBlockedIn = [hoverTarget(on: screen, fromIsland: true), hoverTarget(on: screen, fromIsland: false)]
                .compactMap { $0 }.first { NotchLayout.hoverHit(point, in: $0) }
        }
        hide()
    }

    func startTimerDrag(_ timer: TimerTool, from origin: NSRect) -> PullDragSession {
        cancelHover()
        let session = PullDragSession.timer(timer, origin: origin, showFolder: false)
        timerDrag = session
        return session
    }

    func endTimerDrag() {
        timerDrag = nil
        updateSection(currentSection, keyboard: false) {}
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
        let keyboard = NSApp.currentEvent?.type == .keyDown
        if isOpen, screen == nil || self.screen == screen {
            if explicitlyOpened { hide(animated: !keyboard) }
            else { takeKeyboardOwnership(immediately: keyboard) }
        } else {
            show(on: screen, keyboard: keyboard, takeFocus: true)
        }
    }

    func toggle(on screen: NSScreen? = nil, keyboard: Bool = false) {
        if state.open && (screen == nil || self.screen == screen) { hide(animated: !keyboard) }
        else { show(on: screen, keyboard: keyboard) }
    }

    private func takeKeyboardOwnership(immediately: Bool = false) {
        cancelHover()
        explicitlyOpened = true
        panel?.makeKey()
        if immediately { withAnimation(nil) { state.expanded = true } }
        if state.entry == nil, state.page == .home {
            state.highlighted = Self.homeTools(Pref.string(Pref.quickTools)).first
        }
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
        Shortcut(id: "today", name: "Today", icon: "calendar", page: .today),
        Shortcut(id: "media", name: "Media", icon: "play.circle.fill", page: .media),
        Shortcut(id: "tray", name: "Tray", icon: "tray.fill", page: .tray),
        Shortcut(id: "task", name: "New task", icon: "plus.circle", page: .today, entry: .task),
        Shortcut(id: "note", name: "New note", icon: "square.and.pencil", page: .today, entry: .note)
    ]
    static func destination(_ id: String) -> Shortcut? { destinations.first { $0.id == id } }
    static func shortcutName(_ id: String) -> String { destination(id)?.name ?? tool(id)?.name ?? "Search" }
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
        return QuickLayout.directory(registered: tools.map(\.id),
                                     enabled: Set(tools.filter(\.showsTile).map(\.id)),
                                     apps: enabledApps.map(\.id)).filter { $0 != "folder" } + destinations.map(\.id)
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

    func findTools(_ text: String = "", keyboard: Bool = false) {
        if state.page != .more || state.entry != nil { select(.more, keyboard: keyboard) }
        panel?.makeKey()
        explicitlyOpened = true
        state.hovered = nil
        state.search = text
        state.highlighted = Self.directory(matching: text).first
    }

    func select(_ page: Page, keyboard: Bool = false) {
        let keyboard = keyboard || NSApp.currentEvent?.type == .keyDown
        cancelHover()
        noticeWork?.cancel()
        panel?.makeKey()
        panel?.makeFirstResponder(nil)
        updateSection(section(for: page), keyboard: keyboard) {
            state.notice = nil
            state.highlighted = keyboard ? (page == .more ? Self.directory.first :
                page == .home ? Self.homeTools(Pref.string(Pref.quickTools)).first : nil) : nil
            state.hovered = nil
            state.entry = nil
            state.search = nil
            state.page = page
        }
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
        let keyboard = keyboard || NSApp.currentEvent?.type == .keyDown
        let model = AppModel.shared
        let origin = anchor
        let tool = model.tool("float") as? FloatTool
        if let item = Self.tool(id), !item.showsTile {
            hide()
            model.settings.show(id)
            return
        }
        if let target = Self.destination(id) {
            if let entry = target.entry {
                // Route directly to the small editor, without growing to Today first.
                edit(entry, page: target.page, keyboard: keyboard)
            } else {
                select(target.page, keyboard: keyboard)
            }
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
        case "folder":
            findTools(keyboard: keyboard)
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

    func back(keyboard: Bool = false) {
        let keyboard = keyboard || NSApp.currentEvent?.type == .keyDown
        cancelHover()
        panel?.makeFirstResponder(nil)
        updateSection(section(for: state.page), keyboard: keyboard) {
            state.highlighted = nil
            state.hovered = nil
            state.entry = nil
        }
    }

    func enterFloatLink() {
        guard state.open, state.page == .media, state.entry == nil, Pref.bool(Pref.floatShow) else { return }
        edit(.float, keyboard: NSApp.currentEvent?.type == .keyDown)
    }

    private func edit(_ entry: Entry, page: Page? = nil, keyboard: Bool) {
        cancelHover()
        noticeWork?.cancel()
        state.notice = nil
        panel?.makeKey()
        state.search = nil
        if state.entry == entry {
            if let page { state.page = page }
            if let field = panel?.firstResponder as? NSTextView { field.selectAll(nil) }
            else { state.entryID = UUID() }
            return
        }
        // End the old field editor before SwiftUI mounts its replacement. Otherwise
        // the departing field can resign after the new one has requested focus.
        if state.entry != nil { panel?.makeFirstResponder(nil) }
        updateSection("Entry", keyboard: keyboard) {
            state.highlighted = nil
            state.hovered = nil
            if let page { state.page = page }
            state.entryID = UUID()
            state.entry = entry
        }
    }

    private func swipeSections(_ event: NSEvent) -> Bool {
        guard isOpen, swipeAvailable, state.entry == nil, state.search == nil,
              let host = panel?.contentView, !(panel?.firstResponder is NSTextView) else {
            horizontal.cancel()
            return false
        }
        // Leave the horizontal file shelf in charge of its own scrolling.
        if event.phase == .began, state.page == .tray, !tray.items.files.isEmpty,
           !Pref.bool(Pref.notchCompact) {
            let layout = NotchLayout.Content(size: host.bounds.size, compact: false, attached: true, section: "Tray")
            let y = host.convert(event.locationInWindow, from: nil).y - layout.top - layout.tabs - layout.header - layout.timeline
            if (0...88).contains(y) { horizontal.cancel(); return false }
        }
        func tile() -> (any NookTool)? {
            guard let hit = host.hitTest(event.locationInWindow) as? TileCatcher.CatcherView,
                  let id = hit.handlers?.id, let tool = Self.tool(id), tool.swipesOnTile else { return nil }
            return tool
        }
        return horizontal.handle(event, tile: tile()) { [weak self] step in
            guard let self, let index = Page.allCases.firstIndex(of: state.page),
                  Page.allCases.indices.contains(index + step) else { return }
            select(Page.allCases[index + step])
        }
    }

    private func navigate(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 53 {
            if state.search != nil { select(.more, keyboard: true) }
            else if state.entry != nil { back(keyboard: true) }
            else if state.page != .home { select(.home, keyboard: true) }
            else { hide() }
            return true
        }
        if state.entry == nil, state.search == nil, state.page == .home, state.highlighted == "book",
           flags == .option, [123, 124].contains(event.keyCode),
           let book = Self.tool("book") as? BookTool, book.swipesOnTile {
            book.step(event.keyCode == 123 ? -1 : 1)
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
                if state.search == nil { findTools(keyboard: true) }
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
        if event.keyCode == 48, flags.isSubset(of: [.shift]), state.search == nil {
            // Tab hands focus to native controls. Space should press the focused button.
            state.hovered = nil
            state.highlighted = nil
            return false
        }
        if state.search == nil, flags.isSubset(of: [.shift]), let key = event.characters,
           !key.isEmpty, key.allSatisfy({ $0.isLetter || $0.isNumber }) {
            findTools(key, keyboard: true)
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
        guard let panel else { return false }
        let layout = NotchLayout.Content(size: panel.frame.size, compact: Pref.bool(Pref.notchCompact),
                                         attached: panel.screen?.nookConnection != nil)
        let columns = home ? tools.count : layout.columns
        let current = state.hovered ?? state.highlighted
        state.hovered = nil
        state.highlighted = QuickLayout.next(in: tools, after: current, direction: direction, columns: columns)
        return state.highlighted != nil
    }

    private func section(for page: Page) -> String {
        if page == .media, Pref.bool(Pref.floatShow),
           let tool = AppModel.shared.tool("float") as? FloatTool, tool.visibleVideos.count > 1 {
            return NotchLayout.mediaWithPicker
        }
        return page.rawValue
    }

    private var currentSection: String { state.entry == nil ? section(for: state.page) : "Entry" }

    func resizeMediaIfNeeded() {
        guard isOpen, state.page == .media, state.entry == nil else { return }
        updateSection(currentSection, keyboard: false) {}
    }

    private func updateSection(_ section: String, keyboard: Bool, opening: Bool = false, _ update: () -> Void) {
        let animation = keyboard ? nil : opening ? Motion.notchOpen : Motion.notchSection
        guard let panel, let screen = panel.screen, timerDrag == nil else {
            withAnimation(animation, update)
            return
        }
        let compact = Pref.bool(Pref.notchCompact)
        let desired = NotchLayout.preferredHeight(section: section, compact: compact)
        var frame = panel.frame
        let top = frame.maxY
        frame.size.height = min(desired, max(0, top - screen.visibleFrame.minY))
        frame.origin.y = top - frame.height

        let change = {
            update()
            self.state.contentHeight = frame.height
            if keyboard, self.state.open { self.state.expanded = true }
        }
        if keyboard || !Motion.moves {
            resizeID += 1
            if frame != panel.frame { panel.setFrame(frame, display: false) }
            withAnimation(animation, change)
            return
        }
        // A second section of the same height uses the envelope of the resize already in flight.
        guard frame.height != state.contentHeight || opening && frame != panel.frame else {
            withAnimation(animation, change)
            return
        }
        resizeID += 1
        let id = resizeID
        // Size the window once to fit both presentations. SwiftUI animates the silhouette
        // within this canvas while laying out each page at its settled size.
        if frame.height > panel.frame.height { panel.setFrame(frame, display: false) }
        withAnimation(animation, change)
        guard frame.height < panel.frame.height else { return }
        // A replacement page can cancel a SwiftUI completion even when the target height
        // is unchanged. Trim the AppKit hit area independently once the spring has settled.
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.notchSettle) { [weak self, weak panel] in
            guard let self, let panel, self.panel === panel, resizeID == id, state.open else { return }
            if frame != panel.frame { panel.setFrame(frame, display: true) }
        }
    }

    func show(on screen: NSScreen? = nil, keyboard: Bool = false, atMenuButton: Bool = false, takeFocus: Bool = false) {
        guard let s = screen ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let compact = Pref.bool(Pref.notchCompact)
        let island = atMenuButton ? nil : islands?.frame(on: s)
        let cutout = island == nil ? s.nookConnection : islands?.connection(on: s)
        let button = island == nil && (atMenuButton || s.nookCutout == nil) ? AppModel.shared.status.buttonRect : nil
        func frameForSection(_ section: String) -> NSRect {
            NotchLayout.frame(visible: s.visibleFrame, cutout: cutout, compact: compact, button: button, section: section)
        }
        var frame = frameForSection(isOpen ? currentSection : Page.home.rawValue)
        guard frame.width > 0, frame.height > 0 else { return }
        if let panel {
            let host = panel.contentView as? NotchHost
            if panel.screen != s || panel.frame.minX != frame.minX || panel.frame.maxY != frame.maxY ||
                panel.frame.width != frame.width || host?.rootView.compact != compact ||
                host?.rootView.neck != (cutout?.width ?? 0) || host?.rootView.fromIsland != (island != nil) ||
                host?.rootView.neckOffset != (cutout?.midX ?? frame.midX) - frame.midX {
                hide(animated: false)
                frame = frameForSection(Page.home.rawValue)
            }
        }
        let wasOpen = state.open
        let mounting = panel == nil
        presentationID += 1
        let id = presentationID
        if !wasOpen { explicitlyOpened = false }
        cancelHover()
        if !wasOpen {
            state.entry = nil
            state.highlighted = nil
            state.hovered = nil
            state.notice = nil
            state.search = nil
            state.page = .home
        }
        state.open = true
        if panel == nil {
            state.expanded = keyboard
            state.contentHeight = frame.height
            let w = FloatingPanel()
            w.setFrame(frame, display: false)
            w.onScroll = { [weak self] in self?.swipeSections($0) == true }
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
            let content = NotchContent(state: state, neck: cutout?.width ?? 0, compact: compact,
                                       fromIsland: island != nil, neckOffset: (cutout?.midX ?? frame.midX) - frame.midX)
            let host = NotchHost(rootView: content)
            host.sizingOptions = []
            host.autoresizingMask = [.width, .height]
            host.frame = NSRect(origin: .zero, size: frame.size)
            if Pref.bool("float.edgeDrop") { host.registerForDraggedTypes(FloatDrop.types) }
            host.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, .activeAlways], owner: host, userInfo: nil))
            w.contentView = host
            panel = w
            if !keyboard && UserDefaults.standard.bool(forKey: "debugFrames") {
                let animated = Motion.moves
                FrameProbe.start("notch open", columns: ["top", "width", "progress", "motion"]) { [weak w] in
                    [Double(w?.frame.maxY ?? 0), Double(w?.frame.width ?? 0), FrameProbe.values["notch"] ?? 0, animated ? 1 : 0]
                }
            }
            host.layoutSubtreeIfNeeded()
            w.orderFrontRegardless()
            edge?.updateBridge()
        }
        panel?.ignoresMouseEvents = false
        if keyboard || takeFocus { takeKeyboardOwnership(immediately: keyboard) }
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
        if mounting && !keyboard {
            // Commit the collapsed view first so an initial pointer open cannot coalesce into
            // the host's first expanded frame. A later click or close supersedes this work.
            panel?.displayIfNeeded()
            DispatchQueue.main.async { [weak self] in
                guard let self, presentationID == id, state.open, !state.expanded else { return }
                withAnimation(Motion.notchOpen) { state.expanded = true }
            }
        } else if !mounting && (!wasOpen || keyboard || !state.expanded) {
            updateSection(currentSection, keyboard: keyboard, opening: !wasOpen) { state.expanded = true }
        }
        if !explicitlyOpened { after(6) { [weak self] in self?.hideIfOutside() } }
    }

    func hide(animated: Bool = true) {
        presentationID += 1
        resizeID += 1
        cancelHover()
        if let outside { NSEvent.removeMonitor(outside); self.outside = nil }
        if let inside { NSEvent.removeMonitor(inside); self.inside = nil }
        horizontal.cancel()
        timerDrag?.cancel()
        timerDrag = nil
        guard panel != nil else { return }
        noticeWork?.cancel()
        state.acceptsDrop = nil
        state.trayDrop = false
        state.open = false
        panel?.ignoresMouseEvents = true
        if animated {
            let id = presentationID
            withAnimation(Motion.exit, completionCriteria: .logicallyComplete) {
                state.expanded = false
            } completion: { [weak self] in
                guard let self, presentationID == id, !state.open else { return }
                unmount()
            }
        } else {
            state.expanded = false
            unmount()
        }
    }

    private func unmount() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        state.contentHeight = nil
        state.entry = nil
        state.highlighted = nil
        state.hovered = nil
        state.page = .home
        state.search = nil
        state.notice = nil
        edge?.updateBridge()
    }

    func trayTarget(_ sender: NSDraggingInfo) -> Bool {
        guard isOpen, owns(sender.draggingDestinationWindow), state.entry == nil else { return false }
        if state.page == .tray { return true }
        guard state.page == .home, let host = panel?.contentView as? NotchHost else { return false }
        let size = CGSize(width: host.bounds.width, height: state.contentHeight ?? host.bounds.height)
        let layout = NotchLayout.Content(size: size, compact: host.rootView.compact,
                                         attached: host.rootView.neck > 0, home: true)
        var point = host.convert(sender.draggingLocation, from: nil)
        if !host.isFlipped { point.y = host.bounds.height - point.y }
        return layout.homeTray?.contains(point) == true
    }

    private final class NotchHost: NSHostingView<NotchContent> {
        private var owner: NotchController { AppModel.shared.notch }
        private var drop: FloatDrop? { (AppModel.shared.tool("float") as? FloatTool)?.edge }
        private var swipe = NotchGesture()
        private var lastTarget: Bool?
        private var lastOperation: NSDragOperation = []

        override func mouseEntered(with event: NSEvent) {
            if owner.isOpen { owner.pending?.cancel() }
        }
        override func mouseExited(with event: NSEvent) {
            swipe = NotchGesture()
            owner.left()
        }
        override func scrollWheel(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            let fromTop = isFlipped ? point.y - bounds.minY : bounds.maxY - point.y
            let home = owner.state.page == .home
            let layout = NotchLayout.Content(size: bounds.size, compact: rootView.compact,
                                             attached: rootView.neck > 0, home: home)
            let band = layout.top + layout.tabs
            let eligible = owner.owns(window) && owner.isOpen && owner.swipeAvailable &&
                Pref.string(Pref.notchOpen) != "off" && owner.state.entry == nil &&
                owner.state.search == nil && !(window?.firstResponder is NSTextView) &&
                point.x >= bounds.minX && point.x <= bounds.maxX && fromTop >= 0 && fromTop <= band
            if swipe.update(with: event, eligible: eligible, toward: .up) { owner.closeBySwipe() }
            else { super.scrollWheel(with: event) }
        }
        override func wantsPeriodicDraggingUpdates() -> Bool { false }
        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            lastTarget = owner.trayTarget(sender)
            let op = drop?.draggingEntered(sender) ?? []
            lastOperation = op
            owner.state.acceptsDrop = op.isEmpty ? nil : true
            return op
        }
        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            // Read the pasteboard only when crossing between the Float and Tray targets.
            if owner.trayTarget(sender) != lastTarget { return draggingEntered(sender) }
            return lastOperation
        }
        override func draggingExited(_ sender: NSDraggingInfo?) {
            lastTarget = nil
            owner.state.acceptsDrop = nil
            drop?.draggingExited(sender)
            owner.left()
        }
        override func draggingEnded(_ sender: NSDraggingInfo) {
            lastTarget = nil
            owner.state.acceptsDrop = nil
            drop?.draggingEnded(sender)
        }
        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            lastTarget = nil
            owner.state.acceptsDrop = nil
            return drop?.performDragOperation(sender) == true
        }
    }
}
