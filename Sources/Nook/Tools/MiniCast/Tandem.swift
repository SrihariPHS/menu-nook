import AppKit
import NookCore
import SwiftUI

/// Tandem, run by Nook: your other computers and Android phones in a window here, and this Mac on them. One switch. While it
/// is on Nook runs Tandem's own host and hears from it over a pipe; off, there is no program, no open port and nothing left
/// to run. The Tandem app has the same settings and the same address, so if that is open it does the work and Nook steps aside.
@Observable
final class TandemService {
    static let shared = TandemService()

    /// `resting`: on, but not used for as long as you chose. Opening something wakes it.
    enum State { case off, starting, on, resting }
    struct Session: Equatable, Identifiable { let id: String, name: String, viewing: Bool }
    /// A device that wants to use this Mac and waits for a yes.
    struct Asking: Equatable, Identifiable { let id: String, name: String }

    private(set) var state = State.off { didSet { changed() } }
    private(set) var problem: String? { didSet { changed() } }
    /// An open window may be waiting to hear. Once both have settled.
    private func changed() { if TandemWindows.shared.any { Task { TandemWindows.shared.tell() } } }
    private(set) var devices = TandemDevice.remembered
    private(set) var looking = false
    private(set) var sessions: [Session] = []
    private(set) var asking: [Asking] = []
    /// "ok", or why other devices can't be reached: "missing", "signedOut", "stopped".
    private(set) var tailscale = "checking"
    /// Whether this Mac lets anyone in. It is also in Tandem's own settings.
    private(set) var open = true
    /// What macOS lets it do here. Only of interest once a device has been let in.
    private(set) var maySee = true
    private(set) var mayUse = true
    private var hasDevices = false
    /// The Tandem app has it, not Nook.
    private(set) var byApp = false
    private(set) var ends: Date?
    @ObservationIgnored private(set) var key = ""

    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var input: FileHandle?
    @ObservationIgnored private var lines = LineReader()
    @ObservationIgnored private var round = 0
    @ObservationIgnored private var tries = 0
    @ObservationIgnored private var began = Date.distantPast
    @ObservationIgnored private var timer: DispatchSourceTimer?
    @ObservationIgnored private var watch: [NSObjectProtocol] = []
    #if !PORT
    @ObservationIgnored private var theirs: (app: NSRunningApplication, watch: NSKeyValueObservation)?
    #endif

    static var wanted: Bool { Pref.bool(Pref.tandemOn) }
    #if PORT
    static let inside: URL? = { let url = URL(filePath: CommandLine.arguments[0]).deletingLastPathComponent().appending(path: "tandem.exe"); return FileManager.default.fileExists(atPath: url.path) ? url : nil }()
    #else
    /// The one that comes with Nook, updated whenever Nook is.
    static let inside: URL? = {
        // Checks use one with a made-up screen.
        if let test = ProcessInfo.processInfo.environment["NOOK_TANDEM"] { return test.isEmpty ? nil : URL(filePath: test) }
        let url = Bundle.main.bundleURL.appending(path: "Contents/Helpers/tandem")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }()
    #endif
    static var here: Bool { inside != nil || Companion.tandem.url != nil }
    nonisolated static var port: Int { ProcessInfo.processInfo.environment["TANDEM_PORT"].flatMap(Int.init) ?? 48800 }
    static var home: String { "http://127.0.0.1:\(port)/" }
    /// Who sees this Mac's screen now.
    var watching: [String] { sessions.filter(\.viewing).map(\.name) }
    /// What stands between it and your other devices, and what to do about it.
    var trouble: (text: String, button: String, act: () -> Void)? {
        let store = { _ = NSWorkspace.shared.open(URL(string: "https://tailscale.com/download")!) }
        let app = { if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "io.tailscale.ipn.macsys") ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "io.tailscale.ipn.macos") { NSWorkspace.shared.openApplication(at: url, configuration: .init(), completionHandler: nil) } else { store() } }
        guard state == .on else { return nil }
        return switch tailscale {
        case "missing": ("Your devices reach each other through Tailscale, a free app. Install it here and on the other device.", "Get Tailscale", store)
        case "signedOut": ("Tailscale is on this Mac but not signed in. Sign in with the same account on every device.", "Open Tailscale", app)
        case "stopped": ("Tailscale is off, so your other devices can’t be reached.", "Open Tailscale", app)
        default: hasDevices && !maySee ? ("macOS doesn’t let Nook record the screen, so your other devices can’t see this Mac.", "Allow it", { TandemService.shared.permit("askScreen") }) : nil
        }
    }
    /// Seen, but not used: some people want just that.
    var onlySeen: Bool { state == .on && hasDevices && maySee && !mayUse }

    // MARK: On and off

    /// Nook has just opened.
    func start() {
        letGoOfOld()
        if Self.wanted { resume() }
    }
    func willTerminate() { TandemWindows.shared.closeAll(); if let process { Helpers.leave("tandem", process, input) } }

    func turn(_ on: Bool) {
        let d = UserDefaults.standard
        d.set(on, forKey: Pref.tandemOn)
        (tries, problem) = (0, nil)
        if on { d.set(true, forKey: Pref.tandemBefore); return resume() }
        TandemWindows.shared.closeAll()
        halt()
        watch.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        watch = []
        watchApp(nil)
        state = .off
    }

    /// Starts it, wakes it, or finds the Tandem app that is doing it already.
    func resume() {
        guard Self.wanted, process == nil, state != .starting, !(state == .on && byApp) else { return }
        follow()
        if Companion.tandem.running != nil { return join() }
        guard let program = Self.inside else {
            // Where Nook comes without it, the app you installed does it.
            guard let app = Companion.tandem.url else { state = .off; problem = "Tandem isn’t on this Mac."; return }
            state = .starting
            let quiet = NSWorkspace.OpenConfiguration(); quiet.activates = false; quiet.arguments = ["--quiet"]
            NSWorkspace.shared.openApplication(at: app, configuration: quiet) { _, _ in Task { @MainActor in TandemService.shared.join() } }
            return
        }
        state = .starting
        // Turned off a moment ago, and that one is still letting go.
        if Helpers.wait("tandem", then: { [weak self] in guard let self, state == .starting, process == nil else { return }; run(program) }) { return }
        run(program)
    }

    private func run(_ program: URL) {
        (began, lines, byApp) = (.now, LineReader(), false)
        round += 1
        let mine = round, p = Process(), to = Pipe(), from = Pipe()
        p.executableURL = program
        (p.standardInput, p.standardOutput, p.standardError) = (to, from, FileHandle.nullDevice)
        from.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            Task { @MainActor in TandemService.shared.hear(data, mine) }
        }
        p.terminationHandler = { p in let code = p.terminationStatus; Task { @MainActor in TandemService.shared.ended(code, mine) } }
        do { try p.run() } catch { state = .off; problem = "Tandem couldn’t start. \(error.localizedDescription)"; return }
        (process, input) = (p, to.fileHandleForWriting)
    }

    /// Everything it had is let go, and what was known about it with that. The switch stays as it is.
    private func halt() {
        if let process { Helpers.leave("tandem", process, input) } else { Helpers.wait("tandem", then: nil) }
        round += 1
        clear()
    }
    private func clear() {
        timer?.cancel(); timer = nil
        (process, input, ends, byApp, sessions, asking, tailscale, key, looking) = (nil, nil, nil, false, [], [], "checking", "", false)
        (maySee, mayUse, hasDevices) = (true, true, false)
        Alerts.clear("tandem")
    }

    private func ended(_ code: Int32, _ mine: Int) {
        guard mine == round else { return }
        clear()
        guard Self.wanted else { state = .off; return }
        // Another Tandem has its address.
        if code == 3 { return join() }
        state = .off
        if Date.now.timeIntervalSince(began) > 600 { tries = 0 }
        // It comes back by itself. Only when that keeps failing is it yours to deal with.
        guard tries < 3 else { problem = problem ?? "Tandem stopped. Turn it off and on to try again."; return }
        tries += 1
        after([1, 10, 60][tries - 1]) { if $0.state == .off { $0.resume() } }
    }
    /// Later, unless it has been turned off by then.
    private func after(_ seconds: Double, _ act: @escaping (TandemService) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated { if Self.wanted { act(.shared) } } }
    }

    // MARK: Beside the Tandem app

    /// The two share an address, so the app you open yourself always gets it, and Nook takes over again when you quit it.
    private func follow() {
        guard watch.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter, app = Companion.tandem.identifier
        func hear(_ name: Notification.Name, _ act: @escaping @MainActor (TandemService) -> Void) {
            watch.append(center.addObserver(forName: name, object: nil, queue: .main) { note in
                guard (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == app else { return }
                MainActor.assumeIsolated { act(.shared) }
            })
        }
        #if !PORT
        // Before it has got as far as wanting the address.
        hear(NSWorkspace.willLaunchApplicationNotification) { $0.stepAside() }
        #endif
        hear(NSWorkspace.didLaunchApplicationNotification) { $0.stepAside() }
        #if PORT
        hear(NSWorkspace.didTerminateApplicationNotification) { $0.takeOver() }
        #endif
    }
    /// macOS says nothing when an app without a place in the Dock quits, so this one is watched itself.
    private func watchApp(_ app: NSRunningApplication?) {
        #if !PORT
        theirs?.watch.invalidate()
        theirs = app.map { app in
            (app, app.observe(\.isTerminated) { app, _ in
                let gone = app.isTerminated
                Task { @MainActor in if gone { TandemService.shared.takeOver() } }
            })
        }
        #endif
    }
    /// The app has quit.
    private func takeOver() {
        guard Self.wanted, process == nil else { return }
        watchApp(nil)
        halt()
        state = .off
        // One that is updating itself comes straight back.
        after(1.5) { if $0.state == .off { $0.resume() } }
    }
    private func stepAside() {
        guard process != nil || state == .resting || state == .off else { return }
        halt()
        join()
    }

    /// Uses the Tandem that is already here. Its key is in the settings they share, which only you can read.
    private func join() {
        state = .starting
        round += 1
        let mine = round
        watchApp(Companion.tandem.running)
        Task {
            for wait in [0, 100, 200, 400, 800, 1500, 2500, 4000] {
                try? await Task.sleep(for: .milliseconds(wait))
                guard mine == round, Self.wanted else { return }
                key = Self.savedKey ?? ""
                guard !key.isEmpty, let v = await ask("api/admin/state") else { continue }
                guard mine == round, Self.wanted else { return }
                (byApp, state, problem) = (true, .on, nil)
                (tailscale, open) = (v["tailscale"] as? String ?? "ok", v["enabled"] as? Bool ?? true)
                allowed(v)
                return await find()
            }
            guard mine == round, Self.wanted else { return }
            (state, problem) = (.off, Companion.tandem.running != nil ? "The Tandem app is open but doesn’t answer. Quit it, and Nook does its job." : "Something else on this Mac is using Tandem’s address (port \(Self.port)). Quit that, then turn Tandem off and on.")
        }
    }
    private static var savedKey: String? {
        #if PORT
        let usual = (ProcessInfo.processInfo.environment["LOCALAPPDATA"] ?? "") + "/Tandem 2"
        #else
        let usual = NSHomeDirectory() + "/Library/Application Support/Tandem 2"
        #endif
        let folder = ProcessInfo.processInfo.environment["TANDEM_DATA_DIR"] ?? usual
        guard let data = FileManager.default.contents(atPath: folder + "/tandem.json"), let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return d["adminToken"] as? String ?? d["admin_token"] as? String
    }

    // MARK: Hearing from it

    private func hear(_ data: Data, _ mine: Int) {
        guard mine == round, let whole = lines.add(data) else { return }
        for line in whole { if let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { took(d) } }
    }
    private func took(_ d: [String: Any]) {
        switch d["event"] as? String {
        case "ready":
            key = d["key"] as? String ?? ""
            withAnimation(Motion.page) { (state, problem) = (.on, nil) }
            rest()
        case "status":
            let was = (watching, asking, tailscale)
            func list(_ k: String) -> [[String: Any]] { d[k] as? [[String: Any]] ?? [] }
            withAnimation(Motion.page) {
                (tailscale, open) = (d["tailscale"] as? String ?? "ok", d["enabled"] as? Bool ?? true)
                sessions = list("sessions").compactMap { v in (v["id"] as? String).map { Session(id: $0, name: v["name"] as? String ?? "A device", viewing: v["viewing"] as? Bool ?? false) } }
                (maySee, mayUse, hasDevices) = (d["screen"] as? Bool ?? true, d["input"] as? Bool ?? true, (d["allowed"] as? Int ?? 0) > 0)
                asking = list("asking").compactMap { v in (v["id"] as? String).map { Asking(id: $0, name: v["name"] as? String ?? "A device") } }
            }
            rest()
            tell(was.0, was.1)
            if tailscale == "ok", was.2 != "ok" { Task { await find() } }
        case "error": problem = d["message"] as? String
        default: break
        }
    }

    /// Somebody seeing this screen, or asking to, is never quiet.
    private func tell(_ saw: [String], _ asked: [Asking]) {
        if let new = asking.first(where: { !asked.contains($0) }) {
            Alerts.clear("tandem")
            return Alerts.card(.init(symbol: "macbook.and.iphone", tint: .white, title: "\(new.name) wants to use this Mac", subtitle: "If that is your device, choose what it may do. If not, leave it.",
                                     actions: [.init(id: "no", title: "Leave it"), .init(id: "look", title: "Look", prominent: true)], tag: "tandem")) { if $0 == "look" { TandemWindows.show(nil) } }
        }
        if asking.isEmpty, !asked.isEmpty { Alerts.clear("tandem") }
        guard let new = watching.first(where: { !saw.contains($0) }) else { if watching.isEmpty, !saw.isEmpty { Alerts.clear("tandem") }; return }
        Alerts.clear("tandem")
        Alerts.card(.init(symbol: "eye.fill", tint: .white, title: "\(new) can see this screen", subtitle: "Through Tandem. It stays beside the camera until they leave.",
                          actions: [.init(id: "stop", title: "Disconnect"), .init(id: "ok", title: "OK", prominent: true)], tag: "tandem")) { if $0 == "stop" { TandemService.shared.disconnect() } }
    }

    // MARK: Asking it

    private func ask(_ path: String, _ body: [String: Any]? = nil) async -> [String: Any]? {
        var r = URLRequest(url: URL(string: Self.home + path)!, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 8)
        r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        if let body { r.httpMethod = "POST"; r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.httpBody = try? JSONSerialization.data(withJSONObject: body) }
        // Nothing is kept of it, and nothing stays connected.
        let session = URLSession(configuration: .ephemeral); defer { session.finishTasksAndInvalidate() }
        guard let (data, answer) = try? await session.data(for: r), (answer as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
    /// Ends every session with this Mac. They can come back; Tandem's own settings take a device off for good.
    func disconnect() { Task { _ = await ask("api/admin/do", ["do": "disconnect"]) } }

    /// macOS asks, or its settings open at the right place.
    func permit(_ what: String) { Task { _ = await ask("api/admin/do", ["do": what]) } }
    private func allowed(_ v: [String: Any]) {
        (maySee, mayUse, hasDevices) = (v["screenAllowed"] as? Bool ?? true, v["inputAllowed"] as? Bool ?? true, !(v["devices"] as? [Any] ?? []).isEmpty)
    }

    /// Asks which of your devices are around. Only when something is on screen to show it.
    func find() async {
        guard state == .on, !looking else { return }
        looking = true
        defer { looking = false }
        // macOS doesn't say when you have allowed something.
        if hasDevices, !maySee || !mayUse, let v = await ask("api/admin/state"), state == .on { withAnimation(Motion.page) { allowed(v) } }
        guard let list = await ask("api/devices")?["devices"] as? [[String: Any]] else { return }
        let found = list.compactMap { TandemDevice($0) }.filter { $0.tandem || $0.linked }
        guard state == .on else { return }
        withAnimation(Motion.page) { devices = found }
        TandemDevice.remembered = found
    }

    /// Straight to a device. One that hasn't been opened here before starts in Tandem's own list, which knows how to ask it.
    func show(_ device: TandemDevice?) {
        guard Self.wanted else { return }
        if state == .resting || state == .off { resume() }
        TandemWindows.show(device.flatMap { $0.known ? $0 : nil })
    }

    // MARK: Resting

    /// Whenever a screen opens or closes, someone comes or goes, or the choice changes.
    func rest() {
        let busy = TandemWindows.shared.any || !sessions.isEmpty || !asking.isEmpty
        let date = state == .on && !byApp ? OnDemand.ends(after: Pref.int(Pref.tandemUnused, 0), inUse: busy, from: .now) : nil
        ends = date
        timer?.cancel(); timer = nil
        guard let date else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(wallDeadline: .now() + max(1, date.timeIntervalSinceNow), leeway: .seconds(20))
        t.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.expire() } }
        t.resume(); timer = t
    }
    func expire() {
        guard state == .on, !byApp, !TandemWindows.shared.any, sessions.isEmpty, asking.isEmpty else { return rest() }
        halt()
        state = .resting
    }

    // MARK: The Tandem of before

    /// Nook 2.0 ran the first Tandem, and could leave it on. That one is let go of; one you start at login is yours and stays.
    private func letGoOfOld() {
        #if !PORT
        guard Pref.bool(Pref.tandemOurs) else { return }
        UserDefaults.standard.set(false, forKey: Pref.tandemOurs)
        let label = "com.srihari.tandem-node"
        guard FileManager.default.fileExists(atPath: NSHomeDirectory() + "/Library/LaunchAgents/\(label).plist") else { return }
        Task.detached(priority: .utility) {
            guard let disabled = Self.launchctl("print-disabled", "gui/\(getuid())"), !OnDemand.startsAtLogin(label, disabled: disabled) else { return }
            _ = Self.launchctl("bootout", "gui/\(getuid())/\(label)")
        }
        #endif
    }
    #if !PORT
    nonisolated private static func launchctl(_ args: String...) -> String? {
        let p = Process(), pipe = Pipe()
        (p.executableURL, p.arguments, p.standardOutput, p.standardError) = (URL(filePath: "/bin/launchctl"), args, pipe, FileHandle.nullDevice)
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
    #endif

    /// For the `nook` command, which has no app around it: is anything answering?
    static var listening: Bool {
        #if PORT
        return Windows.values("port.about", ["port": port]).yes("listening")
        #else
        let s = socket(AF_INET, SOCK_STREAM, 0); defer { close(s) }
        var to = sockaddr_in()
        (to.sin_family, to.sin_port, to.sin_addr.s_addr) = (sa_family_t(AF_INET), UInt16(port).bigEndian, inet_addr("127.0.0.1"))
        return withUnsafePointer(to: &to) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } } == 0
        #endif
    }
}

/// One of your devices, as Tandem lists it.
nonisolated struct TandemDevice: Codable, Identifiable, Equatable {
    let id: String, name: String, os: String, online: Bool, tandem: Bool, linked: Bool

    init(id: String, name: String, os: String, online: Bool = true, tandem: Bool = true, linked: Bool = true) { (self.id, self.name, self.os, self.online, self.tandem, self.linked) = (id, name, os, online, tandem, linked) }
    init?(_ d: [String: Any]) {
        guard d["here"] as? Bool != true, let id = d["id"] as? String, !id.isEmpty else { return nil }
        self.init(id: id, name: d["name"] as? String ?? "A device", os: d["os"] as? String ?? "", online: d["online"] as? Bool ?? false, tandem: d["tandem"] as? Bool ?? false, linked: d["linked"] as? Bool ?? false)
    }

    var phone: Bool { ["android", "ios"].contains(os.lowercased()) }
    var symbol: String { phone ? "smartphone" : name.localizedCaseInsensitiveContains("mini") ? "macmini" : name.localizedCaseInsensitiveContains("book") ? "laptopcomputer" : "desktopcomputer" }
    private var kind: String { ["macos": "Mac", "windows": "Windows", "linux": "Linux", "android": "Android", "ios": "iPhone or iPad"][os.lowercased()] ?? "Computer" }
    var detail: String { ready ? kind : online ? "\(kind), Tandem is off there" : "\(kind), not around" }
    var ready: Bool { online && tandem }
    /// Opened here before, so it needs no asking.
    var known: Bool { UserDefaults.standard.string(forKey: Pref.tandemOpened)?.split(separator: ",").contains { $0 == id } ?? false }
    static func learned(_ id: String) {
        let all = (UserDefaults.standard.string(forKey: Pref.tandemOpened) ?? "").split(separator: ",").map(String.init)
        if !all.contains(id) { UserDefaults.standard.set((all + [id]).suffix(40).joined(separator: ","), forKey: Pref.tandemOpened) }
    }
    static func forgot(_ id: String) {
        let all = (UserDefaults.standard.string(forKey: Pref.tandemOpened) ?? "").split(separator: ",").map(String.init)
        UserDefaults.standard.set(all.filter { $0 != id }.joined(separator: ","), forKey: Pref.tandemOpened)
    }

    /// The ones it knew last time, so there is something to show before it has looked.
    static var remembered: [TandemDevice] {
        get { (UserDefaults.standard.data(forKey: Pref.tandemSeen)).flatMap { try? JSONDecoder().decode([TandemDevice].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: Pref.tandemSeen) }
    }
}
