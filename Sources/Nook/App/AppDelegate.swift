import AppKit
#if !PORT
import ServiceManagement
#endif
import NookCore

#if canImport(Darwin)
extension Bundle {
    /// Installed and opened as an app, not run from a build folder.
    var isApp: Bool { bundleURL.pathExtension == "app" }
}
#endif

final class AppDelegate: NSObject, NSApplicationDelegate {
    #if !os(Windows)
    private var sigterm: DispatchSourceSignal?
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppModel.shared.startIfNeeded()
        #if !os(Windows)
        // `pkill`/`kill` become a normal quit so pending state is saved. No polling: a signal source.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        sigterm = source
        #endif
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        AppModel.shared.startIfNeeded()
        urls.forEach(AppModel.shared.handle)
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.tools.forEach { $0.willTerminate() }
        // An update or restart puts you back where you were (see `reopenIfJustRestarted`).
        let notch = AppModel.shared.notch
        if notch.isOpen { UserDefaults.standard.set([notch.state.page, String(Date().timeIntervalSince1970)], forKey: Pref.reopen) }
    }
}

/// The app's few long-lived objects.
final class AppModel {
    static let shared = AppModel()

    let tools: [any NookTool]
    let notch = NotchController()
    let status = StatusItemController()
    let settings = SettingsWindowController()
    let hotkeys = Hotkeys()
    let updater = Updater()
    private var started = false

    private init() {
        Pref.register()
        tools = Registry.makeTools()
    }

    func tool(_ id: String) -> (any NookTool)? { tools.first { $0.id == id } }

    func startIfNeeded() {
        guard !started else { return }
        started = true
        Strip.carryOver()
        tools.forEach { $0.start() }
        status.install()
        hotkeys.install()
        #if !PORT
        NSApp.servicesProvider = Services.shared
        #endif
        LevelWatch.shared.start()
        LiveCenter.shared.start()
        updater.start()
        Welcome.startIfFirstRun()
        ConnectPrompt.start()
        Tips.shared.start()
        reopenIfJustRestarted()
        keepLoginItem()
    }

    private var menuBarLines: [String] {
        #if PORT
        []
        #else
        (tool("menubar") as? MenuBarTool).map { $0.sections.debugLines + $0.debugLines } ?? []
        #endif
    }

    /// macOS's login entry names the copy that registered it. Moved (from ~/Applications, say) or
    /// re-registered elsewhere, it points at nothing, so Nook re-points it at itself.
    private func keepLoginItem() {
        let d = UserDefaults.standard, here = Bundle.main.bundlePath
        guard Bundle.main.isApp else { return }
        if d.object(forKey: Pref.loginItem) == nil { d.set(SMAppService.mainApp.status == .enabled, forKey: Pref.loginItem) }
        if d.bool(forKey: Pref.loginItem), SMAppService.mainApp.status != .enabled || d.string(forKey: Pref.installedAt) != here {
            try? SMAppService.mainApp.register()
        }
        d.set(here, forKey: Pref.installedAt)
    }

    /// Quit with the notch open and back within half a minute (an update, a restart): open it
    /// again on the same page, so a relaunch doesn't feel like the app quit on you.
    private func reopenIfJustRestarted() {
        let saved = UserDefaults.standard.stringArray(forKey: Pref.reopen) ?? []
        UserDefaults.standard.removeObject(forKey: Pref.reopen)
        guard saved.count == 2, let at = Double(saved[1]), Date().timeIntervalSince1970 - at < 30 else { return }
        // Never the mirror: it is a camera.
        guard saved[0] == "home" || Strip.all.contains(saved[0]), saved[0] != "mirror" else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.notch.show(page: saved[0]) }
    }

    /// `nook://notch[/close|/<tool>]`, `nook://settings`, `nook://quit`, or `nook://<tool>/<action>?arg=…`.
    func handle(_ url: URL) {
        guard let cmd = NookCommand(url: url) else { return }
        switch cmd.tool {
        // "folder" was the menu bar folder. What used it still opens Nook.
        case "folder", "notch":
            switch cmd.action {
            case "close": notch.hide()
            case "toggle": notch.toggle(keyboard: true)
            case "", "show": notch.show(takeFocus: true)
            default:
                guard cmd.args.isEmpty else { return }
                notch.activate(cmd.action)
            }
        case "live": LiveCenter.perform(cmd)
        case "tray": TrayCommand.perform(cmd)
        case "say":
            notch.show(takeFocus: true)
            notch.beginLine(cmd.args.joined(separator: " "))
            notch.commitLine()
        case "weather":
            switch cmd.action {
            case "off": UserDefaults.standard.set(false, forKey: Pref.weather); WeatherStore.shared.choose(nil)
            case "set":
                Task {
                    guard let place = await WeatherStore.search(cmd.args.joined(separator: " "))?.first else { return }
                    UserDefaults.standard.set(true, forKey: Pref.weather)
                    WeatherStore.shared.choose(place)
                }
            default: notch.select("sky")
            }
        case "settings": settings.show(cmd.action.isEmpty ? nil : cmd.action)
        case "quit": NSApp.terminate(nil)
        case "update": Task { await updater.check(userAsked: true) }
        case "tour": Welcome.start()
        case "tips": Tips.shared.perform(cmd)
        case "debug" where cmd.action == "status" && UserDefaults.standard.bool(forKey: "debugFrames"):
            let w = status.buttonWindow
            let lines = ["nook frame=\(w?.frame ?? .zero) onscreen=\(w?.occlusionState.contains(.visible) ?? false)"]
                + ((tool("plan") as? PlanTool)?.links.debugLines ?? []) + menuBarLines
            try? lines.joined(separator: "\n").write(toFile: cmd.args.first ?? "/tmp/nook-status.txt", atomically: true, encoding: .utf8)
        case "debug" where cmd.action == "shot": FrameProbe.shoot(to: URL(fileURLWithPath: cmd.args.first ?? NSTemporaryDirectory()))
        default: tool(cmd.tool == "tandem" ? "minicast" : cmd.tool)?.perform(cmd)
        }
    }
}
