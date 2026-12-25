import AppKit
import NookCore
import SwiftUI
import WebKit
// The programs inside Nook, for real: scripts/notch-check.sh (PARTS=tandem) and scripts/off-check.sh.
// Both use Tandem's own host with a made-up screen, and real ClipSyncs, each in the run's own folder and on ports of its own.

@MainActor func until(_ s: Double, _ yes: () async -> Bool) async -> Bool { let t = CACurrentMediaTime(); while CACurrentMediaTime() - t < s { if await yes() { return true }; await wait(0.04) }; return await yes() }

/// Someone may be using this Mac: unless pictures are wanted (OUT), these run without being seen, clicked or typed into.
@MainActor func unseen() -> Task<Void, Never>? {
    if ProcessInfo.processInfo.environment["OUT"] != nil { return nil }
    return Task { while !Task.isCancelled { for w in NSApp.windows where w.alphaValue > 0.02 { w.alphaValue = 0.01; w.ignoresMouseEvents = true }; try? await Task.sleep(for: .milliseconds(16)) } }
}

/// As when the Mac sleeps: this Nook and all it has started stand still at once, then all go on and hear that the screen is back.
@MainActor func nap(_ seconds: Int, leaving: pid_t? = nil) async {
    let all = ([getpid()] + Mine.children().filter { $0 != leaving }).map(String.init).joined(separator: " ")
    let p = Process(); p.executableURL = URL(filePath: "/bin/sh"); p.arguments = ["-c", "sleep 0.3; kill -STOP \(all); sleep \(seconds); kill -CONT \(all)"]; try? p.run()
    let t = Date(); _ = await until(Double(seconds) + 15) { Date().timeIntervalSince(t) > Double(seconds) && !p.isRunning }
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: NSWorkspace.shared); NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidWakeNotification, object: NSWorkspace.shared)
}

/// Everything this copy of Nook has started that is still there, and what each has used.
@MainActor enum Mine {
    struct Use { var cpu = 0.0, wakes = 0.0, energy = 0.0, memory = 0.0 }
    private static let began = Double(Procs.started(getpid()) ?? 0) / 1e6
    /// macOS doesn't say which of several checks a web page's programs were started for. So when several run at once (ALONE is a file they share),
    /// only one at a time may show a page, and what started in its turn is its own.
    private static var turns: [(from: Double, to: Double)] = [], door: Int32 = -1
    static func takeTurn() async {
        guard let file = ProcessInfo.processInfo.environment["ALONE"], door < 0 else { return }
        door = open(file, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        while flock(door, LOCK_EX | LOCK_NB) != 0 { await wait(0.2) }
        turns.append((Date().timeIntervalSince1970, .infinity))
    }
    static func endTurn() { guard door >= 0 else { return }; turns[turns.count - 1].to = Date().timeIntervalSince1970; close(door); door = -1 }
    private static func inTurn(_ pid: pid_t) -> Bool {
        guard ProcessInfo.processInfo.environment["ALONE"] != nil else { return true }
        let t = Double(Procs.started(pid) ?? 0) / 1e6; return turns.contains { t >= $0.from && t <= $0.to }
    }
    static func parent(_ pid: pid_t) -> pid_t { var i = proc_bsdinfo(); return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &i, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 ? pid_t(i.pbi_ppid) : 0 }
    /// The folder it works in, which it keeps when whoever started it has gone. Every run has one of its own.
    static func folder(_ pid: pid_t) -> String { var i = proc_vnodepathinfo(); guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &i, Int32(MemoryLayout<proc_vnodepathinfo>.size)) > 0 else { return "" }; return withUnsafeBytes(of: &i.pvi_cdir.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) } }
    /// Its own children, theirs, WebKit's, which macOS starts on its behalf, and any that have lost their parent.
    static func children() -> [pid_t] {
        let all = Procs.all(), me = getpid(), who = [me, Procs.responsible(me)], home = folder(me)
        var mine: Set<pid_t> = [me], more = true
        while more { more = false; for p in all where !mine.contains(p) && mine.contains(parent(p)) { mine.insert(p); more = true } }
        for p in all where Procs.path(p).contains("com.apple.WebKit") && inTurn(p) && who.contains(Procs.responsible(p)) && Double(Procs.started(p) ?? 0) / 1e6 > began { mine.insert(p) }
        for p in all where !mine.contains(p) && Double(Procs.started(p) ?? 0) / 1e6 > began && folder(p) == home { mine.insert(p) }
        mine.remove(me)
        return mine.sorted()
    }
    static func names(_ pids: [pid_t]) -> [String] { pids.map { Procs.path($0).split(separator: "/").last.map(String.init) ?? "?" }.filter { $0 != "lsof" } }
    static func use(_ pid: pid_t) -> Use {
        var i = rusage_info_v6(); let ok = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) } }
        guard ok == 0 else { return Use() }
        return Use(cpu: Double(Procs.nanos(i.ri_user_time + i.ri_system_time + i.ri_child_user_time + i.ri_child_system_time)) / 1e6, wakes: Double(i.ri_pkg_idle_wkups + i.ri_interrupt_wkups + i.ri_child_pkg_idle_wkups + i.ri_child_interrupt_wkups), energy: Double(i.ri_energy_nj) / 1e6, memory: Double(i.ri_phys_footprint) / 1_048_576)
    }
    /// Every network socket any of them has open.
    static func ports(_ pids: [pid_t]) -> [String] {
        let p = Process(), out = Pipe(); p.executableURL = URL(filePath: "/usr/sbin/lsof"); p.arguments = ["-nP", "-a", "-p", pids.map(String.init).joined(separator: ","), "-i", "-Fn"]; (p.standardOutput, p.standardError) = (out, FileHandle.nullDevice)
        try? p.run(); let data = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").filter { $0.hasPrefix("n") }.map { String($0.dropFirst()) }
    }
}

/// Inside Tandem's windows, which are a program of their own: "" is the list, anything else a device.
@MainActor enum Look {
    private static var n = 0, waiting: [Int: CheckedContinuation<String, Never>] = [:]
    static func ask(_ what: String, _ id: String?, _ code: String = "") async -> String {
        guard let id, TandemWindows.shared.ids.contains(id) else { return "" }
        TandemWindows.shared.heard = { d in if let k = d["n"] as? Int { waiting.removeValue(forKey: k)?.resume(returning: d["value"] as? String ?? "") } }
        n += 1; let mine = n
        Task { try? await Task.sleep(for: .seconds(3)); waiting.removeValue(forKey: mine)?.resume(returning: "") }
        return await withCheckedContinuation { waiting[mine] = $0; TandemWindows.shared.say(["do": what, "id": id, "code": code, "n": mine]) }
    }
}
@MainActor func says(_ id: String?, _ code: String) async -> String { await Look.ask("run", id, code) }

/// Talks to the Tandem Nook runs, as another device would.
@MainActor struct Asker {
    let service = TandemService.shared
    func ask(_ path: String, _ body: [String: Any]? = nil, key: String? = nil) async -> [String: Any]? {
        var r = URLRequest(url: URL(string: TandemService.home + path)!, timeoutInterval: 5); r.setValue("Bearer " + (key ?? service.key), forHTTPHeaderField: "Authorization")
        if let body { r.httpMethod = "POST"; r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.httpBody = try? JSONSerialization.data(withJSONObject: body) }
        let session = URLSession(configuration: .ephemeral); defer { session.invalidateAndCancel() }
        guard let (data, _) = try? await session.data(for: r) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
    /// As another device does it: to this Mac's own address on Tailscale.
    func knock(_ body: String) async -> [String: Any]? {
        let p = Process(), out = Pipe(); p.executableURL = URL(filePath: "/usr/bin/curl"); p.arguments = ["-s", "-m", "8", "-H", "Content-Type: application/json", "-d", body, "http://\(await address()):\(TandemService.port)/api/pair"]; p.standardOutput = out; try? p.run()
        while p.isRunning { await wait(0.02) }
        return try? JSONSerialization.jsonObject(with: out.fileHandleForReading.availableData) as? [String: Any]
    }
    func address() async -> String { await ask("api/admin/state")?["address"] as? String ?? "" }
    /// A device that has been let in: the one this check looks at itself from. Returns its key.
    func pair() async -> String? {
        _ = await ask("api/admin/do", ["do": "newCode", "permissions": ["view": true, "control": true, "commands": false, "clipboard": true, "files": true]])
        guard let code = await ask("api/admin/state")?["code"] as? [String: Any], let digits = code["digits"] as? String else { return nil }
        return await knock("{\"name\":\"Kitchen\",\"code\":\"\(digits)\"}")?["token"] as? String
    }
    /// Sees this Mac's made-up screen in a Nook window, asked for by Tandem's own page as when you choose a device there.
    func see() async -> String? {
        let address = await address(); guard let token = await pair(), let id = await ask("api/hello")?["id"] as? String else { return nil }
        service.show(nil)
        guard await until(10, { await says("", "document.querySelector('main') != null") == "true" }) else { return nil }
        _ = await says("", "localStorage.setItem('tandem.computers', JSON.stringify([{id:'\(id)',name:'This one',os:'macos',addr:'\(address)',token:'\(token)',lastUsed:0}])) || location.assign(location.origin + '/window#view=\(id)&os=macos')")
        return await until(5) { TandemWindows.shared.ids.contains(id) } ? id : nil
    }
    func picture(_ s: String?) async -> Bool { await until(15) { await says(s, "(v => !!v && v.videoWidth > 64 && v.currentTime > 0)(document.querySelector('video'))") == "true" } }
}

@MainActor func checkTandem(_ model: AppModel, _ notch: NotchController) async {
    let service = TandemService.shared, state = notch.state, d = UserDefaults.standard, asker = Asker(), env = ProcessInfo.processInfo.environment
    func helpers() -> Int { Mine.names(Mine.children()).filter { $0.hasPrefix("tandem") }.count }
    func photo(_ name: String, _ w: Int) async { guard let out = env["OUT"] else { return }; let p = Process(); p.executableURL = URL(filePath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(w)", out + "/tandem-\(name).png"]; try? p.run(); while p.isRunning { await wait(0.02) } }
    func card() -> String { notch.ringing.items.first?.card.title ?? "" }

    let hush = unseen(); defer { hush?.cancel() }
    // The switch.
    if env["OUT"] != nil { notch.select("minicast"); await wait(1); await photo("off", Q.win.windowNumber) }
    check("off to begin with, and nothing running", service.state == .off && helpers() == 0 && !TandemService.listening && !ConnectedApp.tandem.connected)
    model.handle(URL(string: "nook://tandem/on")!); await wait(0.5); check("a link can't be the first to turn it on", !Pref.bool(Pref.tandemOn) && helpers() == 0)
    var t = CACurrentMediaTime(); ConnectedApp.tandem.connect(); check("on", await until(8) { service.state == .on }, "\(service.state) \(service.problem ?? "")"); print(String(format: "on in %.0f ms", (CACurrentMediaTime() - t) * 1000))
    check("one program, answering", helpers() == 1 && TandemService.listening && !service.byApp); if env["OUT"] != nil { await wait(1.2); await photo("on", Q.win.windowNumber) }
    t = CACurrentMediaTime(); service.turn(false); check("off", await until(3) { helpers() == 0 && !TandemService.listening } && service.state == .off && service.key.isEmpty); print(String(format: "off in %.0f ms", (CACurrentMediaTime() - t) * 1000))
    for i in 0..<21 { service.turn(i % 2 == 0); await wait([0, 0.01, 0.05, 0.15][i % 4]) }
    check("pressed twenty times fast, it ends on", await until(10) { service.state == .on && helpers() == 1 }, "\(service.state) \(helpers()) \(service.problem ?? "")")
    for i in 0..<21 { service.turn(i % 2 == 1); await wait([0, 0.01, 0.05, 0.15][i % 4]) }
    check("or ends off, with nothing left", await until(6) { service.state == .off && helpers() == 0 && !TandemService.listening }, "\(helpers())")
    model.handle(URL(string: "nook://tandem/on")!); check("a command can turn it back on once you have", await until(8) { service.state == .on })

    // Seen from another device: this Mac's made-up screen, in a window of Nook's.
    // The picture goes over Tailscale's address, which is known a moment later.
    check("reaches Tailscale", await until(8) { service.tailscale == "ok" }, service.tailscale)
    let key = service.key, view = await asker.see()
    check("a device chosen in Tandem's page opens in a window of its own", view != nil && TandemWindows.shared.ids.contains(""))
    let moving = await asker.picture(view), words = await says(view, "document.body.innerText.slice(0, 300)"), holds = await says(view, "sessionStorage.getItem('tandem.local') === null && !location.href.includes('local=')"); check("with a moving picture", moving, words)
    check("and without the key to this Mac's settings", holds == "true")
    check("Nook knows who is looking", await until(4) { service.watching.count == 1 }, "\(service.sessions)"); let who = service.watching.first ?? "nobody"; check("and says so at once", await until(3) { card() == who + " can see this screen" }, card())
    d.setVolatileDomain(dom.merging([Pref.notchActivity: true]) { $1 }, forName: UserDefaults.argumentDomain); LiveCenter.shared.start(); check("beside the camera too", await until(3) { LiveCenter.shared.items.contains { $0.kind == .watched && $0.title == who + " can see this screen" } }, "\(LiveCenter.shared.items.map(\.title))"); await wait(0.5); await photo("watched", Q.win.windowNumber)
    for (name, id) in [("view", view), ("devices", "")] { if let w = Int(await Look.ask("number", id)) { await photo(name, w) } }
    if let item = LiveCenter.shared.items.first(where: { $0.kind == .watched }) { LiveCenter.shared.act(item) }
    check("one press ends it", await until(4) { service.watching.isEmpty && card().isEmpty }, "\(service.sessions) card “\(card())”")

    // Someone new at the door.
    let answer = await asker.knock("{\"name\":\"Somebody\"}")
    check("a device asking is shown", await until(4) { service.asking.count == 1 && card().hasSuffix(" wants to use this Mac") }, "\(card()) \(answer ?? [:])")
    if let one = service.asking.first { _ = await asker.ask("api/admin/do", ["do": "deny", "request": one.id]) }; check("answered in Tandem, the question goes", await until(3) { service.asking.isEmpty && card().isEmpty }, card())

    // Unused, killed, frozen.
    d.set(15, forKey: Pref.tandemUnused); service.rest(); check("it never rests under an open window", service.ends == nil)
    for id in TandemWindows.shared.ids { _ = await Look.ask("close", id) }; check("the last window closed, its program goes", await until(3) { !TandemWindows.shared.any && !Mine.names(Mine.children()).contains("Tandem") }, "\(TandemWindows.shared.ids)"); check("closed, and then the wait begins", await until(3) { abs((service.ends?.timeIntervalSinceNow ?? 0) - 900) < 5 }, "\(String(describing: service.ends))")
    service.expire(); check("resting is off in all but the switch", await until(4) { service.state == .resting && helpers() == 0 && !TandemService.listening } && Pref.bool(Pref.tandemOn))
    service.show(nil); check("opening it wakes it", await until(8) { service.state == .on && TandemWindows.shared.ids == [""] }); check("as the same Mac", service.key == key); TandemWindows.shared.closeAll()
    d.set(0, forKey: Pref.tandemUnused); service.rest(); check("never means never", service.ends == nil)
    func helper() -> pid_t? { Mine.children().first { Procs.path($0).split(separator: "/").last?.hasPrefix("tandem") == true } }
    if let p = helper() { kill(p, SIGKILL) }; await wait(0.3); check("killed, it comes back by itself", await until(8) { service.state == .on && helpers() == 1 && service.problem == nil }, "\(service.state) \(service.problem ?? "")")
    if let p = helper() { kill(p, SIGSTOP); service.turn(false); check("one that has frozen is ended all the same", await until(9) { kill(p, 0) != 0 } && helpers() == 0) }

    // Two Tandems. A stand-in for the app, which runs the same host on the same settings.
    service.turn(true); _ = await until(8) { service.state == .on }
    if let app = env["TANDEM_APP"] {
        let how = NSWorkspace.OpenConfiguration(); how.activates = false; how.environment = env.filter { $0.key.hasPrefix("TANDEM_") }
        let theirs = try? await NSWorkspace.shared.openApplication(at: URL(filePath: app), configuration: how)
        check("the Tandem app opens, and Nook steps aside", await until(10) { service.state == .on && service.byApp && helpers() == 0 }, "\(service.state) \(service.byApp) \(helpers()) \(service.problem ?? "")"); check("with the same devices", service.key == key && TandemService.listening)
        service.turn(false); await wait(0.6); check("off leaves the app alone", TandemService.listening && theirs?.isTerminated == false && service.state == .off); service.turn(true); check("on uses it again", await until(8) { service.state == .on && service.byApp })
        theirs?.terminate(); check("the app quits, and Nook takes over", await until(12) { service.state == .on && !service.byApp && helpers() == 1 }, "\(service.state) by app \(service.byApp), \(helpers()) running, app gone \(theirs?.isTerminated ?? true) \(service.problem ?? "")")
    } else { check("a stand-in for the Tandem app", false) }

    // Asleep and awake.
    let before = helper(); await nap(8); check("after a sleep it is there, the same one, and answers", await until(10) { service.state == .on && helper() == before && helper() != nil } && TandemService.listening && service.problem == nil, "\(service.state) \(service.problem ?? "")"); let still = await asker.ask("api/hello"); check("and knows itself", still?["id"] as? String != nil)

    // macOS says no to recording the screen: said where the switch is, and gone once it is allowed.
    service.turn(false); _ = await until(4) { helpers() == 0 }; setenv("TANDEM_TEST_REFUSED", "1", 1); service.turn(true)
    check("refused, it says so and offers the way", await until(10) { service.state == .on && service.trouble?.button == "Allow it" }, "\(service.state) \(service.trouble?.text ?? "nothing")"); check("and is not shown as working", ConnectedApp.tandem.state == .waiting)
    service.turn(false); _ = await until(4) { helpers() == 0 }; unsetenv("TANDEM_TEST_REFUSED"); service.turn(true); check("allowed, it is gone", await until(10) { service.state == .on && service.tailscale == "ok" } && service.trouble == nil, service.trouble?.text ?? "")

    // Its address taken by something that isn't Tandem.
    service.turn(false); _ = await until(4) { helpers() == 0 }
    let other = socket(AF_INET, SOCK_STREAM, 0); var yes: Int32 = 1; setsockopt(other, SOL_SOCKET, SO_REUSEADDR, &yes, 4); var to = sockaddr_in(); (to.sin_family, to.sin_port, to.sin_addr.s_addr) = (sa_family_t(AF_INET), UInt16(TandemService.port).bigEndian, inet_addr("127.0.0.1"))
    _ = withUnsafePointer(to: &to) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(other, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }; listen(other, 4)
    service.turn(true); check("something else has its address: it says so", await until(90) { service.problem?.contains("port") == true && service.state == .off }, "\(service.state) \(service.problem ?? "")"); if env["OUT"] != nil { notch.select("minicast"); await wait(0.8); await photo("taken", Q.win.windowNumber) }; check("and nothing is left trying", helpers() == 0)
    close(other); service.turn(false); service.turn(true); check("free again, it works", await until(8) { service.state == .on && service.problem == nil })

    // As after a restart or an update: only the switch and the settings are left.
    service.willTerminate(); _ = await until(4) { helpers() == 0 }; check("quitting Nook ends it and keeps the switch", helpers() == 0 && Pref.bool(Pref.tandemOn))
    service.turn(false); _ = await until(4) { helpers() == 0 }
    if let folder = env["TANDEM_DATA_DIR"] { let file = folder + "/tandem.json", good = FileManager.default.contents(atPath: file); try? Data("{broken".utf8).write(to: URL(filePath: file)); service.turn(true)
        check("damaged settings are said, not replaced", await until(90) { service.state == .off && service.problem?.contains("damaged") == true } && FileManager.default.contents(atPath: file) == Data("{broken".utf8), service.problem ?? ""); service.turn(false); try? good?.write(to: URL(filePath: file)) }
    check("and off at the end, with nothing of it left", await until(20) { Mine.names(Mine.children()).allSatisfy { !$0.lowercased().hasPrefix("tandem") && !$0.contains("WebContent") } } && !TandemService.listening, "\(Mine.names(Mine.children()))")
    _ = state
}

/// The same numbers every time for the same seed, so what went wrong can be done again.
struct Dice: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) } }

/// What is there when both are off, on, and off again after being used. One state a run, so none sees what another left.
/// Seed 1 is always the same plain day: copies, a file, the screen seen. Every other seed is a different one, in a different order,
/// with awkward words and files, programs that die, a device that vanishes, and off pressed at a bad moment.
@MainActor func checkOff(_ model: AppModel, _ notch: NotchController) async {
    let env = ProcessInfo.processInfo.environment, phase = env["PHASE"] ?? "never", secs = Double(env["WINDOW"] ?? "") ?? 45, here = FileManager.default.currentDirectoryPath, tool = env["NOOK_CLIPSYNC"]!
    let clips = model.tool("clipboard") as! ClipboardTool, d = UserDefaults.standard, sync = SyncHost.shared, tandem = TandemService.shared, asker = Asker()
    let seed = UInt64(env["SEED"] ?? "") ?? 1; var dice = Dice(s: seed), story: [String] = []
    let hush = unseen()
    // Nothing else of Nook's runs, so all that is seen is theirs. Clipboard is off as well: ClipSync has to put that back too.
    d.setVolatileDomain(dom.merging([Pref.clipboardWatch: ClipboardWatch.often.rawValue, Pref.statsShow: false]) { $1 }, forName: UserDefaults.argumentDomain)
    Strip.set("clipboard", false); clips.start(); notch.hide(); await wait(1)
    // Using them opens the notch and shows a card. So does Nook without them, and here every state does it once, or that would be counted as theirs.
    notch.select("timer"); await wait(1.5); Alerts.card(.init(symbol: "bell", tint: .white, title: "A card", subtitle: "As anything of Nook's may show", actions: [.init(id: "ok", title: "OK", prominent: true)], tag: "off")) { _ in }
    await wait(1.5); Alerts.clear("off"); notch.hide(); await wait(1)
    func theirsRunning() -> [pid_t] { let not = other?.pid; return Mine.children().filter { p in p != not && Mine.names([p]).contains { $0.lowercased().hasPrefix("tandem") || $0 == "clipsync" } } }
    func one(_ name: String) -> pid_t? { theirsRunning().first { Mine.names([$0]).first?.hasPrefix(name) == true } }
    var other: Peer?
    if phase != "never" {
        func ready(_ folder: String, _ name: String, _ port: String) { let p = Process(); p.executableURL = URL(filePath: tool); p.arguments = ["init", name, "127.0.0.1:" + port]; p.environment = ["CLIPSYNC_DIR": folder, "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin"]; p.standardOutput = FileHandle.nullDevice; try? p.run(); p.waitUntilExit() }
        ready(env["CLIPSYNC_DIR"]!, "Mine", env["PORT_A"]!); ready(here + "/other", "Studio", env["PORT_B"]!)
        ConnectedApp.clipsync.connect(); ConnectedApp.tandem.connect()
        check("both are on", await until(10) { sync.stage == .on && tandem.state == .on }, "\(sync.stage) \(tandem.state) \(tandem.problem ?? "")")
        let peer = Peer(tool: tool, home: here + "/other"); other = peer
        _ = await until(6) { peer.last("status")?["configured"] as? Bool == true }; peer.say(["do": "invite"]); _ = await until(5) { peer.last("invite") != nil }
        if let i = peer.last("invite"), let code = i["code"] as? String { sync.join("127.0.0.1:" + env["PORT_B"]!, code: code) }
        check("ClipSync has a device", await until(12) { sync.devices.contains { $0.here } }, "\(sync.problem ?? "") \(peer.last("invite") ?? [:])")
        var n = 0
        func copy(_ s: String) { qaPasteboard.clearContents(); qaPasteboard.setString(s, forType: .string); clips.check() }
        func words() -> String { n += 1; return "\(n) " + ["plain words", "é, ü, 日本語, עברית and 👩‍👩‍👧‍👦", "two\nlines\tand a tab", String(repeating: "long ", count: 30_000), "{\"json\": \"\\u0000\"}", "x"].randomElement(using: &dice)! }
        func noise(_ side: Int) -> Data { let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: side * 3, bitsPerPixel: 24)!; arc4random_buf(r.bitmapData!, side * side * 3); return r.representation(using: .png, properties: [:])! }
        func file(_ size: Int) -> URL { n += 1; let f = URL(filePath: here + "/" + ["Plan \(n).bin", "Résumé – 日本 (\(n)).bin", ".hidden\(n)", "no ending \(n)"].randomElement(using: &dice)!); FileManager.default.createFile(atPath: f.path, contents: nil); if let h = try? FileHandle(forWritingTo: f) { try? h.write(contentsOf: Data("start".utf8)); try? h.truncate(atOffset: UInt64(size)); try? h.close() }; return f }
        func back() async -> Bool { await until(45) { sync.stage == .on && sync.devices.contains { $0.here } } }
        func shared() { peer.say(["do": "set", "id": "local", "what": "files", "on": true]); sync.shareTray(true) }
        func step(_ what: String) async {
            story.append(what); let was = bad
            switch what {
            case "copy": let s = words(); copy(s); check("a copy goes over", await until(8) { peer.last("clip")?["text"] as? String == s }, String(s.prefix(30)))
            case "paste": let s = words(); peer.say(["do": "clip", "text": s]); check("and one comes back", await until(8) { clips.history.clips.first?.text == s }, String(s.prefix(30)))
            case "picture": let png = noise([40, 300, 1200].randomElement(using: &dice)!); peer.say(png: png); check("a picture comes", await until(20) { qaPasteboard.data(forType: .png) == png }, "\(png.count)")
            case "file": shared(); let f = file([5, 70_000, 5_000_000, 40_000_000].randomElement(using: &dice)!); notch.tray.items.add([f]); let seen = String(f.lastPathComponent.drop { $0 == "." }) // A hidden file is given a name you can see.
                check("a file goes over", await until(25) { peer.items().contains { $0["name"] as? String == seen && $0["here"] as? Bool == true } }, "\(f.lastPathComponent) \(peer.items().map { $0["name"] ?? "" }) refused: \(sync.alone(f) ?? "no")")
            case "screen":
                await Mine.takeTurn()
                check("reaches Tailscale", await until(10) { tandem.tailscale == "ok" }, tandem.tailscale); let view = await asker.see(); check("the screen is seen", await asker.picture(view)); check("by a device Nook knows of", await until(4) { !tandem.watching.isEmpty })
                await wait(Double.random(in: 1...6, using: &dice)); print("while it is seen:", Mine.names(Mine.children()).sorted().joined(separator: ", "))
                if seed != 1, Bool.random(using: &dice) { story.append("closed"); TandemWindows.shared.closeAll(); _ = await until(8) { tandem.watching.isEmpty } }
            case "off and on": for _ in 0..<Int.random(in: 2...9, using: &dice) { ConnectedApp.tandem.disconnect(); ConnectedApp.clipsync.disconnect(); await wait([0, 0.02, 0.3, 1].randomElement(using: &dice)!); ConnectedApp.clipsync.connect(); ConnectedApp.tandem.connect(); await wait([0, 0.02, 0.3, 1].randomElement(using: &dice)!) }; let on = await until(10) { tandem.state == .on }; check("on again, both", await back() && on, "\(sync.stage) \(tandem.state)")
            case "both die": for name in ["clipsync", "tandem"] { if let p = one(name) { kill(p, SIGKILL) } }; _ = await until(3) { one("clipsync") == nil || one("tandem") == nil }; let on = await until(15) { tandem.state == .on && one("tandem") != nil }; check("both come back", await back() && on, "\(sync.stage) \(tandem.state)")
            case "device vanishes": if Bool.random(using: &dice) { peer.drop(); await wait(Double.random(in: 0.2...4, using: &dice)); peer.start() } else { peer.freeze(true); await wait(Double.random(in: 1...8, using: &dice)); peer.freeze(false) }; check("and is back", await back())
            case "rests": TandemWindows.shared.closeAll(); check("nobody is left", await until(12) { tandem.sessions.isEmpty && !TandemWindows.shared.any }, "\(tandem.sessions)"); tandem.expire(); check("Tandem rests", await until(8) { tandem.state == .resting && one("tandem") == nil }, "\(tandem.state)"); tandem.resume(); check("and wakes", await until(10) { tandem.state == .on })
            default: check("a step called \(what)", false)
            }
            if bad != was { story.append("(that failed)") }
        }
        if phase == "on" { await step("copy"); await step("paste") }
        if phase == "after" {
            let plain = ["copy", "paste", "file", "screen"], all = plain + ["picture", "off and on", "both die", "device vanishes", "rests"]
            let steps = env["USE"]?.split(separator: ",").map(String.init) ?? (seed == 1 ? plain : Array((all.shuffled(using: &dice) + ["copy", "screen", "file", "paste"].shuffled(using: &dice)).prefix(Int.random(in: 4...12, using: &dice))))
            for s in steps { await step(s) }
            // And off, not always at a good moment.
            let how = env["END"] ?? (seed == 1 ? "calm" : ["calm", "device gone first", "frozen", "in the middle of a file", "just killed", "on and off"].randomElement(using: &dice)!); story.append("off: " + how)
            switch how {
            case "device gone first": peer.stop()
            case "frozen": for p in theirsRunning() { kill(p, SIGSTOP) }
            case "in the middle of a file": shared(); _ = await until(5) { sync.sharing }; notch.tray.items.add([file(900_000_000)]); await wait(Double.random(in: 0...0.4, using: &dice))
            case "just killed": for p in theirsRunning() { kill(p, SIGKILL) }; await wait([0, 0.05, 0.5].randomElement(using: &dice)!)
            case "on and off": for _ in 0..<7 { ConnectedApp.clipsync.disconnect(); ConnectedApp.tandem.disconnect(); await wait([0, 0.01, 0.1].randomElement(using: &dice)!); ConnectedApp.clipsync.connect(); ConnectedApp.tandem.connect() }
            default: break
            }
            let off = [ConnectedApp.clipsync, .tandem].shuffled(using: &dice); off[0].disconnect(); await wait([0, 0.05, 2].randomElement(using: &dice)!); off[1].disconnect()
            let t = CACurrentMediaTime(), gone = await until(12) { theirsRunning().isEmpty }; print(String(format: "both programs gone %.0f ms after off", (CACurrentMediaTime() - t) * 1000))
            check("both programs go", gone, "\(Mine.names(theirsRunning()))"); Mine.endTurn()
            peer.stop(); other = nil
            check("Clipboard is as it was", !Strip.isOn("clipboard")); check("and both switches are off", !Pref.bool(Pref.syncOn) && !Pref.bool(Pref.tandemOn) && sync.stage == .off && tandem.state == .off, "\(sync.stage) \(tandem.state)")
        }
    }
    // Left behind on purpose, to see that this notices.
    var kept: [Any] = []
    switch env["PLANT"] {
    case "process": let p = Process(); p.executableURL = URL(filePath: env["NOOK_TANDEM"]!); let i = Pipe(); (p.standardInput, p.standardOutput, p.standardError) = (i, FileHandle.nullDevice, FileHandle.nullDevice); try? p.run(); kept = [p, i]
    // Whoever started it has gone, so it is nobody's child any more.
    case "orphan": let p = Process(); p.executableURL = URL(filePath: "/bin/sh"); p.arguments = ["-c", "(sleep 600 | \"$NOOK_TANDEM\" >/dev/null 2>&1) &"]; (p.standardOutput, p.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice); try? p.run(); p.waitUntilExit()
    case "port": let s = socket(AF_INET, SOCK_STREAM, 0); var to = sockaddr_in(); (to.sin_family, to.sin_addr.s_addr) = (sa_family_t(AF_INET), inet_addr("127.0.0.1")); _ = withUnsafePointer(to: &to) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }; listen(s, 1)
    // As a device is found on the network: nobody is connected, it only answers.
    case "advert": let s = socket(AF_INET, SOCK_DGRAM, 0); var to = sockaddr_in(); to.sin_family = sa_family_t(AF_INET); _ = withUnsafePointer(to: &to) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
    case "timer", "slow timer": let t = DispatchSource.makeTimerSource(queue: .main); t.schedule(deadline: .now(), repeating: env["PLANT"] == "timer" ? 1 : 4); t.setEventHandler { _ = qaPasteboard.changeCount }; t.resume(); kept = [t]
    case "memory": var b = [UInt8](repeating: 0, count: 14_000_000); arc4random_buf(&b, b.count); kept = [b]
    case "window": await Mine.takeTurn(); let w = WKWebView(frame: .init(x: 0, y: 0, width: 300, height: 300)); w.loadHTMLString("<p>left open", baseURL: nil); kept = [w]
    default: break
    }
    await wait(2); hush?.cancel(); await wait(13)
    // The other computer is not part of what this Mac spends.
    let not = other?.pid, pids = [getpid()] + Mine.children().filter { $0 != not }, before = pids.map(Mine.use)
    await wait(secs)
    if env["SAMPLE"] != nil { let p = Process(); p.executableURL = URL(filePath: "/usr/bin/sample"); p.arguments = ["\(getpid())", "12", "1", "-file", env["SAMPLE"]!]; try? p.run(); while p.isRunning { await wait(0.5) } }
    let after = pids.map(Mine.use), now = Mine.children().filter { $0 != not }, k = 60 / secs
    var rows: [[String: Any]] = []
    for (i, p) in pids.enumerated() { rows.append(["name": i == 0 ? "Nook" : Mine.names([p]).first ?? "?", "cpu": (after[i].cpu - before[i].cpu) * k, "wakes": (after[i].wakes - before[i].wakes) * k, "energy": (after[i].energy - before[i].energy) * k, "memory": after[i].memory]) }
    let all: [String: Any] = ["phase": phase, "seed": Int(seed), "story": story, "failed": bad, "seconds": secs, "programs": Mine.names(now).sorted(), "ports": Mine.ports([getpid()] + now), "rows": rows]
    if let data = try? JSONSerialization.data(withJSONObject: all, options: .sortedKeys) { print("MEASURED " + String(decoding: data, as: UTF8.self)) }
    withExtendedLifetime(kept) {}
    other?.stop(); if phase == "on" { ConnectedApp.clipsync.disconnect(); ConnectedApp.tandem.disconnect(); await wait(0.5) }
    if env["PLANT"] != nil { for p in Mine.children() { kill(p, SIGKILL) } }
}
