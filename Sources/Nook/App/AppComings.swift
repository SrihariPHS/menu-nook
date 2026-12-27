import AppKit

/// Apps opening and closing, the ones without a Dock icon too.
///
/// macOS sends `didLaunchApplicationNotification` and its partner only for apps in the Dock. Flick and ClipSync live in the
/// menu bar, so anyone waiting for those notices waits for ever. The list of running apps does have them, and says when it
/// changes, so nothing here asks again and again.
enum AppComings {
    static let opened = Notification.Name("nook.app.opened"), closed = Notification.Name("nook.app.closed")
    /// Where `opened` and `closed` are posted, with the app where NSWorkspace puts it.
    static let center: NotificationCenter = {
        #if PORT
        // Windows tells of every app already.
        for (theirs, ours) in [(NSWorkspace.didLaunchApplicationNotification, opened), (NSWorkspace.didTerminateApplicationNotification, closed)] {
            ears.append(NSWorkspace.shared.notificationCenter.addObserver(forName: theirs, object: nil, queue: .main) { note in
                NotificationCenter.default.post(name: ours, object: nil, userInfo: note.userInfo)
            })
        }
        #else
        list = NSWorkspace.shared.observe(\.runningApplications, options: [.new, .old]) { _, change in
            // New ones come as `newValue`, gone ones as `oldValue`.
            let came = change.kind == .insertion ? change.newValue ?? [] : [], went = change.kind == .removal ? change.oldValue ?? [] : []
            for (apps, name) in [(came, opened), (went, closed)] { for app in apps { tell(name, app) } }
        }
        #endif
        return .default
    }()
    #if PORT
    private static var ears: [NSObjectProtocol] = []
    #else
    private static var list: NSKeyValueObservation?
    nonisolated private static func tell(_ name: Notification.Name, _ app: NSRunningApplication) {
        DispatchQueue.main.async { NotificationCenter.default.post(name: name, object: nil, userInfo: [NSWorkspace.applicationUserInfoKey: app]) }
    }
    #endif
}
