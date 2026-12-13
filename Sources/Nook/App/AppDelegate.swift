import AppKit
import ServiceManagement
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
        // An update or restart puts you back where you were (see `reopenIfJustRestarted`).
        let folder = AppModel.shared.folder
        if folder.isOpen {
            UserDefaults.standard.set([folder.model.selected ?? "", String(Date().timeIntervalSince1970)], forKey: Pref.reopen)
        }
    }
}

/// The app's few long-lived objects.
final class AppModel {
    static let shared = AppModel()

    let tools: [any NookTool]
    let folder = FolderController()
    let notch = NotchController()
    let status = StatusItemController()
    let settings = SettingsWindowController()
    let hotkeys = Hotkeys()
    let updater = Updater()
    let tour = Onboarding()
    private var started = false

    private init() {
        Pref.register()
        tools = Registry.makeTools()
    }

    func tool(_ id: String) -> (any NookTool)? { tools.first { $0.id == id } ?? apps.tiles.first { $0.id == id } }

    var apps: AppsTool { tool("apps") as! AppsTool }

    /// What the folder shows, in order: the tools that are on, then apps given their own tile.
    var folderItems: [any NookTool] { tools.filter(\.showsTile) + apps.tiles }

    func startIfNeeded() {
        guard !started else { return }
        started = true
        tools.forEach { $0.start() }
        status.install()
        hotkeys.install()
        updater.start()
        tour.startIfFirstRun()
        reopenIfJustRestarted()
        keepLoginItem()
    }

    /// macOS's login entry names the copy that registered it. Moved (from ~/Applications, say) or
    /// re-registered elsewhere, it points at nothing, so Nook re-points it at itself.
    private func keepLoginItem() {
        let d = UserDefaults.standard, here = Bundle.main.bundlePath
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        if d.object(forKey: Pref.loginItem) == nil { d.set(SMAppService.mainApp.status == .enabled, forKey: Pref.loginItem) }
        if d.bool(forKey: Pref.loginItem), SMAppService.mainApp.status != .enabled || d.string(forKey: Pref.installedAt) != here {
            try? SMAppService.mainApp.register()
        }
        d.set(here, forKey: Pref.installedAt)
    }

    /// Quit with the folder open and back within half a minute (an update, a restart): open it
    /// again on the same tile, so a relaunch doesn't feel like the app quit on you.
    private func reopenIfJustRestarted() {
        let saved = UserDefaults.standard.stringArray(forKey: Pref.reopen) ?? []
        UserDefaults.standard.removeObject(forKey: Pref.reopen)
        guard saved.count == 2, let at = Double(saved[1]), Date().timeIntervalSince1970 - at < 30 else { return }
        let selected = saved[0].isEmpty || tool(saved[0]) == nil ? nil : saved[0]
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.folder.open(select: selected) }
    }

    /// `nook://folder[/close|/<tool>]`, `nook://settings`, `nook://quit`, or `nook://<tool>/<action>?arg=…`.
    func handle(_ url: URL) {
        guard let cmd = NookCommand(url: url) else { return }
        switch cmd.tool {
        case "folder":
            switch cmd.action {
            case "": folder.open()
            case "close": folder.close()
            // Like clicking that tool's tile.
            default: folder.isOpen ? folder.toggleSelection(cmd.action) : folder.open(select: cmd.action)
            }
        case "notch":
            switch cmd.action {
            case "close": notch.hide()
            case "toggle": notch.toggle(keyboard: true)
            case "", "show": notch.show(takeFocus: true)
            default:
                guard NotchController.destination(cmd.action) != nil, cmd.args.isEmpty else { return }
                folder.close()
                notch.show(keyboard: true)
                notch.activate(cmd.action, keyboard: true)
            }
        case "settings": settings.show(cmd.action.isEmpty ? nil : cmd.action)
        case "quit": NSApp.terminate(nil)
        case "update": Task { await updater.check(userAsked: true) }
        case "tour": tour.start()
        case "debug" where cmd.action == "status" && UserDefaults.standard.bool(forKey: "debugFrames"):
            let w = status.buttonWindow
            let lines = ["nook frame=\(w?.frame ?? .zero) onscreen=\(w?.occlusionState.contains(.visible) ?? false)"]
                + ((tool("menubar") as? MenuBarTool).map { $0.sections.debugLines + $0.debugLines } ?? [])
                + ((tool("plan") as? PlanTool)?.links.debugLines ?? [])
            try? lines.joined(separator: "\n").write(toFile: cmd.args.first ?? "/tmp/nook-status.txt", atomically: true, encoding: .utf8)
        case "debug" where cmd.action == "shot": FrameProbe.shoot(to: URL(fileURLWithPath: cmd.args.first ?? NSTemporaryDirectory()))
        default: tool(cmd.tool)?.perform(cmd)
        }
    }
}
