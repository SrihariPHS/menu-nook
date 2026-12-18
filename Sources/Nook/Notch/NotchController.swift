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

/// Where something dragged onto the notch can go.
enum DropSpot: String, CaseIterable, Identifiable {
    case float, tray, airdrop
    var id: Self { self }
    var title: String { ["Float it", "Keep it", "AirDrop"][Self.allCases.firstIndex(of: self)!] }
    var detail: String { ["Play in a floating window", "Park it in the tray", "Send to a device nearby"][Self.allCases.firstIndex(of: self)!] }
    var symbol: String { ["pip.enter", "tray.and.arrow.down.fill", "dot.radiowaves.left.and.right"][Self.allCases.firstIndex(of: self)!] }
}

/// One panel, from the top edge of the screen. It exists only while open: the camera gap has its
/// own small tracking view (`FloatDrop`), so nothing covers a menu or observes the pointer when
/// the notch is shut. The window keeps one size while open and everything moves inside it, so no
/// animation waits on the window server; its clear areas let clicks through to what's behind.
final class NotchController {
    struct Place: Identifiable, Equatable {
        let id: String, name: String, symbol: String
        var group = 0
    }

    @Observable final class State {
        var page = "home"
        /// Which way the last page change went, so the new one arrives from that side.
        var direction: CGFloat = 1
        var open = false
        /// The animated target, 0 shut and 1 open.
        var progress: CGFloat = 0
        /// The whole hood, camera strip included.
        var size = CGSize(width: 780, height: 232)
        var rest = CGSize(width: 180, height: 32)
        var strip: CGFloat = 32
        var floating = false
        /// Everything but the camera's strip is drawn this much larger or smaller.
        var scale = CGFloat(min(1.2, max(0.85, Pref.double(Pref.notchScale))))
        /// A corner is in someone's hand, so the size follows it without easing.
        var sizing = false
        /// How far from the canvas's middle the camera is (screens aren't always symmetric).
        var pinned = false
        var keyboard = false
        var hovered: String?
        /// The line being typed; nil when the dock is showing.
        var line: String?
        var lineFailed: String?
        var notice: (text: String, symbol: String)?
        /// How far two fingers have dragged the page sideways.
        var pull: CGFloat = 0
        /// A drag is over the notch: what it can become, and the spot under the pointer.
        var offers: Set<DropSpot> = []
        var spot: DropSpot?
        /// Bumped when a tool with a text field should take the keyboard.
        var focus = 0
    }

    @Observable final class Tray {
        private let store: JSONStore<FileTray>
        private(set) var saveFailed = false
        var items: FileTray {
            didSet {
                guard items.files != oldValue.files || items.selected != oldValue.selected else { return }
                do { try store.save(items); saveFailed = false }
                catch { saveFailed = true }
            }
        }

        init(store: JSONStore<FileTray> = .appSupport("tray")) {
            self.store = store
            items = store.load().value ?? FileTray()
        }
    }

    static let canvas = CGSize(width: 1120, height: 800)
    /// The dock floats this far below the hood.
    static let dockGap: CGFloat = 9
    static let dockHeight: CGFloat = 50

    let state = State()
    let tray = Tray()
    private(set) var islands: IslandShelf?
    private var panel: FloatingPanel?
    private var host: NotchHost? { panel?.contentView as? NotchHost }
    private var token = 0
    private var pending: DispatchWorkItem?
    private var noticeWork: DispatchWorkItem?
    private var timerDrag: PullDragSession?
    private var monitors: [Any] = []
    private var dragWork: DispatchWorkItem?
    private var beforeDrag: (page: String, opened: Bool)?

    var isOpen: Bool { state.open }
    var screen: NSScreen? { panel?.screen }
    func owns(_ window: NSWindow?) -> Bool { window != nil && window === panel }
    private var edge: FloatDrop? { (AppModel.shared.tool("float") as? FloatTool)?.edge }
    /// Tools that zoom out of their button start here.
    var anchor: NSRect? {
        guard let hood = hoodRect else { return nil }
        return NSRect(x: hood.midX - 23, y: hood.maxY - state.strip - 40, width: 46, height: 40)
    }

    // MARK: Places

    static let home = Place(id: "home", name: "Home", symbol: "house.fill")
    private static let order = ["timer", "book", "plan", "clipboard", "tray", "float", "media", "feeds", "inbox",
                                "awake", "stats", "mirror", "speak", "wisdom", "minicast", "clean"]

    /// Home, then every tool that is switched on, in three quiet groups.
    static var places: [Place] {
        let model = AppModel.shared
        return [home] + order.compactMap { id in
            let group = ["awake", "stats", "mirror", "speak", "wisdom", "minicast", "clean"].contains(id) ? 2 : 1
            switch id {
            case "tray": return Place(id: id, name: "Tray", symbol: "tray.fill", group: group)
            case "media": return Place(id: id, name: "Music", symbol: "music.note", group: group)
            default:
                guard let tool = model.tool(id), tool.showsTile else { return nil }
                return Place(id: id, name: tool.name, symbol: tool.symbol, group: group)
            }
        }
    }

    static func place(_ id: String) -> Place? { places.first { $0.id == id } ?? extras.first { $0.id == id } }
    /// Pages reached from Home rather than the dock.
    private static let extras = [Place(id: "sky", name: "Weather", symbol: "cloud.sun.fill"),
                                 Place(id: "look", name: "Look", symbol: "slider.horizontal.3"),
                                 Place(id: "drop", name: "Drop it", symbol: "arrow.down.circle.fill")]
    /// What `nook notch <name>` accepts. It runs in the CLI too, so it can't ask the app.
    static let commands = ["home", "sky", "look", "tray", "media", "task", "note", "today"]

    // MARK: Geometry (screen coordinates)

    private var hoodRect: NSRect? {
        guard let f = panel?.frame else { return nil }
        let size = state.open ? state.size : state.rest
        return NSRect(x: f.midX - size.width / 2, y: f.maxY - size.height, width: size.width, height: size.height)
    }
    private var hotRect: NSRect? {
        guard var r = hoodRect else { return nil }
        guard state.open else { return r }
        // The dock can be wider than a small page; the pointer crosses the gap without closing it.
        let dock = Self.dockGap + Self.dockHeight * state.scale
        r = NSRect(x: r.minX, y: r.minY - dock, width: r.width, height: r.height + dock)
        let width = max(r.width, dockWidth * state.scale)
        return NSRect(x: r.midX - width / 2, y: r.minY, width: width, height: r.height).insetBy(dx: -10, dy: -8)
    }
    private var dockWidth: CGFloat { CGFloat(Self.places.count + 1) * 37 + 46 }

    func configureIslands(on screens: [NSScreen], mode: String, integrateCamera: Bool = false) {
        islands?.stop()
        let effective = screens.filter { integrateCamera && $0.nookCutout != nil ? Pref.bool(Pref.notchActivity) : mode != "never" }
        islands = effective.isEmpty ? nil : IslandShelf(screens: effective, always: mode == "always", integrateCamera: integrateCamera)
        edge?.updateBridge()
    }

    // MARK: Hover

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
        guard Pref.string(Pref.notchOpen) == "hover", timerDrag == nil, NSEvent.pressedMouseButtons == 0 else { return }
        if state.open {
            if self.screen == screen { cancelHover() }
            return
        }
        let point = pointer()
        guard NotchLayout.hoverHit(point, in: hoverTarget(on: screen, fromIsland: fromIsland)), !hoverIsBlocked(at: point) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let arrival = event.flatMap { $0.type == .mouseMoved ? NotchGesture.hoverArrival(deltaX: $0.deltaX, deltaY: $0.deltaY) : nil }
        var elapsed = 0.0
        if let current = dwell, current.screen == screen, current.island == fromIsland {
            // Entry events carry no motion. The first useful moved event can refine the deadline,
            // measured from arrival even if move events keep coming.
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
            guard NotchLayout.hoverHit(point, in: hoverTarget(on: screen, fromIsland: fromIsland)), !hoverIsBlocked(at: point),
                  Pref.string(Pref.notchOpen) == "hover", NSEvent.pressedMouseButtons == 0,
                  timerDrag == nil, !AppModel.shared.folder.isOpen else { return }
            show(on: screen)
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
        after(0.28) { [weak self] in self?.hideIfOutside() }
    }

    private func hideIfOutside(click: Bool = false) {
        guard state.open, timerDrag == nil, beforeDrag == nil, click || (!state.pinned && state.line == nil) else { return }
        let p = NSEvent.mouseLocation
        guard !NotchLayout.hoverHit(p, in: hotRect), !NotchLayout.hoverHit(p, in: panel?.screen?.nookCutout),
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

    // MARK: Clicks and pulls from the camera

    private var swipeAvailable: Bool { timerDrag == nil && NSEvent.pressedMouseButtons == 0 && beforeDrag == nil }
    var canSwipeOpen: Bool { !state.open && swipeAvailable && !AppModel.shared.folder.isOpen && Pref.string(Pref.notchOpen) == "hover" }
    func openBySwipe(on screen: NSScreen) { if canSwipeOpen { show(on: screen) } }

    private func closeBySwipe() {
        let point = NSEvent.mouseLocation
        if let screen {
            // The pointer is still on the camera: don't open straight back up.
            hoverBlockedIn = [hoverTarget(on: screen, fromIsland: true), hoverTarget(on: screen, fromIsland: false)]
                .compactMap { $0 }.first { NotchLayout.hoverHit(point, in: $0) }
        }
        hide()
    }

    func clickTopEdge(on screen: NSScreen?, modifiers: NSEvent.ModifierFlags) {
        let model = AppModel.shared
        if modifiers.contains(.option), let bar = model.tool("menubar") as? MenuBarTool, bar.sections.isOn {
            hide(animated: false)
            model.folder.closePanel()
            bar.toggle(all: true, reason: .click)
        } else {
            clickLauncher(on: screen)
        }
    }

    /// A click pins a hover preview open and takes the keyboard. A second click closes it.
    func clickLauncher(on screen: NSScreen?) {
        AppModel.shared.folder.closePanel()
        let keyboard = NSApp.currentEvent?.type == .keyDown
        if isOpen, screen == nil || self.screen == screen {
            if state.pinned { hide(animated: !keyboard) } else { pin() }
        } else {
            show(on: screen, keyboard: keyboard, takeFocus: true)
        }
    }

    /// Press the camera and pull: a timer comes away in your hand, length growing as you go down.
    func pullTimer(from point: NSPoint) -> PullDragSession? {
        guard let timer = AppModel.shared.tool("timer") as? TimerTool, let screen = screen ?? NSScreen.screens.first(where: { $0.frame.contains(point) }) else { return nil }
        let top = screen.nookConnection?.minY ?? screen.visibleFrame.maxY
        return startTimerDrag(timer, from: NSRect(x: point.x - 1, y: min(point.y, top), width: 2, height: 2))
    }

    func startTimerDrag(_ timer: TimerTool, from origin: NSRect) -> PullDragSession {
        cancelHover()
        let session = PullDragSession.timer(timer, origin: origin, showFolder: false)
        timerDrag = session
        return session
    }

    func endTimerDrag() {
        timerDrag = nil
        after(1.6) { [weak self] in self?.hideIfOutside() }
    }

    // MARK: Pages

    func pin() {
        cancelHover()
        state.pinned = true
        panel?.makeKey()
    }

    /// Everything that opens a tool, from the dock, a shortcut, the CLI or another tool, ends here.
    func select(_ id: String, focusInput: Bool = false, keyboard: Bool = false) {
        guard Self.place(id) != nil else { return }
        if !state.open { show(keyboard: keyboard, takeFocus: true) }
        pin()
        if focusInput {
            AppModel.shared.folder.model.focusRequest += 1
            state.focus += 1
        }
        go(to: id, keyboard: keyboard)
    }

    private func go(to id: String, keyboard: Bool = false) {
        guard state.page != id else { return }
        if state.line != nil { endLine() }
        panel?.makeFirstResponder(nil)
        let ids = Self.places.map(\.id)
        state.direction = (ids.firstIndex(of: id) ?? 0) >= (ids.firstIndex(of: state.page) ?? 0) ? 1 : -1
        noticeWork?.cancel()
        withAnimation(keyboard ? .easeOut(duration: 0.1) : Motion.page) {
            state.notice = nil
            state.pull = 0
            state.page = id
        }
    }

    func back() { go(to: "home") }

    /// What the dock and Home do with a click. A few tools act at once instead of opening.
    func activate(_ id: String, keyboard: Bool = false) {
        let model = AppModel.shared, float = model.tool("float") as? FloatTool
        switch id {
        case "task": select("plan", focusInput: true, keyboard: keyboard); (model.tool("plan") as? PlanTool)?.tab = .todo
        case "note": select("plan", focusInput: true, keyboard: keyboard); (model.tool("plan") as? PlanTool)?.tab = .note
        case "today": select("plan", keyboard: keyboard)
        case "settings":
            let page = model.tool(state.page) != nil ? state.page : "notch"
            hide()
            model.settings.show(page)
        case "book" where (model.tool("book") as? BookTool)?.state.current != nil:
            hide()
            model.tool("book")?.click(from: anchor)
        case "float" where NSEvent.modifierFlags.contains(.option):
            if let url = FloatTool.clipboardLink(), float?.open(url, from: anchor) == true { hide() } else { select(id, keyboard: keyboard) }
        case "feeds" where NSEvent.modifierFlags.contains(.option):
            hide()
            float?.toggleFeed(FeedsTool.clickedSite, from: anchor)
        default: select(id, focusInput: ["float", "clipboard"].contains(id), keyboard: keyboard)
        }
    }

    /// A page reports how big it is; the hood flows to fit it.
    func fit(_ id: String, _ size: CGSize) {
        guard id == state.page, size.width > 40, size.height > 20 else { return }
        let limit = Self.canvas.height - Self.dockHeight * state.scale - 70
        let new = CGSize(width: min(size.width, Self.canvas.width - 60), height: min(size.height, limit))
        guard abs(new.width - state.size.width) > 0.5 || abs(new.height - state.size.height) > 0.5 else { return }
        // Before it opens the hood has no size to animate from.
        withAnimation(state.progress == 0 || state.keyboard || state.sizing ? nil : Motion.page) { state.size = new }
        host?.updateHotArea(hotRect)
    }

    /// `live`: a corner is being dragged. Saved once it is let go.
    func resize(to scale: CGFloat, live: Bool) {
        let new = (min(1.2, max(0.85, scale)) * 100).rounded() / 100
        if new != state.scale {
            if live, Int((new * 20).rounded(.down)) != Int((state.scale * 20).rounded(.down)) || new == 1 { Haptic.tick(major: new == 1 || new == 1.2 || new == 0.85) }
            state.sizing = live
            withAnimation(live ? nil : Motion.page) { state.scale = new }
        }
        if !live { state.sizing = false; UserDefaults.standard.set(Double(new), forKey: Pref.notchScale) }
    }

    func confirm(_ text: String, symbol: String = "checkmark") {
        noticeWork?.cancel()
        withAnimation(Motion.page) { state.notice = (text, symbol) }
        AccessibilityNotification.Announcement(text).post()
        let work = DispatchWorkItem { [weak self] in withAnimation(Motion.page) { self?.state.notice = nil } }
        noticeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.9, execute: work)
    }

    func receiveFiles(_ urls: [URL], on screen: NSScreen?) {
        tray.items.add(urls)
        if !isOpen { show(on: screen) }
        go(to: "tray")
        confirm(urls.count == 1 ? "Kept in the tray" : "\(urls.count) files kept", symbol: "tray.fill")
        after(4) { [weak self] in self?.hideIfOutside() }
    }

    /// A line of wisdom arriving by itself. It never takes the keyboard, and it leaves on its own
    /// unless the pointer comes to it.
    func showWhisper(stays: Bool) {
        if !isOpen { show(page: "whisper") }
        guard state.page == "whisper" else { return }
        if stays { state.pinned = true; return }
        after(11) { [weak self] in self?.hideIfOutside() }
    }

    // MARK: The line

    static var lineNames: [(name: String, id: String)] {
        places.flatMap { p in [(p.name.lowercased(), p.id)] + (aliases[p.id] ?? []).map { ($0, p.id) } }
    }
    private static let aliases = ["feeds": ["twitter"], "inbox": ["mail", "email"], "clipboard": ["copied", "paste"], "book": ["read", "pdf"],
                                  "awake": ["caffeine", "amphetamine"], "minicast": ["phone", "android"], "mirror": ["camera"], "media": ["spotify", "song"],
                                  "wisdom": ["quote"], "plan": ["todos", "tasks", "notes", "today", "calendar"], "clean": ["keyboard"], "stats": ["cpu", "memory"],
                                  "float": ["video", "youtube"]]

    func beginLine(_ text: String) {
        guard state.open else { return }
        pin()
        state.lineFailed = nil
        withAnimation(Motion.page) { state.line = text }
    }

    func endLine() {
        panel?.makeFirstResponder(nil)
        withAnimation(Motion.page) { state.line = nil; state.lineFailed = nil }
    }

    func commitLine() {
        guard let line = state.line, let command = QuickCommand.parse(line, tools: Self.lineNames, now: .now) else { return endLine() }
        let model = AppModel.shared
        switch command {
        case .timer(let input, let name):
            guard let timers = model.tool("timer") as? TimerTool else { return }
            if let problem = timers.submit(line.lowercased().hasPrefix("timer ") ? String(line.dropFirst(6)) : line, mode: .once) {
                state.lineFailed = problem
                return
            }
            _ = input
            endLine()
            confirm(name.isEmpty ? "Timer started" : "\(name) started", symbol: "timer")
        case .link(let url):
            guard let tool = model.tool("float") as? FloatTool, tool.open(url.absoluteString, from: anchor) else { state.lineFailed = "Float can’t open that link"; return }
            hide()
        case .tool(let id):
            endLine()
            activate(id)
        case .note(let text):
            guard (model.tool("plan") as? PlanTool)?.add(text, kind: .note) != nil else { return }
            endLine()
            confirm("Note kept", symbol: "note.text")
        case .todo:
            let text = ["todo ", "task ", "todo: ", "task: "].first { line.lowercased().hasPrefix($0) }.map { String(line.dropFirst($0.count)) } ?? line
            guard (model.tool("plan") as? PlanTool)?.add(text, kind: .todo) != nil else { return }
            endLine()
            confirm("Added to Plan", symbol: "checklist")
        }
    }

    // MARK: Keys

    private func key(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let field = panel?.firstResponder as? NSTextView
        if field?.hasMarkedText() == true { return false }
        if event.keyCode == 53 {
            if state.line != nil { endLine() }
            else if state.page != "home" { back() }
            else { hide() }
            return true
        }
        if flags == .command, let k = event.charactersIgnoringModifiers?.lowercased() {
            if k == "," { activate("settings"); return true }
            if k == "l", field == nil || state.line != nil { activate("float", keyboard: true); return true }
            if k == "f", state.page == "home" { beginLine(""); return true }
            if field == nil, k == "t" || k == "n" { activate(k == "t" ? "task" : "note", keyboard: true); return true }
            if state.page == "tray", field == nil, k == "z" { if !event.isARepeat { tray.items.undoRemoval() }; return true }
            if let n = Int(k), n >= 1 {
                let places = Self.places
                if places.indices.contains(n - 1) { select(places[n - 1].id, keyboard: true) }
                return true
            }
            return false
        }
        guard field == nil else {
            if state.line != nil, event.keyCode == 36 || event.keyCode == 76 {
                if !event.isARepeat { commitLine() }
                return true
            }
            return false
        }
        if state.page == "tray", flags.isEmpty, let file = tray.items.selected {
            switch event.keyCode {
            case 51, 117: if !event.isARepeat { withAnimation(Motion.layout) { tray.items.remove(file) } }; return true
            case 123, 124: withAnimation(Motion.hover) { tray.items.moveSelection(by: event.keyCode == 123 ? -1 : 1) }; return true
            case 49: QuickLook.toggle(file); return true
            default: break
            }
        }
        if flags == .option, [123, 124].contains(event.keyCode), state.page == "home", let book = AppModel.shared.tool("book") as? BookTool, book.swipesOnTile {
            book.step(event.keyCode == 123 ? -1 : 1, animated: true)
            return true
        }
        if flags.isEmpty, [123, 124].contains(event.keyCode), state.page != "stats" {
            step(event.keyCode == 123 ? -1 : 1, keyboard: true)
            return true
        }
        // Typing anywhere writes a line. Pages with keys of their own keep them.
        if flags.isSubset(of: [.shift]), !["clean", "mirror"].contains(state.page), let text = event.characters, let first = text.unicodeScalars.first,
           CharacterSet.alphanumerics.contains(first) {
            beginLine(text)
            return true
        }
        return false
    }

    private func step(_ by: Int, keyboard: Bool = false) {
        let ids = Self.places.map(\.id)
        let i = (ids.firstIndex(of: state.page) ?? 0) + by
        guard ids.indices.contains(i) else { return }
        if !keyboard { Haptic.tick(major: false) }
        go(to: ids[i])
    }

    // MARK: Two fingers

    private var swipe: SectionSwipe?
    private var swipeTile: (any NookTool)?
    private var upward = NotchGesture()
    private var momentum = false

    /// Sideways changes page, following the fingers; up puts the notch away. Whatever is under the
    /// fingers comes first: Book's shelf, the dial, a list that still has somewhere to scroll.
    private func scroll(_ event: NSEvent) -> Bool {
        guard isOpen, let host, event.hasPreciseScrollingDeltas else { return false }
        if !event.momentumPhase.isEmpty { return momentum }
        let hit = host.hitTest(event.locationInWindow)
        if event.phase == .began {
            momentum = false
            endSwipe(cancelled: true)
            let tile = (hit as? TileCatcher.CatcherView)?.handlers?.id
            swipeTile = tile.flatMap { AppModel.shared.tool($0) }.flatMap { $0.swipesOnTile ? $0 : nil }
            let claimed = hit is ScrollCatcher.Catcher || Self.scrollsSideways(hit)
            swipe = swipeTile != nil || (!claimed && state.line == nil && swipeAvailable) ? SectionSwipe() : nil
        }
        let free = !Self.scrollsVertically(hit) && state.line == nil && Pref.string(Pref.notchOpen) != "off" && swipeAvailable
        if upward.update(with: event, eligible: free, toward: .up) {
            endSwipe(cancelled: true)
            closeBySwipe()
            return true
        }
        guard var move = swipe else { return false }
        switch event.phase {
        case .began, .changed:
            move.move(x: event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX, y: event.scrollingDeltaY)
            swipe = move
            guard move.horizontal else { return false }
            if let swipeTile { swipeTile.tileSwipe(drag: move.distance) }
            else if Motion.moves { state.pull = 90 * tanh(move.distance / 260) }
            return true
        case .ended, .cancelled:
            momentum = move.horizontal
            endSwipe(cancelled: event.phase == .cancelled)
            return move.horizontal
        default: return false
        }
    }

    private func endSwipe(cancelled: Bool) {
        guard let move = swipe else { return }
        let tile = swipeTile
        (swipe, swipeTile) = (nil, nil)
        guard move.horizontal else { return }
        let by = cancelled ? 0 : move.step
        if let tile { tile.tileSwipeEnded(drag: by == 0 ? 0 : move.distance, flick: CGFloat(-by * 6)); return }
        let ids = Self.places.map(\.id)
        if by != 0, ids.indices.contains((ids.firstIndex(of: state.page) ?? 0) + by) { step(by) }
        withAnimation(Motion.page) { state.pull = 0 }
    }

    private static func scrollsSideways(_ view: NSView?) -> Bool {
        guard let scroll = view as? NSScrollView ?? view?.enclosingScrollView, let doc = scroll.documentView else { return false }
        return doc.frame.width > scroll.contentSize.width + 1
    }
    private static func scrollsVertically(_ view: NSView?) -> Bool {
        guard let scroll = view as? NSScrollView ?? view?.enclosingScrollView, let doc = scroll.documentView else { return false }
        return doc.frame.height > scroll.contentSize.height + 1
    }

    // MARK: Show and hide

    func toggle(on screen: NSScreen? = nil, keyboard: Bool = false) {
        if state.open && (screen == nil || self.screen == screen) { hide(animated: !keyboard) }
        else { show(on: screen, keyboard: keyboard) }
    }

    func show(on screen: NSScreen? = nil, keyboard: Bool = false, takeFocus: Bool = false, page: String = "home") {
        guard let s = screen ?? self.screen ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        AppModel.shared.folder.closePanel()
        if panel != nil, panel?.screen != s { hide(animated: false) }
        cancelHover()
        token += 1
        let id = token, wasOpen = state.open, fresh = panel == nil
        if !wasOpen {
            state.pinned = false
            state.line = nil
            state.notice = nil
            state.hovered = nil
            state.pull = 0
            state.page = page
        }
        state.open = true
        state.keyboard = keyboard
        if fresh { mount(on: s) }
        host?.updateHotArea(hotRect)
        if keyboard || takeFocus { pin() }
        installMonitors()
        if Pref.bool(Pref.weather) { WeatherStore.shared.refreshIfStale() }
        if !wasOpen {
            let open = { [state] in
                // A shortcut is used too often to be made to wait.
                withAnimation(keyboard ? nil : Motion.notchOpen) { state.progress = 1 }
            }
            if fresh && !keyboard {
                // Commit the closed frame first, so the first thing drawn is the camera's own shape.
                panel?.displayIfNeeded()
                DispatchQueue.main.async { [weak self] in
                    guard let self, token == id, state.open else { return }
                    open()
                }
            } else { open() }
        }
        if !state.pinned { after(5) { [weak self] in self?.hideIfOutside() } }
    }

    private func mount(on s: NSScreen) {
        let cutout = s.nookConnection
        let island = islands?.frame(on: s)
        let mid = cutout?.midX ?? s.frame.midX
        let top = cutout == nil ? s.visibleFrame.maxY - 6 : s.frame.maxY
        let size = CGSize(width: min(Self.canvas.width, s.frame.width), height: min(Self.canvas.height, top - s.visibleFrame.minY))
        state.floating = cutout == nil
        state.scale = CGFloat(min(1.2, max(0.85, Pref.double(Pref.notchScale))))
        state.strip = cutout.map(\.height) ?? 38
        // It grows out of whatever is there: the bare camera, the camera and its wings, or the island.
        state.rest = island.map { CGSize(width: $0.width, height: cutout == nil ? $0.height : top - $0.minY) }
            ?? cutout.map(\.size) ?? NotchLayout.islandSize
        let w = FloatingPanel()
        w.setFrame(NSRect(x: (mid - size.width / 2).rounded(), y: top - size.height, width: size.width, height: size.height), display: false)
        w.onScroll = { [weak self] in self?.scroll($0) == true }
        w.onKey = { [weak self] in self?.key($0) == true }
        w.onEscape = { [weak self] in self?.hide() }
        w.onClose = { [weak self] in self?.hide() }
        w.onPaste = { [weak self] in
            guard let self, state.line == nil, Pref.bool(Pref.floatShow), let url = FloatTool.clipboardLink(),
                  let float = AppModel.shared.tool("float") as? FloatTool, float.open(url, from: anchor) else { return false }
            hide()
            return true
        }
        w.level = .nookShelf
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        w.title = "Nook Notch"
        let host = NotchHost(rootView: NotchRoot(state: state))
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        if Pref.bool("float.edgeDrop") { host.registerForDraggedTypes(FloatDrop.types) }
        w.contentView = host
        panel = w
        if UserDefaults.standard.bool(forKey: "debugFrames") {
            let animated = Motion.moves
            FrameProbe.start("notch open", columns: ["top", "width", "progress", "motion"]) { [weak w] in
                [Double(w?.frame.maxY ?? 0), Double(w?.frame.width ?? 0), FrameProbe.values["notch"] ?? 0, animated ? 1 : 0]
            }
        }
        host.layoutSubtreeIfNeeded()
        w.orderFrontRegardless()
        edge?.updateBridge()
    }

    private func installMonitors() {
        guard monitors.isEmpty else { return }
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.hideIfOutside(click: true) }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return }
                if event.window === self.panel { if !self.state.pinned { self.pin() } }
                else { self.hideIfOutside(click: true) }
            }
            return event
        }) { monitors.append(m) }
    }

    func hide(animated: Bool = true) {
        token += 1
        cancelHover()
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        (swipe, swipeTile) = (nil, nil)
        dragWork?.cancel()
        beforeDrag = nil
        timerDrag?.cancel()
        timerDrag = nil
        guard panel != nil else { return }
        noticeWork?.cancel()
        QuickLook.close()
        state.open = false
        state.pinned = false
        host?.updateHotArea(nil)
        if panel?.isKeyWindow == true { panel?.resignKey() }
        guard animated else {
            state.progress = 0
            return unmount()
        }
        let id = token
        withAnimation(Motion.notchClose, completionCriteria: .logicallyComplete) {
            state.progress = 0
            state.line = nil
        } completion: { [weak self] in
            guard let self, token == id, !state.open else { return }
            unmount()
        }
    }

    private func unmount() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        state.page = "home"
        state.line = nil
        state.notice = nil
        state.offers = []
        state.spot = nil
        state.hovered = nil
        edge?.updateBridge()
    }

    // MARK: Drops

    /// Something is being dragged over the camera, the island or the open notch.
    func dragOver(_ sender: NSDraggingInfo, on screen: NSScreen?) -> NSDragOperation {
        dragWork?.cancel()
        let offers = FloatDrop.offers(sender.draggingPasteboard, internalDrag: sender.draggingSource != nil)
        let operation = FloatDrop.operation(sender)
        guard Pref.bool("float.edgeDrop"), !offers.isEmpty, !operation.isEmpty else { return [] }
        if beforeDrag == nil {
            beforeDrag = (state.open ? state.page : "home", state.open)
            if !state.open { show(on: screen, page: "drop") } else { go(to: "drop") }
        }
        state.offers = offers
        let spot = spot(at: sender) ?? DropSpot.allCases.first(where: offers.contains)
        if spot != state.spot {
            if state.spot != nil { Haptic.tick(major: false) }
            withAnimation(Motion.hover) { state.spot = spot }
        }
        return spot.map { offers.contains($0) } == true ? operation : []
    }

    private func spot(at sender: NSDraggingInfo) -> DropSpot? {
        guard owns(sender.draggingDestinationWindow), let hood = hoodRect, let window = panel else { return nil }
        let x = window.convertPoint(toScreen: sender.draggingLocation).x
        let i = Int((x - hood.minX) / (hood.width / CGFloat(DropSpot.allCases.count)))
        return DropSpot.allCases[min(max(i, 0), DropSpot.allCases.count - 1)]
    }

    /// Moving from the camera into the notch leaves one window for another, so wait a moment.
    func dragLeft() {
        dragWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let before = beforeDrag else { return }
            beforeDrag = nil
            state.offers = []
            state.spot = nil
            if before.opened { go(to: before.page) } else { hide() }
        }
        dragWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: work)
    }

    func dropped(_ sender: NSDraggingInfo) -> Bool {
        dragWork?.cancel()
        guard let spot = state.spot, state.offers.contains(spot) else { dragLeft(); return false }
        let urls = FloatDrop.urls(sender.draggingPasteboard)
        let screen = sender.draggingDestinationWindow?.screen
        beforeDrag = nil
        state.offers = []
        state.spot = nil
        guard !urls.isEmpty else { hide(); return false }
        Haptic.tick(major: true)
        switch spot {
        case .tray: receiveFiles(urls, on: screen)
        case .airdrop:
            hide()
            AirDrop.send(urls)
        case .float:
            hide()
            (AppModel.shared.tool("float") as? FloatTool)?.edge?.float(urls)
        }
        return true
    }
}

enum AirDrop {
    static func send(_ urls: [URL]) {
        guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else {
            NSSound.beep()
            return
        }
        NSApp.activate()
        service.perform(withItems: urls)
    }
}

/// The notch's view. Clear parts of the window belong to whatever is behind them.
final class NotchHost: NSHostingView<NotchRoot> {
    private var owner: NotchController { AppModel.shared.notch }
    private var hot: NSTrackingArea?

    required init(rootView: NotchRoot) { super.init(rootView: rootView) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func updateHotArea(_ rect: NSRect?) {
        if let hot { removeTrackingArea(hot) }
        hot = nil
        guard let rect, let window else { return }
        let area = NSTrackingArea(rect: convert(window.convertFromScreen(rect), from: nil), options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: ["hot": true])
        addTrackingArea(area)
        hot = area
    }

    override func mouseEntered(with event: NSEvent) {
        if event.trackingArea === hot { if owner.isOpen { owner.cancelHover() } } else { super.mouseEntered(with: event) }
    }
    override func mouseExited(with event: NSEvent) {
        if event.trackingArea === hot { owner.left() } else { super.mouseExited(with: event) }
    }

    override func wantsPeriodicDraggingUpdates() -> Bool { false }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { owner.dragOver(sender, on: window?.screen) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { owner.dragOver(sender, on: window?.screen) }
    override func draggingExited(_ sender: NSDraggingInfo?) { owner.dragLeft() }
    override func draggingEnded(_ sender: NSDraggingInfo) { owner.dragLeft() }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { owner.dropped(sender) }
}
