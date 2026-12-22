import AppKit
import NookCore

/// Nook's icon by the clock. A click opens Nook, a right-click its few commands, and pointing at it says what is on.
final class StatusItemController: NSObject {
    /// Windows doesn't say where it is, and it is never the only way in.
    let hiddenForNotch = true
    var buttonRect: NSRect? { nil }
    var buttonWindow: NSWindow? { nil }
    private var redraw: DispatchSourceTimer?, ears: [Windows.Ear] = []

    func containsButton(at point: NSPoint) -> Bool {
        guard let activity = AppModel.shared.notch.islands?.activityButtonRect,
              let screen = NSScreen.screens.first(where: { $0.frame.intersects(activity) }) else { return false }
        return point.x >= activity.minX && point.x < activity.maxX && point.y >= activity.minY && point.y <= screen.frame.maxY
    }

    func install() {
        Windows.call("tray.show", ["tip": "Nook"])
        ears = [Windows.on("tray.click") { _ in AppModel.shared.notch.clickLauncher(on: NSScreen.main) },
                Windows.on("tray.menu") { [weak self] _ in self?.menu().popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil) }]
        refresh()
    }
    func syncVisibility() {}
    /// Only drawn in a Mac's menu bar.
    static func ring(progress: Double, paused: Bool) -> NSImage { NSImage() }

    private func menu() -> NSMenu {
        let model = AppModel.shared
        return NSMenu(items: [
            ClosureMenuItem("Open Nook", symbol: "macbook") { model.notch.show(on: NSScreen.main, takeFocus: true) },
            ClosureMenuItem("Settings…", symbol: "gearshape", key: ",") { model.settings.show() },
            ClosureMenuItem(model.updater.available.map { "Update to \($0)" } ?? "Check for Updates…", symbol: "arrow.down.circle") { Task { await model.updater.check(userAsked: true) } },
            .separator(),
            ClosureMenuItem("Quit Nook", key: "q") { NSApp.terminate(nil) },
        ])
    }

    /// Says which timer is on, and when it ends. Nothing runs for it.
    func refresh() {
        let timer = (AppModel.shared.tool("timer") as? TimerTool)?.soonest
        let detail = timer.map { t in t.endDate.map { "Ends at " + Fmt.time($0) } ?? "Paused · " + Fmt.clock(t.remaining(at: .now)) + " left" }
        Windows.call("tray.show", ["tip": detail.map { "Nook · " + $0 } ?? "Nook"])
    }
}

extension NSStatusBarButton {
    var nookScreenRect: NSRect? { nil }
    func nookMousePoint(for event: NSEvent) -> NSPoint? { nil }
}
