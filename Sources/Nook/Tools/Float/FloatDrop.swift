import AppKit
import NookCore
import SwiftUI
import UniformTypeIdentifiers

/// A nonactivating drop card, shared by the menu bar and the top edge of the screen.
final class FloatDrop: NSView {
    static let types: [NSPasteboard.PasteboardType] = [.fileURL, .URL, .string]

    static func links(_ board: NSPasteboard) -> [URL] {
        let urls = board.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] ?? []
        if !urls.isEmpty { return urls.filter { FloatTool.supports($0) } }
        guard let text = board.string(forType: .string), let url = FloatURL.pastedLink(text) else { return [] }
        return [url]
    }

    /// Only an explicit Tray visit can park files. Elsewhere the complete drag must
    /// be either a web link or movies. Do not inspect file contents on the main thread.
    static func payload(_ board: NSPasteboard, tray: Bool, float: Bool) -> (urls: [URL], park: Bool) {
        let reject: ([URL], Bool) = ([], false)
        guard tray || float, let types = board.types,
              !types.contains(where: { $0.rawValue == "org.nspasteboard.ConcealedType" }) else { return reject }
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
    private(set) var parking = false
    private var prefsObserver: NSObjectProtocol?
    private var mode = ""
    private var compact = false
    private var islandMode = ""
    private var preferIsland = false
    private var activity = true
    private var showFloat = false
    private var neck: CGFloat = 0
    private lazy var card: NSHostingView<DropCard> = {
        let view = NSHostingView(rootView: DropCard())
        view.sizingOptions = []
        view.frame = bounds
        addSubview(view)
        return view
    }()

    init(tool: FloatTool) {
        self.tool = tool
        super.init(frame: NSRect(x: 0, y: 0, width: 336, height: 96))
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
                receiver.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                                         owner: receiver, userInfo: nil))
            }
            panel.contentView = receiver
            panel.setAccessibilityElement(false)
            panel.orderFrontRegardless()
            cutoutTargets.append(panel)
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
            let connected = display.nookConnection != nil && display == screen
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

        override func mouseEntered(with event: NSEvent) {
            guard owner?.shelf == nil, let screen = window?.screen else { return }
            AppModel.shared.notch.entered(screen)
        }
        override func mouseExited(with event: NSEvent) { AppModel.shared.notch.left() }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            guard !(superview is NSStatusBarButton), owner?.mode != "off" else { return }
            AppModel.shared.notch.clickLauncher(on: window?.screen)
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
        neck = cutout?.width ?? 0
        let safeTop = cutout?.minY ?? (screen.visibleFrame.maxY - 6)
        let bottom = safeTop - card.bounds.height
        let rect = NSRect(x: (cutout?.midX ?? screen.frame.midX) - card.bounds.midX,
                          y: bottom, width: card.bounds.width, height: card.bounds.height)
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
        // Render before ordering front. During a live system drag the SwiftUI
        // animation clock can be suspended until the user releases the mouse.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            card.rootView = DropCard(neck: neck, visible: true, accepted: true, park: parking)
        }
        card.layoutSubtreeIfNeeded()
        panel.orderFrontRegardless()
        updateBridge()
    }

    private func dismiss() {
        exitWork?.cancel()
        exitWork = nil
        sequence = nil
        parking = false
        guard let shelf else { return }
        self.shelf = nil
        shelf.orderOut(nil)
        shelf.contentView = nil
        updateBridge()
        card.rootView = DropCard()
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        exitWork?.cancel()
        exitWork = nil
        let notch = AppModel.shared.notch
        let tray = notch.isOpen && notch.state.page == .tray && notch.owns(sender.draggingDestinationWindow)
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
        parking = park
        notch.state.trayDrop = park
        if shelf != nil { card.rootView = DropCard(neck: neck, visible: true, accepted: accepted, park: park) }
        return operation
    }

    override func wantsPeriodicDraggingUpdates() -> Bool { false }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        guard sender == nil || sender?.draggingSequenceNumber == sequence else { return }
        sequence = nil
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
        guard sequence == sender.draggingSequenceNumber else { return false }
        defer { dismiss() }
        guard enabled, let tool, parking || sender.draggingSource == nil,
              !sender.draggingSourceOperationMask.intersection([.copy, .link, .generic]).isEmpty else { return false }
        let notch = AppModel.shared.notch
        if parking && !(notch.isOpen && notch.state.page == .tray && notch.owns(sender.draggingDestinationWindow)) {
            return false
        }
        let (urls, park) = Self.payload(sender.draggingPasteboard, tray: parking, float: showFloat)
        guard !urls.isEmpty, park == parking else { return false }
        if park {
            let screen = sender.draggingDestinationWindow?.screen ?? shelf?.screen ?? notch.screen
            dismiss()
            notch.receiveFiles(urls, on: screen)
        } else {
            tool.drop(urls)
            if notch.isOpen { notch.hide() }
        }
        return true
    }
}

private struct DropCard: View {
    var neck: CGFloat = 0
    var visible = false
    var accepted: Bool?
    var park = false

    var body: some View {
        let ready = accepted == true
        NotchDropLabel(accepted: accepted, park: park)
            .padding(.horizontal, 19)
            .padding(.top, neck > 0 ? 10 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(NotchSurface(neck: neck, expanded: visible, ready: ready))
            .padding(.horizontal, 14).padding(.bottom, 15)
            .animation(Motion.pop, value: visible)
            .animation(Motion.tile, value: accepted)
            .environment(\.colorScheme, .dark)
            .allowsHitTesting(false)
    }
}
