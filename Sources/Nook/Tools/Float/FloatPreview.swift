import AppKit
import Darwin
import QuickLookUI
import SwiftUI

enum FloatFileAccess: Sendable {
    case available, missing, unreadable, notRegularFile

    @concurrent nonisolated static func check(_ file: URL, requiresRegularFile: Bool = false) async -> Self {
        let target = requiresRegularFile ? file.resolvingSymlinksInPath() : file
        do {
            let info = try target.resourceValues(forKeys: [.isRegularFileKey, .isReadableKey])
            guard info.isReadable == true else { return .unreadable }
            guard requiresRegularFile else { return .available }
            guard info.isRegularFile == true else { return .notRegularFile }
            let descriptor = Darwin.open(target.path, O_RDONLY | O_NONBLOCK)
            guard descriptor >= 0 else { return errno == ENOENT || errno == ENOTDIR ? .missing : .unreadable }
            Darwin.close(descriptor)
            return .available
        } catch {
            let error = error as NSError
            return error.domain == NSCocoaErrorDomain &&
                [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) ? .missing : .unreadable
        }
    }

    var message: String? {
        switch self {
        case .available: nil
        case .missing: "File moved or missing"
        case .unreadable: "File can’t be read"
        case .notRegularFile: "Choose a regular file"
        }
    }

    static func showFailure(_ title: String, for file: URL, reason: String) {
        Alerts.card(.init(symbol: "exclamationmark.circle", tint: .orange, title: title,
                          subtitle: "\(file.lastPathComponent) · \(reason)",
                          actions: [.init(id: "ok", title: "OK", prominent: true)])) { _ in }
    }
}

/// Explicit, session-only Quick Look windows. Never reopen a document on launch,
/// execute it, or pass its path to a search engine.
@Observable
final class FloatPreviews: NSObject, NSWindowDelegate {
    private(set) var windows: [URL: NSPanel] = [:]
    private(set) var hidden: Set<URL> = []
    private var pending: [URL: Task<Void, Never>] = [:]

    var visible: Bool { windows.count > hidden.count }
    var files: [URL] { windows.keys.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending } }

    func open(_ file: URL) {
        guard file.isFileURL else { return }
        let url = file.standardizedFileURL
        guard pending[url] == nil else { return }
        let target = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        pending[url] = Task { [weak self] in
            let access = await FloatFileAccess.check(url, requiresRegularFile: true)
            guard !Task.isCancelled, let self else { return }
            pending[url] = nil
            if let message = access.message {
                FloatFileAccess.showFailure("Can’t preview this file", for: url, reason: message)
                return
            }
            if let window = windows[url] {
                hidden.remove(url)
                window.makeKeyAndOrderFront(nil)
            } else if let area = (target ?? NSScreen.main)?.visibleFrame {
                present(url, in: area)
            }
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
        guard let preview = QLPreviewView(frame: panel.contentLayoutRect, style: .normal) else {
            FloatFileAccess.showFailure("Can’t preview this file", for: file, reason: "Quick Look is unavailable")
            return
        }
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
        // A second Open may still be checking the same file when the user presses Esc.
        pending.removeValue(forKey: file)?.cancel()
        windows[file] = nil
        hidden.remove(file)
    }

    func setHidden(_ value: Bool) {
        if value { cancelPending() }
        for (file, window) in windows {
            if value { hidden.insert(file); window.orderOut(nil) }
            else { hidden.remove(file); window.orderFrontRegardless() }
        }
    }

    private func cancelPending() {
        for task in pending.values { task.cancel() }
        pending.removeAll()
    }

    func closeAll() {
        cancelPending()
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
