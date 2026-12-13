import AppKit
import ApplicationServices
import NookCore
import SwiftUI

/// Your menu bar, like Ice: choose which icons are always shown, which are hidden behind Nook
/// until you ask, and which stay hidden unless you ask for everything. Hidden icons come back
/// when you click Nook (with the folder, or on their own), hover over Nook's icon, use a hotkey,
/// or (opt-in) hover, click or scroll on an empty part of the menu bar. They go away again when
/// you're done: the folder closes, the pointer leaves the menu bar with no menu open, or after a
/// set time. The Menu Bar folder in Nook lists every icon, hidden ones included.
///
/// Nook keeps each icon where you put it: when an app starts and macOS drops its icon in the
/// wrong place, Nook ⌘-drags it back (needs Accessibility; the pointer jumps for a moment).
///
/// Battery: nothing is watched while icons are hidden and nobody's hovering, except what you
/// turn on (empty-area hover watches the pointer, but only acts inside the menu bar). The bar is
/// read when the folder opens, icons are shown, or an app starts.
@Observable
final class MenuBarTool: NookTool {
    let id = "menubar"
    let name = "Menu Bar"
    let symbol = "menubar.rectangle"
    var tint: Color { .teal }
    var showsTile: Bool { Pref.bool(Pref.menuBarTile) }
    var isFolder: Bool { true }
    var tileIcon: AnyView? {
        let urls = items.compactMap(\.appURL)
        return urls.isEmpty ? nil : AnyView(FolderPreview(count: urls.count) { Image(nsImage: IconCache.app(urls[$0].path)).resizable().scaledToFit() })
    }

    /// Every icon but Nook's own, shown ones first.
    private(set) var items: [BarItem] = []
    private(set) var itemTiles: [MenuBarItemTile] = []
    @ObservationIgnored private lazy var noneTile = NoMenuBarAppsTile()
    var contents: [any NookTool] { itemTiles.isEmpty ? [noneTile] : itemTiles }
    var folderAccessory: AnyView? { AnyView(TuckButton(tool: self)) }
    @ObservationIgnored let sections = MenuBarSections()

    // Reveal state
    @ObservationIgnored private var reason: Reason?
    @ObservationIgnored private var shownAt = Date.distantPast
    @ObservationIgnored private var pointerVisitedBar = false
    @ObservationIgnored private var moveMonitors: [Any] = []
    @ObservationIgnored private var rehideWork: DispatchWorkItem?
    @ObservationIgnored private var hoverWork: DispatchWorkItem?
    @ObservationIgnored private var emptyHoverWork: DispatchWorkItem?
    @ObservationIgnored private var scanWork: Task<Void, Never>?
    @ObservationIgnored private var triggerMonitors: [Any] = []
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var lastPrefs: [String] = []
    @ObservationIgnored private var menusEnd: CGFloat?
    @ObservationIgnored private var arrangeWork: DispatchWorkItem?
    @ObservationIgnored private var pendingKeys: Set<String>?
    @ObservationIgnored private var hasPendingArrangement = false
    @ObservationIgnored private var openWork: DispatchWorkItem?
    private var lastPlacement: (key: String, section: BarSection)?
    var canUndoPlacement: Bool { lastPlacement != nil }


    enum Reason { case folder, hover, click, hotkey, emptyArea, scroll, opening, arranging }

    func start() {
        // After Nook's own icon exists (tools start first): made after it, the divider lands
        // just left of it.
        DispatchQueue.main.async { [self] in
            self.sections.onClick = { [weak self] option in self?.toggle(all: option, reason: .click) }
            self.sections.sync()
            // Collapse once the bar has placed the dividers (too early scrambles saved positions).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.collapse() }
            self.prefsChanged()
        }
        observers.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.prefsChanged() }
        })
        let ws = NSWorkspace.shared.notificationCenter
        observers.append(ws.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { app.map { self?.appLaunched($0) } }
        })
        observers.append(ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.measureAppMenus() }
        })
        if showsTile || Pref.bool(Pref.menuBarHide) { scheduleScan(initial: true) }
    }

    /// Re-syncs dividers and the empty-area watchers when their settings change (any defaults
    /// write lands here, so compare first).
    private func prefsChanged() {
        let now = [Pref.menuBarHide, Pref.menuBarAlways, Pref.menuBarHoverEmpty, Pref.menuBarClickEmpty, Pref.menuBarScroll, Pref.menuBarHover].map { Pref.bool($0) ? "1" : "0" }
            + [Pref.string(Pref.menuBarRehide), String(Pref.double(Pref.menuBarRehideAfter))]
        guard now != lastPrefs else { return }
        let hidingTurnedOn = lastPrefs.first == "0" && now[0] == "1"
        lastPrefs = now
        hoverEnded()
        emptyHoverWork?.cancel()
        emptyHoverWork = nil
        sections.sync()
        installTriggers()
        if !sections.isOn {
            arrangeWork?.cancel()
            arrangeWork = nil
            hasPendingArrangement = false
            pendingKeys = nil
            openWork?.cancel()
            openWork = nil
            IconMover.current?.cancel()
            hide()
        }
        else if hidingTurnedOn { firstTuck() }
        else if reason != nil { watchForRehide() }
        else { collapse() }
    }

    // MARK: Listing

    /// Reads the bar. Icons the bar shows while every divider is small are learned as where you
    /// want them (you may have ⌘-dragged them yourself).
    func refresh() {
        scanWork?.cancel()
        apply(BarScanner.scan(.init(known: knownItems)))
    }

    func refreshList() { scheduleScan(initial: true) }

    private func apply(_ snapshot: BarScanner.Snapshot) {
        BarScanner.apply(snapshot)
        let scanned = snapshot.items
        let known = knownItems
        var names = known
        for item in scanned { names[item.key] = item.name }
        if names != known { UserDefaults.standard.set(names, forKey: Pref.menuBarKnownItems) }
        learn(from: scanned)
        let order: [BarSection] = [.shown, .hidden, .alwaysHidden]
        items = scanned.sorted { a, b in
            let sa = order.firstIndex(of: section(of: a))!, sb = order.firstIndex(of: section(of: b))!
            return sa != sb ? sa < sb : (a.frame?.minX ?? -1) > (b.frame?.minX ?? -1)
        }
        let old = itemTiles
        // Only apps get a tile: macOS's own icons (Wi-Fi, Clock…) are a click away on the bar already.
        itemTiles = items.filter { $0.appURL != nil }.map { item in
            if let tile = old.first(where: { $0.item.key == item.key }) { tile.item = item; return tile }
            return MenuBarItemTile(item: item, owner: self)
        }
    }

    /// Where an icon is (on the bar) or where you want it (off the bar).
    func section(of item: BarItem) -> BarSection {
        if let slot = item.slot {
            guard sections.isOn else { return .shown }
            return MenuBarLayout.section(of: slot, hidden: sections.hiddenRect.map(slotOf), always: sections.alwaysRect.map(slotOf))
        }
        return wanted[item.key] ?? (sections.alwaysDivider != nil ? .alwaysHidden : .hidden)
    }

    private func slotOf(_ r: CGRect) -> BarSlot { BarSlot(key: "", minX: r.minX, width: r.width) }

    private func learn(from scanned: [BarItem]) {
        // Only while you're looking at every icon you showed yourself: right after a divider is
        // made (it lands anywhere) or while Nook arranges, positions say nothing about your wishes.
        guard sections.isOn, sections.level == .all, sections.isPlacedRight, IconMover.current == nil,
              let reason, [.folder, .hover, .click, .hotkey, .emptyArea, .scroll].contains(reason) else { return }
        var w = wanted
        for item in scanned where item.movable {
            guard let slot = item.slot else { continue }
            w[item.key] = MenuBarLayout.section(of: slot, hidden: sections.hiddenRect.map(slotOf), always: sections.alwaysRect.map(slotOf))
        }
        if w != wanted { wanted = w }
    }

    var wanted: [String: BarSection] {
        get { ((UserDefaults.standard.dictionary(forKey: Pref.menuBarLayout) as? [String: String]) ?? [:]).compactMapValues(BarSection.init) }
        set { UserDefaults.standard.set(newValue.mapValues(\.rawValue), forKey: Pref.menuBarLayout) }
    }

    var knownItems: [String: String] { (UserDefaults.standard.dictionary(forKey: Pref.menuBarKnownItems) as? [String: String]) ?? [:] }

    // MARK: Showing and hiding

    var isShowing: Bool { sections.isOn && sections.level > .tucked }

    /// Tucks icons away, unless something is keeping them shown.
    func collapse() {
        guard sections.isOn, reason == nil, IconMover.current == nil else { return }
        sections.set(.tucked)
    }

    func show(all: Bool = false, reason new: Reason) {
        guard sections.isOn, reason != .arranging else { return }
        // A stronger reason (the folder, a hotkey) isn't downgraded by a hover.
        if reason == nil || new != .hover { reason = new }
        shownAt = Date()
        pointerVisitedBar = pointerInBar
        sections.set(all ? .all : max(sections.level, sections.alwaysDivider == nil ? .all : .hidden))
        watchForRehide()
        if new != .opening && new != .arranging { scheduleScan() }
    }

    private func watchForRehide() {
        let mode = RehideMode.current(Pref.menuBarRehide)
        if mode == .manual {
            removeMoveMonitors()
            rehideWork?.cancel()
            rehideWork = nil
            return
        }
        installMoveMonitors()
        scheduleRehideCheck(after: mode == .timed ? Pref.double(Pref.menuBarRehideAfter) : 0.6)
    }

    // A later reveal or an explicit refresh supersedes even an in-flight read.
    private func scheduleScan(initial: Bool = false) {
        scanWork?.cancel()
        scanWork = Task { [weak self] in
            if !initial {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            }
            guard let self, !Task.isCancelled, initial || reason != nil || AppModel.shared.folder.isOpen else { return }
            let snapshot = await BarScanner.readInBackground(.init(known: knownItems))
            guard !Task.isCancelled else { return }
            apply(snapshot)
        }
    }

    func click(from origin: NSRect?) {
        let folder = AppModel.shared.folder
        folder.toggleSelection(id)
        if folder.model.selected == id { scheduleScan() }
    }

    func hide() {
        guard !sections.isOn || reason != .arranging else { return }
        reason = nil
        removeMoveMonitors()
        rehideWork?.cancel()
        collapse()
    }

    func toggle(all: Bool = false, reason: Reason) {
        if isShowing, !all || sections.level == .all { hide() } else { show(all: all, reason: reason) }
    }

    func toggleFromStatusItem() {
        if reason == .hover { show(reason: .click) }
        else { toggle(reason: .click) }
    }

    /// The folder opened: show hidden icons with it (unless you chose the folder alone).
    func folderOpened() {
        AppModel.shared.status.setFolderOpen(true)
        if sections.isOn, !AppModel.shared.folder.model.fromNotch,
           [.both, .icons].contains(NookClick.current(Pref.menuBarClick)) { show(reason: .folder) }
        else if showsTile, AppModel.shared.folder.model.selected == id { scheduleScan() }
    }

    /// The folder closed: hidden icons stay while you're heading for one in the menu bar.
    func folderClosed() {
        AppModel.shared.status.setFolderOpen(false)
        guard reason == .folder else { return }
        reason = .hover
        pointerVisitedBar = true
        scheduleRehideCheck(after: 0.35)
    }

    // Hovering over Nook's own icon (StatusItemController's tracking area).
    func hoverBegan() {
        guard sections.isOn, Pref.bool(Pref.menuBarHover), !isShowing else { return }
        hoverEnded()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            hoverWork = nil
            guard NSEvent.pressedMouseButtons == 0,
                  AppModel.shared.status.containsButton(at: NSEvent.mouseLocation),
                  !AppModel.shared.notch.isOpen, !AppModel.shared.folder.isOpen,
                  !BarScanner.menuOpen else { return }
            show(reason: .hover)
        }
        hoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.05, Pref.double(Pref.menuBarHoverDelay)), execute: work)
    }

    func hoverEnded() {
        hoverWork?.cancel()
        hoverWork = nil
        emptyHoverWork?.cancel()
        emptyHoverWork = nil
    }

    private var pointerInBar: Bool {
        let p = NSEvent.mouseLocation
        guard let s = NSScreen.screens.first(where: { NSMouseInRect(p, $0.frame, false) }) else { return false }
        let bar = max(NSStatusBar.system.thickness, s.frame.maxY - s.visibleFrame.maxY, s.safeAreaInsets.top)
        return p.y >= s.frame.maxY - bar - 1
    }

    private func installMoveMonitors() {
        guard moveMonitors.isEmpty else { return }
        let handler: (NSEvent) -> Void = { [weak self] _ in
            guard let self else { return }
            if self.pointerInBar {
                self.pointerVisitedBar = true
                self.rehideWork?.cancel()
            } else if self.rehideWork == nil || self.rehideWork!.isCancelled {
                self.scheduleRehideCheck(after: 0.5)
            }
        }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseUp]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { e in MainActor.assumeIsolated { handler(e) } }) { moveMonitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { e in MainActor.assumeIsolated { handler(e) }; return e }) { moveMonitors.append(l) }
    }

    private func removeMoveMonitors() {
        moveMonitors.forEach(NSEvent.removeMonitor)
        moveMonitors = []
    }

    private func scheduleRehideCheck(after seconds: Double) {
        rehideWork?.cancel()
        guard RehideMode.current(Pref.menuBarRehide) != .manual else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.rehideWork = nil
            self?.rehideCheck()
        }
        rehideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func rehideCheck() {
        guard let reason, isShowing else { return }
        // The folder is open, or Nook is opening an icon's menu or arranging: not yet.
        if reason == .folder || reason == .arranging || reason == .opening {
            if reason == .folder, !AppModel.shared.folder.isOpen { folderClosed() }
            return
        }
        let policy = RehideMode.current(Pref.menuBarRehide).policy
        // A hotkey shows icons wherever the pointer is: wait until it has been to the bar and left.
        let elapsed = Date().timeIntervalSince(shownAt)
        let inBar = pointerInBar
        if !inBar, reason == .hotkey, !pointerVisitedBar, elapsed < 10 {
            return scheduleRehideCheck(after: 10 - elapsed)
        }
        let menu = BarScanner.menuOpen
        if RehidePolicy.mayRehide(policy: policy, pointerInBar: inBar, menuOpen: menu, mouseDown: NSEvent.pressedMouseButtons != 0,
                                  shownFor: Date().timeIntervalSince(shownAt), delay: Pref.double(Pref.menuBarRehideAfter)) {
            hide()
        } else if policy != .manual, menu || !inBar {
            // A menu is open, or it isn't time yet: look again shortly (only while icons show).
            scheduleRehideCheck(after: 0.8)
        }
    }

    // MARK: Empty-area triggers (opt-in)

    private func installTriggers() {
        triggerMonitors.forEach(NSEvent.removeMonitor)
        triggerMonitors = []
        guard sections.isOn else { return }
        var mask: NSEvent.EventTypeMask = []
        if Pref.bool(Pref.menuBarHoverEmpty) { mask.insert(.mouseMoved) }
        if Pref.bool(Pref.menuBarClickEmpty) { mask.insert(.leftMouseDown) }
        if Pref.bool(Pref.menuBarScroll) { mask.insert(.scrollWheel) }
        guard !mask.isEmpty else { return }
        measureAppMenus()
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { e in
            let type = e.type, dy = e.scrollingDeltaY
            MainActor.assumeIsolated { self.trigger(type, dy: dy) }
        }) { triggerMonitors.append(m) }
    }

    private func trigger(_ type: NSEvent.EventType, dy: CGFloat) {
        guard pointerInBar, type == .mouseMoved || !BarScanner.menuOpen else {
            if type == .mouseMoved { emptyHoverWork?.cancel(); emptyHoverWork = nil }
            return
        }
        switch type {
        case .scrollWheel:
            guard isOverEmpty else { return }
            if dy > 2, !isShowing { show(reason: .scroll) } else if dy < -2, isShowing { hide() }
        case .leftMouseDown:
            if isOverEmpty { toggle(reason: .emptyArea) }
        case .mouseMoved:
            if isOverEmpty, !isShowing {
                guard emptyHoverWork == nil else { return }
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.emptyHoverWork = nil
                    guard self.pointerInBar, self.isOverEmpty, !self.isShowing,
                          NSEvent.pressedMouseButtons == 0, !BarScanner.menuOpen else { return }
                    self.show(reason: .emptyArea)
                }
                emptyHoverWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0.05, Pref.double(Pref.menuBarHoverDelay)), execute: work)
            } else {
                emptyHoverWork?.cancel()
                emptyHoverWork = nil
            }
        default: break
        }
    }

    /// Between the app's menus (or the notch) and the leftmost icon, not over any icon.
    private var isOverEmpty: Bool {
        let p = NSEvent.mouseLocation
        guard let s = NSScreen.screens.first(where: { NSMouseInRect(p, $0.frame, false) }) else { return false }
        guard !AppModel.shared.status.containsButton(at: p), s.nookCutout?.contains(p) != true else { return false }
        let left: CGFloat
        if let safeArea = s.auxiliaryTopRightArea {
            left = max(safeArea.minX, s.frame.minX + (menusEnd ?? 0))
        } else {
            guard let menusEnd else { return false }
            left = s.frame.minX + menusEnd
        }
        let screen = MenuBarSections.fromTop(s.frame)
        let bar = CGRect(x: screen.minX, y: screen.minY, width: screen.width,
                         height: max(NSStatusBar.system.thickness, s.safeAreaInsets.top))
        let edges = items.compactMap(\.frame) + ([sections.hiddenRect, sections.alwaysRect, sections.nookRect].compactMap { $0 })
        guard let right = edges.filter({ $0.intersects(bar) }).map(\.minX).min() else { return false }
        return p.x > left + 8 && p.x < right - 4
    }

    /// Where the frontmost app's menus end, measured from their own display's left edge.
    private func measureAppMenus() {
        menusEnd = nil
        guard Pref.bool(Pref.menuBarHoverEmpty) || Pref.bool(Pref.menuBarClickEmpty) || Pref.bool(Pref.menuBarScroll),
              AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication else { return }
        let el = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(el, 0.2)
        var bar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXMenuBarAttribute as CFString, &bar) == .success, let bar,
              CFGetTypeID(bar) == AXUIElementGetTypeID() else { return }
        var kids: CFTypeRef?
        AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &kids)
        let frames = (kids as? [AXUIElement] ?? []).compactMap(BarScanner.frame(of:))
        guard let last = frames.max(by: { $0.maxX < $1.maxX }),
              let screen = NSScreen.screens.first(where: { MenuBarSections.fromTop($0.frame).intersects(last) }) else { return }
        menusEnd = last.maxX - screen.frame.minX
    }

    // MARK: Opening an icon's menu

    /// Shows the icon, then presses it as if clicked. An icon macOS can't fit even then (its «
    /// overflow) is pressed where it is; failing that, the app itself opens.
    func open(_ item: BarItem) {
        AppModel.shared.folder.close()
        let all = section(of: item) == .alwaysHidden
        guard reason != .arranging else { return }
        if sections.isOn { show(all: all, reason: .opening) }
        openWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            openWork = nil
            refresh()
            let pressed = BarScanner.press(item.key)
            if reason == .opening { reason = .hover; pointerVisitedBar = true; scheduleRehideCheck(after: 1.2) }
            if !pressed, let url = item.appURL {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            }
        }
        openWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (sections.isOn ? 0.4 : 0.05), execute: work)
    }

    // MARK: Arranging

    /// Hiding just turned on: icons you haven't placed yet go behind the divider; macOS's own
    /// (Wi-Fi, battery) stay shown.
    private func firstTuck() {
        guard AXIsProcessTrusted() else { return collapse() }
        refresh()
        var w = wanted
        for item in items where w[item.key] == nil && item.appURL != nil { w[item.key] = .hidden }
        wanted = w
        arrange()
    }

    /// Puts icons in their sections. Requests during a drag run after its mouse-up.
    func arrange(only keys: Set<String>? = nil) {
        guard sections.isOn, AXIsProcessTrusted() else { return }
        if hasPendingArrangement {
            if let keys, let pendingKeys { self.pendingKeys = pendingKeys.union(keys) }
            else { pendingKeys = nil }
        } else {
            pendingKeys = keys
        }
        hasPendingArrangement = true
        beginArrangement()
    }

    private func beginArrangement() {
        guard hasPendingArrangement, arrangeWork == nil, IconMover.current == nil else { return }
        reason = .arranging
        sections.set(.all)
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            arrangeWork = nil
            let keys = pendingKeys
            pendingKeys = nil
            hasPendingArrangement = false
            guard sections.isOn, AXIsProcessTrusted() else { return arranged() }
            let known = knownItems
            refresh()
            let fallback = BarSection.current(Pref.menuBarNew)
            var want = wanted
            for item in items where item.appURL != nil && want[item.key] == nil && known[item.key] == nil {
                want[item.key] = fallback
            }
            if want != wanted { wanted = want }
            let slots = items.filter { $0.movable && (keys?.contains($0.key) ?? true) }.compactMap(\.slot)
            let moves = MenuBarLayout.moves(items: slots, hidden: sections.hiddenRect.map(slotOf),
                                            always: sections.alwaysRect.map(slotOf), wanted: want, fallback: nil)
            IconMover.run(moves, tool: self)
        }
        arrangeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func arranged() {
        if hasPendingArrangement { return beginArrangement() }
        refresh()
        if reason == .arranging { reason = nil }
        collapse()
    }

    /// Choose an icon's section (Settings, the folder, `nook menubar move`).
    func place(_ key: String, in section: BarSection) {
        guard sections.isOn, AXIsProcessTrusted(), let item = items.first(where: { $0.key == key && $0.movable }) else { return }
        let previous = wanted[key] ?? self.section(of: item)
        guard section != previous || section != self.section(of: item) else { return }
        lastPlacement = (key, previous)
        setPlacement(key, section)
    }

    func undoPlacement() {
        guard sections.isOn, AXIsProcessTrusted(), let lastPlacement else { return }
        self.lastPlacement = nil
        setPlacement(lastPlacement.key, lastPlacement.section)
    }

    private func setPlacement(_ key: String, _ section: BarSection) {
        var w = wanted
        w[key] = section
        wanted = w
        arrange(only: [key])
    }

    /// An app started: if macOS put its icon somewhere you didn't want it, move it back. Waits for
    /// the app to make its icon, and looks once more a little later for slow starters.
    private func appLaunched(_ app: NSRunningApplication) {
        guard sections.isOn, Pref.bool(Pref.menuBarKeep), AXIsProcessTrusted(), let bundle = app.bundleIdentifier,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        let known = Set(knownItems.keys)
        for delay in [2.5, 7.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.check(bundle, known: known) }
        }
    }

    private func check(_ bundle: String, known: Set<String>) {
        guard sections.isOn, Pref.bool(Pref.menuBarKeep), AXIsProcessTrusted(),
              IconMover.current == nil, reason == nil || reason == .hover else { return }
        refresh()
        let mine = items.filter { MenuBarLayout.bundleID(ofKey: $0.key) == bundle && $0.movable }
        var choices = wanted
        for item in mine where choices[item.key] == nil && !known.contains(item.key) {
            choices[item.key] = BarSection.current(Pref.menuBarNew)
        }
        if choices != wanted { wanted = choices }
        let need = mine.filter { item in
            guard let want = choices[item.key] else { return false }
            let now = section(of: item)
            if item.frame == nil { return want == .shown || (want == .hidden && sections.alwaysDivider != nil) }
            return now != want
        }
        if !need.isEmpty { arrange(only: Set(need.map(\.key))) }
    }

    // MARK: Folder

    func settings() -> AnyView { AnyView(MenuBarSettingsPage(tool: self)) }

    func menu() -> NSMenu? {
        var actions: [NSMenuItem] = []
        if sections.isOn {
            actions.append(ClosureMenuItem(isShowing ? "Hide Icons" : "Show Hidden Icons", symbol: isShowing ? "eye.slash" : "eye") { self.toggle(reason: .click) })
            if sections.alwaysDivider != nil {
                actions.append(ClosureMenuItem("Show Every Icon", symbol: "eye") { self.show(all: true, reason: .click) })
            }
            if AXIsProcessTrusted() {
                actions.append(ClosureMenuItem("Put Icons in Place", symbol: "arrow.left.arrow.right") { self.arrange() })
            }
            if canUndoPlacement && AXIsProcessTrusted() {
                actions.append(ClosureMenuItem("Undo Last Move", symbol: "arrow.uturn.backward") { self.undoPlacement() })
            }
            actions.append(ClosureMenuItem("Restore All Icons", symbol: "eye") { self.setHiding(false) })
            actions.append(.separator())
        }
        actions.append(ClosureMenuItem("Menu Bar Settings…", symbol: "slider.horizontal.3") { AppModel.shared.settings.show(self.id) })
        return NSMenu(items: actions)
    }

    var debugLines: [String] {
        refresh()
        return ["trusted=\(AXIsProcessTrusted()) reason=\(String(describing: reason))"] + items.map { item in
            "\(item.key) '\(item.name)' frame=\(item.frame.map { "\($0.minX),\($0.width)" } ?? "off") section=\(section(of: item).rawValue) want=\(wanted[item.key]?.rawValue ?? "-")"
        }
    }

    // MARK: Commands

    private func find(_ query: String) -> BarItem? {
        let q = query.lowercased()
        return items.first { $0.name.lowercased() == q || $0.key.lowercased() == q } ?? items.first { $0.name.lowercased().hasPrefix(q) }
    }

    func perform(_ cmd: NookCommand) {
        let args = cmd.args
        switch cmd.action.lowercased() {
        case "open":
            refresh()
            if let item = find(args.joined(separator: " ")) { open(item) }
        case "show": args.first == "all" ? show(all: true, reason: .hotkey) : show(reason: .hotkey)
        case "hide": args.first.map { ["on", "off"].contains($0) } == true ? setHiding(args.first == "on") : hide()
        case "tuck": setHiding(args.first != "off")
        case "toggle": toggle(reason: .hotkey)
        case "arrange": arrange()
        case "move":
            refresh()
            guard let to = args.last.flatMap(BarSection.parse), let item = find(args.dropLast().joined(separator: " ")) else { return }
            place(item.key, in: to)
        default: break
        }
    }

    func setHiding(_ on: Bool) { UserDefaults.standard.set(on, forKey: Pref.menuBarHide) }

    func cli(_ cmd: NookCommand) -> CLIResult {
        let usage = "Usage: nook menubar [list|open <app>|show [all]|hide [on|off]|toggle|move <app> shown|hidden|always|arrange]"
        switch cmd.action.lowercased() {
        case "", "list":
            let layout = ((UserDefaults.standard.dictionary(forKey: Pref.menuBarLayout) as? [String: String]) ?? [:])
            let known = (UserDefaults.standard.dictionary(forKey: Pref.menuBarKnownItems) as? [String: String]) ?? [:]
            let rows = known.keys.sorted().map { ["key": $0, "name": known[$0]!, "section": layout[$0] ?? "-"] }
            if cmd.json {
                let data = (try? JSONEncoder.pretty.encode(rows)) ?? Data("[]".utf8)
                return .output(String(decoding: data, as: UTF8.self))
            }
            return .output(rows.isEmpty ? "No menu bar icons seen yet." : rows.map { "\($0["name"]!)  (\($0["section"]!))" }.joined(separator: "\n"))
        case "open": return cmd.args.isEmpty ? .failure(usage) : .forward("Opening \(cmd.args.joined(separator: " "))…")
        case "show": return .forward(cmd.args.first == "all" ? "Showing every icon." : "Showing hidden icons.")
        case "hide":
            if let a = cmd.args.first {
                guard ["on", "off"].contains(a) else { return .failure(usage) }
                return .forward(a == "on" ? "Hiding icons behind Nook's divider." : "Divider removed; every icon shows.")
            }
            return .forward("Hid the icons again.")
        case "tuck":
            guard ["on", "off"].contains(cmd.args.first ?? "") else { return .failure(usage) }
            return .forward(cmd.args.first == "on" ? "Hiding icons behind Nook's divider." : "Divider removed; every icon shows.")
        case "toggle": return .forward("Toggled hidden icons.")
        case "arrange": return .forward("Putting every icon in its place (the pointer jumps for a moment).")
        case "move":
            guard cmd.args.count >= 2, BarSection.parse(cmd.args.last!) != nil else { return .failure(usage) }
            return .forward("Moving \(cmd.args.dropLast().joined(separator: " ")) to \(cmd.args.last!).")
        default: return .failure(usage)
        }
    }

    var cliUsage: [String] {
        [
            "nook menubar [list]                       menu bar icons and their sections (--json)",
            "nook menubar open <app>                   open that icon's menu (shows it first)",
            "nook menubar hide on|off                  hide icons behind Nook's divider, or not",
            "nook menubar show [all]|hide|toggle       show hidden (or every) icon now, or hide them",
            "nook menubar move <app> shown|hidden|always   keep an icon in that section",
            "nook menubar arrange                      put every icon back in its section",
        ]
    }
}

extension BarSection {
    static func current(_ key: String) -> BarSection { BarSection(rawValue: Pref.string(key)) ?? .shown }
    static func parse(_ s: String) -> BarSection? {
        switch s.lowercased() {
        case "shown", "show", "visible": .shown
        case "hidden", "hide": .hidden
        case "always", "alwayshidden", "always-hidden": .alwaysHidden
        default: nil
        }
    }
}

/// What clicking Nook's icon does. Shift-click always gives access to the other surface.
typealias NookClick = StatusClickChoice

nonisolated extension StatusClickChoice: Choice {
    var label: String {
        switch self {
        case .both: "Folder and hidden icons"
        case .folder: "Folder only"
        case .icons: "Hidden icons only"
        case .quick: "Quick Actions"
        }
    }
}

nonisolated enum RehideMode: String, Choice {
    case smart, timed, manual
    var label: String {
        switch self {
        case .smart: "When I'm done"
        case .timed: "After a while"
        case .manual: "When I click again"
        }
    }
    var policy: RehidePolicy { RehidePolicy(rawValue: rawValue)! }
}

nonisolated enum NewIcons: String, Choice {
    case shown, hidden
    var label: String { self == .shown ? "Shown" : "Hidden" }
}

// MARK: - Moving icons

/// Moves menu bar icons across Nook's dividers with a ⌘-drag, as you would by hand (macOS lets no
/// app place another's icon). The dividers first go left of Nook, in order. One icon at a time,
/// re-reading the bar after each move; the pointer goes back where it was. Needs Accessibility.
final class IconMover {
    private(set) static var current: IconMover?
    private var queue: [(key: String, to: BarSection, tries: Int)]
    private unowned let tool: MenuBarTool
    private let back = CGEvent(source: nil)?.location
    private var dividerTries = 0
    private var cancelled = false
    private var didDrag = false

    private init(_ moves: [(key: String, to: BarSection)], tool: MenuBarTool) {
        queue = moves.map { ($0.key, $0.to, 0) }
        self.tool = tool
    }

    static func run(_ moves: [(key: String, to: BarSection)], tool: MenuBarTool) {
        guard current == nil else { return }
        let mover = IconMover(moves, tool: tool)
        current = mover
        mover.next()
    }

    func cancel() { cancelled = true }

    private func next() {
        guard !cancelled, AXIsProcessTrusted() else { return finish() }
        let sections = tool.sections
        tool.refresh() // true frames first: a divider's own window can't be trusted (see BarScanner)
        let nook = sections.nookRect
        guard let h = sections.hiddenRect, h.width < 60,
              nook != nil || AppModel.shared.status.hiddenForNotch else { return finish() }
        if dividerTries < 3 {
            if let nook, h.midX > nook.midX {
                dividerTries += 1
                return drag(from: CGPoint(x: h.midX, y: h.midY), to: CGPoint(x: nook.minX - 3, y: h.midY))
            }
            if let a = sections.alwaysRect, a.midX > h.midX {
                dividerTries += 1
                return drag(from: CGPoint(x: a.midX, y: a.midY), to: CGPoint(x: h.minX - 3, y: a.midY))
            }
        }
        guard sections.isPlacedRight, let (key, to, tries) = queue.first else { return finish() }
        guard tries < 3, let item = tool.items.first(where: { $0.key == key }),
              let f = item.frame, abs(f.midY - h.midY) < h.height / 2, item.movable else {
            queue.removeFirst()
            return next()
        }
        let slot = { (r: CGRect) in BarSlot(key: "", minX: r.minX, width: r.width) }
        let now = MenuBarLayout.section(of: item.slot!, hidden: slot(h), always: sections.alwaysRect.map(slot))
        guard now != to else {
            queue.removeFirst()
            return next()
        }
        queue[0].tries += 1
        let x = MenuBarLayout.dropX(for: to, hidden: slot(h), always: sections.alwaysRect.map(slot), nookMinX: nook.map { Double($0.minX) })
        drag(from: CGPoint(x: f.midX, y: f.midY), to: CGPoint(x: x, y: f.midY))
    }

    /// One ⌘-drag along the menu bar, pointer put back after (`nook://debug/drag`).
    static func drag(fromX: Double, toX: Double) {
        let back = CGEvent(source: nil)?.location
        let y = 16.0
        post(.mouseMoved, CGPoint(x: fromX, y: y))
        post(.leftMouseDown, CGPoint(x: fromX, y: y))
        for i in 1...12 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06 + Double(i) * 0.016) {
                post(.leftMouseDragged, CGPoint(x: fromX + (toX - fromX) * Double(i) / 12, y: y))
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            post(.leftMouseUp, CGPoint(x: toX, y: y))
            if let back { CGWarpMouseCursorPosition(back) }
        }
    }

    private static func post(_ type: CGEventType, _ p: CGPoint) {
        let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
        e?.flags = .maskCommand
        e?.post(tap: .cghidEventTap)
    }

    /// Press, move in small steps and let go, all with ⌘ held: the menu bar's own rearranging.
    private func drag(from: CGPoint, to: CGPoint) {
        func post(_ type: CGEventType, _ p: CGPoint) {
            let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
            e?.flags = .maskCommand
            e?.post(tap: .cghidEventTap)
        }
        didDrag = true
        post(.mouseMoved, from)
        post(.leftMouseDown, from)
        let steps = 12
        var lastPoint = from
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06 + Double(i) * 0.016) {
                guard !self.cancelled else { return }
                lastPoint = CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)
                post(.leftMouseDragged, lastPoint)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06 + Double(steps + 2) * 0.016) {
            post(.leftMouseUp, lastPoint)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.next() }
        }
    }

    private func finish() {
        if didDrag, !cancelled, let back { CGWarpMouseCursorPosition(back) }
        Self.current = nil
        tool.arranged()
    }
}

// MARK: - The folder's tiles

/// One menu bar icon, as a tile in the Menu Bar folder.
@Observable
final class MenuBarItemTile: NookTool {
    var item: BarItem
    @ObservationIgnored private unowned let owner: MenuBarTool
    init(item: BarItem, owner: MenuBarTool) { self.item = item; self.owner = owner }

    var id: String { "menubar.\(item.key)" }
    var name: String { item.name }
    var symbol: String { "app" }
    var tint: Color { .teal }
    var badge: String? {
        guard owner.sections.isOn else { return nil }
        return switch owner.section(of: item) {
        case .shown: nil
        case .hidden: "‹"
        case .alwaysHidden: "«"
        }
    }
    var tileIcon: AnyView? { item.appURL.map { AnyView(Image(nsImage: IconCache.app($0.path)).resizable().scaledToFit()) } }

    func click(from origin: NSRect?) { owner.open(item) }
    func menu() -> NSMenu? {
        let current = owner.section(of: item)
        let place: [NSMenuItem] = owner.sections.isOn && item.movable && AXIsProcessTrusted()
            ? [.separator()] + BarSection.allCases.filter { $0 != .alwaysHidden || owner.sections.alwaysDivider != nil }.map { s in
                ClosureMenuItem(s.label, symbol: s == .shown ? "eye" : s == .hidden ? "eye.slash" : "eye.slash.circle", checked: s == current) {
                    self.owner.place(self.item.key, in: s)
                }
            } + [.separator()]
            : [.separator()]
        var rest: [NSMenuItem] = []
        if let url = item.appURL {
            let added = AppModel.shared.apps.state.items.contains { $0.path == url.path }
            rest = [
                ClosureMenuItem("Open \(item.name)", symbol: "arrow.up.forward.app") {
                    AppModel.shared.folder.close()
                    NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                },
                ClosureMenuItem(added ? "In Your Apps" : "Add to Apps", symbol: "square.grid.2x2") { if !added { AppModel.shared.apps.add([url]) } },
                ClosureMenuItem("Show in Finder", symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([url]) },
            ]
        }
        return NSMenu(items: [ClosureMenuItem("Open Its Menu", symbol: "menubar.arrow.down.rectangle") { self.owner.open(self.item) }] + place + rest)
    }
    func settings() -> AnyView { owner.settings() }
    func cli(_ cmd: NookCommand) -> CLIResult { .failure("") }
    var cliUsage: [String] { [] }
}

/// Shown alone in the Menu Bar folder when there are no other icons (or no Accessibility).
final class NoMenuBarAppsTile: NookTool {
    let id = "menubar.none"
    var name: String { AXIsProcessTrusted() ? "Refresh" : "Allow Access" }
    var symbol: String { AXIsProcessTrusted() ? "arrow.clockwise" : "hand.raised" }
    var tint: Color { .teal }
    func click(from origin: NSRect?) {
        if AXIsProcessTrusted() {
            (AppModel.shared.tool("menubar") as? MenuBarTool)?.refreshList()
            return
        }
        AppModel.shared.folder.close()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    func settings() -> AnyView { AnyView(EmptyView()) }
    func cli(_ cmd: NookCommand) -> CLIResult { .failure("") }
    var cliUsage: [String] { [] }
}

/// Beside the open folder's back button: hiding on or off.
private struct TuckButton: View {
    let tool: MenuBarTool
    @AppStorage(Pref.menuBarHide) private var hiding = false

    var body: some View {
        FolderPill(title: hiding ? "Hiding" : "Hide Icons", symbol: "chevron.left.2", on: hiding, tint: tool.tint) {
            tool.setHiding(!hiding)
        }
        .help(hiding ? "Icons you choose are hidden behind Nook. Click to show them all and remove the divider."
                     : "Hide the menu bar icons you choose behind Nook, like Ice.")
    }
}
