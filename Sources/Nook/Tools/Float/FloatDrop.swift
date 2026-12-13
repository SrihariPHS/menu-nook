import AppKit
import NookCore
import SwiftUI
import UniformTypeIdentifiers

extension NotchGesture {
    mutating func update(with event: NSEvent, eligible: Bool, toward direction: Direction) -> Bool {
        let phase: Phase = switch event.phase {
        case .began: .began
        case .changed: .changed
        default: .other
        }
        return update(phase: phase, precise: event.hasPreciseScrollingDeltas, momentum: !event.momentumPhase.isEmpty,
                      eligible: eligible, deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY,
                      inverted: event.isDirectionInvertedFromDevice, toward: direction)
    }
}

/// A nonactivating drop card, shared by the menu bar and the top edge of the screen.
final class FloatDrop: NSView {
    static let types: [NSPasteboard.PasteboardType] = [.fileURL, .URL, .string]
    private static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    static func links(_ board: NSPasteboard) -> [URL] {
        guard board.types?.contains(concealed) == false else { return [] }
        let urls = board.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] ?? []
        if !urls.isEmpty { return urls.filter { FloatTool.supports($0) } }
        guard let text = board.string(forType: .string), let url = FloatURL.pastedLink(text) else { return [] }
        return [url]
    }

    /// Only an explicit Tray target can park files. Elsewhere the complete drag must
    /// be either a web link or movies. Do not inspect file contents on the main thread.
    static func payload(_ board: NSPasteboard, tray: Bool, float: Bool) -> (urls: [URL], park: Bool) {
        let reject: ([URL], Bool) = ([], false)
        guard tray || float, let types = board.types, !types.contains(concealed) else { return reject }
        let count = board.pasteboardItems?.count ?? 0
        if types.contains(.fileURL) {
            let files = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
                .filter(\.isFileURL)
            guard !files.isEmpty, files.count == count else { return reject }
            if tray { return (files, true) }
            guard float, files.allSatisfy({ !$0.hasDirectoryPath &&
                UTType(filenameExtension: $0.pathExtension)?.conforms(to: .movie) == true
            }) else { return reject }
            return (files, false)
        }
        guard float, count == 1,
              let raw = board.string(forType: .URL) ?? board.string(forType: .string),
              let url = FloatURL.pastedLink(raw) else { return reject }
        return ([url], false)
    }

    private weak var tool: FloatTool?
    private var exitWork: DispatchWorkItem?
    private var shelf: NSPanel?
    private var sequence: Int?
    private weak var destination: NSWindow?
    private(set) var parking = false
    var hasActiveDrop: Bool { sequence != nil || shelf != nil }
    private var prefsObserver: NSObjectProtocol?
    private var mode = ""
    private var compact = false
    private var islandMode = ""
    private var preferIsland = false
    private var activity = true
    private var showFloat = false
    private let artwork = NSImageView()

    init(tool: FloatTool) {
        self.tool = tool
        super.init(frame: NSRect(x: 0, y: 0, width: 336, height: 96))
        artwork.frame = bounds
        artwork.imageScaling = .scaleAxesIndependently
        artwork.setAccessibilityLabel("Release to Float")
        addSubview(artwork)
        registerForDraggedTypes(Self.types)
        let center = NotificationCenter.default
        prefsObserver = center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePreference() }
        }
        center.addObserver(self, selector: #selector(refreshCutouts), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        updatePreference()
    }
    required init?(coder: NSCoder) { nil }

    private var cutoutTargets: [NSPanel] = []
    private var enabled = false

    private func updatePreference() {
        let requested = Pref.bool("float.edgeDrop")
        let opening = Pref.string(Pref.notchOpen)
        let small = Pref.bool(Pref.notchCompact)
        let dropChanged = enabled != requested
        let islands = Pref.string(Pref.island)
        let float = Pref.bool(Pref.floatShow)
        let standalone = Pref.bool(Pref.preferIsland)
        let showActivity = Pref.bool(Pref.notchActivity)
        guard dropChanged || mode != opening || compact != small || islandMode != islands ||
              standalone != preferIsland || activity != showActivity || float != showFloat else { return }
        preferIsland = standalone
        activity = showActivity
        islandMode = islands
        showFloat = float
        enabled = requested
        mode = opening
        compact = small
        refreshCutouts()
    }

    /// Only a native dragging destination can start Float. Mouse drags (including
    /// timer pulls) have no payload, even if macOS still holds a previous drag.
    /// Register only the physical gap between the two menu areas, never a menu or a page.
    @objc private func refreshCutouts() {
        dismiss()
        let notch = AppModel.shared.notch
        notch.hide(animated: false)
        notch.configureIslands(on: mode == "off" ? [] : NSScreen.screens,
                               mode: islandMode, integrateCamera: !preferIsland)
        AppModel.shared.status.syncVisibility()
        cutoutTargets.forEach { $0.orderOut(nil) }
        cutoutTargets.removeAll()
        guard enabled || mode != "off" else { return }
        for screen in NSScreen.screens {
            guard let rect = screen.nookCutout else { continue }
            let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = .nookShelf
            panel.isOpaque = false
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.animationBehavior = .none
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            panel.backgroundColor = NSColor.black.withAlphaComponent(0.012)
            let receiver = Receiver(owner: self, frame: NSRect(origin: .zero, size: rect.size))
            if !enabled { receiver.unregisterDraggedTypes() }
            if mode != "off" {
                panel.acceptsMouseMovedEvents = true
                receiver.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                                         owner: receiver, userInfo: nil))
            }
            panel.contentView = receiver
            panel.setAccessibilityElement(false)
            panel.orderFrontRegardless()
            cutoutTargets.append(panel)
            if mode == "hover", NotchLayout.hoverHit(NSEvent.mouseLocation, in: rect) { notch.entered(screen) }
        }
        updateBridge()
    }

    // Fill only the camera gap. The housing has rounded lower corners which otherwise
    // leave two slivers of wallpaper between the hardware and the expanding panel.
    func updateBridge() {
        let screen = shelf?.screen ?? AppModel.shared.notch.screen
        AppModel.shared.notch.islands?.cover(on: screen)
        paintConnections()
    }

    func paintConnections() {
        let notch = AppModel.shared.notch
        let screen = shelf?.screen ?? notch.screen
        for target in cutoutTargets {
            guard let display = target.screen else { continue }
            let connected = display.nookConnection != nil &&
                (display == screen || notch.islands?.hasAttachedActivity(on: display) == true)
            target.backgroundColor = connected ? .black : NSColor.black.withAlphaComponent(0.012)
        }
    }

    func attach(to button: NSStatusBarButton) {
        let receiver = Receiver(owner: self, frame: button.bounds)
        receiver.autoresizingMask = [.width, .height]
        button.addSubview(receiver)
    }

    private final class Receiver: NSView {
        weak var owner: FloatDrop?

        init(owner: FloatDrop, frame: NSRect) {
            self.owner = owner
            super.init(frame: frame)
            registerForDraggedTypes(FloatDrop.types)
            setAccessibilityElement(false)
        }
        required init?(coder: NSCoder) { nil }

        private var swipe = NotchGesture()

        override func mouseEntered(with event: NSEvent) {
            updateHover()
        }
        override func mouseMoved(with event: NSEvent) {
            updateHover(motion: event)
        }
        private func updateHover(motion: NSEvent? = nil) {
            guard !(superview is NSStatusBarButton), owner?.hasActiveDrop == false,
                  let screen = window?.screen else { return }
            AppModel.shared.notch.entered(screen, motion: motion)
        }
        override func scrollWheel(with event: NSEvent) {
            let notch = AppModel.shared.notch
            let screen = window?.screen
            let eligible = !(superview is NSStatusBarButton) && notch.canSwipeOpen &&
                NotchLayout.hoverHit(window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation,
                                     in: screen?.nookCutout)
            if eligible, event.phase == .began, event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty {
                notch.cancelHover()
            }
            if swipe.update(with: event, eligible: eligible, toward: .down), let screen {
                notch.openBySwipe(on: screen)
            } else {
                super.scrollWheel(with: event)
            }
        }
        override func rightMouseDown(with event: NSEvent) {
            guard !(superview is NSStatusBarButton), owner?.mode != "off" else { return }
            AppModel.shared.notch.hide()
            AppModel.shared.settings.show("notch")
        }
        override func mouseExited(with event: NSEvent) {
            swipe = NotchGesture()
            AppModel.shared.notch.left(window?.screen)
        }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            guard !(superview is NSStatusBarButton), owner?.mode != "off" else { return }
            AppModel.shared.notch.clickTopEdge(on: window?.screen, modifiers: event.modifierFlags)
        }

        // Let the system status button keep its native clicks, tracking and Command-drag.
        override func hitTest(_ point: NSPoint) -> NSView? {
            if superview is NSStatusBarButton,
               let event = NSApp.currentEvent, [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) { return nil }
            return super.hitTest(point)
        }
        override func wantsPeriodicDraggingUpdates() -> Bool { false }
        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            guard let owner, owner.enabled else { return [] }
            let op = owner.draggingEntered(sender)
            guard !op.isEmpty else { return [] }
            if !(superview is NSStatusBarButton), let screen = window?.screen,
               !(AppModel.shared.notch.isOpen && AppModel.shared.notch.screen == screen) {
                owner.present(on: screen)
            }
            (superview as? NSStatusBarButton)?.highlight(true)
            return op
        }
        override func draggingExited(_ sender: NSDraggingInfo?) {
            (superview as? NSStatusBarButton)?.highlight(false)
            owner?.draggingExited(sender)
        }
        override func draggingEnded(_ sender: NSDraggingInfo) {
            (superview as? NSStatusBarButton)?.highlight(false)
            owner?.draggingEnded(sender)
        }
        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            (superview as? NSStatusBarButton)?.highlight(false)
            return owner?.performDragOperation(sender) == true
        }
    }

    func stop() {
        NotificationCenter.default.removeObserver(self)
        if let prefsObserver { NotificationCenter.default.removeObserver(prefsObserver); self.prefsObserver = nil }
        enabled = false
        mode = "off"
        refreshCutouts()
    }

    private func present(on screen: NSScreen) {
        if let shelf {
            if shelf.screen == screen { return }
            // Keep the current sequence when a drag crosses to another display.
            shelf.orderOut(nil)
            shelf.contentView = nil
            self.shelf = nil
        }
        AppModel.shared.notch.hide(animated: false)
        let cutout = screen.nookConnection
        let safeTop = cutout?.minY ?? (screen.visibleFrame.maxY - 6)
        let rect = NSRect(x: (cutout?.midX ?? screen.frame.midX) - bounds.midX,
                          y: safeTop - bounds.height, width: bounds.width, height: bounds.height)
        let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .nookShelf
        panel.isOpaque = false
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = self
        shelf = panel
        // Display finished artwork directly in AppKit while the drag loop is tracking.
        let renderer = ImageRenderer(content: DropCard(neck: cutout?.width ?? 0)
            .frame(width: rect.width, height: rect.height))
        renderer.scale = screen.backingScaleFactor
        artwork.image = renderer.nsImage
        panel.display()
        panel.orderFrontRegardless()
        updateBridge()
    }

    private func dismiss() {
        exitWork?.cancel()
        exitWork = nil
        sequence = nil
        destination = nil
        if parking { AppModel.shared.notch.state.trayDrop = false }
        parking = false
        guard let shelf else { return }
        self.shelf = nil
        shelf.orderOut(nil)
        shelf.contentView = nil
        updateBridge()
        artwork.image = nil
    }

    private func isTrayDestination(_ sender: NSDraggingInfo) -> Bool {
        let notch = AppModel.shared.notch
        return notch.trayTarget(sender)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        exitWork?.cancel()
        exitWork = nil
        let notch = AppModel.shared.notch
        let tray = isTrayDestination(sender)
        // AppKit supplies a source object only for in-process drags. The explicitly
        // opened Tray can still receive files from Nook.
        guard enabled, tray || sender.draggingSource == nil else {
            dismiss()
            return []
        }
        let (urls, park) = Self.payload(sender.draggingPasteboard, tray: tray,
                                        float: showFloat)
        let mask = sender.draggingSourceOperationMask
        let operation = [.copy, .link, .generic].first(where: mask.contains) ?? NSDragOperation()
        let accepted = !urls.isEmpty && !operation.isEmpty && (park || sender.draggingSource == nil)
        sender.numberOfValidItemsForDrop = accepted ? urls.count : 0
        sequence = accepted ? sender.draggingSequenceNumber : nil
        guard accepted else { dismiss(); return [] }
        destination = sender.draggingDestinationWindow
        parking = park
        notch.state.trayDrop = park
        return operation
    }

    override func wantsPeriodicDraggingUpdates() -> Bool { false }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        if let sender {
            guard sender.draggingSequenceNumber == sequence else { return }
            if let window = sender.draggingDestinationWindow, window !== destination { return }
        }
        sequence = nil
        destination = nil
        if parking { AppModel.shared.notch.state.trayDrop = false }
        parking = false
        guard shelf != nil else { return }
        // Moving from the camera receiver into the drop card is one continuous drag.
        // Allow the new destination to take over before removing the card.
        exitWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.dismiss() }
        exitWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        if sender.draggingSequenceNumber == sequence { dismiss() }
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard sequence == sender.draggingSequenceNumber, sender.draggingDestinationWindow === destination else { return false }
        defer { dismiss() }
        guard enabled, let tool, parking || sender.draggingSource == nil,
              !sender.draggingSourceOperationMask.intersection([.copy, .link, .generic]).isEmpty else { return false }
        let notch = AppModel.shared.notch
        let (urls, park) = Self.payload(sender.draggingPasteboard, tray: isTrayDestination(sender), float: showFloat)
        guard !urls.isEmpty, park == parking else { return false }
        if park {
            let screen = sender.draggingDestinationWindow?.screen ?? shelf?.screen ?? notch.screen
            dismiss()
            notch.receiveFiles(urls, on: screen)
        } else if urls[0].isFileURL {
            if notch.isOpen { notch.hide() }
            Task { [weak self, weak tool] in
                for file in urls {
                    let access = await FloatFileAccess.check(file, requiresRegularFile: true)
                    guard let self, enabled, showFloat else { return }
                    if let reason = access.message {
                        FloatFileAccess.showFailure("Can’t float this video", for: file, reason: reason)
                        return
                    }
                }
                tool?.drop(urls)
            }
        } else {
            tool.drop(urls)
            if notch.isOpen { notch.hide() }
        }
        return true
    }
}

private struct DropCard: View {
    let neck: CGFloat

    var body: some View {
        NotchDropLabel(accepted: true)
            .padding(.horizontal, 19)
            .padding(.top, neck > 0 ? 10 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(NotchSurface(neck: neck, expanded: true, ready: true))
            .padding(.horizontal, 14).padding(.bottom, 15)
            .environment(\.colorScheme, .dark)
    }
}
