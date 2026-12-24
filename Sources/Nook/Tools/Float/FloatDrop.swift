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

/// What can be dropped on Nook, and the small views that wait for it: one over each camera and
/// one on the menu bar icon. The notch itself shows where a drag can land.
final class FloatDrop: NSObject {
    static let types: [NSPasteboard.PasteboardType] = [.fileURL, .URL, .string]
    private static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    static func links(_ board: NSPasteboard) -> [URL] {
        guard board.types?.contains(concealed) == false else { return [] }
        let urls = board.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] ?? []
        if !urls.isEmpty { return urls.filter { FloatTool.supports($0) } }
        guard let text = board.string(forType: .string), let url = FloatURL.pastedLink(text) else { return [] }
        return [url]
    }

    /// Everything being dragged: files, or one link.
    static func urls(_ board: NSPasteboard) -> [URL] {
        guard let types = board.types, !types.contains(concealed) else { return [] }
        if types.contains(.fileURL) {
            return (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).filter(\.isFileURL)
        }
        guard board.pasteboardItems?.count == 1, let raw = board.string(forType: .URL) ?? board.string(forType: .string),
              let url = FloatURL.pastedLink(raw) else { return [] }
        return [url]
    }

    /// Where a drag may go. Judged by type alone, so nothing reads a file on the main thread.
    static func offers(_ board: NSPasteboard, internalDrag: Bool) -> Set<DropSpot> {
        let urls = urls(board)
        guard let first = urls.first else { return [] }
        let float = Pref.bool(Pref.floatShow) && !internalDrag
        guard first.isFileURL else { return float ? [.float] : [] }
        let movies = urls.allSatisfy { !$0.hasDirectoryPath && UTType(filenameExtension: $0.pathExtension)?.conforms(to: .movie) == true }
        return float && movies ? [.float, .tray, .airdrop] : [.tray, .airdrop]
    }

    /// Nook only ever keeps a reference, so a copy or a link will do; never take a file from a
    /// source that would move it.
    static func operation(_ sender: NSDraggingInfo) -> NSDragOperation {
        let mask = sender.draggingSourceOperationMask
        return mask.contains(.copy) ? .copy : mask.contains(.link) ? .link : []
    }

    private weak var tool: FloatTool?
    private var prefsObserver: NSObjectProtocol?, screensObserver: NSObjectProtocol?
    private var applied: [String] = []
    private var waiting = false
    private var enabled = false
    private var mode = "off"
    private var cutoutTargets: [NSPanel] = []

    init(tool: FloatTool) {
        self.tool = tool
        super.init()
        let center = NotificationCenter.default
        prefsObserver = center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePreference() }
        }
        screensObserver = center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshCutouts() }
        }
        updatePreference()
    }

    private func updatePreference() {
        let now = [String(Pref.double(Pref.islandPosition)), Pref.notchOpen, Pref.island, Pref.islandShape, Pref.notchPlace, Pref.liveShape, Pref.liveSide, Pref.liveSize].map(Pref.string)
            + ["float.edgeDrop", Pref.floatShow, Pref.preferIsland, Pref.notchActivity].map { Pref.bool($0) ? "1" : "0" }
        guard now != applied else { return }
        // Changed from the open notch: wait until it closes rather than shut it under your hand.
        if AppModel.shared.notch.isOpen { waiting = true; return }
        waiting = false
        applied = now
        refreshCutouts()
    }

    /// Covers only the physical gap between the two menu areas, never a menu or a page.
    private func refreshCutouts() {
        (enabled, mode) = (Pref.bool("float.edgeDrop"), Pref.string(Pref.notchOpen))
        let notch = AppModel.shared.notch
        notch.hide(animated: false)
        notch.configureIslands(on: mode == "off" ? [] : NSScreen.screens, mode: Pref.string(Pref.island), integrateCamera: !Pref.bool(Pref.preferIsland))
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
                receiver.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: receiver, userInfo: nil))
            }
            panel.contentView = receiver
            panel.setAccessibilityElement(false)
            panel.orderFrontRegardless()
            cutoutTargets.append(panel)
            if mode == "hover", NotchLayout.hoverHit(NSEvent.mouseLocation, in: rect) { notch.entered(screen) }
        }
        updateBridge()
    }

    /// The open notch replaces the activity beside or under the camera on its own display, and
    /// black behind the camera's rounded corners hides the slivers of wallpaper there.
    func updateBridge() {
        let notch = AppModel.shared.notch
        if waiting, !notch.isOpen { DispatchQueue.main.async { [weak self] in self?.updatePreference() } }
        notch.islands?.cover(on: notch.screen)
        for target in cutoutTargets {
            guard let display = target.screen else { continue }
            let connected = display.nookConnection != nil && (display == notch.screen || notch.islands?.hasAttachedActivity(on: display) == true)
            target.backgroundColor = connected ? .black : NSColor.black.withAlphaComponent(0.012)
        }
    }

    func attach(to button: NSStatusBarButton) {
        let receiver = Receiver(owner: self, frame: button.bounds)
        receiver.autoresizingMask = [.width, .height]
        button.addSubview(receiver)
    }

    /// Plays what was dropped, once macOS says the files can be read.
    func float(_ urls: [URL], from origin: NSRect? = nil) {
        guard let tool, let first = urls.first else { return }
        guard first.isFileURL else { return tool.drop(urls, from: origin) }
        Task { [weak tool] in
            for file in urls {
                let access = await FloatFileAccess.check(file, requiresRegularFile: true)
                if let reason = access.message { return FloatFileAccess.showFailure("Can’t float this video", for: file, reason: reason) }
            }
            tool?.drop(urls, from: origin)
        }
    }

    func stop() {
        if let screensObserver { NotificationCenter.default.removeObserver(screensObserver); self.screensObserver = nil }
        if let prefsObserver { NotificationCenter.default.removeObserver(prefsObserver); self.prefsObserver = nil }
        cutoutTargets.forEach { $0.orderOut(nil) }
        cutoutTargets.removeAll()
    }

    private final class Receiver: NSView {
        weak var owner: FloatDrop?
        private var swipe = NotchGesture()
        private var pull = CameraPull()
        private var onButton: Bool { superview is NSStatusBarButton }

        init(owner: FloatDrop, frame: NSRect) {
            self.owner = owner
            super.init(frame: frame)
            registerForDraggedTypes(FloatDrop.types)
            setAccessibilityElement(false)
        }
        required init?(coder: NSCoder) { nil }

        override func mouseEntered(with event: NSEvent) { hovered() }
        override func mouseMoved(with event: NSEvent) { hovered(motion: event) }
        private func hovered(motion: NSEvent? = nil) {
            guard !onButton, let screen = window?.screen else { return }
            AppModel.shared.notch.entered(screen, motion: motion)
        }
        override func mouseExited(with event: NSEvent) {
            swipe = NotchGesture()
            AppModel.shared.notch.left(window?.screen)
        }
        override func scrollWheel(with event: NSEvent) {
            let notch = AppModel.shared.notch, screen = window?.screen
            if !onButton, notch.isOpen, notch.scrolled(event, over: window) { return }
            let point = window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
            let eligible = !onButton && notch.canSwipeOpen && NotchLayout.hoverHit(point, in: screen?.nookCutout)
            if eligible, event.phase == .began, event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty { notch.cancelHover() }
            if swipe.update(with: event, eligible: eligible, toward: .down), let screen { notch.openBySwipe(on: screen) }
            else { super.scrollWheel(with: event) }
        }
        override func rightMouseDown(with event: NSEvent) {
            guard !onButton, owner?.mode != "off" else { return }
            AppModel.shared.notch.activate("settings")
        }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            guard !onButton, owner?.mode != "off" else { return }
            AppModel.shared.notch.cancelHover()
            pull.down()
        }
        override func mouseDragged(with event: NSEvent) { if !onButton, owner?.mode != "off" { pull.dragged() } }
        override func mouseUp(with event: NSEvent) {
            guard !onButton, owner?.mode != "off" else { return }
            if pull.up() { AppModel.shared.notch.clickTopEdge(on: window?.screen, modifiers: event.modifierFlags) }
        }

        // Let the system status button keep its native clicks, tracking and Command-drag.
        override func hitTest(_ point: NSPoint) -> NSView? {
            if onButton, let event = NSApp.currentEvent, [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) { return nil }
            return super.hitTest(point)
        }
        override func wantsPeriodicDraggingUpdates() -> Bool { false }
        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            guard let owner, owner.enabled else { return [] }
            let button = superview as? NSStatusBarButton
            guard button == nil else {
                // The menu bar icon takes one thing: whatever Float can play, or else the tray.
                let offers = FloatDrop.offers(sender.draggingPasteboard, internalDrag: sender.draggingSource != nil)
                let operation = offers.isEmpty ? [] : FloatDrop.operation(sender)
                button?.highlight(!operation.isEmpty)
                return operation
            }
            return AppModel.shared.notch.dragOver(sender, on: window?.screen)
        }
        override func draggingExited(_ sender: NSDraggingInfo?) {
            if let button = superview as? NSStatusBarButton { button.highlight(false) } else { AppModel.shared.notch.dragLeft() }
        }
        override func draggingEnded(_ sender: NSDraggingInfo) { draggingExited(sender) }
        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            guard let button = superview as? NSStatusBarButton else { return AppModel.shared.notch.dropped(sender) }
            button.highlight(false)
            guard !FloatDrop.operation(sender).isEmpty else { return false }
            let offers = FloatDrop.offers(sender.draggingPasteboard, internalDrag: sender.draggingSource != nil)
            let urls = FloatDrop.urls(sender.draggingPasteboard)
            if offers.contains(.float) { owner?.float(urls) } else if offers.contains(.tray) { AppModel.shared.notch.receiveFiles(urls, on: window?.screen) } else { return false }
            return true
        }
    }
}
