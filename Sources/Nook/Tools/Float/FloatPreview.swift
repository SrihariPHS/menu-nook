import AppKit
import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers

/// Explicit, session-only Quick Look windows. Never reopen a document on launch,
/// execute it, or pass its path to a search engine.
@Observable
final class FloatPreviews: NSObject, NSWindowDelegate {
    private(set) var windows: [URL: NSPanel] = [:]
    private(set) var hidden: Set<URL> = []
    private var pending: Set<URL> = []

    var visible: Bool { windows.count > hidden.count }
    var files: [URL] { windows.keys.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending } }

    func open(_ file: URL) {
        guard file.isFileURL else { return }
        let url = file.standardizedFileURL
        if let window = windows[url] {
            hidden.remove(url)
            window.makeKeyAndOrderFront(nil)
            return
        }
        guard pending.insert(url).inserted else { return }
        let target = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        Task {
            let available = await Task.detached(priority: .userInitiated) {
                let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isReadableKey])
                return info?.isRegularFile == true && info?.isReadable == true
            }.value
            guard pending.remove(url) != nil else { return }
            guard available, let area = (target ?? NSScreen.main)?.visibleFrame else {
                let alert = NSAlert()
                alert.messageText = "Can’t preview this file"
                alert.informativeText = "Choose an accessible file. It may have moved or be unavailable."
                alert.runModal()
                return
            }
            present(url, in: area)
        }
    }

    private func present(_ file: URL, in area: CGRect) {
        let width = min(510, area.width * 0.85)
        let height = min(430, area.height * 0.7)
        let inset = min(18 + CGFloat(windows.count % 5) * 24, max(0, min(area.width - width, area.height - height)))
        let frame = CGRect(x: area.maxX - width - inset, y: area.minY + inset, width: width, height: height)
        let panel = PreviewPanel(contentRect: frame, styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        panel.title = file.lastPathComponent
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.minSize = NSSize(width: 222, height: 144)
        panel.delegate = self
        panel.setFrame(frame, display: false)
        guard let preview = QLPreviewView(frame: panel.contentLayoutRect, style: .normal) else { return }
        preview.shouldCloseWithWindow = true
        preview.autostarts = false
        panel.contentView = preview
        windows[file] = panel
        panel.makeKeyAndOrderFront(nil)
        preview.previewItem = file as NSURL
    }

    func windowWillClose(_ notification: Notification) {
        guard let panel = notification.object as? NSPanel,
              let file = windows.first(where: { $0.value === panel })?.key else { return }
        windows[file] = nil
        hidden.remove(file)
    }

    func setHidden(_ value: Bool) {
        for (file, window) in windows {
            if value { hidden.insert(file); window.orderOut(nil) }
            else { hidden.remove(file); window.orderFrontRegardless() }
        }
    }

    func closeAll() {
        pending.removeAll()
        for window in Array(windows.values) { window.close() }
    }

    private final class PreviewPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { close() }
        override func sendEvent(_ event: NSEvent) {
            if event.type == .keyDown && (event.keyCode == 53 ||
                (event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command && event.charactersIgnoringModifiers == "w")) {
                close()
                return
            }
            super.sendEvent(event)
        }
    }
}
