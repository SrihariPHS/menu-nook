import AppKit
import NookCore

/// The menu bar icon (and any tools pinned out as their own icons).
///
/// Battery: the icon redraws only when something visible would change — a one-shot timer set
/// for the next 1 % of the soonest timer's ring (or the next second/minute if text is on),
/// with 10 % leeway so macOS can coalesce the wakeup. Nothing runs when no timer runs.
final class StatusItemController: NSObject {
    private var item: NSStatusItem?
    private var pinned: [String: NSStatusItem] = [:]
    private var redraw: DispatchSourceTimer?
    private var defaultsObserver: NSObjectProtocol?

    /// The icon's frame on screen: the folder and book zoom from here.
    var buttonRect: NSRect? { buttonWindow?.frame }
    var buttonWindow: NSWindow? { item?.button?.window }

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "Nook"
        if let b = item.button {
            b.target = self
            b.action = #selector(mainClicked(_:))
            b.sendAction(on: [.leftMouseDown, .rightMouseDown])
            b.setAccessibilityLabel("Nook")
            // Hovering shows hidden menu bar icons (Menu Bar settings). A tracking area costs
            // nothing until the pointer crosses the icon.
            b.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
        }
        self.item = item
        refresh()
        syncPinned()
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.prefsChanged() }
        }
    }

    // MARK: Clicks

    @objc private func mainClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }
        let bar = AppModel.shared.tool("menubar") as? MenuBarTool
        bar?.hoverEnded()
        if event.type == .rightMouseDown || event.modifierFlags.contains(.control) {
            show(menu: mainMenu(), on: item, pressedBy: event)
        } else if bar?.nookClicked(option: event.modifierFlags.contains(.option)) != true {
            AppModel.shared.folder.toggle()
        }
    }

    @objc func mouseEntered(with event: NSEvent) { (AppModel.shared.tool("menubar") as? MenuBarTool)?.hoverBegan() }
    @objc func mouseExited(with event: NSEvent) { (AppModel.shared.tool("menubar") as? MenuBarTool)?.hoverEnded() }

    private func mainMenu() -> NSMenu {
        let model = AppModel.shared
        var items: [NSMenuItem] = [ClosureMenuItem("Open Nook", symbol: "folder") { model.folder.open() }]
        for tool in model.tools {
            guard let sub = tool.menu() else { continue }
            let entry = NSMenuItem(title: tool.name, action: nil, keyEquivalent: "")
            entry.image = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil)
            entry.submenu = sub
            items.append(entry)
        }
        items += [
            .separator(),
            ClosureMenuItem(model.updater.available.map { "Update to \($0)" } ?? "Check for Updates…", symbol: "arrow.down.circle") {
                Task { await model.updater.check(userAsked: true) }
            },
            ClosureMenuItem("Take the Tour", symbol: "sparkles") { model.tour.start() },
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
        releaseTracking(after: down)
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
              let event = NSApp.currentEvent, let rect = sender.window?.frame else { return }
        if event.type == .rightMouseDown || event.modifierFlags.contains(.control) {
            if let menu = tool.menu() { show(menu: menu, on: pinned[id], pressedBy: event) }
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
                if let handler { handler.end() } else if !dragStarted { tool.click(from: rect) }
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
        b.image = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: tool.name)
    }

    private func syncPinned() {
        for tool in AppModel.shared.tools {
            let want = Pref.bool(Pref.pinned(tool.id))
            if want, pinned[tool.id] == nil {
                let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
                it.autosaveName = "Nook.\(tool.id)"
                if let b = it.button {
                    b.image = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: tool.name)
                    b.identifier = NSUserInterfaceItemIdentifier(tool.id)
                    b.target = self
                    b.action = #selector(pinnedClicked(_:))
                    b.sendAction(on: [.leftMouseDown, .rightMouseDown])
                }
                pinned[tool.id] = it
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
        let now = [Pref.timerMenuBar, Pref.ringSteps, Pref.precision].map(Pref.string)
            + AppModel.shared.tools.map { Pref.bool(Pref.pinned($0.id)) ? "1" : "0" }
        guard now != lastPrefs else { return }
        lastPrefs = now
        refresh()
        syncPinned()
    }

    func refresh() {
        guard let button = item?.button else { return }
        redraw?.cancel()
        redraw = nil
        let mode = MenuBarCountdown.current(Pref.timerMenuBar)
        guard mode != .off, let timer = (AppModel.shared.tool("timer") as? TimerTool)?.soonest else {
            button.image = Self.folderIcon
            button.title = ""
            button.imagePosition = .imageOnly
            return
        }
        let now = Date()
        let left = timer.remaining(at: now)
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

    static let folderIcon: NSImage = {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        let img = NSImage(systemSymbolName: "folder", accessibilityDescription: "Nook")!.withSymbolConfiguration(config)!
        img.isTemplate = true
        return img
    }()

    /// Template ring: faint track, remaining time as a solid arc from 12 o'clock.
    static func ring(progress: Double, paused: Bool) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let r = rect.insetBy(dx: 2.5, dy: 2.5)
            let track = NSBezierPath(ovalIn: r)
            track.lineWidth = 1.5
            NSColor.black.withAlphaComponent(0.28).setStroke()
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
