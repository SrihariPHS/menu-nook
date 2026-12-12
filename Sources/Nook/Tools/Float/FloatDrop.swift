import AppKit
import NookCore

/// Observe drag events only. No idle polling, clipboard monitoring or permission prompt.
final class FloatDrop: NSView {
    static let types: [NSPasteboard.PasteboardType] = [.fileURL, .URL, .string]
    static func links(_ board: NSPasteboard) -> [URL] {
        let urls = board.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] ?? []
        if !urls.isEmpty { return urls.filter { FloatTool.supports($0) } }
        guard let text = board.string(forType: .string), let url = FloatURL.pastedLink(text) else { return [] }
        return [url]
    }

    private weak var tool: FloatTool?
    private var global: Any?
    private var local: Any?
    private var shelf: NSPanel?
    private var expiry: Timer?
    private let label = NSTextField(labelWithString: "Drop to Float")

    init(tool: FloatTool) {
        self.tool = tool
        super.init(frame: NSRect(x: 0, y: 0, width: 248, height: 54))
        wantsLayer = true
        layer?.cornerRadius = 23
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = NSColor(white: 0.11, alpha: 0.98).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.systemIndigo.cgColor
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.textColor = .white
        label.alignment = .center
        label.frame = bounds.insetBy(dx: 8, dy: 16)
        addSubview(label)
        registerForDraggedTypes(Self.types)
        global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.track(event) }
        }
        local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.track(event) }
            return event
        }
    }
    required init?(coder: NSCoder) { nil }

    func stop() {
        dismiss()
        if let global { NSEvent.removeMonitor(global) }
        if let local { NSEvent.removeMonitor(local) }
        global = nil
        local = nil
    }

    private func track(_ event: NSEvent) {
        if event.type == .leftMouseUp { dismiss(); return }
        let point = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }),
              abs(point.x - screen.frame.midX) < 190, point.y > screen.visibleFrame.maxY - 105 else {
            if shelf != nil { dismiss() }
            return
        }
        guard shelf == nil, Pref.bool("float.edgeDrop"), Pref.bool(Pref.floatShow) else { return }
        let board = NSPasteboard(name: .drag)
        guard board.availableType(from: Self.types) != nil else { return }
        let rect = NSRect(x: screen.frame.midX - bounds.midX, y: screen.visibleFrame.maxY - bounds.height - 6,
                          width: bounds.width, height: bounds.height)
        let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = self
        panel.alphaValue = 0
        shelf = panel
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.13
            panel.animator().alphaValue = 1
        }
        if Motion.moves {
            let slide = Motion.caSpring("transform.translation.y", duration: 0.24, bounce: 0.1)
            (slide as? CABasicAnimation)?.fromValue = 12
            (slide as? CABasicAnimation)?.toValue = 0
            slide.duration = 0.32
            layer?.add(slide, forKey: "drop")
        }
        // Escape can cancel the source drag without delivering mouse-up.
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if NSEvent.pressedMouseButtons & 1 == 0 { self?.dismiss() } }
        }
        expiry = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func dismiss() {
        guard let shelf else { return }
        expiry?.invalidate()
        expiry = nil
        shelf.orderOut(nil)
        shelf.contentView = nil
        self.shelf = nil
        label.stringValue = "Drop to Float"
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = Self.links(sender.draggingPasteboard)
        label.stringValue = urls.isEmpty ? "Try a link or a video" : "Release to Float"
        return urls.isEmpty ? [] : .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { label.stringValue = "Drop to Float" }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = Self.links(sender.draggingPasteboard)
        defer { dismiss() }
        guard !urls.isEmpty, let tool else { return false }
        tool.drop(urls)
        return true
    }
}
