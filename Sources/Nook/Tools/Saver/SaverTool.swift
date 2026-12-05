import AppKit
import IOKit.ps
import NookCore
import SwiftUI

/// Saver: cuts what other apps cost in battery, CPU and memory. Off until you turn it on.
///
/// - Pause an app in the background: it and its helpers are frozen (SIGSTOP, zero CPU, and macOS
///   can compress or swap its memory), and thawed the moment you switch to it. Checked on this
///   Mac: switching to a frozen app still reports it as activated, so it thaws at once.
/// - Unload heavy pages (Safari and other WebKit apps): ends the biggest web page processes,
///   freeing their memory; each page reloads when you look at it again.
/// - Quit when unused: asks the app to quit after a long while in the background.
/// - Low Power Mode, Spotlight indexing and Power Nap: macOS's own switches (macOS asks for your
///   password, since they change the whole Mac).
///
/// Battery: no polling. Rules run off app-switch notifications plus one timer for the next due
/// rule. The live CPU and memory list is read only while the panel is on screen.
@Observable
final class SaverTool: NookTool {
    let id = "saver"
    let name = "Saver"
    let symbol = "leaf.fill"
    var tint: Color { .mint }
    var hasPanel: Bool { true }
    var panelMorphs: Bool { true }
    var showsTile: Bool { Pref.bool(Pref.saverShow) }
    var badge: String? { state.paused.isEmpty ? nil : "\(Set(state.paused.map(\.app)).count)" }

    private(set) var state = SaverState()
    /// Memory freed by the last unload, for the panel to say so.
    var lastFreed: (app: String, bytes: UInt64)?
    @ObservationIgnored private let store = JSONStore<SaverState>.appSupport("saver")
    @ObservationIgnored private var pending: [pid_t: (at: Date, rule: SaverRule)] = [:]
    @ObservationIgnored private var timer: DispatchSourceTimer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var prefObserver: NSObjectProtocol?
    @ObservationIgnored private var powerSource: CFRunLoopSource?
    @ObservationIgnored private var wasOnBattery = SaverTool.onBattery
    @ObservationIgnored private var watch: DispatchSourceTimer?
    @ObservationIgnored private var watchLast: Procs.Reading?
    @ObservationIgnored private var watchHistory: [pid_t: [Double]] = [:]
    /// Apps you told the runaway watch to leave alone, until Nook quits.
    @ObservationIgnored private var watchIgnored: Set<pid_t> = []

    /// Never touched, whatever the rules say.
    static let protected: Set<String> = ["com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver",
                                         "com.apple.controlcenter", "com.apple.WindowManager", "com.apple.ActivityMonitor",
                                         "com.apple.Terminal", "com.apple.dt.Xcode"]

    func start() {
        state = store.load().value ?? SaverState()
        // Anything still listed was frozen when Nook last stopped (a crash, a force quit): thaw it.
        resumeAll()
        prefObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rearm() }
        }
        rearm()
    }

    var active: Bool { Pref.bool(Pref.saverShow) && Pref.bool(Pref.saverOn) }

    static var onBattery: Bool {
        IOPSGetProvidingPowerSourceType(nil)?.takeUnretainedValue() as String? == kIOPSBatteryPowerValue
    }

    /// Rules may act now: Saver is on and, if you asked for battery only, the Mac is unplugged.
    private var rulesLive: Bool { active && (!Pref.bool(Pref.saverBatteryOnly) || Self.onBattery) }

    /// Listens for app switches (and power changes) only while Saver is on; turning it off thaws
    /// everything. The runaway watch, if chosen, is the only repeating check: once a minute.
    private func rearm() {
        if active, observers.isEmpty {
            let ws = NSWorkspace.shared.notificationCenter
            let on = { [weak self] (name: Notification.Name, act: @escaping @MainActor (SaverTool, NSRunningApplication) -> Void) in
                ws.addObserver(forName: name, object: nil, queue: .main) { n in
                    nonisolated(unsafe) let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    MainActor.assumeIsolated { if let self, let app { act(self, app) } }
                }
            }
            observers = [
                on(NSWorkspace.didActivateApplicationNotification) { $0.activated($1) },
                on(NSWorkspace.didDeactivateApplicationNotification) { $0.deactivated($1) },
                on(NSWorkspace.didTerminateApplicationNotification) { $0.terminated($1) },
            ]
            // Unplugging is an event too: apply the rules to everything already in the background.
            let context = Unmanaged.passUnretained(self).toOpaque()
            if let src = IOPSNotificationCreateRunLoopSource({ ctx in
                guard let ctx else { return }
                let tool = Unmanaged<SaverTool>.fromOpaque(ctx).takeUnretainedValue()
                MainActor.assumeIsolated { tool.powerChanged() }
            }, context)?.takeRetainedValue() {
                CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
                powerSource = src
            }
        } else if !active, !observers.isEmpty {
            observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
            observers = []
            if let powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource, .defaultMode) }
            powerSource = nil
            pending = [:]
            schedule()
            resumeAll()
        }
        rearmWatch()
    }

    private func powerChanged() {
        let battery = Self.onBattery
        defer { wasOnBattery = battery }
        guard battery != wasOnBattery, Pref.bool(Pref.saverBatteryOnly) else { return }
        if battery {
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            for app in NSWorkspace.shared.runningApplications where app.processIdentifier != front { deactivated(app) }
        } else {
            pending = [:]
            schedule()
            resumeAll()
        }
    }

    // MARK: Rules

    private func activated(_ app: NSRunningApplication) {
        pending[app.processIdentifier] = nil
        watchHistory[app.processIdentifier] = nil
        if state.isPaused(app: app.processIdentifier) { resume(app.processIdentifier) }
        schedule()
    }

    private func deactivated(_ app: NSRunningApplication) {
        let rule = state.rule(app.bundleIdentifier)
        guard rule != .leave, rulesLive, !Self.isProtected(app) else { return }
        let wait = rule == .quit ? SaverQuitAfter.current(Pref.saverQuitAfter).seconds : rule == .hide ? 5 : SaverWait.current(Pref.saverWait).seconds
        pending[app.processIdentifier] = (.now + wait, rule)
        schedule()
    }

    private func terminated(_ app: NSRunningApplication) {
        pending[app.processIdentifier] = nil
        watchHistory[app.processIdentifier] = nil
        if state.isPaused(app: app.processIdentifier) {
            state.paused.removeAll { $0.app == app.processIdentifier }
            save()
        }
        schedule()
    }

    /// One timer, for the soonest rule due. None while nothing is waiting.
    private func schedule() {
        timer?.cancel()
        timer = nil
        guard let next = SaverMath.next(pending.values.map(\.at)) else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(wallDeadline: .now() + max(0.1, next.timeIntervalSinceNow), leeway: .seconds(2))
        t.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.fire() } }
        t.resume()
        timer = t
    }

    private func fire() {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let busy = Pref.bool(Pref.saverSkipBusy) ? Procs.busyApps() : []
        for (pid, job) in pending where job.at <= .now.addingTimeInterval(1) {
            pending[pid] = nil
            guard rulesLive, pid != front, let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { continue }
            // Playing, on a call or downloading: try again later rather than cut it off.
            if busy.contains(pid), job.rule != .hide {
                pending[pid] = (.now + SaverWait.current(Pref.saverWait).seconds, job.rule)
                continue
            }
            act(job.rule, on: app)
        }
        schedule()
    }

    private func act(_ rule: SaverRule, on app: NSRunningApplication) {
        switch rule {
        case .pause: pause(app)
        case .hide: app.hide()
        case .quit:
            if app.terminate() { tally { $0.quit += 1 } }
        case .unload: unload(app)
        case .leave: break
        }
    }

    static func isProtected(_ app: NSRunningApplication) -> Bool {
        app.processIdentifier == getpid() || app.activationPolicy != .regular || protected.contains(app.bundleIdentifier ?? "")
    }

    func setRule(_ rule: SaverRule, for bundle: String) {
        state.rules[bundle] = rule == .leave ? nil : rule
        save()
    }

    // MARK: Runaway watch

    /// Once a minute (only if you chose to watch): any background app using more CPU than the
    /// limit for two checks running is either brought to your attention or paused.
    private func rearmWatch() {
        let mode = SaverRunaway.current(Pref.saverRunaway)
        let wanted = active && mode != .off
        guard wanted != (watch != nil) else { return }
        watch?.cancel()
        watch = nil
        watchLast = nil
        watchHistory = [:]
        guard wanted else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + 60, repeating: 60, leeway: .seconds(15))
        t.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.checkRunaways() } }
        t.resume()
        watch = t
    }

    private func checkRunaways() {
        guard rulesLive else { return }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let apps = NSWorkspace.shared.runningApplications.filter { !Self.isProtected($0) && $0.processIdentifier != front }
        let pids = Set(apps.map(\.processIdentifier))
        let limit = SaverRunawayLevel.current(Pref.saverRunawayLevel).percent
        Task.detached(priority: .utility) { [weak self] in
            let reading = Procs.read(apps: pids)
            let busy = Procs.busyApps()
            await MainActor.run { self?.judge(reading, apps: apps, limit: limit, busy: busy) }
        }
    }

    private func judge(_ reading: Procs.Reading, apps: [NSRunningApplication], limit: Double, busy: Set<pid_t>) {
        defer { watchLast = reading }
        guard let last = watchLast else { return }
        let seconds = reading.at.timeIntervalSince(last.at)
        for app in apps {
            let pid = app.processIdentifier
            guard !watchIgnored.contains(pid), !state.isPaused(app: pid), let before = last.cpu[pid], let after = reading.cpu[pid] else { continue }
            var h = watchHistory[pid] ?? []
            h.append(SaverMath.cpuPercent(before: before, after: after, seconds: seconds))
            watchHistory[pid] = Array(h.suffix(3))
            guard SaverMath.runaway(h, limit: limit) else { continue }
            watchHistory[pid] = []
            let name = app.localizedName ?? "An app"
            let percent = Int(h.last ?? 0)
            if SaverRunaway.current(Pref.saverRunaway) == .pause, !busy.contains(pid) {
                pause(app)
                Alerts.card(.init(symbol: "leaf.fill", tint: .mint, title: "Paused \(name)",
                                  subtitle: "It used \(percent)% CPU in the background for two minutes. Switch to it and it wakes.",
                                  actions: [.init(id: "wake", title: "Wake it"), .init(id: "ok", title: "OK", prominent: true)])) { [weak self] action in
                    if action == "wake" { self?.resume(pid); self?.watchIgnored.insert(pid) }
                }
            } else {
                Alerts.card(.init(symbol: "flame.fill", tint: .orange, title: "\(name) is working hard",
                                  subtitle: "\(percent)% CPU in the background for two minutes\(busy.contains(pid) ? " (it's playing or downloading)" : "").",
                                  actions: [.init(id: "ignore", title: "Leave it"), .init(id: "quit", title: "Quit"),
                                            .init(id: "pause", title: "Pause it", prominent: true)])) { [weak self] action in
                    switch action {
                    case "pause": self?.pause(app)
                    case "quit": app.terminate()
                    default: self?.watchIgnored.insert(pid)
                    }
                }
            }
            break // one card at a time
        }
    }

    // MARK: Actions

    /// Freezes the app and its helpers. If it's in front it's hidden first, so switching back to
    /// it is a real switch that thaws it.
    func pause(_ app: NSRunningApplication) {
        guard !Self.isProtected(app), !state.isPaused(app: app.processIdentifier) else { return }
        if NSWorkspace.shared.frontmostApplication == app || app.isActive {
            app.hide()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, NSWorkspace.shared.frontmostApplication != app else { return }
                freeze(app)
            }
        } else {
            freeze(app)
        }
    }

    /// Pauses every app in the background that isn't protected or busy playing, calling or downloading.
    func pauseAllBackground() {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let busy = Procs.busyApps()
        for app in NSWorkspace.shared.runningApplications
        where app.processIdentifier != front && !Self.isProtected(app) && !busy.contains(app.processIdentifier) {
            pause(app)
        }
    }

    private func freeze(_ app: NSRunningApplication) {
        let bundle = app.bundleIdentifier ?? app.localizedName ?? "?"
        // Recorded and saved before freezing, so nothing frozen is ever unlisted.
        let family = Procs.family(of: app.processIdentifier)
        let entries = family.compactMap { pid in Procs.started(pid).map { SaverPaused(app: app.processIdentifier, pid: pid, start: $0, bundle: bundle) } }
        withAnimation(Motion.tick) { state.paused += entries }
        tally { $0.paused += 1 }
        // Helpers first, then the app, so it never sees a helper vanish while it's still running.
        for e in entries.reversed() { kill(e.pid, SIGSTOP) }
    }

    func resume(_ app: pid_t) {
        let entries = state.paused.filter { $0.app == app }
        for e in entries where Procs.started(e.pid) == e.start { kill(e.pid, SIGCONT) }
        withAnimation(Motion.tick) { state.paused.removeAll { $0.app == app } }
        save()
    }

    func resumeAll() {
        guard !state.paused.isEmpty else { return }
        for e in state.paused where Procs.started(e.pid) == e.start { kill(e.pid, SIGCONT) }
        withAnimation(Motion.tick) { state.paused = [] }
        save()
    }

    /// Ends web page processes bigger than the "heavy" setting (or every page with `all`). The
    /// app shows each page again, reloaded, when you look at it. Returns the memory freed.
    @discardableResult
    func unload(_ app: NSRunningApplication, all: Bool = false) -> UInt64 {
        let floor = all ? 0 : SaverHeavy.current(Pref.saverHeavy).bytes
        var freed: UInt64 = 0, pages = 0
        for page in Procs.webPages(of: app.processIdentifier) where page.memory >= floor {
            if kill(page.pid, SIGTERM) == 0 { freed += page.memory; pages += 1 }
        }
        if freed > 0 {
            withAnimation(Motion.tick) { lastFreed = (app.localizedName ?? "App", freed) }
            tally { $0.unloaded += pages; $0.freed += freed }
        }
        return freed
    }

    private func tally(_ change: (inout SaverDay) -> Void) {
        state.tally(on: Date.now.formatted(.iso8601.year().month().day()), change)
        save()
    }

    private func save() { try? store.save(state) }

    func willTerminate() { resumeAll() }

    // MARK: Tool

    func panel() -> AnyView { AnyView(SaverPanel(tool: self)) }
    func settings() -> AnyView { AnyView(SaverSettingsPage(tool: self)) }

    private func runningApp(_ name: String) -> NSRunningApplication? {
        let n = name.lowercased()
        return NSWorkspace.shared.runningApplications.first {
            $0.activationPolicy == .regular && ($0.localizedName?.lowercased() == n || $0.bundleIdentifier?.lowercased() == n)
        } ?? NSWorkspace.shared.runningApplications.first {
            $0.activationPolicy == .regular && ($0.localizedName?.lowercased().hasPrefix(n) == true)
        }
    }

    func perform(_ cmd: NookCommand) {
        let name = cmd.args.joined(separator: " ")
        switch cmd.action.lowercased() {
        case "on": UserDefaults.standard.set(true, forKey: Pref.saverShow); UserDefaults.standard.set(true, forKey: Pref.saverOn)
        case "off": UserDefaults.standard.set(false, forKey: Pref.saverOn)
        case "", "open", "show":
            UserDefaults.standard.set(true, forKey: Pref.saverShow)
            AppModel.shared.folder.open(select: id)
        case "pause": if ["all", "background"].contains(name.lowercased()) { pauseAllBackground() } else if let app = runningApp(name) { pause(app) }
        case "resume": name == "all" ? resumeAll() : runningApp(name).map { resume($0.processIdentifier) }
        case "unload": if let app = runningApp(name) { unload(app, all: false) }
        case "rule":
            guard let ruleWord = cmd.args.last, let rule = SaverRule(rawValue: ruleWord.lowercased()),
                  let app = runningApp(cmd.args.dropLast().joined(separator: " ")), let bundle = app.bundleIdentifier else { return }
            setRule(rule, for: bundle)
        default: break
        }
    }

    func cli(_ cmd: NookCommand) -> CLIResult {
        let s = store.load().value ?? SaverState()
        switch cmd.action.lowercased() {
        case "list", "status":
            if cmd.json {
                let rules = s.rules.map { "\"\($0.key)\": \"\($0.value.rawValue)\"" }.sorted().joined(separator: ", ")
                let paused = Set(s.paused.map(\.bundle)).sorted().map { "\"\($0)\"" }.joined(separator: ", ")
                return .output("{\"rules\": {\(rules)}, \"paused\": [\(paused)]}")
            }
            let rules = s.rules.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value.label)" }
            let paused = Set(s.paused.map(\.bundle)).sorted()
            return .output((rules.isEmpty ? ["No rules yet."] : rules).joined(separator: "\n") + "\nPaused now: " + (paused.isEmpty ? "none" : paused.joined(separator: ", ")))
        case "", "open", "show": return .forward("Opened Saver.")
        case "on": return .forward("Saver is on: your rules run.")
        case "off": return .forward("Saver is off: everything paused is thawed.")
        case "pause", "resume", "unload":
            guard !cmd.args.isEmpty else { return .failure("Usage: nook saver \(cmd.action) <app name>\(cmd.action == "resume" ? "|all" : cmd.action == "pause" ? "|background" : "")") }
            return .forward("\(cmd.action.capitalized): \(cmd.args.joined(separator: " "))")
        case "rule":
            guard cmd.args.count >= 2, SaverRule(rawValue: cmd.args.last!.lowercased()) != nil else {
                return .failure("Usage: nook saver rule <app name> leave|hide|pause|quit|unload")
            }
            return .forward("Rule set.")
        default: return .failure("Usage: nook saver [open|on|off|list|pause <app|background>|resume <app|all>|unload <app>|rule <app> leave|hide|pause|quit|unload]")
        }
    }

    var cliUsage: [String] { ["nook saver [open|on|off|list|pause|resume|unload|rule]  battery, CPU and memory saver (off by default)"] }
}

// MARK: - Choices

nonisolated enum SaverWait: String, Choice {
    case short, medium, long
    var label: String { ["After 30 seconds", "After 2 minutes", "After 10 minutes"][Self.allCases.firstIndex(of: self)!] }
    var seconds: TimeInterval { [30, 120, 600][Self.allCases.firstIndex(of: self)!] }
}

nonisolated enum SaverQuitAfter: String, Choice {
    case short, medium, long
    var label: String { ["After 30 minutes", "After 1 hour", "After 3 hours"][Self.allCases.firstIndex(of: self)!] }
    var seconds: TimeInterval { [1800, 3600, 10800][Self.allCases.firstIndex(of: self)!] }
}

nonisolated enum SaverRunaway: String, Choice {
    case off, tell, pause
    var label: String { ["Don't watch", "Tell me", "Pause it for me"][Self.allCases.firstIndex(of: self)!] }
}

nonisolated enum SaverRunawayLevel: String, Choice {
    case low, medium, high
    var label: String { ["Over half a core (50%)", "Over a full core (100%)", "Over two cores (200%)"][Self.allCases.firstIndex(of: self)!] }
    var percent: Double { [50, 100, 200][Self.allCases.firstIndex(of: self)!] }
}

nonisolated enum SaverHeavy: String, Choice {
    case small, medium, large
    var label: String { ["Over 200 MB", "Over 500 MB", "Over 1 GB"][Self.allCases.firstIndex(of: self)!] }
    var bytes: UInt64 { [200, 500, 1000][Self.allCases.firstIndex(of: self)!] * 1_000_000 }
}

// MARK: - macOS switches

/// macOS's own power switches. Reading needs nothing; changing asks for your password (macOS's
/// own prompt), since each changes the whole Mac.
enum SystemSwitch: String, CaseIterable, Identifiable {
    case lowPower, indexing, powerNap
    var id: String { rawValue }
    var label: String { ["Low Power Mode", "Spotlight indexing", "Power Nap"][Self.allCases.firstIndex(of: self)!] }
    var short: String { ["Low Power", "Indexing", "Power Nap"][Self.allCases.firstIndex(of: self)!] }
    var symbol: String { ["battery.25percent", "magnifyingglass", "moon.zzz"][Self.allCases.firstIndex(of: self)!] }
    var help: String {
        switch self {
        case .lowPower: "Slower peak speed, dimmer, fewer background tasks: the biggest single battery saver. On battery only is macOS's own option."
        case .indexing: "Off stops Spotlight indexing your files (a big CPU user after updates or big copies). Spotlight search finds less while it's off."
        case .powerNap: "Off stops the Mac waking while asleep to check mail and back up."
        }
    }

    /// The shell line for a state (run with your password).
    fileprivate func command(_ mode: SwitchMode) -> String {
        switch (self, mode) {
        case (.lowPower, .always): "/usr/bin/pmset -a lowpowermode 1"
        case (.lowPower, .battery): "/usr/bin/pmset -b lowpowermode 1; /usr/bin/pmset -c lowpowermode 0"
        case (.lowPower, .off): "/usr/bin/pmset -a lowpowermode 0"
        case (.indexing, let m): "/usr/bin/mdutil -a -i \(m == .off ? "off" : "on")"
        case (.powerNap, let m): "/usr/bin/pmset -a powernap \(m == .off ? 0 : 1)"
        }
    }

    /// All three, read without admin: per power source for the pmset ones.
    nonisolated static func read() async -> [SystemSwitch: SwitchMode] {
        let pm = run("/usr/bin/pmset", ["-g", "custom"]) ?? ""
        let md = run("/usr/bin/mdutil", ["-s", "/"]) ?? ""
        var battery: [String: String] = [:], ac: [String: String] = [:]
        var section = ""
        for line in pm.split(separator: "\n") {
            if line.hasSuffix("Power:") { section = String(line); continue }
            let f = line.split(separator: " ", omittingEmptySubsequences: true)
            guard f.count >= 2 else { continue }
            if section.hasPrefix("Battery") { battery[String(f[0])] = String(f[1]) } else { ac[String(f[0])] = String(f[1]) }
        }
        func mode(_ key: String) -> SwitchMode {
            let b = battery[key] == "1", c = ac[key] == "1" || (battery.isEmpty && ac[key] == "1")
            return b && c ? .always : b ? .battery : c ? .always : .off
        }
        return [.lowPower: mode("lowpowermode"), .powerNap: mode("powernap"), .indexing: md.contains("Indexing enabled") ? .always : .off]
    }

    /// Asks macOS (with its password prompt) to change it. False if you cancelled.
    func set(_ mode: SwitchMode) async -> Bool {
        let script = "do shell script \"\(command(mode))\" with administrator privileges"
        return await Task.detached { Self.run("/usr/bin/osascript", ["-e", script]) != nil }.value
    }

    nonisolated private static func run(_ tool: String, _ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
}

enum SwitchMode: Equatable {
    case always, battery, off
}

/// What a busy macOS process is doing, in plain words, and what (if anything) helps.
enum SystemHelpers {
    static func explain(_ name: String) -> String? {
        let n = name.lowercased()
        if n.hasPrefix("mds") || n.hasPrefix("mdworker") || n.contains("corespotlight") { return "Spotlight indexing your files. Turn Indexing off above to stop it." }
        if n.contains("backupd") { return "Time Machine backing up." }
        if n.contains("photoanalysis") || n.contains("mediaanalysis") { return "Photos analysing your library; it stops when done (faster plugged in)." }
        if n == "bird" || n.contains("cloudd") || n.contains("fileprovider") { return "iCloud Drive syncing." }
        if n.contains("softwareupdate") || n.contains("mobileasset") { return "macOS downloading an update or assets." }
        if n.contains("shortcut") || n == "siriactionsd" { return "Shortcuts running an automation in the background. Check Automations in the Shortcuts app." }
        if n == "linkd" { return "macOS listing app actions for Shortcuts and Siri; it settles down after apps change." }
        if n == "kernel_task" { return "macOS cooling the Mac down by holding the CPU back." }
        if n == "windowserver" { return "Drawing the screen: busy windows, animations and video add up." }
        if n.contains("coreaudiod") { return "Playing sound." }
        if n.contains("xprotect") || n.contains("syspolicyd") { return "macOS checking apps for malware." }
        if n.contains("sharingd") || n.contains("bluetoothd") { return "AirDrop, Handoff or Bluetooth." }
        if n.contains("trustd") || n.contains("nsurlsessiond") { return "Downloads or certificate checks in the background." }
        return nil
    }
}

// MARK: - Panel

private struct AppRow: Identifiable, Equatable {
    let app: NSRunningApplication
    var memory: UInt64
    var cpu: Double
    var energy: Double
    var web: Bool
    var busy: Bool
    var id: pid_t { app.processIdentifier }
}

private enum SaverSort: String, CaseIterable {
    case memory = "Memory", cpu = "CPU", energy = "Energy"
}

struct SaverPanel: View {
    let tool: SaverTool
    @AppStorage(Pref.saverOn) private var on = true
    @AppStorage(Pref.saverBatteryOnly) private var batteryOnly = false
    @State private var rows: [AppRow] = []
    @State private var system: [ProcessUse] = []
    @State private var last: Procs.Reading?
    @State private var busy: Set<pid_t> = []
    @State private var switches: [SystemSwitch: SwitchMode] = [:]
    @State private var busySwitch: SystemSwitch?
    @State private var showAll = false
    @State private var sort = SaverSort.memory

    var body: some View {
        content
            .morphCard()
            .task { await sampleLoop() }
            .task { switches = await SystemSwitch.read() }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Saver").font(.system(size: 15, weight: .semibold, design: .rounded))
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Toggle("", isOn: $on.animation(Motion.tick)).toggleStyle(.switch).labelsHidden().controlSize(.small)
                    .help("Run your app rules")
            }
            switchesRow
            if let freed = tool.lastFreed {
                Label("Freed \(bytes(freed.bytes)) from \(freed.app)", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.medium)).foregroundStyle(.green)
                    .transition(.opacity.combined(with: .offset(y: -4)))
            }
            appsList
            if !system.isEmpty { systemList }
            HStack(spacing: 6) {
                Button { tool.pauseAllBackground() } label: { Label("Pause background apps", systemImage: "pause.fill") }
                    .buttonStyle(ChipStyle())
                    .help("Pauses every app you're not using, except ones keeping the Mac awake (playing sound or video, on a call, downloading). Each wakes when you switch to it.")
                if !tool.state.paused.isEmpty {
                    Button { tool.resumeAll() } label: { Label("Wake all", systemImage: "play.fill") }
                        .buttonStyle(ChipStyle())
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
                Spacer()
            }
            .labelStyle(TightLabel())
        }
        .padding(14)
        .animation(Motion.layout, value: sorted.map(\.id))
        .animation(Motion.layout, value: system.map(\.pid))
        .animation(Motion.tick, value: tool.lastFreed?.bytes)
        .animation(Motion.pop, value: tool.state.paused.isEmpty)
    }

    private var subtitle: String {
        if !on { return "Rules are off. Nothing is paused." }
        let today = tool.state.today?.day == Date.now.formatted(.iso8601.year().month().day()) ? tool.state.today : nil
        if let t = today, t.paused + t.quit + t.unloaded > 0 {
            var bits: [String] = []
            if t.paused > 0 { bits.append("paused \(t.paused)") }
            if t.unloaded > 0 { bits.append("unloaded \(t.unloaded) page\(t.unloaded == 1 ? "" : "s") (\(bytes(t.freed)))") }
            if t.quit > 0 { bits.append("quit \(t.quit)") }
            return "Today: " + bits.joined(separator: ", ")
        }
        return batteryOnly ? "Your rules run on battery." : "Your rules run when apps go to the background."
    }

    private var switchesRow: some View {
        HStack(spacing: 6) {
            ForEach(SystemSwitch.allCases) { s in
                let mode = switches[s] ?? .off
                Menu {
                    if s == .lowPower {
                        Picker(s.label, selection: Binding(get: { mode }, set: { set(s, $0) })) {
                            Text("Always").tag(SwitchMode.always)
                            Text("Only on battery").tag(SwitchMode.battery)
                            Text("Off").tag(SwitchMode.off)
                        }
                        .pickerStyle(.inline)
                    } else {
                        Button(mode == .off ? "Turn \(s.short) on" : "Turn \(s.short) off") { set(s, mode == .off ? .always : .off) }
                    }
                    Divider()
                    Text(s.help)
                } label: {
                    HStack(spacing: 4) {
                        if busySwitch == s { ProgressView().controlSize(.mini) } else { Image(systemName: s.symbol) }
                        Text(mode == .battery ? "\(s.short) · battery" : s.short).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(mode != .off ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity)
                    .background(mode != .off ? AnyShapeStyle(Color.mint.gradient) : AnyShapeStyle(.quaternary.opacity(0.6)), in: .capsule)
                    .contentShape(.capsule)
                }
                .menuStyle(.button)
                .buttonStyle(PressableStyle(scale: 0.95))
                .menuIndicator(.hidden)
                .disabled(busySwitch != nil)
                .help("\(s.label): \(mode == .off ? "off" : mode == .battery ? "on battery only" : "on"). \(s.help)")
                .animation(Motion.tick, value: mode)
            }
        }
    }

    private func set(_ s: SystemSwitch, _ mode: SwitchMode) {
        busySwitch = s
        Task {
            if await s.set(mode) { switches = await SystemSwitch.read() }
            busySwitch = nil
        }
    }

    private var sorted: [AppRow] {
        switch sort {
        case .memory: rows.sorted { $0.memory > $1.memory }
        case .cpu: rows.sorted { $0.cpu > $1.cpu }
        case .energy: rows.sorted { $0.energy > $1.energy }
        }
    }

    private var appsList: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Apps").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                ForEach(SaverSort.allCases, id: \.self) { s in
                    Button(s.rawValue) { withAnimation(Motion.layout) { sort = s } }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: sort == s ? .semibold : .regular))
                        .foregroundStyle(sort == s ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                }
            }
            if rows.isEmpty {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            let list = sorted
            ForEach(showAll ? list : Array(list.prefix(7))) { row in
                appRow(row).transition(.opacity)
            }
            if rows.count > 7 {
                Button(showAll ? "Fewer" : "All \(rows.count) apps") { withAnimation(Motion.layout) { showAll.toggle() } }
                    .buttonStyle(.plain).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            }
        }
    }

    private func appRow(_ row: AppRow) -> some View {
        let bundle = row.app.bundleIdentifier ?? ""
        let rule = tool.state.rule(bundle)
        let paused = tool.state.isPaused(app: row.id)
        return HStack(spacing: 8) {
            if let icon = row.app.icon { Image(nsImage: icon).resizable().frame(width: 20, height: 20) }
            VStack(alignment: .leading, spacing: 1) {
                Text(row.app.localizedName ?? bundle).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                if let note = note(row, rule: rule, paused: paused) {
                    Text(note)
                        .font(.system(size: 10.5)).foregroundStyle(paused ? AnyShapeStyle(Color.mint) : AnyShapeStyle(.tertiary)).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Text(sort == .energy ? watts(row.energy) : bytes(row.memory))
                .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(sort != .energy && row.memory > 1_000_000_000 || sort == .energy && row.energy > 2 ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
                .contentTransition(.numericText())
            Text(paused ? "0%" : "\(Int(row.cpu.rounded()))%").font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(row.cpu > 30 ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.tertiary))
                .frame(width: 36, alignment: .trailing)
                .contentTransition(.numericText())
            menu(row, bundle: bundle, rule: rule, paused: paused)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(paused ? AnyShapeStyle(Color.mint.opacity(0.12)) : AnyShapeStyle(.quaternary.opacity(0.3)), in: .rect(cornerRadius: 9, style: .continuous))
        .animation(Motion.tick, value: paused)
    }

    /// Apps with a Dock icon, plus menu bar apps you installed (not macOS's own helpers) and Nook.
    static func listed(_ app: NSRunningApplication) -> Bool {
        switch app.activationPolicy {
        case .regular: return true
        case .accessory:
            guard app.processIdentifier != getpid() else { return true }
            let path = app.bundleURL?.path ?? "/System"
            return !path.hasPrefix("/System/") && !path.hasPrefix("/usr/") && !path.hasPrefix("/Library/Apple/")
        default: return false
        }
    }

    private func note(_ row: AppRow, rule: SaverRule, paused: Bool) -> String? {
        if paused { return "Paused · wakes when you switch to it" }
        if row.id == getpid() { return "This app" }
        if rule != .leave { return rule.label }
        if row.busy { return "Keeping the Mac awake: rules skip it" }
        if row.app.activationPolicy != .regular { return "Menu bar app" }
        return nil
    }

    private func menu(_ row: AppRow, bundle: String, rule: SaverRule, paused: Bool) -> some View {
        let isProtected = SaverTool.isProtected(row.app)
        let web = row.web
        return Menu {
            if !isProtected {
                if paused {
                    Button("Wake it now") { tool.resume(row.id) }
                } else {
                    Button("Pause it now") { tool.pause(row.app) }
                    Button("Hide it") { row.app.hide() }
                }
                if web {
                    Button("Unload heavy pages now") { tool.unload(row.app) }
                    Button("Unload all its pages now") { tool.unload(row.app, all: true) }
                }
                Button("Quit it") { row.app.terminate() }
                Divider()
                Picker("In the background", selection: Binding(get: { rule }, set: { tool.setRule($0, for: bundle) })) {
                    ForEach(SaverRule.allCases.filter { $0 != .unload || web }, id: \.self) { Text($0.label).tag($0) }
                }
            } else if row.id == getpid() {
                Text("This is Nook. Its own use is shown so nothing is hidden.")
            } else if row.app.activationPolicy != .regular {
                Button("Quit it") { row.app.terminate() }
                Divider()
                Text("Menu bar apps aren't paused: their icon would stop answering.")
            } else {
                Text("Saver leaves this one alone.")
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 13))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(.secondary)
    }

    /// macOS's own busy processes: read-only, with what each is doing.
    private var systemList: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("macOS is busy with").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(system) { p in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "gearshape.2").font(.system(size: 11)).foregroundStyle(.tertiary).frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        if let why = SystemHelpers.explain(p.name) {
                            Text(why).font(.system(size: 10.5)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 4)
                    Text("\(Int((p.cpu * 100).rounded()))%").font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(p.cpu > 0.3 ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.tertiary))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }
        }
    }

    /// Reads every 2 s while the panel is on screen; stops when it closes (the task is cancelled).
    private func sampleLoop() async {
        var tick = 0
        while !Task.isCancelled {
            let apps = NSWorkspace.shared.runningApplications.filter(SaverPanel.listed)
            let pids = Set(apps.map(\.processIdentifier))
            // Every 2 s: each app's own counters (cheap, no new process). Every 4 s: who's keeping the
            // Mac awake. Every 10 s: macOS's own processes, which needs `ps` (a process launch).
            let readSystem = tick % 5 == 0, readBusy = tick % 2 == 0
            let (reading, busyNow, others) = await Task.detached(priority: .utility) {
                (Procs.read(apps: pids), readBusy ? Procs.busyApps() : nil, readSystem ? ProcessReader.others(skipping: []) : nil)
            }.value
            if let busyNow { busy = busyNow }
            let seconds = last.map { reading.at.timeIntervalSince($0.at) } ?? 0
            let next = apps.compactMap { app -> AppRow? in
                let pid = app.processIdentifier
                guard let memory = reading.memory[pid] else { return nil }
                let cpu = SaverMath.cpuPercent(before: last?.cpu[pid] ?? 0, after: reading.cpu[pid] ?? 0, seconds: last == nil ? 0 : seconds)
                let energy = last == nil || seconds <= 0 ? 0 : Double((reading.energy[pid] ?? 0) &- (last?.energy[pid] ?? 0)) / 1e9 / seconds
                return AppRow(app: app, memory: memory, cpu: cpu, energy: max(0, energy), web: reading.web.contains(pid), busy: busy.contains(pid))
            }
            if let others {
                // Processes that aren't any open app's (root's daemons included), busy now.
                let appPids = pids
                let sys = others.filter { $0.cpu >= 0.1 && !appPids.contains($0.pid) && !appPids.contains(Procs.responsible($0.pid)) && $0.name != "ps" && $0.pid != getpid() }
                system = Array(sys.sorted { $0.cpu > $1.cpu }.prefix(3))
            }
            last = reading
            // No animation here: values just change. Rows move (springs) only when the order changes.
            if next != rows { rows = next }
            tick += 1
            try? await Task.sleep(for: .seconds(2))
        }
    }

    /// CPU energy per second: an idle app draws thousandths of a watt, so those read in mW.
    private func watts(_ w: Double) -> String { w >= 1 ? String(format: "%.1f W", w) : "\(Int((w * 1000).rounded())) mW" }

    private func bytes(_ n: UInt64) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .memory) }
}

// MARK: - Settings

private struct SaverSettingsPage: View {
    let tool: SaverTool
    @AppStorage(Pref.saverShow) private var show = false
    @AppStorage(Pref.saverOn) private var on = true
    @AppStorage(Pref.saverSkipBusy) private var skipBusy = true
    @AppStorage(Pref.saverBatteryOnly) private var batteryOnly = false

    var body: some View {
        Form {
            Section {
                Toggle("Show Saver in the folder", isOn: $show)
                Toggle("Run my app rules", isOn: $on).disabled(!show)
            } footer: {
                Note("Saver shows which apps use the most memory, CPU and energy right now, and lets you pause, hide, unload or quit them, by hand or by a rule that runs when an app goes to the background. It also switches Low Power Mode (always or on battery only), Spotlight indexing and Power Nap; macOS asks for your password for those. Off, it costs nothing.")
            }
            Section("Rules") {
                Toggle("Only on battery", isOn: $batteryOnly)
                Toggle("Skip apps playing sound or video, on a call or downloading", isOn: $skipBusy)
                ChoicePicker("Pause or unload", key: Pref.saverWait, SaverWait.self, segmented: false)
                ChoicePicker("Quit when unused", key: Pref.saverQuitAfter, SaverQuitAfter.self, segmented: false)
                ChoicePicker("A heavy page is", key: Pref.saverHeavy, SaverHeavy.self, segmented: false)
                ForEach(tool.state.rules.keys.sorted(), id: \.self) { bundle in
                    Picker(appName(bundle), selection: Binding(get: { tool.state.rule(bundle) }, set: { tool.setRule($0, for: bundle) })) {
                        ForEach(SaverRule.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                }
            }
            Section {
                ChoicePicker("Apps stuck using CPU", key: Pref.saverRunaway, SaverRunaway.self, segmented: false)
                ChoicePicker("Stuck means", key: Pref.saverRunawayLevel, SaverRunawayLevel.self, segmented: false)
            } header: {
                Text("Runaway apps")
            } footer: {
                Note("Once a minute, Saver checks the apps you're not using. One over the line for two checks running is shown to you (pause, quit or leave it) or paused for you. This check is the only thing Saver does on a timer, and only if you turn it on.")
            }
            Section {
                Button("Wake all paused apps") { tool.resumeAll() }
            } footer: {
                Note("A paused app uses no CPU at all and wakes the moment you switch to it (Dock, ⌘Tab or a click). While paused it can't play sound, sync or download, so rules skip apps doing that. Hiding is gentler: macOS slows a hidden app down but it keeps working. Unloading ends a web page's process: the page reloads when you look at it, so anything typed in it and not sent is lost. Nook wakes every paused app when it quits, and again on its next launch if it ever stopped unexpectedly.")
            }
        }
    }

    private func appName(_ bundle: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? bundle
    }
}
