import AppKit
import NookCore

/// The menu bar icon (and any tools pinned out as their own icons).
///
/// Battery: the icon redraws only when something visible would change — a one-shot timer set
/// for the next 1 % of the soonest timer's ring (or the next second/minute if text is on),
/// with 10 % leeway so macOS can coalesce the wakeup. Nothing runs when no timer runs.
final class StatusItemController: NSObject {
    private var item: NSStatusItem?
    private(set) var hiddenForNotch = false
    private var pinned: [String: NSStatusItem] = [:]
    private var redraw: DispatchSourceTimer?
    private var folderOpen = false
    private var defaultsObserver: NSObjectProtocol?

    /// The icon's frame on screen: the folder and book zoom from here.
    var buttonRect: NSRect? { item?.isVisible == true ? item?.button?.nookScreenRect : nil }

    func containsButton(at point: NSPoint) -> Bool {
        if let activity = AppModel.shared.notch.islands?.activityButtonRect,
           let screen = NSScreen.screens.first(where: { $0.frame.intersects(activity) }),
           Self.contains(point, over: activity, on: screen) { return true }
        guard let rect = buttonRect, let screen = buttonWindow?.screen, rect.intersects(screen.frame) else { return false }
        return Self.contains(point, over: rect, on: screen)
    }

    private static func contains(_ point: NSPoint, over rect: NSRect, on screen: NSScreen) -> Bool {
        return point.x >= rect.minX && point.x < rect.maxX && point.y >= rect.minY && point.y <= screen.frame.maxY
    }
    var buttonWindow: NSWindow? { item?.button?.window }

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "Nook"
        if let b = item.button {
            b.target = self
            b.action = #selector(mainClicked(_:))
            b.sendAction(on: [.leftMouseUp, .rightMouseDown])
            (AppModel.shared.tool("float") as? FloatTool)?.edge?.attach(to: b)
            b.setAccessibilityLabel("Nook")
            b.setAccessibilityHelp(buttonHelp)
            // Hovering shows hidden menu bar icons (Menu Bar settings). A tracking area costs
            // nothing until the pointer crosses the icon.
            b.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
        }
        self.item = item
        syncVisibility()
        refresh()
        syncPinned()
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.prefsChanged() }
        }
    }

    /// Never remove the last persistent launcher when displays or island policy change.
    func syncVisibility() {
        guard let item else { return }
        let accessible = Pref.string(Pref.notchOpen) != "off" && NSScreen.screens.contains {
            $0.nookCutout != nil || (Pref.string(Pref.island) == "always" && NotchLayout.island(in: $0.visibleFrame) != nil)
        }
        let hidden = accessible && Pref.bool(Pref.hideNookIcon)
        let changed = hiddenForNotch != hidden
        hiddenForNotch = hidden
        if item.isVisible == hidden { item.isVisible = !hidden }
        if changed {
            syncPinned()
            refresh()
            (AppModel.shared.tool("stats") as? StatsTool)?.launcherChanged()
        }
        if changed, let bar = AppModel.shared.tool("menubar") as? MenuBarTool {
            bar.sections.launcherChanged()
            bar.collapse()
        }
    }

    // MARK: Clicks

    private var clickChoice: StatusClickChoice { StatusClickChoice(stored: Pref.string(Pref.menuBarClick)) }
    private var buttonHelp: String {
        let hiding = Pref.bool(Pref.menuBarHide)
        let primary: String = switch clickChoice.action(hiding: hiding) {
        case .quick: "the notch"
        case .icons: "hidden icons"
        case .folder where clickChoice == .both && hiding: "the folder and hidden icons"
        default: "the folder"
        }
        let alternate = clickChoice == .quick ? "the folder" : "the notch"
        let drop = Pref.bool("float.edgeDrop") ? " Drop a video or link to float it." : ""
        let reveal = hiding ? " Option-click to show every icon." : ""
        return "Click for \(primary). Shift-click for \(alternate)." + reveal + drop + " Right-click for settings."
    }

    @objc private func mainClicked(_ sender: NSStatusBarButton) {
        let model = AppModel.shared
        let event = NSApp.currentEvent
        let mousePress = event.flatMap { sender.nookMousePoint(for: $0) } != nil
        let flags: NSEvent.ModifierFlags = mousePress ? event?.modifierFlags ?? [] : []
        let bar = model.tool("menubar") as? MenuBarTool
        bar?.hoverEnded()
        model.notch.cancelHover()
        if mousePress, event?.type == .rightMouseDown || flags.contains(.control) {
            model.folder.closePanel()
            model.notch.hide(animated: false)
            if let event { show(menu: mainMenu(), on: item, pressedBy: event) }
            return
        }
        if flags.contains(.command) { return }

        switch clickChoice.action(hiding: bar?.sections.isOn == true,
                                  shift: flags.contains(.shift), option: flags.contains(.option)) {
        case .allIcons:
            bar?.show(all: true, reason: .click)
        case .icons:
            bar?.toggleFromStatusItem()
        case .quick:
            model.notch.clickLauncher(on: sender.window?.screen)
        case .folder:
            model.folder.toggle()
        }
    }

    @objc func mouseEntered(with event: NSEvent) {
        let bar = AppModel.shared.tool("menubar") as? MenuBarTool
        bar?.hoverBegan()
        guard let screen = event.window?.screen ?? buttonWindow?.screen, screen.nookCutout == nil,
              bar?.sections.isOn != true || !Pref.bool(Pref.menuBarHover) else { return }
        AppModel.shared.notch.entered(screen)
    }

    @objc func mouseExited(with event: NSEvent) {
        (AppModel.shared.tool("menubar") as? MenuBarTool)?.hoverEnded()
        if (event.window?.screen ?? buttonWindow?.screen)?.nookCutout == nil { AppModel.shared.notch.left() }
    }

    private func mainMenu() -> NSMenu {
        let model = AppModel.shared
        var items: [NSMenuItem] = [ClosureMenuItem("Open Nook", symbol: "folder") { model.folder.open() }]
        items.append(ClosureMenuItem("Open the Notch", symbol: "macbook") {
            model.folder.closePanel()
            model.notch.toggle(on: self.buttonWindow?.screen, keyboard: true)
        })
        if let tool = model.tool("float") as? FloatTool {
            if let feed = model.tool("feeds"), feed.showsTile {
                let site = FeedsTool.primary
                let visible = tool.state.windows.contains { $0.site == site && $0.kind == .web && !$0.hidden }
                let quickFeed = ClosureMenuItem((visible ? "Hide " : "Open ") + site.name) { tool.toggleFeed(site) }
                quickFeed.image = feed.menuImage
                items.append(quickFeed)
            }
            if tool.showsTile {
                items.append(ClosureMenuItem("New Float…", symbol: "pip.enter") {
                    model.folder.open(select: "float", focusInput: true)
                })
            }
        }
        items.append(.separator())
        for tool in model.tools {
            guard let sub = tool.menu() else { continue }
            let entry = NSMenuItem(title: tool.name, action: nil, keyEquivalent: "")
            entry.image = tool.menuImage
            entry.submenu = sub
            items.append(entry)
        }
        items += [
            .separator(),
            ClosureMenuItem(model.updater.available.map { "Update to \($0)" } ?? "Check for Updates…", symbol: "arrow.down.circle") {
                Task { await model.updater.check(userAsked: true) }
            },
            ClosureMenuItem("Take the Tour", symbol: "sparkles") { Welcome.start() },
            ClosureMenuItem("Settings…", symbol: "gearshape", key: ",") { model.settings.show() },
            ClosureMenuItem("Quit Nook", key: "q") { NSApp.terminate(nil) },
        ]
        return NSMenu(items: items)
    }

    /// Opens on press, like the system's own menu bar menus.
    private func show(menu: NSMenu, on item: NSStatusItem?, pressedBy down: NSEvent) {
        guard let item else { return }
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
        if down.type == .leftMouseDown || down.type == .rightMouseDown { releaseTracking(after: down) }
    }

    /// The button keeps tracking a press after our action runs. When our menu or drag loop has
    /// already eaten the mouse-up, the button would wait for the next one and hold Nook in
    /// event-tracking mode (ignoring `nook://` commands and typing). Hand it a mouse-up.
    private func releaseTracking(after down: NSEvent) {
        let type: NSEvent.EventType = down.type == .rightMouseDown ? .rightMouseUp : .leftMouseUp
        guard let up = NSEvent.mouseEvent(with: type, location: down.locationInWindow, modifierFlags: [],
                                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: down.windowNumber,
                                          context: nil, eventNumber: 0, clickCount: 1, pressure: 0) else { return }
        NSApp.postEvent(up, atStart: true)
    }

    /// Pinned tool icon: click, right-click, or press-and-drag (e.g. drag out a timer).
    @objc private func pinnedClicked(_ sender: NSStatusBarButton) {
        guard let id = sender.identifier?.rawValue, let tool = AppModel.shared.tool(id),
              let rect = sender.window?.frame else { return }
        func activate() {
            if id == "feeds", let float = AppModel.shared.tool("float") as? FloatTool {
                float.toggleFeed(FeedsTool.clickedSite, from: rect)
            } else { tool.click(from: rect) }
        }
        // VoiceOver and keyboard activation have no mouse-up to wait for.
        guard let event = NSApp.currentEvent, [.leftMouseDown, .rightMouseDown].contains(event.type) else { return activate() }
        if event.type == .rightMouseDown || event.modifierFlags.contains(.control) {
            let menu = tool.menu() ?? NSMenu()
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            menu.addItem(ClosureMenuItem("Unpin " + tool.name, symbol: "pin.slash") {
                UserDefaults.standard.set(false, forKey: Pref.pinned(id))
            })
            show(menu: menu, on: pinned[id], pressedBy: event)
            return
        }
        // Track the press ourselves: a status bar button gives us no drag callbacks.
        let start = NSEvent.mouseLocation
        var handler: (any DragHandler)?
        var dragStarted = false
        while let e = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture,
                                      inMode: .eventTracking, dequeue: true) {
            let p = NSEvent.mouseLocation
            if e.type == .leftMouseUp {
                if let handler { handler.end() } else if !dragStarted { activate() }
                NSApp.postEvent(e, atStart: true) // let the button's own tracking finish too
                return
            }
            if !dragStarted, hypot(p.x - start.x, p.y - start.y) > 4 {
                dragStarted = true
                handler = tool.makeDrag(from: rect)
            }
            handler?.update(to: p)
        }
    }

    /// A pinned tool's icon follows its symbol (Awake shows a steaming cup while it's on).
    func refreshPinned(_ id: String) {
        guard let b = pinned[id]?.button, let tool = AppModel.shared.tool(id) else { return }
        let name = id == "feeds" ? "Show or hide " + FeedsTool.primary.name : tool.name
        let image = tool.menuImage
        b.image = image?.withSymbolConfiguration(.init(pointSize: 14, weight: .medium)) ?? image
        b.setAccessibilityLabel(name)
        b.toolTip = tool.tileHint
    }

    private func syncPinned() {
        for tool in AppModel.shared.tools {
            let want = !hiddenForNotch && Pref.bool(Pref.pinned(tool.id))
            if want, pinned[tool.id] == nil {
                let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
                it.autosaveName = "Nook.\(tool.id)"
                if let b = it.button {
                    (tool as? FloatTool)?.edge?.attach(to: b)
                    b.identifier = NSUserInterfaceItemIdentifier(tool.id)
                    b.target = self
                    b.action = #selector(pinnedClicked(_:))
                    b.sendAction(on: [.leftMouseDown, .rightMouseDown])
                }
                pinned[tool.id] = it
                refreshPinned(tool.id)
            } else if want {
                if tool.id == "feeds" { refreshPinned(tool.id) }
                else { pinned[tool.id]?.button?.toolTip = tool.tileHint }
            } else if !want, let it = pinned.removeValue(forKey: tool.id) {
                NSStatusBar.system.removeStatusItem(it)
            }
        }
    }

    // MARK: Icon

    /// Redraw now and schedule the next visible change, if any.
    /// Any defaults write lands here (Plan's draft writes one per keystroke), so only redraw
    /// when a setting the menu bar shows actually changed.
    private var lastPrefs: [String] = []
    private func prefsChanged() {
        let now = [Pref.timerMenuBar, Pref.ringSteps, Pref.precision, Pref.feedSites, Pref.menuBarClick, Pref.notchOpen, Pref.island].map(Pref.string)
            + [Pref.menuBarHide, Pref.hideNookIcon, "float.edgeDrop"].map { Pref.bool($0) ? "1" : "0" }
            + AppModel.shared.tools.map { Pref.bool(Pref.pinned($0.id)) ? "1" + Pref.string($0.shortcutKey) : "0" }
        guard now != lastPrefs else { return }
        lastPrefs = now
        syncVisibility()
        AppModel.shared.notch.islands?.refreshActivity()
        item?.button?.setAccessibilityHelp(buttonHelp)
        refresh()
        syncPinned()
    }

    func setFolderOpen(_ open: Bool) {
        guard folderOpen != open, let button = item?.button else { return }
        folderOpen = open
        if button.image === Self.folderIcon || button.image === Self.openIcon {
            button.image = open ? Self.openIcon : Self.folderIcon
        }
        guard Motion.moves else { return }
        let pulse = CAKeyframeAnimation(keyPath: "transform.translation.y")
        pulse.values = open ? [0, -1.7, 0.7, 0] : [0, 1.3, 0]
        pulse.duration = open ? 0.28 : 0.18
        button.layer?.add(pulse, forKey: "nookFolder")
    }

    func refresh() {
        redraw?.cancel()
        redraw = nil
        guard !hiddenForNotch, let button = item?.button else { return }
        let mode = MenuBarCountdown.current(Pref.timerMenuBar)
        guard mode != .off, AppModel.shared.notch.islands?.showsIntegratedTimer != true,
              let timer = (AppModel.shared.tool("timer") as? TimerTool)?.soonest else {
            button.image = folderOpen ? Self.openIcon : Self.folderIcon
            let alternate = clickChoice == .quick ? "folder" : "the notch"
            button.toolTip = "Nook · Shift-click for " + alternate + (Pref.bool(Pref.menuBarHide) ? " · Option-click to show every icon" : " · Right-click for settings")
            button.setAccessibilityValue(nil)
            button.title = ""
            button.imagePosition = .imageOnly
            return
        }
        let now = Date()
        let left = timer.remaining(at: now)
        let detail = timer.endDate.map { "Ends at " + Fmt.time($0) } ?? "Paused · " + Fmt.clock(left) + " left"
        button.toolTip = "Nook · " + detail
        button.setAccessibilityValue(detail)
        let steps = RingSteps.current(Pref.ringSteps).count
        button.image = Self.ring(progress: steps > 0 ? timer.progress(at: now) : 0, paused: timer.state == .paused)
        let text: String = switch mode {
        case .minutes: Fmt.minutes(left)
        case .seconds: Fmt.clock(left)
        default: ""
        }
        button.attributedTitle = NSAttributedString(string: text.isEmpty ? "" : " " + text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
        ])
        button.imagePosition = text.isEmpty ? .imageOnly : .imageLeading
        guard timer.state == .running, left > 0 else { return }

        var next = steps > 0 ? max(1, timer.duration / steps) : left + 0.05
        if mode == .seconds { next = left.truncatingRemainder(dividingBy: 1) + 0.02 }
        if mode == .minutes {
            let toMinute = left.truncatingRemainder(dividingBy: 60)
            next = min(next, (toMinute < 0.05 ? 60 : toMinute) + 0.02)
        }
        next = min(next, left + 0.05)
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(wallDeadline: .now() + next, leeway: Precision.leeway(.milliseconds(Int(next * 100))))
        t.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
        t.resume()
        redraw = t
    }

    static let folderIcon = folderSymbol("folder")
    static let openIcon = folderSymbol("folder.fill")

    private static func folderSymbol(_ name: String) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        let img = NSImage(systemSymbolName: name, accessibilityDescription: "Nook")!.withSymbolConfiguration(config)!
        img.isTemplate = true
        return img
    }

    /// Template ring: faint track, remaining time as a solid arc from 12 o'clock.
    static func ring(progress: Double, paused: Bool) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let r = rect.insetBy(dx: 2.5, dy: 2.5)
            let track = NSBezierPath(ovalIn: r)
            track.lineWidth = 1.5
            NSColor.black.withAlphaComponent(0.38).setStroke()
            track.stroke()
            let remaining = 1 - progress
            if remaining > 0.002 {
                let arc = NSBezierPath()
                arc.appendArc(withCenter: NSPoint(x: r.midX, y: r.midY), radius: r.width / 2,
                              startAngle: 90, endAngle: 90 - 360 * remaining, clockwise: true)
                arc.lineWidth = 2.2
                arc.lineCapStyle = .round
                NSColor.black.setStroke()
                arc.stroke()
            }
            NSColor.black.setFill()
            if paused {
                NSBezierPath(roundedRect: NSRect(x: r.midX - 2.6, y: r.midY - 2.5, width: 1.8, height: 5), xRadius: 0.9, yRadius: 0.9).fill()
                NSBezierPath(roundedRect: NSRect(x: r.midX + 0.8, y: r.midY - 2.5, width: 1.8, height: 5), xRadius: 0.9, yRadius: 0.9).fill()
            } else {
                NSBezierPath(ovalIn: NSRect(x: r.midX - 1.4, y: r.midY - 1.4, width: 2.8, height: 2.8)).fill()
            }
            return true
        }
        img.isTemplate = true
        return img
    }
}

extension NSStatusBarButton {
    var nookScreenRect: NSRect? {
        guard let window, !bounds.isEmpty else { return nil }
        return window.convertToScreen(convert(bounds, to: nil))
    }

    /// Native menu bar events can arrive through the system menu bar process without the
    /// button's NSWindow. Keep AppKit's full-width window number and fall back to the pointer.
    func nookMousePoint(for event: NSEvent) -> NSPoint? {
        guard event.type == .leftMouseUp || event.type == .rightMouseDown, let window else { return nil }
        if event.window === window || (event.windowNumber != 0 && event.windowNumber == window.windowNumber) {
            return convert(event.locationInWindow, from: nil)
        }
        guard let screen = window.screen, let rect = nookScreenRect else { return nil }
        let pointer = NSEvent.mouseLocation
        // The system gives status items the full height of the menu bar for hitting the top edge.
        guard pointer.x >= rect.minX, pointer.x < rect.maxX,
              pointer.y >= rect.minY, pointer.y <= screen.frame.maxY else { return nil }
        return convert(window.convertPoint(fromScreen: pointer), from: nil)
    }
}
