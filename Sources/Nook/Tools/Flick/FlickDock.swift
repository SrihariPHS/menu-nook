import AppKit
import NookCore

/// Flick's own pill, pushed up into the notch, comes into Nook; Nook's, pulled down out of it, goes back to Flick.
/// Flick doesn't need to know: Nook connecting is what makes Flick hand its pill over, and letting go hands it back.
///
/// It listens only for the mouse button, only while Flick is open in its own window, and looks at a window only when
/// the button goes down near the top of a screen. Nothing runs while you aren't clicking.
@MainActor
final class FlickDock {
    static let shared = FlickDock()
    private var monitors: [Any] = []
    private var ears: [NSObjectProtocol] = []
    /// Flick's window under the pointer when the button went down, and where it was.
    private var held: (id: CGWindowID, frame: CGRect)?

    func start() {
        guard ears.isEmpty else { return }
        let space = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            ears.append(space.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier,
                      FlickLink.identifiers.contains(id) else { return }
                MainActor.assumeIsolated { self?.update() }
            })
        }
        ears.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        })
        update()
    }

    /// On while Flick is open in its own window.
    func update() {
        let want = !FlickLink.wanted && FlickLink.running != nil
        guard want == monitors.isEmpty else { return }
        guard want else { monitors.forEach(NSEvent.removeMonitor); monitors = []; held = nil; return }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] _ in MainActor.assumeIsolated { self?.down() } }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp, handler: { [weak self] _ in MainActor.assumeIsolated { self?.up() } }) { monitors.append(m) }
    }

    private func down() {
        held = nil
        let p = NSEvent.mouseLocation
        // Flick's pill sits under the menu bar; anything lower can't be on its way into the notch in one drag.
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(p) }), p.y > screen.visibleFrame.maxY - 260 else { return }
        #if PORT
        let id = CGWindowID(Windows.other(at: p)?.id ?? 0)
        #else
        let id = CGWindowID(NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: 0))
        #endif
        if let frame = Self.flickWindow(id) { held = (id, frame) }
    }

    private func up() {
        guard let (id, before) = held else { return }
        held = nil
        let p = NSEvent.mouseLocation
        guard let after = Self.flickWindow(id), let screen = NSScreen.screens.first(where: { $0.frame.contains(p) }) ?? NSScreen.main,
              FlickDocking.pushedIn(before: before, after: after, pointer: p, visible: screen.visibleFrame, camera: Self.camera(on: screen)) else { return }
        take(from: after)
    }

    /// Into the notch, growing out of where Flick's pill was let go.
    func take(from frame: CGRect) {
        FlickPill.shared.arrive(from: frame)
        Strip.set("flick", true)
        FlickLink.shared.find()
    }

    /// Back to Flick's own window.
    func giveBack() {
        FlickPill.shared.handBack()
        Strip.set("flick", false)
    }

    static func camera(on screen: NSScreen) -> CGRect {
        screen.nookConnection ?? CGRect(x: screen.frame.midX - 90, y: screen.visibleFrame.maxY, width: 180, height: screen.frame.maxY - screen.visibleFrame.maxY)
    }

    /// The window's frame in screen coordinates, if it is one of Flick's and big enough to be its pill or box.
    #if PORT
    private static func flickWindow(_ id: CGWindowID) -> CGRect? {
        guard id != 0, let w = Windows.other(id: Int(id)), w.pid == FlickLink.running?.processIdentifier, w.frame.width >= 200 else { return nil }
        return w.frame
    }
    #else
    private static func flickWindow(_ id: CGWindowID) -> CGRect? {
        guard id != 0, let pid = FlickLink.running?.processIdentifier,
              let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]])?.first,
              info[kCGWindowOwnerPID as String] as? pid_t == pid,
              let bounds = info[kCGWindowBounds as String] as? NSDictionary, let b = CGRect(dictionaryRepresentation: bounds),
              b.width >= 200, let main = NSScreen.screens.first else { return nil }
        return CGRect(x: b.minX, y: main.frame.maxY - b.maxY, width: b.width, height: b.height)
    }
    #endif
}
