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
        NotchLayout.cutout(screen: frame, left: auxiliaryTopLeftArea, right: auxiliaryTopRightArea,
                          top: NotchLayout.depth(safe: safeAreaInsets.top, menuBar: frame.maxY - visibleFrame.maxY))
    }
}

/// Where something dragged onto the notch can go.
enum DropSpot: String, CaseIterable, Identifiable {
    case float, tray, airdrop
    var id: Self { self }
    var title: String { ["Play it", "Keep it", "AirDrop"][Self.allCases.firstIndex(of: self)!] }
    var detail: String { ["Play in a floating window", "Save it in the tray", "Send to a nearby device"][Self.allCases.firstIndex(of: self)!] }
    static let width = 572.0, gap = 10.0
    /// Only what this drag can become, the likeliest largest and in the middle, under your hand. A
    /// video is nearly always dragged here to be played.
    static func spots(_ offers: Set<DropSpot>) -> [(spot: DropSpot, width: Double)] {
        let all = allCases.filter(offers.contains), small = all.count == 3 ? 112.0 : 180.0
        guard let main = all.first else { return [] }
        let rest = all.dropFirst().map { (spot: $0, width: small) }
        return [(main, width - rest.reduce(0) { $0 + $1.width + gap })] + rest
    }
    var symbol: String { ["pip.enter", "tray.and.arrow.down.fill", "dot.radiowaves.left.and.right"][Self.allCases.firstIndex(of: self)!] }
}

/// One panel, from the top edge of the screen. It exists only while open: the camera gap has its
/// own small tracking view (`FloatDrop`), so nothing covers a menu or observes the pointer when
/// the notch is shut. The window keeps one size while open and everything moves inside it, so no
/// animation waits on the window server; its clear areas let clicks through to what's behind.
final class NotchController: NSObject {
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
        /// Open, and the page's parts may come in.
        var arrived = false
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
        /// A new field for every line, so one typed while the last is still fading gets the keyboard.
        var lineTurn = 0
        var notice: (text: String, symbol: String)?
        /// A drag is over the notch: what it can become, and the spot under the pointer.
        var offers: Set<DropSpot> = []
        var spot: DropSpot?
        /// Bumped when a tool with a text field should take the keyboard.
        var focus = 0
        /// Bumped when the strip is arranged, so it is drawn again.
        var arranged = 0
        /// The tool Settings was opened from.
        var about: String?
        /// The part of Settings asked for.
        var part: SettingsPage.Part?
        /// How far through the welcome, whether it is still going, and what you have tried in it.
        var step = 0
        var touring = false
        var tried: Set<String> = []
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

    static let canvas = CGSize(width: 1200, height: 800)
    /// The dock floats this far below the hood.
    static let dockGap: CGFloat = 9
    static var dockHeight: CGFloat { Strip.side + 16 }

    let state = State()
    let undo = LookUndo()
    let tray = Tray()
    private(set) var islands: IslandShelf?
    private var panel: FloatingPanel?
    /// The screen it was built for: size and camera differ from one to the next.
    private var home: NSScreen?
    private var host: NotchHost? { panel?.contentView as? NotchHost }
    private var token = 0
    private var pending: DispatchWorkItem?
    private var noticeWork: DispatchWorkItem?
    private var timerDrag: PullDragSession?
    private var monitors: [Any] = []
    private var dragWork: DispatchWorkItem?
    private var aim: DispatchWorkItem?
    private var retire: DispatchWorkItem?
    private var beforeDrag: (page: String, opened: Bool)?
    /// Up, down and Return, by page or by the Home tile under the pointer (`keyTile`).
    var keys: [String: PageKeys] = [:]
    var keyTile: String?
    /// Where the pointer was when a swipe last turned the page. While it stays there, another
    /// swipe turns another page, whatever has arrived underneath.
    private var turnedAt: NSPoint?

    var isOpen: Bool { state.open }
    /// Tools open here rather than in the old folder whenever there is a notch, or an island, to open.
    var leads: Bool {
        guard Pref.string(Pref.notchOpen) != "off", !FrameProbe.isOn else { return false }
        return state.open || NSScreen.screens.contains { $0.nookCutout != nil } || Pref.string(Pref.island) != "never"
    }
    var screen: NSScreen? { panel?.isVisible == true ? panel?.screen : nil }
    func owns(_ window: NSWindow?) -> Bool { window != nil && window === panel }
    private var edge: FloatDrop? { (AppModel.shared.tool("float") as? FloatTool)?.edge }
    /// Tools that zoom out of their button start here.
    var anchor: NSRect? {
        guard let hood = hoodRect else { return nil }
        return NSRect(x: hood.midX - 23, y: hood.maxY - state.strip - 40, width: 46, height: 40)
    }

    // MARK: Places

    static let home = Place(id: "home", name: "Home", symbol: "house.fill")

    /// Home, then the strip in your order.
    static var places: [Place] { [home] + Strip.order.filter(Strip.isOn).compactMap(made) }
    /// Every place that can be opened, in the strip or not.
    private static var reachable: [Place] { [home] + Strip.order.filter(Strip.reachable).compactMap(made) }

    static func made(_ id: String) -> Place? {
        // Until you arrange it yourself, a line parts the everyday tools from the rest.
        let group = Strip.arranged ? 1 : ["awake", "stats", "mirror", "speak", "wisdom", "flick", "minicast", "clean"].contains(id) ? 2 : 1
        switch id {
        case "tray": return Place(id: id, name: "Tray", symbol: "tray.fill", group: group)
        case "media": return Place(id: id, name: "Music", symbol: "music.note", group: group)
        default: return AppModel.shared.tool(id).map { Place(id: id, name: $0.name, symbol: $0.symbol, group: group) }
        }
    }

    static func place(_ id: String) -> Place? { reachable.first { $0.id == id } ?? extras.first { $0.id == id } }
    /// Pages reached from Home rather than the dock.
    private static let extras = [Place(id: "sky", name: "Weather", symbol: "cloud.sun.fill"),
                                 Place(id: "look", name: "Settings", symbol: "gearshape.fill"),
                                 Place(id: "welcome", name: "Welcome", symbol: "hand.wave.fill"),
                                 Place(id: "drop", name: "Drop it here", symbol: "arrow.down.circle.fill")]
    /// What `nook notch <name>` accepts. It runs in the CLI too, so it can't ask the app.
    static let commands = ["home", "sky", "look", "settings", "tray", "media", "task", "note", "today"]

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
    var dockWidth: CGFloat { CGFloat(Self.places.count + 1) * (Strip.side + 3) + 46 }

    func configureIslands(on screens: [NSScreen], mode: String, integrateCamera: Bool = false) {
        islands?.stop()
        unmount()
        let effective = screens.filter { integrateCamera && $0.nookCutout != nil ? Pref.bool(Pref.notchActivity) : mode != "never" }
        islands = effective.isEmpty ? nil : IslandShelf(screens: effective, always: mode == "always", integrateCamera: integrateCamera)
        bridge()
    }

    /// What shows by the camera makes way for the open notch, and comes back after it.
    private func bridge() {
        islands?.cover(on: screen)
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
            warm(for: screen)
        }
        after(max(0, NotchGesture.hoverDelay(Pref.double(Pref.notchHoverDelay), arrival: arrival) - elapsed)) { [weak self] in
            guard let self else { return }
            dwell = nil
            let point = pointer()
            guard NotchLayout.hoverHit(point, in: hoverTarget(on: screen, fromIsland: fromIsland)), !hoverIsBlocked(at: point), !Self.menuIsOpen,
                  Pref.string(Pref.notchOpen) == "hover", NSEvent.pressedMouseButtons == 0,
                  timerDrag == nil, !AppModel.shared.folder.isOpen else { return }
            show(on: screen)
        }
    }

    /// Another app has a menu down. Passing the camera on the way along the menu bar, or down a menu
    /// that hangs over it, isn't reaching for the notch.
    private static var menuIsOpen: Bool {
        let mine = ProcessInfo.processInfo.processIdentifier, level = CGWindowLevelForKey(.popUpMenuWindow)
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        return windows.contains { w in
            (w[kCGWindowLayer] as? Int32) == level && (w[kCGWindowOwnerPID] as? Int32) != mine && (w[kCGWindowAlpha] as? Double ?? 1) > 0
        }
    }

    private func hoverIsBlocked(at point: NSPoint) -> Bool {
        if NotchLayout.hoverHit(point, in: hoverBlockedIn) { return true }
        hoverBlockedIn = nil
        return false
    }

    func left(_ screen: NSScreen? = nil, fromIsland: Bool = false, grace: Double? = nil) {
        _ = hoverIsBlocked(at: NSEvent.mouseLocation)
        if let screen, let dwell, dwell.screen != screen || dwell.island != fromIsland { return }
        cancelHover()
        guard state.open else { return }
        armArrows()
        after(grace ?? min(2, max(0, Pref.double(Pref.notchLeaveDelay)))) { [weak self] in self?.hideIfOutside() }
    }

    /// The pointer is in the open notch.
    func inside() {
        cancelHover()
        armArrows()
    }

    /// Opened by hovering, the notch has no keyboard, so nothing you are typing elsewhere is
    /// interrupted. The four arrows alone are borrowed, only while the pointer is in it; the first
    /// one pressed brings the keyboard with it.
    private func armArrows() {
        let wanted = state.open && panel?.isKeyWindow == false && !Self.quiet.contains(state.page) && NotchLayout.hoverHit(NSEvent.mouseLocation, in: hotRect)
        guard wanted else { return AppModel.shared.hotkeys.arrows(nil) }
        AppModel.shared.hotkeys.arrows { [weak self] code in
            guard let self, state.open else { return }
            panel?.makeKey()
            armArrows()
            arrow(code)
        }
    }

    /// Something of macOS's own is open over the notch, waiting for a choice.
    @ObservationIgnored var picking = false

    private func hideIfOutside(click: Bool = false) {
        guard state.open, !picking, state.page != "alert", timerDrag == nil, beforeDrag == nil, click || (!state.pinned && state.line == nil) else { return }
        let p = NSEvent.mouseLocation
        guard !NotchLayout.hoverHit(p, in: hotRect), host?.holds(p) != true, !NotchLayout.hoverHit(p, in: panel?.screen?.nookCutout),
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
        if state.touring { state.tried.insert("pull") }
        timerDrag = nil
        after(1.6) { [weak self] in self?.hideIfOutside() }
    }

    // MARK: Pages

    func pin() {
        cancelHover()
        state.pinned = true
        panel?.makeKey()
        armArrows()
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
        if state.page == "alert" { ringing.items = [] }
        withAnimation(keyboard ? .easeOut(duration: 0.1) : Motion.page) {
            state.notice = nil
            state.page = id
        }
        host?.pull(0, animated: !keyboard)
        host?.turn(animated: !keyboard)
    }

    func settings(_ part: SettingsPage.Part) { state.about = nil; state.part = part; select("look") }

    func back() { go(to: state.touring && state.page != "welcome" ? "welcome" : "home") }

    /// What the dock and Home do with a click. A few tools act at once instead of opening.
    func activate(_ id: String, keyboard: Bool = false) {
        let model = AppModel.shared, float = model.tool("float") as? FloatTool
        switch id {
        case "task": select("plan", focusInput: true, keyboard: keyboard); (model.tool("plan") as? PlanTool)?.show(.todo)
        case "note": select("plan", focusInput: true, keyboard: keyboard); (model.tool("plan") as? PlanTool)?.show(.note)
        case "today": select("plan", keyboard: keyboard); (model.tool("plan") as? PlanTool)?.today = true
        case "settings":
            if state.open, state.page == "look" { return go(to: state.about ?? "home") }
            state.about = state.open && Strip.all.contains(state.page) ? state.page : nil
            select("look", keyboard: keyboard)
        case "welcome": Welcome.start()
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

    func sizeChanged() {
        host?.updateHotArea(hotRect)
        // The page shrank away from a pointer that hasn't moved. Clear glass lets scrolling through
        // to the app behind, so hold that one spot until it does.
        let p = NSEvent.mouseLocation
        host?.hold(turnedAt.map { hypot($0.x - p.x, $0.y - p.y) < 5 } == true && !NotchLayout.hoverHit(p, in: hoodRect) ? p : nil)
    }

    /// The pointer is resting on a button in the dock: get that page ready, so the click is instant.
    func pointed(at id: String?) {
        aim?.cancel()
        guard let id, state.open, id != state.page else { return }
        let work = DispatchWorkItem { [weak self] in self?.host?.prepare(id) }
        aim = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07, execute: work)
    }

    /// Closes and opens again where it was, to show the speeds just chosen.
    func rehearse() {
        // From the settings window there is nothing to shut first.
        guard state.open else { return show() }
        let page = state.page, screen = screen
        hide()
        DispatchQueue.main.asyncAfter(deadline: .now() + (host?.settles ?? 0.3) + 0.18) { [weak self] in
            guard let self, !state.open else { return }
            show(on: screen, page: page)
            pin()
        }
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

    /// Says something for a moment, opening for it if it was closed.
    func tell(_ text: String, symbol: String = "checkmark") {
        if !state.open { show(page: "home"); after(1.9) { [weak self] in self?.hideIfOutside() } }
        confirm(text, symbol: symbol)
    }

    func receiveFiles(_ urls: [URL], on screen: NSScreen?) {
        tray.items.add(urls)
        if !isOpen { show(on: screen) }
        go(to: "tray")
        confirm(urls.count == 1 ? "Added to the tray" : "\(urls.count) files added", symbol: "tray.fill")
        after(4) { [weak self] in self?.hideIfOutside() }
    }

    /// Pages that arrive by themselves.
    static let quiet: Set = ["whisper", "ask", "alert", "remind"]

    @Observable final class Ringing {
        struct Item: Identifiable { let id = UUID(), at = Date.now; let card: Alerts.Card; let act: (String) -> Void }
        var items: [Item] = []
    }
    let ringing = Ringing()
    private var beforeAlert: String?

    /// Something is due. It comes down without taking the keyboard and stays until it is answered;
    /// a second one waits behind the first. With the notch already open, you go back to your page after.
    func alert(_ card: Alerts.Card, act: @escaping (String) -> Void) {
        withAnimation(Motion.page) { ringing.items.append(.init(card: card, act: act)) }
        guard state.page != "alert" || !state.open else { return }
        if state.open { beforeAlert = Self.quiet.contains(state.page) ? nil : state.page; go(to: "alert") }
        else { beforeAlert = nil; show(page: "alert") }
        state.pinned = true
        cancelHover()
    }
    func answer(_ id: String) {
        guard let item = ringing.items.first else { return }
        // Answered before it acts: what it does may open a page of its own.
        next()
        item.act(id)
    }
    /// Takes one back without an answer.
    func withdraw(_ tag: String) {
        guard let at = ringing.items.firstIndex(where: { $0.card.tag == tag }) else { return }
        if at == 0, state.open, state.page == "alert" { next() } else { ringing.items.remove(at: at) }
    }
    private func next() {
        if ringing.items.count > 1 { withAnimation(Motion.page) { _ = ringing.items.removeFirst() } }
        else if let beforeAlert { go(to: beforeAlert); ringing.items = [] }
        else { hide() }
    }

    /// A question you asked for. It takes the keyboard, and goes back to the page you were on once answered.
    private var beforeQuestion: String?
    func ask(_ page: String) {
        beforeQuestion = state.open && !Self.quiet.contains(state.page) ? state.page : nil
        if !state.open { show(page: page) }
        pin()
        go(to: page)
    }
    func answered(_ text: String, symbol: String) {
        if state.open, Self.quiet.contains(state.page) {
            if let beforeQuestion { go(to: beforeQuestion) } else { go(to: "home"); after(1.6) { [weak self] in self?.hideIfOutside() }; state.pinned = false }
        }
        beforeQuestion = nil
        confirm(text, symbol: symbol)
    }

    /// A line of wisdom or a question arriving by itself. It never takes the keyboard, it leaves on
    /// its own unless the pointer comes to it, and it never replaces a page you have open.
    func showWhisper(_ page: String = "whisper", stays: Bool) {
        if !isOpen { show(page: page) }
        guard state.page == page else { return }
        if stays { state.pinned = true; return }
        after(11) { [weak self] in self?.hideIfOutside() }
    }

    // MARK: The line

    /// Tools by any name people use, then websites, which open straight away.
    static var lineNames: [(name: String, id: String)] {
        var names: [(name: String, id: String)] = []
        for p in reachable { names.append((p.name.lowercased(), p.id)); names += (aliases[p.id] ?? []).map { ($0, p.id) } }
        if Strip.reachable("feeds") { names += FeedSite.allCases.map { ($0.name.lowercased(), site + $0.rawValue) }; names.append(("twitter", site + "x")) }
        names += ["messages", "imessage", "texts"].map { ($0, messages) }
        names.append(("today", "today"))
        return names
    }
    private static let site = "site:"
    static let messages = "messages"
    static func siteNamed(_ id: String) -> FeedSite? { id.hasPrefix(site) ? FeedSite(rawValue: String(id.dropFirst(site.count))) : nil }
    private static let aliases = ["feeds": ["websites", "sites"], "inbox": ["mail", "email", "chats", "people"], "clipboard": ["copied", "paste"], "book": ["read", "pdf"],
                                  "awake": ["caffeine", "amphetamine"], "minicast": ["phone", "android"], "mirror": ["camera"], "media": ["spotify", "song"],
                                  "wisdom": ["quote"], "plan": ["todos", "tasks", "notes", "calendar"], "clean": ["keyboard"], "stats": ["cpu", "memory"],
                                  "float": ["video"]]

    func beginLine(_ text: String) {
        guard state.open else { return }
        pin()
        state.lineFailed = nil
        if state.line == nil { state.lineTurn += 1 }
        withAnimation(Motion.page) { state.line = text }
    }

    /// A field has the keyboard.
    var typing: Bool { panel?.firstResponder is NSTextView }

    func endLine() {
        panel?.makeFirstResponder(nil)
        withAnimation(Motion.page) { state.line = nil; state.lineFailed = nil }
    }

    func commitLine() {
        guard let line = state.line, let command = QuickCommand.parse(line, tools: Self.lineNames, people: Chats.shared.people, now: .now) else { return endLine() }
        let model = AppModel.shared
        switch command {
        case .timer(let input, let name):
            guard let timers = model.tool("timer") as? TimerTool else { return }
            if let problem = timers.submit(line.lowercased().hasPrefix("timer ") ? String(line.dropFirst(6)) : line, mode: .once) {
                state.lineFailed = problem
                return
            }
            _ = input
            state.tried.insert("type")
            endLine()
            confirm(name.isEmpty ? "Timer started" : "\(name) started", symbol: "timer")
        case .link(let url):
            guard let tool = model.tool("float") as? FloatTool, tool.open(url.absoluteString, from: anchor) else { state.lineFailed = "Nook can’t open that link"; return }
            hide()
        case .tool(let id):
            endLine()
            if id == Self.messages {
                guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.MobileSMS") else { return }
                hide()
                NSWorkspace.shared.openApplication(at: app, configuration: .init())
            } else if let site = Self.siteNamed(id) {
                let from = anchor
                hide()
                (model.tool("float") as? FloatTool)?.showFeed(site, from: from)
            } else { activate(id) }
        case .note(let text):
            guard (model.tool("plan") as? PlanTool)?.add(text, kind: .note) != nil else { return }
            endLine()
            confirm("Note saved", symbol: "note.text")
        case .remember(let text):
            guard let plan = model.tool("plan") as? PlanTool, let item = plan.add(text, kind: .note, parse: false) else { return }
            plan.setRemembering(item.id, true)
            endLine()
            confirm("Saved. Nook will bring it back tomorrow", symbol: "textformat.abc")
        case .todo:
            let text = ["todo ", "task ", "todo: ", "task: "].first { line.lowercased().hasPrefix($0) }.map { String(line.dropFirst($0.count)) } ?? line
            guard (model.tool("plan") as? PlanTool)?.add(text, kind: .todo) != nil else { return }
            endLine()
            confirm("Added to Plan", symbol: "checklist")
        case .about(let when):
            endLine()
            Remind.about(Remind.inFront(), when: when)
        case .study(let words):
            endLine()
            (model.tool("timer") as? TimerTool)?.study(words)
        case .message(let id, let text):
            endLine()
            Chats.shared.write(to: id, text)
        }
    }

    // MARK: Keys

    private func key(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let field = panel?.firstResponder as? NSTextView
        if field?.hasMarkedText() == true { return false }
        if event.keyCode == 53 {
            if state.line != nil { endLine() }
            else if state.page == "remind", let beforeQuestion { self.beforeQuestion = nil; go(to: beforeQuestion) }
            else if Self.quiet.contains(state.page) { hide() }
            else if state.page != "home" { back() }
            else { hide() }
            return true
        }
        if flags == .command, let k = event.charactersIgnoringModifiers?.lowercased() {
            if k == "," { activate("settings"); return true }
            if k == "z", state.page == "look", field == nil { withAnimation(Motion.layout) { undo.undo() }; return true }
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
        if flags.isEmpty, state.line == nil, field.map(\.string.isEmpty) ?? true {
            if (123...126).contains(event.keyCode) { arrow(event.keyCode); return true }
            if event.keyCode == 36 || event.keyCode == 76, !event.isARepeat, pageKeys?.enter?() == true { return true }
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
            case 49: QuickLook.toggle(file); return true
            default: break
            }
        }
        if flags == .option, [123, 124].contains(event.keyCode), state.page == "home", let book = AppModel.shared.tool("book") as? BookTool, book.swipesOnTile {
            book.step(event.keyCode == 123 ? -1 : 1, animated: true)
            return true
        }
        // Typing anywhere writes a line. Pages with keys of their own keep them.
        if flags.isSubset(of: [.shift]), !["clean", "mirror"].contains(state.page), !Self.quiet.contains(state.page), let text = event.characters, let first = text.unicodeScalars.first,
           CharacterSet.alphanumerics.contains(first) {
            beginLine(text)
            return true
        }
        return false
    }

    private var pageKeys: PageKeys? { (state.page == "home" ? keyTile.flatMap { keys[$0] } : nil) ?? keys[state.page] }

    /// Left and right turn the page. Up and down belong to it; a page with nothing of its own scrolls.
    private func arrow(_ code: UInt16) {
        switch code {
        case 123, 124: step(code == 123 ? -1 : 1, keyboard: true)
        default:
            let by = code == 126 ? -1 : 1
            if let keys = pageKeys { keys.move(by) } else { host?.nudge(by) }
        }
    }

    private func step(_ by: Int, keyboard: Bool = false) {
        if state.page == "welcome" {
            withAnimation(Motion.page) { state.step = min(WelcomePage.steps - 1, max(0, state.step + by)) }
            if !keyboard { turnedAt = NSEvent.mouseLocation }
            return
        }
        let ids = Self.places.map(\.id)
        let i = (ids.firstIndex(of: state.page) ?? 0) + by
        guard ids.indices.contains(i) else {
            // Nothing further: lean that way and settle back.
            if keyboard, Motion.moves { host?.pull(CGFloat(-by) * 14, animated: false); host?.pull(0, animated: true) }
            return
        }
        if !keyboard { Haptic.tick(major: false) }
        turnedAt = NSEvent.mouseLocation
        go(to: ids[i])
    }

    // MARK: Two fingers

    private var swipe: SectionSwipe?
    private var swipeTile: (any NookTool)?
    private var upward = NotchGesture()
    private var momentum = false
    private var still = false

    /// Sideways changes page, following the fingers; up puts the notch away. Whatever is under the
    /// fingers comes first: Book's shelf, the dial, a list that still has somewhere to scroll.
    /// Whatever under the fingers takes the swipe itself, from when they land until it stops coasting.
    private weak var catcher: ScrollCatcher.Catcher?

    /// Swipes over the camera land on the window that waits there, not on the notch.
    func scrolled(_ event: NSEvent, over window: NSWindow?) -> Bool {
        guard let panel, let window else { return false }
        return scroll(event, at: panel.convertPoint(fromScreen: window.convertPoint(toScreen: event.locationInWindow)))
    }

    private func scroll(_ event: NSEvent, at place: NSPoint? = nil) -> Bool {
        guard isOpen, let host, event.hasPreciseScrollingDeltas else { return false }
        if !event.momentumPhase.isEmpty {
            if !momentum, let catcher { catcher.action?(event); return true }
            return momentum
        }
        let point = place ?? event.locationInWindow, hit = host.hitTest(point)
        if event.phase == .began {
            momentum = false
            endSwipe(cancelled: true)
            let p = NSEvent.mouseLocation
            still = turnedAt.map { hypot($0.x - p.x, $0.y - p.y) < 5 } ?? false
            if !still { turnedAt = nil }
            let tile = still ? nil : (hit as? TileCatcher.CatcherView)?.handlers?.id
            swipeTile = tile.flatMap { AppModel.shared.tool($0) }.flatMap { $0.swipesOnTile ? $0 : nil }
            // Found by place and fed by hand, so it answers whether or not the notch has the keyboard.
            catcher = still || state.line != nil ? nil : host.catcher(at: point)
            let claimed = !still && (catcher?.sideways == true || Self.scrollsSideways(hit))
            swipe = swipeTile != nil || (!claimed && state.line == nil && swipeAvailable) ? SectionSwipe() : nil
        }
        let free = Pref.bool(Pref.notchSwipeClose) && !Self.scrollsVertically(hit) && state.line == nil && Pref.string(Pref.notchOpen) != "off" && swipeAvailable
        if upward.update(with: event, eligible: free, toward: .up) {
            endSwipe(cancelled: true)
            closeBySwipe()
            return true
        }
        guard var move = swipe else {
            guard let catcher else { return false }
            catcher.action?(event)
            return true
        }
        switch event.phase {
        case .began, .changed:
            move.move(x: event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX, y: event.scrollingDeltaY)
            swipe = move
            guard move.horizontal else {
                if let catcher { catcher.action?(event); return true }
                return still && abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY)
            }
            if let swipeTile { swipeTile.tileSwipe(drag: move.distance) }
            else if Motion.moves { host.pull(90 * tanh(move.distance / 260), animated: false) }
            return true
        case .ended, .cancelled:
            momentum = move.horizontal
            endSwipe(cancelled: event.phase == .cancelled)
            if !move.horizontal, let catcher { catcher.action?(event); return true }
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
        host?.pull(0, animated: true)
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

    func show(on screen: NSScreen? = nil, keyboard: Bool = false, takeFocus: Bool = false, page: String? = nil) {
        guard let s = screen ?? self.screen ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        AppModel.shared.folder.closePanel()
        if panel != nil, home != s { hide(animated: false); unmount() }
        cancelHover()
        token += 1
        let wasOpen = state.open, fresh = panel == nil
        if !wasOpen {
            state.pinned = false
            state.line = nil
            state.notice = nil
            state.hovered = nil
            state.page = page ?? startPage
            turnedAt = nil
            keyTile = nil
        }
        state.open = true
        state.keyboard = keyboard
        retire?.cancel()
        if fresh { mount(on: s) }
        host?.turn(animated: wasOpen)
        if panel?.isVisible == false { panel?.orderFrontRegardless() }
        bridge()
        host?.updateHotArea(hotRect)
        if keyboard || takeFocus { pin() }
        installMonitors()
        armArrows()
        if Pref.bool(Pref.weather) { WeatherStore.shared.refreshIfStale() }
        if !wasOpen {
            if keyboard {
                // A shortcut is used too often to be made to wait.
                host?.open(true, nil)
            } else {
                // Commit the closed frame first, so the first thing drawn is the camera's own shape.
                CATransaction.flush()
                host?.open(true, Motion.pour)
            }
        }
        if !state.pinned { after(5) { [weak self] in self?.hideIfOutside() } }
    }

    /// Home, or the page you left it on. The mirror never opens by itself: it is a camera.
    private var startPage: String {
        guard Pref.bool(Pref.onboarded) else { return "welcome" }
        guard NotchStart.current(Pref.notchStart) == .last, let last, last != "mirror", Self.place(last) != nil else { return "home" }
        return last
    }
    private var last: String?

    /// Builds Home while the pointer is still arriving, so opening only has to move it. If you were
    /// just passing, it goes away again.
    private func warm(for s: NSScreen) {
        guard panel == nil, !state.open else { return }
        state.page = startPage
        mount(on: s)
        panel?.contentView?.layoutSubtreeIfNeeded()
        host?.turn(animated: false)
        retireLater(6)
    }

    private func retireLater(_ delay: Double) {
        retire?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.unmount() }
        retire = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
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
        let host = NotchHost(state: state)
        host.frame = NSRect(origin: .zero, size: size)
        if Pref.bool("float.edgeDrop") { host.registerForDraggedTypes(FloatDrop.types) }
        w.contentView = host
        panel = w
        home = s
        if UserDefaults.standard.bool(forKey: "debugFrames") {
            let animated = Motion.moves
            FrameProbe.start("notch open", columns: ["top", "width", "progress", "motion"]) { [weak w, weak host] in
                [Double(w?.frame.maxY ?? 0), Double(w?.frame.width ?? 0), Double(host?.seen ?? 0), animated ? 1 : 0]
            }
        }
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
                let p = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
                if event.window === self.panel, NotchLayout.hoverHit(p, in: self.hotRect) || self.host?.holds(p) == true { if !self.state.pinned { self.pin() } }
                else { self.hideIfOutside(click: true) }
            }
            return event
        }) { monitors.append(m) }
        // A menu opening anywhere else means you have moved on, and it must not share the pointer
        // with whatever is behind it. Nook's own menus announce themselves here first.
        let ours = NotificationCenter.default, all = DistributedNotificationCenter.default()
        menus = [
            ours.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.ownMenu = true } },
            ours.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.ownMenu = false } },
        ]
        all.addObserver(self, selector: #selector(menuOpened), name: Notification.Name("com.apple.HIToolbox.beginMenuTrackingNotification"), object: nil, suspensionBehavior: .deliverImmediately)
    }

    private var menus: [NSObjectProtocol] = []
    private var ownMenu = false
    @objc private func menuOpened() {
        guard state.open, state.page != "alert", !ownMenu, Self.menuIsOpen else { return }
        hide()
    }

    func hide(animated: Bool = true) {
        token += 1
        cancelHover()
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        menus.forEach(NotificationCenter.default.removeObserver)
        menus = []
        ownMenu = false
        DistributedNotificationCenter.default().removeObserver(self)
        (swipe, swipeTile) = (nil, nil)
        dragWork?.cancel()
        beforeDrag = nil
        timerDrag?.cancel()
        timerDrag = nil
        guard panel?.isVisible == true else { return }
        noticeWork?.cancel()
        QuickLook.close()
        state.open = false
        state.pinned = false
        if state.page == "home" || Strip.all.contains(state.page) { last = state.page }
        armArrows()
        host?.updateHotArea(nil)
        host?.hold(nil)
        if panel?.isKeyWindow == true { panel?.resignKey() }
        guard animated, let host else {
            host?.open(false, nil)
            return shut()
        }
        let id = token
        if state.line != nil { withAnimation(Motion.hover) { state.line = nil } }
        host.open(false, Motion.drain)
        DispatchQueue.main.asyncAfter(deadline: .now() + host.settles) { [weak self] in
            guard let self, token == id, !state.open else { return }
            shut()
        }
    }

    /// Off the screen, with nothing left running. The views wait a little in case it is wanted
    /// again, which makes that instant, and then their memory goes back.
    private func shut() {
        panel?.orderOut(nil)
        ringing.items = []
        host?.rest()
        aim?.cancel()
        state.page = "home"
        state.line = nil
        state.notice = nil
        state.offers = []
        state.spot = nil
        state.hovered = nil
        bridge()
        retireLater(12)
    }

    private func unmount() {
        guard !state.open else { return }
        panel?.contentView = nil
        panel = nil
        keys = [:]
        // Once the window's own memory has gone back too.
        DispatchQueue.main.async { DispatchQueue.global(qos: .utility).async { _ = malloc_zone_pressure_relief(nil, 0) } }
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
        let x = (window.convertPoint(toScreen: sender.draggingLocation).x - hood.midX) / state.scale + DropSpot.width / 2
        var edge = 0.0
        let spots = DropSpot.spots(state.offers)
        return spots.first { edge += $0.width + DropSpot.gap; return x < edge }?.spot ?? spots.last?.spot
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
            let from = anchor
            hide()
            (AppModel.shared.tool("float") as? FloatTool)?.edge?.float(urls, from: from)
        }
        return true
    }
}

enum AirDrop {
    /// Sends them all, or says which are missing and lets you decide.
    static func send(_ urls: [URL]) {
        let here = urls.filter { FileManager.default.fileExists(atPath: $0.path) }, gone = urls.filter { !here.contains($0) }
        guard let first = gone.first else { return share(urls) }
        Alerts.card(.init(symbol: "questionmark.folder.fill", tint: .orange, title: gone.count == 1 ? "One file couldn’t be found" : "\(gone.count) files couldn’t be found",
                          subtitle: (gone.count == 1 ? "“\(first.lastPathComponent)” has" : "“\(first.lastPathComponent)” and \(gone.count - 1) more have") + " been moved, renamed or deleted.",
                          actions: here.isEmpty ? [.init(id: "cancel", title: "OK", prominent: true)]
                              : [.init(id: "cancel", title: "Cancel"), .init(id: "send", title: here.count == 1 ? "Send the other one" : "Send the other \(here.count)", prominent: true)])) { if $0 == "send" { share(here) } }
    }

    private static func share(_ urls: [URL]) {
        guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else {
            NSSound.beep()
            return
        }
        NSApp.activate()
        service.perform(withItems: urls)
    }
}
