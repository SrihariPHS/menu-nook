import AppKit
import NookCore
import SwiftUI

/// Live activity follows the selected launcher on each display.
final class IslandShelf: NSObject {
    private let screens: [NSScreen]
    private let always: Bool
    private let integrateCamera: Bool
    private var covered: NSScreen?
    private var panels: [NSPanel] = []
    private let status = Status()
    private weak var watching: FloatController?
    private var stopped = false
    private var activityItem: NSStatusItem?
    private var redraw: DispatchSourceTimer?
    private weak var activityWindow: NSWindow?
    private var integratedTimerWasVisible = false
    private var videoPaused: Bool?
    private var settlingBridge = false
    private var items: [LiveItem] = []
    /// Everything after the first, or all of it when nothing is part of the notch.
    private(set) lazy var drops = screens.flatMap { screen in LiveSide.allCases.map { LiveShelf(screen: screen, side: $0) } }

    private static let itemWidth: CGFloat = 108
    private static let transportWidth: CGFloat = 24
    fileprivate static let pillTransportWidth: CGFloat = 32
    fileprivate static let pillTransportInset: CGFloat = 3
    fileprivate static let cameraTransportInset: CGFloat = 7

    var activityButton: NSStatusBarButton? { activityItem?.button }

    var activityButtonRect: NSRect? {
        guard activityItem?.isVisible == true, let button = activityButton, let window = button.window,
              window.occlusionState.contains(.visible), let screen = window.screen,
              let rect = button.nookScreenRect else { return nil }
        let top = screen.frame.maxY
        let barHeight = max(NSStatusBar.system.thickness, screen.safeAreaInsets.top)
        let left = screen.nookCutout?.maxX ?? screen.frame.minX
        guard rect.minX >= left - 1, rect.maxX <= screen.frame.maxX + 1,
              rect.minY >= top - barHeight - 1, rect.maxY <= top + 1 else { return nil }
        return rect
    }

    var showsIntegratedTimer: Bool { menuBarTimer != nil && activityButtonRect != nil }
    private var menuBarTimer: NookTimer? {
        status.cameraCountdown == .off ? nil : status.timer
    }

    @Observable final class Status {
        var timer: NookTimer?
        var video: FloatController?
        /// The first live thing, whatever it is.
        var item: LiveItem?
        var cameraCountdown = MenuBarCountdown.current(Pref.timerMenuBar)
        var cameraRingSteps = RingSteps.current(Pref.ringSteps).count
    }

    init(screens: [NSScreen], always: Bool, integrateCamera: Bool) {
        self.screens = screens
        self.always = always
        self.integrateCamera = integrateCamera
        super.init()
        observe(initial: true)
    }

    func stop() {
        stopped = true
        watching?.watchFromIsland(false)
        watching = nil
        removeActivity()
        syncMainTimer()
        panels.forEach { $0.orderOut(nil); $0.contentView = nil }
        panels.removeAll()
        drops.forEach { $0.stop() }
    }

    private func observe(initial: Bool = false) {
        guard !stopped else { return }
        let model = AppModel.shared
        let (items, video, paused) = withObservationTracking {
            let items = LiveCenter.shared.items
            let video = items.first?.kind == .video ? (model.tool("float") as? FloatTool)?.activeVideo : nil
            return (items, video, integrateCamera ? video?.video.paused : nil)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        let timer = items.first?.timer
        let sourceChanged = timer != status.timer || status.video !== video || items != self.items
        self.items = items
        if status.item != items.first { withAnimation(Motion.page) { status.item = items.first } }
        if sourceChanged || initial {
            status.timer = timer
            status.video = video
            updateActivity()
            updatePanels()
        } else if activityButton != nil, menuBarTimer == nil, paused != videoPaused {
            renderActivity()
        }
    }

    func connection(on screen: NSScreen) -> NSRect? { integrateCamera ? screen.nookCutout : nil }

    /// What is drawn there. The window beside the camera is wider, and clear past its ends.
    func frame(on screen: NSScreen) -> NSRect? {
        guard let window = panels.first(where: { $0.screen == screen }) else { return nil }
        return Self.beside && connection(on: screen) != nil ? cameraFrame(on: screen) : window.frame
    }

    /// The thing that opens when you point at (or click) what shows by the camera: the wings open what
    /// is in them, and the camera between them opens Nook as usual. A question waiting for an answer
    /// has the camera too, until you have seen it.
    func pointed(at p: NSPoint, on screen: NSScreen) -> LiveItem? {
        guard let item = status.item, let frame = frame(on: screen), panels.contains(where: { $0.screen == screen && $0.isVisible }),
              NotchLayout.hoverHit(p, in: frame) else { return nil }
        if item.kind == .question, seen != item.title { seen = item.title; return item }
        guard let camera = connection(on: screen), Self.beside else { return nil }
        return p.x < camera.minX || p.x > camera.maxX ? item : nil
    }
    private var seen: String?

    func launcherFrame(on screen: NSScreen) -> NSRect? {
        guard var frame = frame(on: screen) else { return nil }
        if Self.beside, connection(on: screen) != nil { return frame }
        let attached = connection(on: screen) != nil
        if (attached ? menuBarTimer : status.timer) != nil || status.video != nil {
            frame.size.width -= Self.pillTransportWidth + (attached ? Self.cameraTransportInset : Self.pillTransportInset)
        }
        return frame
    }

    func hasAttachedActivity(on screen: NSScreen) -> Bool {
        connection(on: screen) != nil && panels.contains { $0.screen == screen && $0.isVisible }
    }

    /// The expanding surface replaces its source capsule on that display only.
    func cover(on screen: NSScreen?) {
        guard covered != screen else { return }
        covered = screen
        updatePanels()
    }

    /// Settings → Notch: activity either side of the camera, or in a strip under it.
    static var beside: Bool { Pref.string(Pref.notchPlace) != "below" }
    /// The most the window leaves for a wing.
    fileprivate static let reach: CGFloat = 150

    /// How wide each wing is: as wide as what is in it, with the same space either side.
    static func wings(_ item: LiveItem?) -> (left: CGFloat, right: CGFloat) {
        guard let item else { return (0, 0) }
        let words = item.timer.map { timer in
            let seconds = timer.remaining(at: .now), short = seconds > 60 && ProcessInfo.processInfo.isLowPowerModeEnabled
            let left = (short ? Fmt.minutes(seconds) : Fmt.clock(seconds)).map { $0.isNumber ? "0" : String($0) }.joined()
            return width(left, .monospacedDigitSystemFont(ofSize: 13, weight: .semibold))
        } ?? (item.kind == .video ? 12 : width(item.text, .systemFont(ofSize: 12.5, weight: .semibold)))
        return (38, words == 0 ? 14 : min(reach - 10, words + 24))
    }
    private static func width(_ s: String, _ font: NSFont) -> CGFloat { s.isEmpty ? 0 : ceil((s as NSString).size(withAttributes: [.font: font]).width) }

    private func cameraFrame(on screen: NSScreen) -> NSRect? {
        guard connection(on: screen) == nil || LiveShape.now == .notch else { return nil }
        if Self.beside, connection(on: screen) != nil, let seam = screen.nookConnection {
            let (left, right) = Self.wings(status.item)
            return NSRect(x: seam.minX - left, y: seam.minY, width: left + seam.width + right, height: seam.height)
        }
        guard connection(on: screen) != nil, let seam = screen.nookConnection,
              seam.width >= NotchLayout.islandSize.width,
              seam.minY - NotchLayout.activityHeight >= screen.visibleFrame.minY else { return nil }
        return NSRect(x: seam.minX, y: seam.minY - NotchLayout.activityHeight,
                      width: seam.width, height: NotchLayout.activityHeight)
    }

    private var usesMenuBarActivity: Bool {
        LiveShape.now == .notch && screens.contains { connection(on: $0) != nil } && !screens.contains { cameraFrame(on: $0) != nil }
    }

    func refreshActivity() {
        guard !stopped else { return }
        updateActivity()
        updatePanels()
    }

    private func updateActivity() {
        let mode = MenuBarCountdown.current(Pref.timerMenuBar)
        let steps = RingSteps.current(Pref.ringSteps).count
        if status.cameraCountdown != mode { status.cameraCountdown = mode }
        if status.cameraRingSteps != steps { status.cameraRingSteps = steps }
        guard usesMenuBarActivity, menuBarTimer != nil || status.video != nil else {
            removeActivity()
            syncMainTimer()
            return
        }
        let width: CGFloat = menuBarTimer != nil && mode == .ring ? 56 : Self.itemWidth
        if activityItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: width)
            activityItem = item
            if let button = item.button {
                button.target = self
                button.action = #selector(activityClicked(_:))
                button.sendAction(on: [.leftMouseUp])
                button.imagePosition = .imageOnly
                button.setAccessibilityHelp("Open Quick Actions. Option-click to pause or resume.")
            }
        } else if activityItem?.length != width {
            activityItem?.length = width
        }
        watchActivityWindow()
        renderActivity()
        syncMainTimer()
    }

    private static let layoutNotifications: [Notification.Name] = [
        NSWindow.didChangeOcclusionStateNotification, NSWindow.didMoveNotification,
        NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification
    ]

    private func watchActivityWindow() {
        let window = activityButton?.window
        guard activityWindow !== window else { return }
        unwatchActivityWindow()
        guard let window else { return }
        activityWindow = window
        for name in Self.layoutNotifications {
            NotificationCenter.default.addObserver(self, selector: #selector(activityLayoutChanged(_:)), name: name, object: window)
        }
    }

    private func unwatchActivityWindow() {
        guard let activityWindow else { return }
        for name in Self.layoutNotifications {
            NotificationCenter.default.removeObserver(self, name: name, object: activityWindow)
        }
        self.activityWindow = nil
    }

    private func removeActivity() {
        redraw?.cancel()
        redraw = nil
        unwatchActivityWindow()
        if let activityItem { NSStatusBar.system.removeStatusItem(activityItem) }
        activityItem = nil
        videoPaused = nil
    }

    private func syncMainTimer() {
        let visible = showsIntegratedTimer
        guard integratedTimerWasVisible != visible else { return }
        integratedTimerWasVisible = visible
        // The owner assigns a newly created shelf after its initializer returns.
        DispatchQueue.main.async { AppModel.shared.status.refresh() }
    }

    @objc private func activityLayoutChanged(_ notification: Notification) {
        renderActivity()
        syncMainTimer()
        updatePlaybackWatch()
    }

    @objc private func activityClicked(_ sender: NSStatusBarButton) {
        if let event = NSApp.currentEvent, event.type == .leftMouseUp,
           let point = sender.nookMousePoint(for: event) {
            guard !event.modifierFlags.contains(.command) else { return }
            if event.modifierFlags.contains(.option) || point.x >= sender.bounds.maxX - Self.transportWidth {
                _ = toggleActivityPlayback()
                return
            }
        }
        AppModel.shared.notch.clickLauncher(on: sender.window?.screen)
    }

    private func toggleActivityPlayback() -> Bool {
        if let displayed = menuBarTimer {
            guard let timers = AppModel.shared.tool("timer") as? TimerTool,
                  let timer = timers.soonest, timer.id == displayed.id else { return false }
            if timer.state == .paused { timers.resume(timer.id) } else { timers.pause(timer.id) }
        } else if let video = status.video {
            video.togglePlay()
        } else {
            return false
        }
        return true
    }

    private func renderActivity() {
        redraw?.cancel()
        redraw = nil
        guard let button = activityButton else { return }
        let timer = menuBarTimer
        let date = Date.now
        let left = timer?.remaining(at: date) ?? 0
        let mode = status.cameraCountdown
        let ringOnly = timer != nil && mode == .ring
        let useMinutes = mode == .minutes
        let title = timer == nil ? "Float" : ringOnly ? "" : useMinutes ? Fmt.minutes(left) : Fmt.clock(left)
        let width = activityItem?.length ?? Self.itemWidth
        let subject = timer == nil ? "Float video" : "Timer"
        videoPaused = timer == nil ? status.video?.video.paused : nil
        let paused = timer.map { $0.state == .paused } ?? videoPaused ?? false
        let action = (paused ? "Resume " : "Pause ") + subject.lowercased()
        let summary = timer == nil ? (paused ? "Paused" : "Playing") : (paused ? "Paused, " : "") + Fmt.clock(left) + " left"

        let steps = status.cameraRingSteps
        button.image = Self.activityImage(title: title, width: width, progress: timer.map { steps > 0 ? $0.progress(at: date) : 0 }, paused: paused)
        button.setAccessibilityValue(summary)
        if button.accessibilityCustomActions()?.first?.name != action {
            button.setAccessibilityLabel(subject)
            button.setAccessibilityCustomActions([NSAccessibilityCustomAction(name: action) { [weak self] in
                self?.toggleActivityPlayback() ?? false
            }])
            button.toolTip = "Open Quick Actions · " + action
        }

        guard let timer, timer.state == .running, left > 0, activityButtonRect != nil,
              !ringOnly || steps > 0 else { return }
        let delay = CountdownCadence(mode: mode, ringSteps: steps).delay(left: left, duration: timer.duration)
        let tick = DispatchSource.makeTimerSource(queue: .main)
        tick.schedule(wallDeadline: .now() + max(0.025, delay), leeway: .milliseconds(50))
        tick.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.renderActivity() } }
        tick.resume()
        redraw = tick
    }

    private static func activityImage(title: String, width: CGFloat, progress: Double?, paused: Bool) -> NSImage {
        let leading = progress.map { StatusItemController.ring(progress: $0, paused: false) }
            ?? NSImage(systemSymbolName: "pip", accessibilityDescription: nil)
        let control = NSImage(systemSymbolName: paused ? "play.fill" : "pause.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        let label = NSAttributedString(string: title, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.black
        ])
        let size = NSSize(width: width - 8, height: 22)
        let dividerX = size.width - transportWidth + 4
        let image = NSImage(size: size, flipped: false) { rect in
            leading?.draw(in: NSRect(x: 0, y: 2, width: 18, height: 18))
            if !title.isEmpty {
                let labelHeight = ceil(label.size().height)
                label.draw(with: NSRect(x: 24, y: floor((rect.height - labelHeight) / 2),
                                        width: dividerX - 28, height: labelHeight),
                           options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            }
            NSColor.black.withAlphaComponent(0.32).setFill()
            NSBezierPath(rect: NSRect(x: dividerX, y: 5, width: 1, height: 12)).fill()
            if let control {
                let x = dividerX + (rect.width - dividerX - control.size.width) / 2 + 1
                control.draw(at: NSPoint(x: x, y: (rect.height - control.size.height) / 2),
                             from: .zero, operation: .sourceOver, fraction: 1)
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private func updatePanels() {
        panels.removeAll { window in
            if let screen = window.screen, panelFrame(on: screen) != nil { return false }
            window.orderOut(nil)
            window.contentView = nil
            return true
        }
        for screen in screens where !panels.contains(where: { $0.screen == screen }) {
            guard var bounds = panelFrame(on: screen) else { continue }
            if Self.beside, connection(on: screen) != nil, let seam = screen.nookConnection { bounds = seam.insetBy(dx: -Self.reach, dy: 0) }
            let window = NSPanel(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
            let attached = connection(on: screen) != nil
            window.title = attached ? "Nook Live Activity" : "Nook Island"
            window.level = .nookShelf
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = !attached
            window.hidesOnDeactivate = false
            window.animationBehavior = .none
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            panels.append(window)
        }
        for window in panels {
            if window.screen == covered {
                if window.isVisible {
                    window.orderOut(nil)
                    window.contentView = nil
                }
            } else if !window.isVisible, let screen = window.screen {
                let seam = connection(on: screen)
                let host = IslandHost(rootView: IslandRoot(status: status, screen: screen, camera: seam?.size, beside: Self.beside))
                host.sizingOptions = []
                host.frame = NSRect(origin: .zero, size: window.frame.size)
                host.addTrackingArea(NSTrackingArea(rect: .zero,
                    options: [.mouseEnteredAndExited, .mouseMoved, .inVisibleRect, .activeAlways], owner: host, userInfo: nil))
                if Pref.bool("float.edgeDrop") { host.registerForDraggedTypes(FloatDrop.types) }
                window.acceptsMouseMovedEvents = true
                window.contentView = host
                window.orderFrontRegardless()
            }
        }
        if !settlingBridge {
            settlingBridge = true
            (AppModel.shared.tool("float") as? FloatTool)?.edge?.updateBridge()
            settlingBridge = false
        }
        updatePlaybackWatch()
        updateDrops()
    }

    /// Each kind goes to its own side. What is in someone's hand is laid out where it would land.
    func updateDrops() {
        guard !stopped else { return }
        let shape = LiveShape.now, own = LiveSide.own(), usual = LiveSide.current(Pref.liveSide), hand = LiveHand.shared
        for shelf in drops {
            let screen = shelf.screen, attached = connection(on: screen) != nil
            let leads = !attached || shape == .notch, rest = leads ? Array(items.dropFirst()) : items
            let wings = attached && shape == .notch && Self.beside && !items.isEmpty
            guard let edge = attached ? (wings ? cameraFrame(on: screen) : screen.nookConnection) : panelFrame(on: screen) else { shelf.update([], edge: .zero, shape: .dot, covered: false); continue }
            var mine = rest.filter { $0.id != hand.item?.id && (shape == .notch ? .right : own[$0.kind] ?? usual) == shelf.side }
            if let held = hand.item, rest.contains(where: { $0.id == held.id }), case .place(let side, let at) = hand.spot, side == shelf.side { mine.insert(held, at: min(at, mine.count)) }
            shelf.update(mine, edge: edge, shape: shape == .notch ? .dot : shape, covered: covered == screen)
        }
    }

    private func panelFrame(on screen: NSScreen) -> NSRect? {
        if connection(on: screen) != nil {
            guard menuBarTimer != nil || (status.timer == nil && status.item != nil) else { return nil }
            return cameraFrame(on: screen)
        }
        guard always || status.item != nil else { return nil }
        return NotchLayout.island(in: screen.visibleFrame)
    }

    private func updatePlaybackWatch() {
        let showsVideo = (menuBarTimer == nil && activityButtonRect != nil)
            || panels.contains { window in
                guard window.isVisible, let screen = window.screen else { return false }
                return (connection(on: screen) == nil ? status.timer : menuBarTimer) == nil
            }
        let player = showsVideo ? status.video : nil
        guard watching !== player else { return }
        watching?.watchFromIsland(false)
        watching = player
        watching?.watchFromIsland(true)
    }

    private final class IslandHost: NSHostingView<IslandRoot> {
        private var notch: NotchController { AppModel.shared.notch }
        private var pull = CameraPull()
        private var overLauncher = false
        private var swipe = NotchGesture()

        private var launcher: NSRect? { notch.islands?.launcherFrame(on: rootView.screen) }
        private func updateHover(motion: NSEvent? = nil) {
            let inside = NotchLayout.hoverHit(NSEvent.mouseLocation, in: launcher)
            if overLauncher && !inside { notch.left(rootView.screen, fromIsland: true) }
            overLauncher = inside
            if inside {
                notch.entered(rootView.screen, fromIsland: true, motion: motion)
            }
        }
        override func mouseEntered(with event: NSEvent) {
            super.mouseEntered(with: event)
            updateHover()
        }
        override func mouseMoved(with event: NSEvent) {
            super.mouseMoved(with: event)
            updateHover(motion: event)
        }
        override func mouseExited(with event: NSEvent) {
            super.mouseExited(with: event)
            swipe = NotchGesture()
            overLauncher = false
            notch.left(rootView.screen, fromIsland: true)
        }
        override func scrollWheel(with event: NSEvent) {
            if notch.isOpen, notch.scrolled(event, over: window) { return }
            let eligible = notch.canSwipeOpen &&
                NotchLayout.hoverHit(window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation,
                                     in: launcher)
            if eligible, event.phase == .began, event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty {
                notch.cancelHover()
            }
            if swipe.update(with: event, eligible: eligible, toward: .down) {
                notch.openBySwipe(on: rootView.screen)
            } else {
                super.scrollWheel(with: event)
            }
        }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func wantsPeriodicDraggingUpdates() -> Bool { false }
        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { notch.dragOver(sender, on: rootView.screen) }
        override func draggingExited(_ sender: NSDraggingInfo?) { notch.dragLeft() }
        override func draggingEnded(_ sender: NSDraggingInfo) { notch.dragLeft() }
        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { notch.dropped(sender) }
        // The wings are one target: click to open, pull for a timer.
        private var wings: Bool { rootView.camera != nil && rootView.beside }
        override func mouseDown(with event: NSEvent) { if wings { notch.cancelHover(); pull.down() } else { super.mouseDown(with: event) } }
        override func mouseDragged(with event: NSEvent) { if wings { pull.dragged() } else { super.mouseDragged(with: event) } }
        override func mouseUp(with event: NSEvent) {
            guard wings else { return super.mouseUp(with: event) }
            if pull.up() { notch.clickTopEdge(on: rootView.screen, modifiers: event.modifierFlags) }
        }
    }
}

struct IslandRoot: View {
    let status: IslandShelf.Status
    let screen: NSScreen
    let camera: CGSize?
    let beside: Bool

    var body: some View {
        if let camera, beside { ActivityWings(status: status, camera: camera) }
        else { IslandPill(status: status, screen: screen, cameraWidth: camera?.width) }
    }
}

struct IslandPill: View {
    let status: IslandShelf.Status
    let screen: NSScreen
    var cameraWidth: CGFloat? = nil
    var preview = false
    @State private var over = false
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var notch: NotchController { AppModel.shared.notch }
    private var attached: Bool { cameraWidth != nil }
    private var timer: NookTimer? {
        attached && status.cameraCountdown == .off ? nil : status.timer
    }
    private var tint: Color {
        return timer == nil ? .init(red: 0.58, green: 0.69, blue: 1) : .orange
    }

    var body: some View {
        let cap = UnevenRoundedRectangle(topLeadingRadius: attached ? 0 : 16, bottomLeadingRadius: attached ? 12 : 16, bottomTrailingRadius: attached ? 12 : 16, topTrailingRadius: attached ? 0 : 16, style: .continuous)
        let height = attached ? NotchLayout.activityHeight : NotchLayout.islandSize.height
        let glow = attached ? (over ? 0.28 : 0.16) : (over ? 0.32 : 0.18)
        HStack(spacing: 0) {
            Button { notch.clickTopEdge(on: screen, modifiers: NSEvent.modifierFlags) } label: {
                HStack(spacing: 8) {
                    if let timer {
                        timerLine(timer)
                    } else if status.video == nil, let item = status.item, item.timer == nil {
                        Image(systemName: item.symbol)
                        Text(item.text.isEmpty ? item.title : item.text).truncationMode(.tail)
                    } else {
                        Image(systemName: status.video == nil ? "square.grid.2x2.fill" : "pip")
                            .foregroundStyle(tint.gradient)
                            .shadow(color: tint.opacity(0.38), radius: 5)
                        Text(status.video == nil ? "Nook" : "Float")
                        if status.video == nil {
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.leading, timer == nil && status.video == nil ? 0 : 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.capsule)
            }
            .accessibilityHint("Show Quick Actions")
            .contextMenu { if !preview { Button("Notch settings…") { AppModel.shared.settings.show("camera") } } }
            .onHover { inside in
                guard !preview else { return }
                over = inside
            }
            if timer != nil || status.video != nil {
                let paused = timer.map { $0.state == .paused } ?? status.video?.video.paused ?? false
                Button {
                    if let timer {
                        guard let timers = AppModel.shared.tool("timer") as? TimerTool,
                              let current = timers.soonest, current.id == timer.id else { return }
                        if current.state == .paused { timers.resume(current.id) } else { timers.pause(current.id) }
                    } else {
                        status.video?.togglePlay()
                    }
                } label: {
                    Image(systemName: paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 11, weight: .bold))
                        .contentTransition(Motion.moves ? .symbolEffect(.replace) : .opacity)
                        .background {
                            if attached {
                                ZStack {
                                    if reduceTransparency {
                                        Capsule().fill(.white.opacity(0.14))
                                    } else {
                                        Color.clear.glassEffect(.regular.tint(.black.opacity(0.45)), in: .capsule)
                                    }
                                }
                                .frame(width: 27, height: 19)
                                .allowsHitTesting(false)
                            }
                        }
                        .frame(width: IslandShelf.pillTransportWidth, height: height)
                        .contentShape(.rect)
                }
                .padding(.trailing, attached ? IslandShelf.cameraTransportInset : IslandShelf.pillTransportInset)
                .accessibilityLabel((paused ? "Resume " : "Pause ") + (timer == nil ? "video" : "timer"))
            }
        }
        .font(.system(size: 13, weight: .semibold, design: .rounded))
        .foregroundStyle(.white)
        .buttonStyle(PressableStyle(scale: attached ? 0.97 : 0.92))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(width: cameraWidth ?? NotchLayout.islandSize.width, height: height)
        .background {
            ZStack {
                LinearGradient(colors: [.black, Color(white: attached ? 0.045 : 0.07)], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [tint.opacity(glow), .clear],
                               center: UnitPoint(x: attached ? 0.32 : 0.14, y: 1), startRadius: 1, endRadius: 52)
                if attached {
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .center)
                }
            }
        }
        .clipShape(cap)
        .overlay {
            cap.stroke(LinearGradient(stops: [.init(color: attached ? .clear : .white.opacity(0.24), location: 0),
                                              .init(color: .white.opacity(attached ? 0.07 : 0.14), location: 0.17),
                                              .init(color: tint.opacity(0.26), location: 1)],
                                      startPoint: .top, endPoint: .bottom),
                       lineWidth: contrast == .increased ? 1.65 : 0.8)
                .allowsHitTesting(false)
        }
        .animation(Motion.press, value: over)
        .animation(Motion.layout, value: timer?.id)
        .animation(Motion.layout, value: status.video?.state.id)
        .environment(\.colorScheme, .dark)
    }

    private func timerLine(_ timer: NookTimer) -> some View {
        let cadence = attached ? CountdownCadence(mode: status.cameraCountdown, ringSteps: status.cameraRingSteps) : nil
        return CountdownLabel(timer: timer, compact: true, preview: preview, cadence: cadence) { date, label in
            HStack(spacing: 8) {
                ZStack {
                    Circle().stroke(tint.opacity(0.3), lineWidth: 2)
                    Circle().trim(from: 0, to: cadence?.ringSteps == 0 ? 1 : max(0, 1 - timer.progress(at: date)))
                        .stroke(tint, style: .init(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 13, height: 13)
                .accessibilityHidden(true)
                Text(cadence?.mode == .ring ? "Timer" : label).monospacedDigit()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Timer")
            .accessibilityValue((timer.state == .paused ? "Paused, " : "") + Fmt.clock(timer.remaining(at: date)) + " left")
        }
    }
}

struct CountdownCadence: Equatable {
    let mode: MenuBarCountdown
    let ringSteps: Double

    func delay(left: TimeInterval, duration: TimeInterval) -> TimeInterval {
        let ringDelay = ringSteps > 0 ? max(1, duration / ringSteps) : left
        if mode == .ring { return min(left, ringDelay) }
        let interval: TimeInterval = mode == .minutes ? 60 : 1
        let textDelay = left - (ceil(left / interval) - 1) * interval
        return min(textDelay, ringDelay)
    }
}

/// Redraw on the next visible digit change, without an animation display link. A stopped
/// timer or settings preview doesn't schedule any work. Re-read the wall clock on every tick.
struct CountdownLabel<Content: View>: View {
    let timer: NookTimer
    let compact: Bool
    let preview: Bool
    var cadence: CountdownCadence? = nil
    @ViewBuilder var content: (Date, String) -> Content
    @State private var now = Date.now

    private struct Tick: Equatable {
        let timer: NookTimer
        let cadence: CountdownCadence?
    }

    private func textInterval(left: TimeInterval) -> TimeInterval {
        if let cadence { return cadence.mode == .minutes ? 60 : 1 }
        return compact && left > 60 && ProcessInfo.processInfo.isLowPowerModeEnabled ? 60 : 1
    }

    var body: some View {
        let left = timer.remaining(at: now)
        let minutes = textInterval(left: left) == 60
        content(now, minutes ? Fmt.minutes(left) : Fmt.clock(left))
            .task(id: Tick(timer: timer, cadence: cadence)) {
                now = .now
                guard !preview, timer.state == .running else { return }
                if let cadence, cadence.mode == .ring && cadence.ringSteps == 0 { return }
                while !Task.isCancelled {
                    let left = timer.remaining(at: now)
                    guard left > 0 else { break }
                    let interval = textInterval(left: left)
                    let delay = cadence?.delay(left: left, duration: timer.duration)
                        ?? left - (ceil(left / interval) - 1) * interval
                    do {
                        try await Task.sleep(for: .seconds(max(0.025, delay)), tolerance: .milliseconds(50))
                    } catch { break }
                    now = .now
                }
            }
    }
}
