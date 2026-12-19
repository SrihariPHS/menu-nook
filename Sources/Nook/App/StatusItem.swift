import AppKit
import NookCore

/// Nook's own menu bar icon. It only appears on a Mac where no display can show the notch or the
/// island, so there is always a way in. A click opens Nook.
///
/// Battery: the icon redraws only when something visible would change — a one-shot timer set
/// for the next 1 % of the soonest timer's ring (or the next second/minute if text is on),
/// with 10 % leeway so macOS can coalesce the wakeup. Nothing runs when no timer runs.
final class StatusItemController: NSObject {
    private var item: NSStatusItem?
    private(set) var hiddenForNotch = false
    private var redraw: DispatchSourceTimer?
    private var defaultsObserver: NSObjectProtocol?

    /// The icon's frame on screen.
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
            b.action = #selector(clicked(_:))
            b.sendAction(on: [.leftMouseUp, .rightMouseDown])
            (AppModel.shared.tool("float") as? FloatTool)?.edge?.attach(to: b)
            b.setAccessibilityLabel("Nook")
            b.setAccessibilityHelp("Click to open Nook. Right-click for settings.")
            // Hovering opens the notch, as it does at the camera. A tracking area costs nothing
            // until the pointer crosses the icon.
            b.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
        }
        self.item = item
        syncVisibility()
        refresh()
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.prefsChanged() }
        }
    }

    /// Never remove the last way in when displays or the island's setting change.
    func syncVisibility() {
        guard let item else { return }
        let hidden = NSScreen.screens.contains {
            $0.nookCutout != nil || (Pref.string(Pref.island) == "always" && NotchLayout.island(in: $0.visibleFrame) != nil)
        }
        let changed = hiddenForNotch != hidden
        hiddenForNotch = hidden
        if item.isVisible == hidden { item.isVisible = !hidden }
        if changed { refresh() }
        if changed, let bar = AppModel.shared.tool("menubar") as? MenuBarTool {
            bar.sections.launcherChanged()
            bar.collapse()
        }
    }

    // MARK: Clicks

    @objc private func clicked(_ sender: NSStatusBarButton) {
        let model = AppModel.shared
        let event = NSApp.currentEvent
        let mousePress = event.flatMap { sender.nookMousePoint(for: $0) } != nil
        let flags: NSEvent.ModifierFlags = mousePress ? event?.modifierFlags ?? [] : []
        let bar = model.tool("menubar") as? MenuBarTool
        bar?.hoverEnded()
        model.notch.cancelHover()
        if mousePress, event?.type == .rightMouseDown || flags.contains(.control) {
            model.notch.hide(animated: false)
            if let event { show(menu: menu(), pressedBy: event) }
            return
        }
        if flags.contains(.command) { return }
        if flags.contains(.option), let bar, bar.sections.isOn { return bar.toggle(all: true, reason: .click) }
        model.notch.clickLauncher(on: sender.window?.screen)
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

    private func menu() -> NSMenu {
        let model = AppModel.shared
        return NSMenu(items: [
            ClosureMenuItem("Open Nook", symbol: "macbook") { model.notch.show(on: self.buttonWindow?.screen, takeFocus: true) },
            ClosureMenuItem("Settings…", symbol: "gearshape", key: ",") { model.settings.show() },
            ClosureMenuItem(model.updater.available.map { "Update to \($0)" } ?? "Check for Updates…", symbol: "arrow.down.circle") {
                Task { await model.updater.check(userAsked: true) }
            },
            .separator(),
            ClosureMenuItem("Quit Nook", key: "q") { NSApp.terminate(nil) },
        ])
    }

    /// Opens on press, like the system's own menu bar menus.
    private func show(menu: NSMenu, pressedBy down: NSEvent) {
        guard let item else { return }
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
        if down.type == .leftMouseDown || down.type == .rightMouseDown { releaseTracking(after: down) }
    }

    /// The button keeps tracking a press after our action runs. When our menu has already eaten the
    /// mouse-up, the button would wait for the next one and hold Nook in event-tracking mode
    /// (ignoring `nook://` commands and typing). Hand it a mouse-up.
    private func releaseTracking(after down: NSEvent) {
        let type: NSEvent.EventType = down.type == .rightMouseDown ? .rightMouseUp : .leftMouseUp
        guard let up = NSEvent.mouseEvent(with: type, location: down.locationInWindow, modifierFlags: [],
                                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: down.windowNumber,
                                          context: nil, eventNumber: 0, clickCount: 1, pressure: 0) else { return }
        NSApp.postEvent(up, atStart: true)
    }

    // MARK: Icon

    /// Any defaults write lands here (Plan's draft writes one per keystroke), so only redraw
    /// when a setting the icon shows actually changed.
    private var lastPrefs: [String] = []
    private func prefsChanged() {
        let now = [Pref.timerMenuBar, Pref.ringSteps, Pref.precision, Pref.island].map(Pref.string)
        guard now != lastPrefs else { return }
        lastPrefs = now
        syncVisibility()
        AppModel.shared.notch.islands?.refreshActivity()
        refresh()
    }

    /// Redraw now and schedule the next visible change, if any.
    func refresh() {
        redraw?.cancel()
        redraw = nil
        guard !hiddenForNotch, let button = item?.button else { return }
        let mode = MenuBarCountdown.current(Pref.timerMenuBar)
        guard mode != .off, AppModel.shared.notch.islands?.showsIntegratedTimer != true,
              let timer = (AppModel.shared.tool("timer") as? TimerTool)?.soonest else {
            button.image = Self.icon
            button.toolTip = "Nook · Right-click for settings"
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

    static let icon: NSImage = {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        let img = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "Nook")!.withSymbolConfiguration(config)!
        img.isTemplate = true
        return img
    }()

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
