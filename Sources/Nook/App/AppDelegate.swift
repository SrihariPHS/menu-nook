import AppKit
import NookCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var sigterm: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppModel.shared.startIfNeeded()
        // `pkill`/`kill` become a normal quit so pending state is saved. No polling: a signal source.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        sigterm = source
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        AppModel.shared.startIfNeeded()
        urls.forEach(AppModel.shared.handle)
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.tools.forEach { $0.willTerminate() }
    }
}

/// The app's few long-lived objects.
final class AppModel {
    static let shared = AppModel()

    let tools: [any NookTool]
    let folder = FolderController()
    let status = StatusItemController()
    let settings = SettingsWindowController()
    let hotkeys = Hotkeys()
    private var started = false

    private init() {
        Pref.register()
        tools = Registry.makeTools()
    }

    func tool(_ id: String) -> (any NookTool)? { tools.first { $0.id == id } }

    func startIfNeeded() {
        guard !started else { return }
        started = true
        tools.forEach { $0.start() }
        status.install()
        hotkeys.install()
    }

    /// `nook://folder[/close]`, `nook://settings`, `nook://quit`, or `nook://<tool>/<action>?arg=…`.
    func handle(_ url: URL) {
        guard let cmd = NookCommand(url: url) else { return }
        switch cmd.tool {
        case "folder": cmd.action == "close" ? folder.close() : folder.open()
        case "settings": settings.show(cmd.action.isEmpty ? nil : cmd.action)
        case "quit": NSApp.terminate(nil)
        default: tool(cmd.tool)?.perform(cmd)
        }
    }
}
