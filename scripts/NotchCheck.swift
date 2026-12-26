import AppKit
import NookCore
import SwiftUI
// Presses, swipes, types and times the real notch in an isolated copy of Nook. Run scripts/notch-check.sh.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
// Settings are changed for real in here, so every run starts from nothing.
if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }
Pref.register()
let mine = ProcessInfo.processInfo.environment["MINE"] != nil
var dom: [String: Any] = [
    Pref.notchOpen: "click", Pref.preferIsland: false, Pref.notchActivity: false,
    Pref.timerBanner: false, Pref.timerSound: false, Pref.menuBarHide: false, Pref.miniCastShow: true, Pref.mirrorShow: false, Pref.statsShow: true,
    Pref.planAgenda: false, Pref.planReminders: false, Pref.planCalendar: false, Pref.floatRestore: false, Pref.speakSchedule: false, Pref.wisdomSchedule: false,
    Pref.onboarded: true, Pref.weather: true, Pref.clipboardWatch: "switching", "float.edgeDrop": false]
if mine { dom[Pref.notchNumbers] = "wide"; dom[Pref.notchCalendar] = "serif"; dom[Pref.notchScale] = 1.13 }
let filming = ProcessInfo.processInfo.environment["PART"] == "film"  // As a new Nook comes.
if filming { dom[Pref.notchOpen] = "hover"; dom[Pref.miniCastShow] = false }
UserDefaults.standard.setVolatileDomain(dom, forName: UserDefaults.argumentDomain)
@MainActor func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
var good = 0, bad = 0
/// Another computer's ClipSync, spoken to as Nook speaks to its own.
@MainActor final class Peer {
    private let tool: String, home: String; private var process: Process?, input: FileHandle?, lines = LineReader(limit: 14_000_000), said: [String: [String: Any]] = [:]
    init(tool: String, home: String) { (self.tool, self.home) = (tool, home); start() }
    func start() {
        said = [:]; let p = Process(), to = Pipe(), from = Pipe(); p.executableURL = URL(filePath: tool); p.arguments = ["host"]; p.environment = ["CLIPSYNC_DIR": home, "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin"]
        (p.standardInput, p.standardOutput, p.standardError) = (to, from, FileHandle.nullDevice)
        from.fileHandleForReading.readabilityHandler = { h in let data = h.availableData; if data.isEmpty { h.readabilityHandler = nil; return }; Task { @MainActor in for line in self.lines.add(data) ?? [] { if let v = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let event = v["event"] as? String { self.said[event] = v } } } }
        try? p.run(); (process, input) = (p, to.fileHandleForWriting)
    }
    func say(_ d: [String: Any]) { try? input?.write(contentsOf: JSONSerialization.data(withJSONObject: d) + Data([10])) }
    /// A picture is more than a pipe holds, so somebody has to wait while it is read. Here it isn't the main thread.
    func say(png: Data) { guard let input else { return }; DispatchQueue.global().async { try? input.write(contentsOf: pictureLine(png)) } }
    func last(_ event: String) -> [String: Any]? { said[event] }
    func items() -> [[String: Any]] { said["shelf"]?["items"] as? [[String: Any]] ?? [] }
    func stop() { try? input?.close(); process?.waitUntilExit(); said = [:] }
    var pid: pid_t? { process.flatMap { $0.isRunning ? $0.processIdentifier : nil } }
    /// Ended on the spot, as when its battery runs out.
    func drop() { if let pid { kill(pid, SIGKILL) }; process?.waitUntilExit(); said = [:] }
    /// Gone without a word, as when its Wi-Fi drops, and back.
    func freeze(_ on: Bool) { if let process { kill(process.processIdentifier, on ? SIGSTOP : SIGCONT) } }
}
/// The longest anything else on the main thread had to wait, in milliseconds: what is felt as a freeze.
@MainActor final class Pulse {
    private var last = CACurrentMediaTime(), worst = 0.0, timer: DispatchSourceTimer?
    init() { let t = DispatchSource.makeTimerSource(queue: .main); t.schedule(deadline: .now(), repeating: .milliseconds(1), leeway: .nanoseconds(0)); t.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.beat() } }; t.resume(); timer = t }
    private func beat() { let now = CACurrentMediaTime(); worst = max(worst, now - last); last = now }
    func start() { beat(); worst = 0 }
    func ms() -> Double { beat(); return worst * 1000 }
    func stop() { timer?.cancel(); timer = nil }
}
@MainActor func check(_ name: String, _ ok: Bool, _ more: @autoclosure () -> String = "") { if ok { good += 1 } else { bad += 1; print("FAIL", name, more()); fflush(stdout) } }
final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) { Task { @MainActor in await run(); if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }; print("ok \(good)  failed \(bad)"); exit(bad == 0 ? 0 : 1) } }
}
enum Aim { @MainActor static var over: NSWindow?; /* Another window the mouse is for. */ @MainActor static var stage: NSWindow? }
enum Q { @MainActor static var win: NSWindow { NSApp.windows.first { $0.title == "Nook Notch" }! }; @MainActor static var host: NotchHost { win.contentView as! NotchHost } }
/// Points are in the window, from the top left.
@MainActor func aim(_ p: CGPoint) -> NSPoint { let w = Aim.stage ?? Q.win, q = NSPoint(x: p.x, y: w.frame.height - p.y); qaPointer = w.convertPoint(toScreen: q); return q }
@MainActor func mouse(_ t: NSEvent.EventType, _ p: CGPoint) { NSApp.postEvent(NSEvent.mouseEvent(with: t, location: aim(p), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: (Aim.stage ?? Q.win).windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false) }
@MainActor func click(_ p: CGPoint) async { mouse(.leftMouseDown, p); await wait(0.05); mouse(.leftMouseUp, p); await wait(0.06) }
@MainActor func key(_ code: UInt16, _ chars: String = "") { NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: (Aim.stage ?? Q.win).windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!, atStart: false) }
/// One scroll event as the trackpad sends it. Delivered to the window, as the window server would.
@MainActor func scroll(_ dx: Double, _ dy: Double, _ phase: Int64, momentum: Int64 = 0) {
    let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0)!
    e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1); e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase); e.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
    e.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: dy); e.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: dx)
    // A bare CGEvent has no window, so its location is in the screen's terms: put it where this window reads it right.
    let win = Aim.over ?? Q.win, local = win.convertPoint(fromScreen: qaPointer)
    e.location = CGPoint(x: local.x, y: NSScreen.screens[0].frame.height - local.y)
    qaScrolling = true; win.sendEvent(NSEvent(cgEvent: e)!); qaScrolling = false
}
@MainActor func swipe(_ side: Double, _ dy: Double, steps: Int = 6) async {
    let dx = -side  // A bare event says natural scrolling is off.
    scroll(0, 0, 1); for _ in 0..<steps { scroll(dx / Double(steps), dy / Double(steps), 2); await wait(0.008) }
    scroll(0, 0, 4); scroll(dx / 10, dy / 10, 0, momentum: 1); scroll(dx / 20, dy / 20, 0, momentum: 2); scroll(0, 0, 0, momentum: 3)
}
/// Would the window server give this window an event there?
@MainActor func lands(_ q: NSPoint) -> Bool {
    // A locked screen shows windows at nine tenths of their size.
    let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(Q.win.windowNumber)) as? [[String: Any]])?.first?["kCGWindowBounds"] as? [String: Double]
    let f = Q.win.frame, tall = NSScreen.screens[0].frame.height, k = (info?["Width"] ?? f.width) / f.width
    let p = NSPoint(x: (info?["X"] ?? f.minX) + (q.x - f.minX) * k, y: tall - ((info?["Y"] ?? 0) + (f.maxY - q.y) * k))
    var n = NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: 0)
    for _ in 0..<400 where n != 0 && n != Q.win.windowNumber { n = NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: n) }
    return n == Q.win.windowNumber
}
/// A made-up week, so the weather page is whole and nothing is fetched.
@MainActor func sampleWeather() {
    let start = Calendar.current.startOfDay(for: .now).timeIntervalSince1970, days = 0..<7, hours = 0..<168
    let json: [String: Any] = [
        "utc_offset_seconds": TimeZone.current.secondsFromGMT(),
        "current": ["temperature_2m": 19, "weather_code": 3, "apparent_temperature": 20, "relative_humidity_2m": 83, "wind_speed_10m": 7.3],
        "hourly": ["time": hours.map { start + Double($0) * 3600 }, "temperature_2m": hours.map { 18 + Double($0 % 24) / 3 }, "weather_code": hours.map { [0, 2, 3, 61][$0 / 5 % 4] }, "precipitation_probability": hours.map { $0 * 7 % 100 }],
        "daily": ["time": days.map { start + Double($0) * 86400 }, "weather_code": [3, 61, 0, 2, 95, 71, 45], "sunrise": days.map { start + Double($0) * 86400 + 20000 }, "sunset": days.map { start + Double($0) * 86400 + 72000 },
                  "temperature_2m_max": [22, 31, -5, 24, 19, 28, 40], "temperature_2m_min": [18, 17, -12, 14, 12, 16, 25], "precipitation_probability_max": [80, 100, 0, 10, 95, 60, 5], "uv_index_max": [9, 3, 12, 1, 4, 6, 11], "wind_speed_10m_max": [20, 112, 8, 15, 60, 9, 22]]]
    let report = WeatherReport.parse(try! JSONSerialization.data(withJSONObject: json), now: .now)
    try? JSONStore<WeatherStore.Saved>.appSupport("weather").save(.init(place: WeatherPlace(name: filming ? "Sydney" : "Testville", region: "Nowhere", latitude: 0, longitude: 0), report: report, hidden: nil))
}
@MainActor func run() async {
    try? FileManager.default.createDirectory(atPath: "Nook", withIntermediateDirectories: true); sampleWeather()
    let notch = AppModel.shared.notch, state = notch.state, screen = NSScreen.screens.first { $0.nookCutout != nil } ?? NSScreen.main!, model = AppModel.shared
    let timer = model.tool("timer") as! TimerTool, plan = model.tool("plan") as! PlanTool, book = model.tool("book") as! BookTool, clips = model.tool("clipboard") as! ClipboardTool
    for name in ProcessInfo.processInfo.environment["DEMO"] == nil ? ["One", "Two", "Three"] : ["Alice in Wonderland"] {
        let u = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(name + ".pdf")
        var box = CGRect(x: 0, y: 0, width: 420, height: 600); let c = CGContext(u as CFURL, mediaBox: &box, nil)!
        for _ in 0..<20 { c.beginPDFPage(nil); c.endPDFPage() }; c.closePDF(); book.add(url: u, page: 5)
    }
    let demo = ProcessInfo.processInfo.environment["DEMO"] != nil  // Likelier words, for the pictures in the README.
    for i in 0..<4 { plan.add(demo ? ["Call Mum tomorrow 4pm", "Return the library books friday", "Book the dentist", "Water the plants"][i] : "Task number \(i) tomorrow 4pm", kind: .todo) }
    for i in 0..<8 { qaPasteboard.clearContents(); qaPasteboard.setString(demo && i > 5 ? ["12 Harbour Street", "See you at seven"][i - 6] : "Clip \(i)", forType: .string); clips.check() }
    let part = ProcessInfo.processInfo.environment["PART"] ?? "press"
    func fits(_ where_: String) {
        let want = Q.host.qaMeasured, have = state.size
        check("\(where_): hood fits \(state.page)", want.map { abs($0.width - have.width) < 1 && abs(min($0.height, 700) - have.height) < 1 } ?? false, "page \(want ?? .zero) hood \(have)")
        let drawn = Q.host.qaDrawn
        check("\(where_): drawn size \(state.page)", abs(drawn.height - have.height) < 2, "drawn \(drawn) want \(have)")
        check("\(where_): page in place", abs(Q.host.qaOffset) < 0.5, "offset \(Q.host.qaOffset)")
    }
    // The live items never need the keyboard, so that part can run while someone is typing.
    if !["memory", "live", "wings", "hand", "paint", "logic", "web", "off"].contains(part), part != "tandem" || ProcessInfo.processInfo.environment["OUT"] != nil { notch.show(on: screen, takeFocus: true); await wait(1.2) }
    // A longer strip than a new Nook has, so more of it is tried.
    if part != "settings", !filming, ProcessInfo.processInfo.environment["DEMO"] == nil { UserDefaults.standard.set("timer,plan,clipboard,book,media,float,awake,stats,inbox,minicast", forKey: Pref.notchStripPicks) }
    let ids = NotchController.places.map(\.id)
    // Each part is a function of its own. The compiler splits one at every wait, and takes far longer over a long one.
    switch part {
    case "press":
        func part() async {
        let dead = ["mirror"]
        let just = ProcessInfo.processInfo.environment["PAGES"]?.split(separator: " ").map(String.init)
        for id in ids + ["sky", "welcome"] where !dead.contains(id) && just?.contains(id) != false {
            notch.select(id); await wait(0.7); fits("press")
            for (n, b) in QAProbe.live.values.sorted(by: { $0.frame.minY < $1.frame.minY }).enumerated() where b.enabled && !b.label.hasPrefix("menu") && !b.label.hasPrefix("row ") {  // rows are clicked for real in "acts"
                let p = CGPoint(x: b.frame.midX, y: b.frame.midY)
                guard b.visible, b.frame.width > 4, p.y < state.size.height + 70, abs(p.x - Q.win.frame.width / 2) < max(state.size.width, 900) / 2 else { continue }
                let before = b.presses
                mouse(.leftMouseDown, p); await wait(0.03)
                mouse(.leftMouseDragged, CGPoint(x: p.x, y: 790)); await wait(0.012); mouse(.leftMouseUp, CGPoint(x: p.x, y: 790)); await wait(0.012)
                if just != nil { print(String(format: "%.2f", CACurrentMediaTime().truncatingRemainder(dividingBy: 100)), n, b.label, b.presses - before, QAProbe.live.values.contains { $0 === b }, b.frame) }
                if b.presses == before { await wait(0.2); if b.presses > before { print("slow: \(id) button \(n) \(b.label)") } }
                check("\(id) button \(n) \(b.label)", b.presses > before, "at \(p) size \(b.frame.size) over \(Q.host.hitTest(NSPoint(x: p.x, y: Q.host.isFlipped ? p.y : Q.host.bounds.height - p.y)).map { "\(type(of: $0))".prefix(60) } ?? "nothing") lands \(lands(qaPointer))")
                if state.page != id { print("note: \(id) button \(n) left for \(state.page)"); notch.select(id); await wait(0.5) }
                if !state.open { print("note: \(id) button \(n) closed it"); notch.show(on: screen, takeFocus: true); notch.select(id); await wait(1) }
            }
            print("\(id): \(QAProbe.live.values.filter(\.enabled).count) buttons"); fflush(stdout)
        }
        // The dock, by clicking.
        notch.select("home"); await wait(0.6)
        for id in ids where !["mirror", "book"].contains(id) {
            guard let f = id == "all" ? QAProbe.live.values.first(where: { abs($0.frame.width - Dock.finder) < 2 })?.frame : QATiles.frame(id, in: Q.host) else { check("dock \(id)", false, "no tile"); continue }
            await click(CGPoint(x: f.midX, y: f.midY)); await wait(0.45)
            check("dock click \(id)", state.page == id, "is \(state.page)"); fits("dock")
        }
        }
        await part()
    case "arrows":
        func part() async {
        notch.select("home"); await wait(0.6)
        for gap in [0.03, 0.08, 0.15, 0.3] {
            for i in 0..<(ids.count + 2) { key(124, "\u{F703}"); await wait(gap); if i % 5 == 4 { key(123, "\u{F702}"); await wait(gap) } }
            await wait(0.9); fits("arrows right \(gap)"); print("after right", gap, state.page)
            for _ in 0..<(ids.count + 4) { key(123, "\u{F702}"); await wait(gap) }
            await wait(0.9); check("back at home", state.page == "home", state.page); fits("arrows left \(gap)")
        }
        for id in ids { notch.select("home"); await wait(0.12); notch.select(id); await wait(0.75); fits("jump"); if id != "mirror" { key(125, "\u{F701}"); await wait(0.1); key(126, "\u{F700}"); await wait(0.1); check("\(id) stays on up/down", state.page == id && state.open) } }
        notch.select("sky"); await wait(0.6)
        for _ in 0..<9 { key(125, "\u{F701}"); await wait(0.05) }; await wait(0.5); check("down walks the week and stops", state.page == "sky" && state.open); fits("last day")
        notch.select("home"); await wait(0.5); key(36, "\r"); await wait(0.4); check("return starts a timer", timer.timers.count == 1)
        plan.show(.todo); notch.select("plan"); await wait(0.6); key(125); await wait(0.1); key(125); await wait(0.1); key(36, "\r"); await wait(0.3)
        check("return ticks the second to-do", plan.todos.filter(\.isDone).count == 1, "\(plan.todos.map(\.isDone))")
        key(53, "\u{1B}"); await wait(0.5); check("esc goes home", state.page == "home" && state.open); key(53, "\u{1B}"); await wait(0.8); check("esc closes", !state.open)
        // Open, close, reopen mid-flight.
        for _ in 0..<8 { notch.show(on: screen); await wait(0.09); notch.hide(); await wait(0.05) }
        notch.show(on: screen, takeFocus: true); await wait(1); check("open after flapping", state.open); fits("flapping")
        for s in [0.85, 1.2, 1.0] { notch.resize(to: s, live: false); await wait(0.7); fits("scale \(s)") }
        }
        await part()
    case "map":
        func part() async {
        func edge(_ t: String) {
            // How far from the middle the window still takes a click, beside what it should be.
            var x = 0.0; let mid = Q.win.frame.width / 2
            while x < 560, lands(Q.win.convertPoint(toScreen: NSPoint(x: mid + x, y: Q.win.frame.height - 100))) { x += 4 }
            var y = 4.0; while y < 780, lands(Q.win.convertPoint(toScreen: NSPoint(x: mid + 100, y: Q.win.frame.height - y))) { y += 4 }
            if t == "settled" { check("solid where it is drawn, \(state.page)", abs(x - state.size.width / 2) < 10 && y >= state.size.height + 50, "\(Int(x)) wide, \(Int(y)) down") }
            print("  \(t) \(state.page): half width \(Int(x)) want \(Int(state.size.width / 2)), down to \(Int(y)) want \(Int(state.size.height + 59))")
        }
        for id in ["home", "awake", "stats", "inbox", "home"] { notch.select(id); await wait(0.05); edge("at once"); await wait(1.6); edge("settled") }
        notch.hide(); await wait(0.7); notch.show(on: screen); for t in [0.02, 1.0, 1.5] { await wait(t); edge("open +\(t)") }
        }
        await part()
    case "menu":
        func part() async {
        notch.hide(animated: false); await wait(0.3)
        dom[Pref.notchOpen] = "hover"; UserDefaults.standard.setVolatileDomain(dom, forName: UserDefaults.argumentDomain)
        let camera = screen.nookCutout!, at = NSPoint(x: camera.midX, y: camera.midY); qaPointer = at
        var t = CACurrentMediaTime(); notch.entered(screen, pointer: { at }); let call = CACurrentMediaTime() - t
        while !state.open, CACurrentMediaTime() - t < 2 { await wait(0.003) }
        print(String(format: "hover opens after %.0f ms (preparing took %.0f)", (CACurrentMediaTime() - t) * 1000, call * 1000)); check("hover opens", state.open)
        qaPointer = NSPoint(x: 5, y: 5); notch.hide(); await wait(0.6)
        let p = Process(); p.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MENU"]!); p.arguments = ["0.01", "101"]; p.standardOutput = nil; try? p.run(); await wait(0.6)
        qaPointer = at; notch.entered(screen, pointer: { at }); await wait(0.35); check("stays shut under another app's menu", !state.open)
        notch.left(screen); notch.show(on: screen); await wait(0.1)
        DistributedNotificationCenter.default().postNotificationName(Notification.Name("com.apple.HIToolbox.beginMenuTrackingNotification"), object: nil, userInfo: nil, deliverImmediately: true)
        await wait(0.3); check("closes when another app opens a menu", !state.open); p.terminate(); await wait(0.5)
        t = CACurrentMediaTime(); notch.entered(screen, pointer: { at }); await wait(0.4); check("opens again after the menu", state.open)
        }
        await part()
    case "motion":
        func part() async {
        notch.hide(); await wait(1)
        for (way, o, c) in [("pour", 1.0, 1.0), ("bloom", 1.0, 1.0), ("pour", 2.0, 2.0), ("pour", 0.5, 0.5)] {
            dom[Pref.notchOpening] = way; dom[Pref.notchOpenSpeed] = o; dom[Pref.notchCloseSpeed] = c; UserDefaults.standard.setVolatileDomain(dom, forName: UserDefaults.argumentDomain)
            for opening in [true, false] {
                var log: [(Double, Double)] = []; let t = CACurrentMediaTime()
                if opening { notch.show(on: screen, takeFocus: true) } else { notch.hide() }
                CATransaction.flush()
                while CACurrentMediaTime() - t < 1.6, Q.win.isVisible { log.append(((CACurrentMediaTime() - t) * 1000, Double(Q.host.seen))); await wait(0.004) }
                let goal = opening ? 0.95 : 0.05, hit = log.first { opening ? $0.1 >= goal : $0.1 <= goal }?.0 ?? -1
                var jump = 0.0, back = 0.0; for (a, b) in zip(log, log.dropFirst()) { let d = b.1 - a.1; jump = max(jump, abs(d) / max(1, (b.0 - a.0) / 8.3)); if opening ? d < 0 : d > 0 { back = max(back, abs(d)) } }
                print(String(format: "%@ %.1fx %@: 95%% at %.0f ms, gone/over %.0f ms, biggest step per 120 Hz frame %.3f, backwards %.3f, peak %.3f", way, opening ? o : c, opening ? "open " : "close", hit, log.last?.0 ?? 0, jump, back, log.map(\.1).max() ?? 0))
                check("\(way) reaches its end", hit > 0); await wait(0.3)
            }
        }
        // Caught half way and sent back, again and again: no jumps.
        dom[Pref.notchOpenSpeed] = 1.0; dom[Pref.notchCloseSpeed] = 1.0; UserDefaults.standard.setVolatileDomain(dom, forName: UserDefaults.argumentDomain)
        var last = Double(Q.host.seen), worst = 0.0; for i in 0..<12 { if i % 2 == 0 { notch.show(on: screen) } else { notch.hide() }
            let t = CACurrentMediaTime(); while CACurrentMediaTime() - t < 0.11 { let a = CACurrentMediaTime(); await wait(0.004); let n = Double(Q.host.seen); worst = max(worst, abs(n - last) / max(1, (CACurrentMediaTime() - a) / 0.0083)); last = n } }
        print(String(format: "reversals: biggest step %.3f", worst)); check("reversals never jump", worst < 0.2, "\(worst)")
        }
        await part()
    case "spin":
        func part() async {
        // Where the time goes while the dial turns: a sample of every thread, to OUT/spin.txt.
        notch.select("home"); await wait(2)
        let p = Process(); p.executableURL = URL(filePath: "/usr/bin/sample"); p.arguments = ["\(getpid())", "4", "1", "-mayDie", "-file", (ProcessInfo.processInfo.environment["OUT"] ?? ".") + "/spin.txt"]; p.standardOutput = FileHandle.nullDevice; try? p.run()
        if let f = QATiles.dial(in: Q.host.qaShown!) { _ = aim(CGPoint(x: f.midX, y: f.midY)); scroll(0, 0, 1); for k in 0..<560 { scroll(k / 100 % 2 == 0 ? -4 : 4, 0, 2); await wait(0.008) }; scroll(0, 0, 4) }
        while p.isRunning { await wait(0.1) }
        }
        await part()
    case "see":
        func part() async {
        // Photographs of the real window, with its glass. PAGES picks them; "dial" is caught while it turns.
        let out = ProcessInfo.processInfo.environment["OUT"] ?? "."
        func shoot(_ name: String) async {
            let p = Process(); p.executableURL = URL(filePath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(Q.win.windowNumber)", out + "/see-\(name).png"]
            try? p.run(); while p.isRunning { await wait(0.02) }
        }
        for id in ProcessInfo.processInfo.environment["PAGES"]?.split(separator: " ").map(String.init) ?? ids.filter({ $0 != "mirror" }) {
            // welcome-2 at the beats of its demo, options-media, type-whatsapp.
            let bits = id.split(separator: "-").map(String.init)
            if bits[0] == "welcome", let step = bits.last.flatMap(Int.init) {
                Welcome.start(); state.step = step == 0 ? 1 : 0; await wait(0.5); state.step = step
                for (n, t) in (step == 2 ? [0.5, 0.75, 1.0, 1.3, 0.7, 1.6] : [1.0, 2.6]).enumerated() { await wait(t); await shoot("\(id)-\(n)") }
                state.touring = false
            } else if bits[0] == "options" { notch.options(bits[1]); await wait(1); await shoot(id) }
            else if bits[0] == "type" { notch.select("home"); await wait(0.4); notch.beginLine(bits[1].replacingOccurrences(of: "_", with: " ")); await wait(1); await shoot(id) }
            else if id == "dial" {
                notch.select("timer"); await wait(1.6)
                if let f = QATiles.dial(in: Q.host.qaShown!) { _ = aim(CGPoint(x: f.midX, y: f.midY)); scroll(0, 0, 1); for _ in 0..<30 { scroll(-3.7, 0, 2); await wait(0.008) }; await shoot("dial"); scroll(0, 0, 4) }
            } else { notch.select(id); await wait(1.4); await shoot(id) }
        }
        }
        await part()
    case "draw":
        func part() async {
        notch.resize(to: 1, live: false)
        _ = (model.tool("float") as! FloatTool)
        timer.add(seconds: 1500, name: "Tea"); timer.add(seconds: 3600, name: "Laundry")
        func draw(_ name: String) {
            let v = Q.host.qaShown!, r = NSRect(x: (v.bounds.width - state.size.width) / 2, y: 0, width: state.size.width, height: min(v.bounds.height, state.size.height))
            let flip = v.isFlipped ? r : NSRect(x: r.minX, y: v.bounds.height - r.height, width: r.width, height: r.height)
            let rep = v.bitmapImageRepForCachingDisplay(in: flip)!; v.cacheDisplay(in: flip, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["OUT"]! + "/\(name).png"))
        }
        for id in ["home", "timer", "media", "clipboard"] { notch.options(id); await wait(1.1); draw("options-" + id) }
        Welcome.start(); for i in 0..<WelcomePage.steps { state.step = i; await wait(0.9); draw("welcome-\(i)") }; Welcome.finish()
        for (name, offers) in [("video", Set<DropSpot>([.float, .tray, .airdrop])), ("file", [.tray, .airdrop]), ("link", [.float])] { notch.select("drop"); state.offers = offers; state.spot = DropSpot.spots(offers)[0].spot; await wait(0.8); draw("drop-" + name) }
        for id in ["home", "timer", "stats", "media", "float", "inbox", "speak", "wisdom", "minicast", "clean", "feeds", "book", "plan", "clipboard", "awake"] { notch.select(id); await wait(0.9); draw(id) }
        }
        await part()
    case "settings":
        func part() async {
        func drag(_ from: CGPoint, _ to: CGPoint) async {
            mouse(.leftMouseDown, from); await wait(0.05)
            for i in 1...14 { let k = Double(i) / 14; mouse(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * k, y: from.y + (to.y - from.y) * k)); await wait(0.022) }
            await wait(0.12); mouse(.leftMouseUp, to); await wait(0.55)
        }
        // The settings window's own pages, in a panel, so nothing comes forward over what you are doing.
        let settings = SettingsModel(), box = FloatingPanel(); box.setFrame(NSRect(origin: NSPoint(x: 60, y: 60), size: SettingsView.size), display: false)
        box.contentView = NSHostingView(rootView: SettingsView(model: settings).allowsWindowActivationEvents(true)); box.orderFrontRegardless(); box.makeKey(); notch.undo.begin()
        var top = 0.0
        // Where the editor starts under the page's heading, and the middle of it.
        func turn(_ id: String, _ y: Double) async { Aim.stage = box; settings.go(id); top = y; await wait(0.9) }
        func spot(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: 214 + (SettingsView.size.width - 214) / 2 + x, y: top + y) }
        await turn("home", 102); await click(spot(0, 420)); await wait(0.4)
        let first = HomeBoard.tiles, text = HomeGrid.text(first)
        // The date is first and tall; drag it past the timer.
        await drag(spot(-240, 100), spot(60, 100)); let moved = HomeGrid.text(HomeBoard.tiles)
        check("dragging moves a tile", moved != text && !moved.hasPrefix("sky") && moved.contains("sky"), moved)
        notch.undo.undo(); await wait(0.6); check("undo puts it back", HomeBoard.tiles == first, HomeGrid.text(HomeBoard.tiles))
        await drag(spot(-240, 100), spot(-240, 260)); check("dragging off removes it", !HomeBoard.tiles.contains { $0.id == "sky" }, HomeGrid.text(HomeBoard.tiles))
        notch.undo.undo(); await wait(0.6); check("undo brings it back", HomeBoard.tiles == first)
        await click(spot(-270, 300)); await wait(0.5); check("a click adds a spare tile", HomeBoard.tiles.count == first.count + 1, HomeGrid.text(HomeBoard.tiles))
        for _ in 0..<3 { notch.undo.undo(); await wait(0.5) }
        await drag(spot(-100, 261), spot(150, 261)); check("the height slider slides", HomeBoard.rows > 6, "\(HomeBoard.rows)"); notch.undo.undo(); await wait(0.5)
        // A corner pulled in both ways, then a ready-made size.
        let z = min(0.8, 604 / HomeBoard.size(first, rows: 6).width), x0 = -HomeBoard.size(first, rows: 6).width * z / 2, y0 = (192 - 182 * z) / 2
        await drag(spot(x0 + 182 * z - 5, y0 + 182 * z - 5), spot(x0 + 182 * z - 50, y0 + 182 * z - 75)); let sky = HomeBoard.tiles.first { $0.id == "sky" }!
        check("a corner changes both sides", sky.wide < 6 && sky.tall < 6, "\(sky)"); await wait(0.3)
        await click(spot(-150, 218)); await wait(0.5); check("a ready-made size", HomeBoard.tiles.first { $0.id == "sky" }.map { $0.wide == 2 && $0.tall == 2 } == true, HomeGrid.text(HomeBoard.tiles))
        for _ in 0..<4 { notch.undo.undo(); await wait(0.45) }; check("undo goes all the way back", HomeBoard.tiles == first, HomeGrid.text(HomeBoard.tiles))
        await turn("tools", 102)
        let strip = Strip.shown; print("strip", strip.joined(separator: " "))
        let pitch = min(62, (SettingsPage.width - 28) / Double(strip.count) - 4) + 4, left = -pitch * Double(strip.count) / 2 + pitch / 2
        await drag(spot(left, 42), spot(left + pitch * 3 + 6, 42)); let after = Strip.shown
        check("dragging moves a tool", after != strip && after.first == strip[1] && after.count == strip.count, after.joined(separator: " "))
        check("the strip follows", NotchController.places.dropFirst().dropLast().map(\.id) == after)
        await drag(spot(left, 42), spot(left, 150)); check("dragging off leaves it in All tools", !Strip.shown.contains(after[0]) && Strip.isOn(after[0]), after[0])
        notch.undo.undo(); await wait(0.5); check("undo brings the tool back", Strip.shown.contains(after[0]))
        await turn("camera", 102)
        let kinds = Pref.string(Pref.liveKinds); await drag(spot(-295, 145), spot(-295, 290)); check("a live item can be pulled off", Pref.string(Pref.liveKinds) != kinds, Pref.string(Pref.liveKinds))
        await turn("look", 102); await click(spot(-150, 22)); await wait(0.6); check("a look is worn", Pref.string(Pref.notchNumbers) != "plain" || Pref.double(Pref.notchGlass) != 0.7, Pref.string(Pref.notchNumbers))
        for place in SettingsPlace.nook + SettingsPlace.connected + SettingsPlace.tools + SettingsPlace.more where place.id != "mirror" { settings.go(place.id); await wait(0.12); check("\(place.id) has a page", settings.page == place.id) }
        for (was, now) in ["notch": "home", "folder": "general", "advanced": "energy", "minicast": "tandem", "strip": "tools"] { settings.go(was); check("\(was) still leads somewhere", settings.page == now, settings.page) }
        Aim.stage = nil; box.orderOut(nil); box.contentView = nil; notch.show(on: screen, takeFocus: true); await wait(1)
        // The gear opens the settings of the page you are on, and gives the page back.
        for id in ["timer", "media", "clipboard", "home"] {
            notch.select(id); await wait(0.4); notch.activate("settings"); await wait(0.6); check("the gear opens \(id)'s own settings", state.page == "options" && state.about == id, "\(state.page) \(state.about)"); fits("options \(id)")
            check("the strip still says where you are", state.at == id); notch.activate("settings"); await wait(0.5); check("and back to \(id)", state.page == id, state.page)
        }
        notch.select("feeds"); await wait(1); fits("quick view")
        let mid = Q.win.frame.width / 2, sites = Pref.string(Pref.feedSites), y = state.strip + 6 + 36 + 12 + 38
        await drag(CGPoint(x: mid - 228, y: y), CGPoint(x: mid + 10, y: y)); check("dragging moves a site", Pref.string(Pref.feedSites) != sites && FeedsTool.sites().count == 5, Pref.string(Pref.feedSites))
        Welcome.start(); await wait(0.9); fits("welcome")
        for i in 1..<WelcomePage.steps { key(124, "\u{F703}"); await wait(0.7); check("welcome step \(i)", state.step == i, "\(state.step)"); fits("welcome \(i)") }
        key(36, "\r"); await wait(0.8); check("the welcome ends on Home", state.page == "home" && !state.touring, state.page)
        notch.beginLine("remember ephemeral: short lived"); await wait(0.2); notch.commitLine(); await wait(0.2); check("remember makes a note that returns", plan.items.contains { $0.remember == 0 && $0.title.hasPrefix("ephemeral") })
        }
        await part()
    case "live":
        func part() async {
        dom[Pref.notchActivity] = true; UserDefaults.standard.setVolatileDomain(dom, forName: UserDefaults.argumentDomain)
        let d = UserDefaults.standard; d.set("timer,reminder,word,charging", forKey: Pref.liveKinds)
        notch.hide(animated: false); LiveCenter.shared.start(); notch.configureIslands(on: [screen], mode: "never", integrateCamera: true); notch.islands?.drops.forEach { $0.panel.ignoresMouseEvents = true }; await wait(0.4)
        func shelf() -> NSWindow? { NSApp.windows.first { $0.title == "Nook Live Items" && $0.isVisible } }
        func shot(_ name: String) { guard let out = ProcessInfo.processInfo.environment["OUT"], let v = shelf()?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/live-\(name).png")) }
        check("nothing to show, nothing there", shelf() == nil, "\(LiveCenter.shared.items.map(\.id))")
        let tea = timer.add(seconds: 1500, name: "Tea"), wash = timer.add(seconds: 3600, name: "Laundry"); if ProcessInfo.processInfo.environment["OUT"] != nil { for i in 0..<30 { await wait(0.02); shot(String(format: "burst-%02d", i)) } }; await wait(1.3); shot("dots")
        check("a timer appears", shelf() != nil && LiveCenter.shared.items.map(\.id) == [tea.id.uuidString], "\(LiveCenter.shared.items.map(\.title))")
        d.set("all", forKey: Pref.liveTimers); await wait(0.3); check("every timer", LiveCenter.shared.items.count == 2)
        LiveCenter.pick(tea, false); await wait(0.3); check("only the ones picked", LiveCenter.shared.items.map(\.title) == ["Laundry"] && Pref.string(Pref.liveTimers) == "all", "\(LiveCenter.shared.items.map(\.title))")
        d.set("next", forKey: Pref.liveTimers); await wait(0.2); check("the next one that isn't hidden", LiveCenter.shared.items.map(\.title) == ["Laundry"], "\(LiveCenter.shared.items.map(\.title))"); d.set("all", forKey: Pref.liveTimers)
        LiveCenter.pick(tea, true); let mum = plan.add("Call mum", kind: .todo)!; plan.remind(mum.id, at: .now + 600)
        LiveCenter.shared.powerChanged((63, true)); LiveCenter.shared.powerChanged((63, false)); await wait(0.5)
        check("a to-do nearly due and charging join", LiveCenter.shared.items.map(\.kind) == [.timer, .timer, .reminder, .charging], "\(LiveCenter.shared.items.map(\.title))")
        for (i, id) in [tea.id.uuidString, mum.id.uuidString].enumerated() { withAnimation(Motion.hover) { notch.islands!.drops[0].model.hovered = id }; await wait(0.7); shot("hover-\(i)") }
        notch.islands!.drops[0].model.hovered = nil; LiveCenter.shared.act(LiveCenter.shared.items[0]); await wait(0.2); check("its button pauses the timer", timer.timers.first { $0.id == tea.id }?.state == .paused)
        for shape in LiveShape.allCases { for side in LiveSide.allCases { d.set(shape.rawValue, forKey: Pref.liveShape); d.set(side.rawValue, forKey: Pref.liveSide)
            notch.configureIslands(on: [screen], mode: "never", integrateCamera: true); notch.islands?.drops.forEach { $0.panel.ignoresMouseEvents = true }; await wait(1.2); check("\(shape) \(side) shows", shelf() != nil); shot("\(shape)-\(side)")
            if let w = shelf() { check("\(shape) \(side) on the screen", screen.frame.contains(w.frame.intersection(screen.frame)) && w.frame.maxY <= screen.frame.maxY, "\(w.frame)") } } }
        d.set("dot", forKey: Pref.liveShape); d.set("right", forKey: Pref.liveSide)
        for dial in LiveDial.allCases { d.set(dial.rawValue, forKey: Pref.liveDial); await wait(0.3); shot("dial-\(dial)") }
        for morph in LiveMorph.allCases { d.set(morph.rawValue, forKey: Pref.liveMorph); await wait(0.3); notch.islands!.drops[0].model.show([]); await wait(0.9); notch.islands!.drops[0].model.show(LiveCenter.shared.items); await wait(0.3); shot("morph-\(morph)-mid"); await wait(1.5); shot("morph-\(morph)") }
        notch.show(on: screen); await wait(1); check("the open notch replaces them", shelf() == nil); notch.hide(); await wait(1.4); check("and they come back", shelf() != nil)
        d.set("sound,copied,files", forKey: Pref.liveKinds); await wait(0.3); check("nothing new, nothing shown", LiveCenter.shared.items.isEmpty, "\(LiveCenter.shared.items.map(\.title))")
        LiveCenter.shared.soundMoved(to: 1); qaPasteboard.clearContents(); qaPasteboard.setString("Something new", forType: .string); clips.check()
        notch.tray.items.add([URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/One.pdf")]); await wait(0.5); shot("more")
        check("headphones, a copy and a file", LiveCenter.shared.items.map(\.kind) == [.sound, .copied, .files], "\(LiveCenter.shared.items.map(\.title))")
        notch.tray.items.clear(); await wait(6.5); check("they leave by themselves", LiveCenter.shared.items.isEmpty, "\(LiveCenter.shared.items.map(\.title))")
        d.set("timer,reminder,word,charging", forKey: Pref.liveKinds); await wait(0.5)
        check("charging leaves by itself", !LiveCenter.shared.items.contains { $0.kind == .charging })
        plan.toggleDone(mum.id); timer.stop(tea.id); timer.stop(wash.id); await wait(1.3); check("and it all goes when done", shelf() == nil, "\(LiveCenter.shared.items.map(\.title))")
        }
        await part()
    case "wings":
        func part() async {
        // The live notch: each side as wide as what is in it, and pointing at it opens what it shows.
        dom[Pref.notchActivity] = true; dom[Pref.notchOpen] = "hover"; UserDefaults.standard.setVolatileDomain(dom, forName: UserDefaults.argumentDomain)
        let d = UserDefaults.standard, speak = model.tool("speak") as! SpeakTool, out = ProcessInfo.processInfo.environment["OUT"]
        guard let camera = screen.nookCutout else { print("SKIP no camera"); return }
        d.set("notch", forKey: Pref.liveShape); d.set("question", forKey: Pref.liveKinds)
        notch.hide(animated: false); LiveCenter.shared.start(); notch.configureIslands(on: [screen], mode: "never", integrateCamera: true)
        let shelf = notch.islands!, left = NSPoint(x: camera.minX - 18, y: camera.midY), right = NSPoint(x: camera.maxX + 24, y: camera.midY), middle = NSPoint(x: camera.midX, y: camera.midY)
        func photo(_ name: String) async {
            guard let out, let w = NSApp.windows.first(where: { $0.title == "Nook Live Activity" && $0.isVisible }) else { return }
            let p = Process(); p.executableURL = URL(filePath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(w.windowNumber)", out + "/wings-\(name).png"]; try? p.run(); while p.isRunning { await wait(0.02) }
        }
        /// Points there, as if arriving along the menu bar.
        func point(_ p: NSPoint) async { qaPointer = p; notch.entered(screen, fromIsland: true, pointer: { qaPointer }); await wait(0.9) }
        func away() async { qaPointer = NSPoint(x: 5, y: 5); notch.hide(); await wait(1.1) }
        speak.ask(focus: false); await wait(0.9); check("a question comes down by itself", state.open && state.page == "ask", state.page); fits("ask"); let asked = speak.waiting?.prompt.text; await away()
        let drawn = shelf.frame(on: screen)!; print("question wings", camera.minX - drawn.minX, drawn.maxX - camera.maxX); await photo("question")
        check("left alone it waits by the camera", shelf.hasAttachedActivity(on: screen) && asked != nil)
        check("its word fits", drawn.maxX - camera.maxX > 60 && drawn.maxX - camera.maxX < 90, "\(drawn)")
        await point(middle); check("pointing at the camera shows the question", state.open && state.page == "ask", state.page); fits("ask again"); await away()
        await point(middle); check("once seen, the camera opens Nook as usual", state.page == "home", state.page); await away()
        await point(left); check("pointing at the bubble opens the question", state.page == "ask", state.page); await away()
        await point(right); check("pointing at its word opens the question", state.page == "ask", state.page); notch.clickTopEdge(on: screen, modifiers: []); await wait(0.3)
        speak.answerWaiting(); await wait(0.9); check("Answer is ready to type in", state.page == "speak" && speak.card.session != nil && Q.win.firstResponder is NSTextView, "\(state.page) asking \(speak.card.session != nil) open \(state.open) key \(Q.win.isKeyWindow) first \(String(describing: Q.win.firstResponder).prefix(60))"); speak.card.dismiss(); await away()
        check("answered, it leaves the camera", !shelf.hasAttachedActivity(on: screen))
        for kind in ["timer", "awake", "files"] {
            d.set(kind, forKey: Pref.liveKinds)
            if kind == "timer" { timer.add(seconds: 1500, name: "Tea") } else if kind == "awake" { (model.tool("awake") as! AwakeTool).begin(for: 7200) } else { notch.tray.items.add([URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/One.pdf")]) }
            await wait(1); let r = shelf.frame(on: screen) ?? .zero; print(kind, "wings", camera.minX - r.minX, r.maxX - camera.maxX); await photo(kind)
            await point(right); let page = ["timer": "timer", "awake": "awake", "files": "tray"][kind]!; check("pointing at \(kind) opens it", state.page == page, state.page); await away()
            await point(middle); check("the camera still opens Home past \(kind)", state.page == "home", state.page); await away()
        }
        timer.stopAll(); notch.tray.items.clear(); (model.tool("awake") as! AwakeTool).end()
        }
        await part()
    case "hand":
        func part() async {
        // Picking the dots up: along the row, to another side, and away. No window takes the keyboard.
        dom[Pref.notchActivity] = true; UserDefaults.standard.setVolatileDomain(dom, forName: UserDefaults.argumentDomain)
        let d = UserDefaults.standard, hand = LiveHand.shared, center = LiveCenter.shared; d.set("timer,reminder,files", forKey: Pref.liveKinds); d.set("all", forKey: Pref.liveTimers)
        center.start(); notch.configureIslands(on: [screen], mode: "never", integrateCamera: true); notch.islands?.drops.forEach { $0.panel.ignoresMouseEvents = true }
        let tea = timer.add(seconds: 1500, name: "Tea"), mum = plan.add("Call mum", kind: .todo)!; plan.remind(mum.id, at: .now + 600); notch.tray.items.add([URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/One.pdf")]); await wait(1.6)
        func row(_ side: LiveSide) -> LiveShelf { notch.islands!.drops.first { $0.side == side }! }
        func names(_ side: LiveSide) -> [LiveKind] { row(side).model.entries.filter(\.out).map(\.item.kind) }
        func snap(_ name: String) { guard let out = ProcessInfo.processInfo.environment["OUT"] else { return }
            for (n, w) in NSApp.windows.filter({ $0.title.hasPrefix("Nook Live") && $0.isVisible }).enumerated() { guard let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
                v.cacheDisplay(in: v.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/hand-\(name)-\(n).png")) } }
        func carry(_ kind: LiveKind, _ to: NSPoint, _ name: String) async {
            guard let item = center.items.first(where: { $0.kind == kind }), let shelf = notch.islands?.drops.first(where: { $0.middles.contains { $0.id == item.id } }), let from = shelf.middles.first(where: { $0.id == item.id })?.at else { return check("\(name): found", false) }
            qaPointer = from; hand.take(item); check("\(name): picked up", hand.item?.id == item.id); await wait(0.3)
            for i in 1...12 { let k = Double(i) / 12; qaPointer = NSPoint(x: from.x + (to.x - from.x) * k, y: from.y + (to.y - from.y) * k); hand.move(to: qaPointer); await wait(0.016) }
            await wait(0.35); snap(name); hand.drop(); await wait(0.9); check("\(name): let go", hand.item == nil && !NSApp.windows.contains { $0.title == "Nook Live Item in Hand" && $0.isVisible })
        }
        /// The same, with the button really going down on the dot and the events finding their own way.
        func pull(_ kind: LiveKind, _ to: NSPoint, _ name: String) async {
            guard let item = center.items.first(where: { $0.kind == kind }), let shelf = notch.islands?.drops.first(where: { $0.middles.contains { $0.id == item.id } }), let from = shelf.middles.first(where: { $0.id == item.id })?.at else { return check("\(name): found", false) }
            func send(_ t: NSEvent.EventType, _ p: NSPoint) { qaPointer = p; NSApp.postEvent(NSEvent.mouseEvent(with: t, location: shelf.panel.convertPoint(fromScreen: p), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: shelf.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false) }
            send(.leftMouseDown, from); await wait(0.05)
            for i in 1...14 { let k = Double(i) / 14; send(.leftMouseDragged, NSPoint(x: from.x + (to.x - from.x) * k, y: from.y + (to.y - from.y) * k)); await wait(0.016); if i == 5 { check("\(name): picked up by the mouse", hand.item?.id == item.id) } }
            send(.leftMouseUp, to); await wait(0.9); check("\(name): let go", hand.item == nil)
        }
        check("all to the right", names(.right) == [.timer, .reminder, .files], "\(names(.right))")
        let edge = screen.nookConnection!
        // The pointer really reaches them there, whatever else hangs about by the camera.
        for (id, at) in row(.right).middles { row(.right).panel.ignoresMouseEvents = false; await wait(0.15); let n = NSWindow.windowNumber(at: at, belowWindowWithWindowNumber: 0); row(.right).panel.ignoresMouseEvents = true
            check("the pointer finds \(id.prefix(5))", n == row(.right).panel.windowNumber, "window \(n) is \((CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(n)) as? [[String: Any]])?.first.map { "\($0["kCGWindowOwnerName"] ?? "") \($0["kCGWindowName"] ?? "") level \($0["kCGWindowLayer"] ?? "")" } ?? "nothing")") }
        withAnimation(Motion.hover) { row(.right).model.hovered = mum.id.uuidString }; await wait(0.7); snap("hover"); row(.right).model.hovered = nil; await wait(0.5)
        await carry(.timer, NSPoint(x: row(.right).middles[2].at.x + 14, y: edge.midY), "last"); check("dragged to the end of the row", names(.right) == [.reminder, .files, .timer] && LiveKind.list() == [.reminder, .files, .timer], "\(names(.right)) \(LiveKind.list())")
        await carry(.reminder, NSPoint(x: edge.minX - 30, y: edge.midY), "left"); check("dragged to the left", names(.left) == [.reminder] && names(.right) == [.files, .timer] && LiveSide.of(.reminder) == .left, "\(names(.left)) \(names(.right))")
        await carry(.files, NSPoint(x: edge.midX, y: edge.minY - 30), "below"); check("dragged below", names(.below) == [.files] && LiveSide.of(.files) == .below, "\(names(.below))")
        await carry(.timer, NSPoint(x: edge.midX + 300, y: edge.minY - 320), "away"); check("dragged away", !LiveKind.list().contains(.timer) && timer.timers.contains { $0.id == tea.id }, "\(LiveKind.list())")
        check("and offered back", center.items.last?.undo == true, "\(center.items.map(\.title))"); snap("undo"); if let undo = center.items.last, undo.undo { center.act(undo) }; await wait(0.6)
        check("undo brings it back", LiveKind.list().contains(.timer) && names(.right) == [.timer] && !center.items.contains(where: \.undo), "\(names(.right))")
        // Putting one down where it was changes nothing.
        let was = Pref.string(Pref.liveKinds); await carry(.timer, row(.right).middles[0].at, "back"); check("put down where it was", Pref.string(Pref.liveKinds) == was && names(.right) == [.timer])
        await pull(.timer, NSPoint(x: screen.nookConnection!.minX - 70, y: screen.nookConnection!.midY), "mouse left"); check("moved by the mouse", LiveSide.of(.timer) == .left && names(.left).contains(.timer), "\(names(.left))")
        await pull(.timer, NSPoint(x: screen.nookConnection!.midX - 260, y: screen.nookConnection!.minY - 280), "mouse away"); check("pulled off by the mouse", !LiveKind.list().contains(.timer) && !notch.isOpen, "\(LiveKind.list()) open \(notch.isOpen)"); if let undo = center.items.last, undo.undo { center.act(undo) }; await wait(0.4)
        LiveCenter.perform(NookCommand(tool: "live", action: "side", args: ["left"])); await wait(0.2); check("one side for all again", LiveSide.own().isEmpty && LiveSide.of(.files) == .left)
        plan.toggleDone(mum.id); timer.stop(tea.id); notch.tray.items.clear(); await wait(1.2); check("all gone when done", !NSApp.windows.contains { $0.title.hasPrefix("Nook Live") && $0.isVisible })
        // Every way in leads to the notch.
        }
        await part()
    case "routes":
        func part() async {
        let speak = model.tool("speak") as! SpeakTool; notch.hide(animated: false); await wait(0.3)
        for id in Strip.all where Strip.isOn(id) && id != "mirror" {
            notch.reveal(id); await wait(0.45); check("\(id) opens in the notch", notch.isOpen && state.page == id, state.page); notch.hide(animated: false); await wait(0.1)
        }
        // A question, from being asked to feedback, without leaving the notch. It starts switched off, and asking for one switches it on.
        check("Speak is off until asked for", !Strip.isOn("speak"))
        let q = speak.question(); speak.ask(q, focus: true); await wait(0.9); check("answering is in the notch", state.page == "speak" && speak.card.session?.prompt.id == q.id && !NSApp.windows.contains { $0.isVisible && $0 is FloatingPanel && $0.title != "Nook Notch" }); fits("answering")
        speak.card.session?.answer = "People who read a lot just know more"; await wait(0.2); notch.hide(); await wait(0.9); notch.select("speak"); await wait(0.8); check("half an answer survives closing", speak.card.session?.answer.hasPrefix("People") == true); fits("answer kept")
        UserDefaults.standard.set(false, forKey: Pref.speakCoach); speak.card.submit(); await wait(0.6); check("saved without a coach", speak.state.history.first?.answer.hasPrefix("People") == true && speak.card.session?.phase == .feedback); fits("feedback"); speak.card.dismiss(); await wait(0.6); check("back to the questions", speak.card.session == nil); fits("speak")
        if let past = speak.state.history.first { speak.review(past); await wait(0.6); check("a past answer opens in the notch", speak.card.session?.record?.id == past.id && state.page == "speak"); speak.card.dismiss() }
        // One arriving by itself waits its hour and never takes over a page.
        notch.hide(animated: false); await wait(0.3); speak.ask(speak.question(), focus: false); await wait(0.8); check("a question arrives quietly", state.page == "ask" && !state.pinned); fits("ask"); speak.answerWaiting(); await wait(0.6); check("and is answered in place", state.page == "speak" && speak.waiting == nil); speak.card.dismiss()
        Strip.set("speak", false); notch.hide(animated: false); await wait(0.3); model.tool("speak")?.perform(NookCommand(tool: "speak", action: "open")); await wait(0.6); check("Speak opens by name when it was off", notch.isOpen && state.page == "speak", state.page)
        Strip.set("wisdom", false); notch.hide(animated: false); await wait(0.3); model.tool("wisdom")?.perform(NookCommand(tool: "wisdom", action: "open")); await wait(0.6); check("Quotes too", notch.isOpen && state.page == "wisdom", state.page); notch.hide(animated: false); await wait(0.3)
        // Alerts take turns and give the page back.
        notch.select("plan"); await wait(0.6); var did: [String] = []
        for n in ["first", "second"] { Alerts.card(.init(symbol: "timer", tint: .orange, title: n, subtitle: "5 min timer finished", actions: [.init(id: "snooze", title: "Snooze 5m"), .init(id: "restart", title: "Restart"), .init(id: "done", title: "Done", prominent: true)])) { did.append(n + $0) } }
        await wait(0.7); check("an alert comes down", state.page == "alert" && notch.ringing.items.count == 2); fits("alert"); key(36, "\r"); await wait(0.2); check("Return meant for something else is ignored", did.isEmpty); await wait(0.6); key(36, "\r"); await wait(0.5); notch.answer("snooze"); await wait(0.6)
        check("both answered, in turn", did == ["firstdone", "secondsnooze"], "\(did)"); check("and your page is back", state.page == "plan" && state.open, state.page)
        AirDrop.send([URL(fileURLWithPath: "/nowhere/a.pdf")]); await wait(0.6); check("a missing file is said", notch.ringing.items.first?.card.title == "One file couldn’t be found"); notch.hide(); await wait(0.9); check("closing clears it", notch.ringing.items.isEmpty)
        check("a site by name", QuickCommand.parse("whatsapp", tools: NotchController.lineNames, now: .now) == .tool("site:whatsapp") && QuickCommand.parse("mail", tools: NotchController.lineNames, now: .now) == .tool("inbox") && QuickCommand.parse("messages", tools: NotchController.lineNames, now: .now) == .tool("messages") && QuickCommand.parse("timer", tools: NotchController.lineNames, now: .now) == .tool("timer"))
        // Remind me about this: asks, takes a typed time, and gives the page back.
        notch.select("plan"); await wait(0.6); Remind.about(PlanAbout(title: "Essay", url: "https://example.com/e")); await wait(0.8); check("it asks when", state.page == "remind"); fits("remind"); check("ready to type a time", notch.typing)
        Remind.save(PlanAbout(title: "Essay", url: "https://example.com/e"), title: "Essay", at: .now + 3600); await wait(0.7); check("then back to your page", state.page == "plan" && plan.items.contains { $0.about?.title == "Essay" }, state.page)
        Remind.about(PlanAbout(title: "Never mind")); await wait(0.7); key(53, "\u{1b}"); await wait(0.7); check("Esc leaves it and adds nothing", state.page == "plan" && !plan.items.contains { $0.title == "Never mind" }, state.page)
        Remind.about(PlanAbout(title: "Soon"), when: "in 20m"); await wait(0.4); check("with a time it doesn't ask", state.page == "plan" && plan.items.contains { $0.title == "Soon" && $0.remindAt != nil })
        plan.show(.todo); await wait(0.7); fits("plan"); timer.inputMode = .study; notch.select("timer"); await wait(0.8); fits("study"); timer.inputMode = .once
        // Writing to someone, without sending anything.
        _ = Chats.shared.add("Sam Lee", .whatsapp, "+61400000001"); let sam = Chats.shared.people[0].id
        notch.select("home"); await wait(0.5); notch.beginLine("text sam lee on my way"); notch.commitLine(); await wait(0.9)
        check("typed words are in the message", state.page == "inbox" && Chats.shared.current == sam && Chats.shared.person(sam)?.draft == "on my way", state.page); fits("writing")
        key(0, "!"); await wait(0.3); check("the next key adds to it", Chats.shared.person(sam)?.draft == "on my way!", "\(Chats.shared.person(sam)?.draft ?? "") key \(Q.win.isKeyWindow) first \(String(describing: Q.win.firstResponder)) ")
        notch.hide(); await wait(0.6); notch.select("inbox"); await wait(0.7); check("it is still there after closing", Chats.shared.person(sam)?.draft.hasPrefix("on my way") == true)
        // Focusing selects everything, and then one key wipes a saved draft. Both when the box gets the keyboard at once and when it has to ask twice.
        for twice in [false, true, false, true] {
            notch.hide(); await wait(0.5); notch.select("inbox")
            if twice { let t = CACurrentMediaTime(); while CACurrentMediaTime() - t < 0.06 { await wait(0.002); Q.win.makeFirstResponder(nil) } }
            await wait(0.6); let box = Q.win.firstResponder as? NSTextView
            check("a saved draft isn't selected", box != nil && box!.selectedRange().length == 0 && box!.selectedRange().location == box!.string.utf16.count, "twice \(twice) \(String(describing: box?.selectedRange()))")
        }
        Chats.shared.hold("https://example.com", []); await wait(0.7); check("asks who it is for", Chats.shared.holding != nil && Chats.shared.current == nil); fits("holding"); Chats.shared.choose(sam); await wait(0.6); check("and goes in after what was there", Chats.shared.person(sam)?.draft.hasSuffix("\nhttps://example.com") == true && Chats.shared.holding == nil)
        UserDefaults.standard.set("mail", forKey: Pref.inboxTab); await wait(0.6); fits("mail")
        }
        await part()
    case "swipes":
        func part() async {
        // The pointer never moves; every swipe must turn exactly one page.
        for (n, spot) in [CGPoint(x: Q.win.frame.width / 2 + 30, y: 190), CGPoint(x: Q.win.frame.width / 2 - 170, y: 150), CGPoint(x: Q.win.frame.width / 2 + 330, y: 120)].enumerated() {
            notch.select("awake"); await wait(0.8); notch.select("home"); await wait(0.6)
            _ = aim(CGPoint(x: spot.x, y: 45)); let onto = n == 1 ? 1 : 0
            await swipe(-70, 2); await wait(0.5); check("first swipe \(n)", state.page == ids[1], state.page)
            _ = aim(spot); notch.select("timer"); await wait(0.6); _ = onto
            // From a page, on a spot with nothing of its own to swipe, then whatever comes.
            notch.select("awake"); await wait(0.6); _ = aim(CGPoint(x: spot.x, y: 60))
            let start = ids.firstIndex(of: "awake")!
            for k in 1...(ids.count - 1 - start) { if ids[start + k] == "mirror" { break }
                await swipe(-46, 3); await wait(0.42); check("swipe \(n).\(k)", state.page == ids[start + k], "\(state.page) want \(ids[start + k])")
                check("pointer still ours \(n).\(k) \(state.page)", lands(qaPointer)) }
            let here = ids.firstIndex(of: state.page)!
            for k in 1...here { await swipe(46, 3); await wait(0.42); check("swipe back \(n).\(k)", state.page == ids[here - k], "\(state.page) want \(ids[here - k])")
                check("pointer still ours back \(n).\(k) \(state.page)", lands(qaPointer)) }
            fits("swipes")
        }
        // Low spot: pages shorter than this slide out from under it.
        notch.select("stats"); await wait(0.9); let low = CGPoint(x: Q.win.frame.width / 2 + 200, y: state.size.height - 30); _ = aim(low)
        check("low spot starts ours", lands(qaPointer), "\(state.page) \(state.size) at \(low)"); await swipe(46, 2); await wait(0.6); check("to the one before", state.page == ids[ids.firstIndex(of: "stats")! - 1], state.page); check("held when the page shrinks", lands(qaPointer), "\(state.size) at \(low)")
        await wait(0.8); check("stays open while held", state.open); await swipe(46, 2); await wait(0.6); check("next swipe still counts", state.page == ids[ids.firstIndex(of: "stats")! - 2], state.page)
        // With two fingers up turned off, up and down never close it.
        let before = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        UserDefaults.standard.setVolatileDomain(before.merging([Pref.notchSwipeClose: false]) { $1 }, forName: UserDefaults.argumentDomain)
        notch.select("home"); await wait(0.6); _ = aim(CGPoint(x: Q.win.frame.width / 2 - 350, y: 120))
        for dy in [-120.0, 120, -40, 300] { await swipe(1, dy); await wait(0.3) }
        check("vertical swipes keep it open", state.open && state.page == "home")
        UserDefaults.standard.setVolatileDomain(before, forName: UserDefaults.argumentDomain)
        // Clipboard tile: rolling only looks, unless you chose to have it copy.
        if let f = QATiles.clip(in: Q.host) {
            let had = qaPasteboard.string(forType: .string); _ = aim(CGPoint(x: f.midX, y: f.midY)); await swipe(1, -80); await wait(1.2); check("rolling through clips copies nothing", qaPasteboard.string(forType: .string) == had)
            await swipe(1, 300); await wait(0.5); UserDefaults.standard.set(true, forKey: Pref.clipboardFlip); await wait(0.2)
            _ = aim(CGPoint(x: f.midX, y: f.midY)); await swipe(1, -80); { var v: [NSView] = []; QATiles.walk(Q.host) { if $0 is ScrollCatcher.Catcher { v.append($0) } }; print("catchers", v.map { ($0.convert($0.bounds, to: nil), $0.window != nil) }) }(); print("clip target under", type(of: Q.host.hitTest(NSPoint(x: f.midX, y: Q.win.frame.height - f.midY)) as Any), f); await wait(1.2)
            let got = qaPasteboard.string(forType: .string) ?? ""; check("scroll copies a clip", got != "Clip 7", got); print("copied by scrolling:", got)
            await swipe(-60, 2); await wait(0.5); check("sideways over clips turns the page", state.page == ids[1], state.page)
        } else { check("clip tile found", false) }
        // Book tile moves along its shelf and lands.
        notch.select("home"); await wait(0.5)
        if let f = QATiles.frame("book", in: Q.host, below: false) {
            _ = aim(CGPoint(x: f.midX, y: f.midY + 0)); let was = book.state.currentID
            await swipe(-260, 4, steps: 4); await wait(0.1); await swipe(-260, 4, steps: 3); await wait(0.9)
            let order = book.state.shelfIDs, from = order.firstIndex(of: book.state.currentID!)!
            await swipe(-f.width * 2.05, 4, steps: 30); await wait(0.8)
            check("a long swipe goes past two books", order.firstIndex(of: book.state.currentID!) == (from + 2) % order.count, "\(from) to \(order.firstIndex(of: book.state.currentID!) ?? -1) of \(order.count)")
            await swipe(-60, 4); await wait(0.6); check("fast book swipes", state.page == "home" && book.state.currentID != was && !book.dragging && book.drag == 0)
        } else { check("book tile found", false) }
        UserDefaults.standard.setVolatileDomain(dom.merging([Pref.notchSwipeClose: true]) { $1 }, forName: UserDefaults.argumentDomain)
        _ = aim(CGPoint(x: Q.win.frame.width / 2 - 350, y: 120)); await swipe(0, -90); await wait(0.6); if state.open { await swipe(0, 90); await wait(0.6) }
        check("swipe closes when switched on", !state.open)
        }
        await part()
    case "tandem": await checkTandem(model, notch)
    case "off": await checkOff(model, notch)
    case "flick": await checkFlick(model, notch, on: screen)
    case "hub":
        func part() async {
        // Two Nooks through the real ClipSync 2 hub, which only passes copies on here and never touches a clipboard.
        let tool = ProcessInfo.processInfo.environment["CLIPSYNC"]!, home = FileManager.default.currentDirectoryPath + "/hub", d = UserDefaults.standard
        func clipsync(_ args: String..., wait: Bool = true) -> (Process, String) {
            let p = Process(), out = Pipe(); p.executableURL = URL(filePath: tool); p.arguments = args; p.environment = ["CLIPSYNC_DIR": home, "HOME": NSHomeDirectory()]
            if wait { p.standardOutput = out }; p.standardError = FileHandle.nullDevice; try? p.run(); guard wait else { return (p, "") }
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self); p.waitUntilExit(); return (p, text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        func until(_ s: Double, _ yes: () -> Bool) async -> Bool { let t = CACurrentMediaTime(); while CACurrentMediaTime() - t < s { if yes() { return true }; await wait(0.03) }; return false }
        d.set(true, forKey: Pref.clipSyncKeep); d.set(true, forKey: Pref.clipboardShow)
        _ = clipsync("init", "Mini", "127.0.0.1:43999"); var hub = clipsync("run", "--relay", wait: false).0; await wait(0.5)
        let a = ClipSession(), b = ClipSession(); var got: [String] = [], pictures: [Data] = []; b.receive = { text, png in if let text { got.append(text) }; if let png { pictures.append(png) } }
        a.pairHub("127.0.0.1:43999", code: "0000 0000 0000 0000 0000"); check("a wrong code is refused", await until(20) { !a.active && !a.connected } && a.status.contains("new code"), a.status)
        let first = clipsync("invite").1; a.pairHub("127.0.0.1:43999", code: first); check("pairs with a code from the hub", await until(5) { a.connected }, a.status); check("knows its name", a.status == "Sharing through Mini", a.status)
        a.pairHub("127.0.0.1:43999", code: first); check("each code works once", await until(20) { !a.active }, a.status)
        let again = clipsync("invite").1; a.pairHub("127.0.0.1:43999", code: again); _ = await until(5) { a.connected }
        let second = clipsync("invite").1; b.pairHub("127.0.0.1:43999", code: second); check("a second computer joins", await until(5) { b.connected }, b.status); await wait(0.4) // the hub is still writing it down
        a.share(text: "from here to there ✓"); check("words arrive", await until(3) { got == ["from here to there ✓"] }, "\(got)")
        func png(_ w: Int, _ h: Int, noisy: Bool) -> Data {
            let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: w * 3, bitsPerPixel: 24)!
            if noisy { arc4random_buf(r.bitmapData!, w * h * 3) } else { memset(r.bitmapData!, 90, w * h * 3) }; return r.representation(using: .png, properties: [:])!
        }
        let big = png(1000, 1000, noisy: true); let t = CACurrentMediaTime(); a.share(png: big); check("a 3 MB picture arrives whole", await until(8) { pictures == [big] }); print(String(format: "3 MB in %.2f s", CACurrentMediaTime() - t))
        a.share(text: "  \n "); a.share(png: png(6000, 4100, noisy: false)); a.share(text: "still here"); check("blank copies and huge pictures don't end it", await until(3) { got.last == "still here" } && a.connected)
        await wait(38); a.share(text: "after a quiet while"); check("stays connected while quiet", await until(3) { got.last == "after a quiet while" }, b.status)
        hub.terminate(); check("notices the hub has gone", await until(4) { !b.connected }, b.status); hub = clipsync("run", "--relay", wait: false).0
        check("and comes back by itself", await until(14) { b.connected }, b.status)
        a.stop(); b.stop(); check("off is off", !b.active && !b.connected); b.connectHub(); check("no new code needed to come back", await until(4) { b.connected }, b.status)
        b.stop(); b.forget(); check("forgotten", ClipSession.hub == nil); hub.terminate()
        }
        await part()
    case "share": await checkShare(model, notch, on: screen)
    case "logic":
        func part() async {
        // Someone updating from the menu bar folder is shown the welcome once, and told it moved; nobody else is.
        do {
            let d = UserDefaults.standard; var bare = dom; bare[Pref.onboarded] = nil; d.setVolatileDomain(bare, forName: UserDefaults.argumentDomain)
            d.set(true, forKey: Pref.onboarded); d.removeObject(forKey: Pref.carried); Pref.register(); check("coming from the folder shows the welcome", !Pref.bool(Pref.onboarded) && Pref.bool(Pref.movedHere))
            Welcome.finish(); check("once seen, it's over", Pref.bool(Pref.onboarded) && !Pref.bool(Pref.movedHere)); Pref.register(); check("and stays over", Pref.bool(Pref.onboarded)); notch.hide(animated: false)
            d.setVolatileDomain(dom, forName: UserDefaults.argumentDomain)
        }
        // People and what you wrote to them. Nothing is sent or opened.
        let chats = Chats.shared
        check("a bad number is refused", chats.add("Sam", .whatsapp, "nope") != nil && chats.people.isEmpty)
        _ = chats.add("Sam", .whatsapp, "+61400000001"); _ = chats.add("Ana", .instagram, "@ana.b")
        let sam = chats.people[0].id, ana = chats.people[1].id
        chats.edit(sam) { $0.draft = "half a thou" }; chats.saveNow()
        check("a draft is on disk at once", Chats.saved().first?.draft == "half a thou")
        chats.edit(sam) { $0.files = ["/nowhere/gone.pdf"] }; chats.send(sam)
        check("a file that has gone stops it, and keeps the words", chats.problem?.contains("gone.pdf") == true && chats.person(sam)?.draft == "half a thou")
        chats.edit(sam) { $0.files = []; $0.handed = $0.draft; $0.draft = "" }; chats.putBack(sam)
        check("what went to another app can be put back", chats.person(sam)?.draft == "half a thou" && chats.person(sam)?.handed == nil)
        let stranger = chats.person(for: Conversation(id: "iMessage;-;+61400000009", name: "Them", members: ["+61400000009"], last: "hi", mine: false, at: .now, unread: 1))
        check("someone you only replied to isn't kept", !chats.favourites.contains { $0.id == stranger }); chats.current = nil; chats.tidy(); check("and goes when you leave", chats.person(stranger) == nil)
        chats.move(ana, to: 0); check("people can be reordered", chats.favourites.map(\.name) == ["Ana", "Sam"])
        check("the button says what happens", Chats.verb(chats.person(sam)!) == "Open in WhatsApp" && Chats.note(chats.person(sam)!) == "You press Send in WhatsApp." && !Chats.direct(chats.person(sam)!))
        var mum = Person(name: "Mum", service: .messages, handle: "+61400000002"); mum.draft = "hi"
        check("nothing is sent straight off unless you chose that", Chats.verb(mum) == "Review and send"); UserDefaults.standard.set(true, forKey: Pref.chatDirect); check("and it says so when you did", Chats.verb(mum) == "Send"); UserDefaults.standard.set(false, forKey: Pref.chatDirect)
        check("messages stay unread until asked for", !ChatHistory.shared.on && ChatHistory.shared.rows.isEmpty)
        Badges.shared.heard(.whatsapp, title: "(3) WhatsApp"); check("a site's count", Badges.shared.sites[.whatsapp]?.count == 3); Badges.shared.heard(.whatsapp, title: "WhatsApp"); check("goes when it is read", Badges.shared.sites[.whatsapp] == nil)
        // Remind me about this.
        let page = PlanAbout(title: "Article", url: "https://example.com/a", bundle: "com.example.browser", app: "Browser")
        Remind.save(page, title: "Read it", at: nil, whenApp: "com.example.browser")
        check("it becomes a to-do that knows what it is about", plan.items.contains { $0.title == "Read it" && $0.about == page && $0.whenApp == "com.example.browser" && $0.remindAt == nil })
        plan.back(in: "com.example.other", now: .now + 120); check("another app doesn't bring it up", plan.items.contains { $0.whenApp != nil })
        plan.back(in: "com.example.browser", now: .now + 120); check("its own app does, once", !plan.items.contains { $0.whenApp != nil } && plan.items.first { $0.title == "Read it" }?.remindAt != nil)
        notch.hide(); notch.ringing.items = []
        // Studying.
        timer.study("chemistry 25/5x2")
        check("a study session starts", timer.timers.contains { $0.name == "chemistry" && $0.study?.rounds == 2 } && timer.focusing)
        (model.tool("wisdom") as? WisdomTool)?.perform(NookCommand(tool: "wisdom", action: "fire")); check("quotes wait while you focus", !notch.isOpen)
        if let t = timer.timers.first(where: { $0.study != nil }) { timer.skipStudy(t.id); check("on to the break early", timer.timers.first { $0.id == t.id }?.study?.resting == true && !timer.focusing); timer.study("maths"); check("one session at a time", timer.timers.filter { $0.study != nil }.map(\.name) == ["maths"]); timer.timers.filter { $0.study != nil }.forEach { timer.stop($0.id) } }
        // Words in pictures, and several copies as one.
        let art = NSImage(size: NSSize(width: 520, height: 120), flipped: false) { r in NSColor.white.setFill(); r.fill(); ("Invoice number 4471" as NSString).draw(at: NSPoint(x: 24, y: 40), withAttributes: [.font: NSFont.systemFont(ofSize: 40), .foregroundColor: NSColor.black]); return true }
        qaPasteboard.clearContents(); qaPasteboard.writeObjects([art]); clips.check(); await wait(0.6)
        check("a picture isn't read until you look", clips.history.clips.first?.image != nil && clips.history.clips.first?.words == nil)
        clips.panelVisible(true); for _ in 0..<170 where clips.history.clips.first?.words == nil { await wait(0.5) } // the first read by a new app takes macOS most of a minute; clips.panelVisible(false)
        check("then it is found by its words", clips.history.matching("4471").count == 1, clips.history.clips.first?.words ?? "nil")
        clips.put(text: "one\ntwo"); check("changed words are copied and kept", qaPasteboard.string(forType: .string) == "one\ntwo" && clips.history.clips.first?.text == "one\ntwo")
        // Right-click.
        for id in Strip.all + ["home"] { check("a menu for \(id)", !ToolMenus.strip(id).items.isEmpty && ToolMenus.strip(id).items.last?.isSeparatorItem == false) }
        let had = HomeBoard.tiles.count; ToolMenus.removeFromHome("book"); check("a tile leaves Home", HomeBoard.tiles.count == had - 1 && !HomeBoard.tiles.contains { $0.id == "book" })
        let board = NSPasteboard.withUniqueName(); board.clearContents(); board.setString("Buy milk tomorrow 4pm", forType: .string); var said: NSString = ""
        Services.shared.plan(board, userData: "", error: &said); check("words from any app go to Plan", plan.items.contains { $0.title == "Buy milk" && $0.remindAt != nil }); notch.hide()
        board.releaseGlobally()
        for brand in [Brand.discord, .x, .whatsapp, .gmail] { check("\(brand) has its mark", brand.image.isTemplate && brand.image.size.width > 0 && !brand.image.representations.isEmpty) }
        }
        await part()
    case "paint":
        func part() async {
        // Drawn to files without opening anything: Home with every tile at every ready-made size, and the settings window.
        let out = ProcessInfo.processInfo.environment["OUT"] ?? "."
        func paint<V: View>(_ name: String, _ size: CGSize, _ view: V) async {
            if let only = ProcessInfo.processInfo.environment["PAGES"]?.split(separator: " "), !only.contains(where: { name.hasPrefix($0) }) { return }
            let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -9000, y: -9000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            let h = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Color(white: 0.13)).foregroundStyle(.white, .white.opacity(0.78), .white.opacity(0.6)).environment(\.colorScheme, .dark)); w.isReleasedWhenClosed = false
            h.sizingOptions = []; w.contentView = h; await wait(name.hasPrefix("pages-look") ? 2 : 0.9)
            if let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds) { h.cacheDisplay(in: h.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/\(name).png")) }
            w.contentView = nil; w.close()
        }
        let want = ProcessInfo.processInfo.environment["PAGES"]?.split(separator: " ").map(String.init)
        func wanted(_ name: String) -> Bool { want?.contains { name.hasPrefix($0) || $0.hasPrefix(name) } ?? true }
        if wanted("goo") {
            // The pulled timer: near, far, to the side, and coming apart.
            let cam = CGRect(x: 230, y: 0, width: 190, height: 32)
            for (n, (x, y, gap, kick, out)) in [(325, 70, 0, 0, 1), (340, 170, 0, 0, 1), (190, 200, 0, 0, 1), (330, 268, 0, 0, 1), (330, 270, 0.12, 0.8, 1), (330, 272, 0.4, 0.3, 1), (330, 274, 0.75, -0.3, 1), (330, 276, 1, 0, 1), (120, 250, 0.3, 0.2, 1), (560, 120, 0, 0, 1), (330, 276, 1, 0, 0.3)].enumerated() as EnumeratedSequence<[(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)]> {
                await paint("goo-\(n)", CGSize(width: 650, height: 320), Goo(out: out, gap: gap, kick: kick, at: CGPoint(x: x, y: y), home: 325, camera: cam) { Text("25m").font(.system(size: 23, weight: .semibold, design: .rounded)).foregroundStyle(.orange) }.background(Color(white: 0.6)))
            }
        }
        if wanted("island") {
            // The same out of each island: the dip, the pill, the dot, one with a timer in it, and the bare edge of the screen.
            let kinds: [(String, CGRect, Mouth)] = [("dip", CGRect(x: 237, y: 0, width: 176, height: 8), Mouth(frame: .zero, kind: .hanging, sag: 6)), ("pill", CGRect(x: 262, y: 6, width: 126, height: 32), Mouth(frame: .zero, kind: .capsule)),
                                                    ("dot", CGRect(x: 316, y: 12, width: 18, height: 18), Mouth(frame: .zero, kind: .capsule)), ("busy", CGRect(x: 265, y: 0, width: 120, height: 32), Mouth(frame: .zero, kind: .hanging, busy: true)), ("edge", CGRect(x: 245, y: 0, width: 160, height: 0), Mouth(frame: .zero, kind: .hanging))]
            for (name, at, mouth) in kinds {
                for (n, (x, y, gap, out)) in [(325, 60, 0, 1), (400, 150, 0, 1), (330, 270, 0.4, 1), (325, 60, 0, 0.25)].enumerated() as EnumeratedSequence<[(Double, Double, Double, Double)]> {
                    await paint("island-\(name)-\(n)", CGSize(width: 650, height: 320), Goo(out: out, gap: gap, kick: 0, at: CGPoint(x: x, y: y), home: 325, camera: at, mouth: mouth) { Text("25m").font(.system(size: 23, weight: .semibold, design: .rounded)).foregroundStyle(.orange) }.background(Color(white: 0.6)))
                }
            }
            // Off the dial: the timer's own colour, over the notch it is in.
            for (n, (x, y, gap, out, fill)) in [(325, 90, 0, 1, Color.orange), (400, 190, 0, 1, .orange), (330, 290, 0.4, 1, .orange), (330, 75, 0, 1, Color(white: 0.36)), (325, 60, 0, 0.3, .orange)].enumerated() as EnumeratedSequence<[(Double, Double, Double, Double, Color)]> {
                await paint("island-dial-\(n)", CGSize(width: 650, height: 340), Goo(out: out, gap: gap, kick: 0, at: CGPoint(x: x, y: y), home: 325, camera: CGRect(x: 314, y: 39, width: 22, height: 22), mouth: Mouth(frame: .zero, kind: .capsule), fill: fill) {
                    Text("25m").font(.system(size: 23, weight: .semibold, design: .rounded)).foregroundStyle(.black) }.background(alignment: .top) { Color.black.frame(height: 130) }.background(Color(white: 0.6)))
            }
        }
        if wanted("stack") {
            for height in [5, 6] {
                let tiles = HomeGrid.tiles("timer:0.7.\(height),book:\(height).7.3")
                await paint("stack-\(height)", CGSize(width: 250, height: 310), HomeBoard(tiles: tiles, rows: height + 3, room: 250).environment(\.previewing, true))
            }
        }
        timer.add(seconds: 1500, name: "Tea")
        for sizing in TileSizing.allCases where wanted("tiles") {
            let tiles = HomeTile.allCases.reduce([HomeGrid.Tile]()) { all, tile in let s = sizing.size(of: tile); return HomeGrid.add(HomeGrid.Tile(tile.rawValue, wide: s.wide, tall: s.tall), to: all, rows: 6) }
            let size = HomeBoard.size(tiles, rows: 6); await paint("tiles-\(sizing)", CGSize(width: size.width + 30, height: size.height + 30), HomeBoard(tiles: tiles, rows: 6, room: 4000))
        }
        for section in SettingsPlace.nook.map(\.id) + SettingsPlace.connected.map(\.id) + SettingsPlace.more.map(\.id) + ToolCard.all where section != "mirror" && wanted("window-" + section) {
            let m = SettingsModel(); m.go(section); let tall = ["timer", "book", "float", "awake", "menubar"].contains(section) ? 1500.0 : 1000; await paint("window-" + section, CGSize(width: SettingsView.size.width, height: tall), SettingsView(model: m))
        }
        if wanted("window-search") { let m = SettingsModel(); m.query = "cal"; await paint("window-search", SettingsView.size, SettingsView(model: m)) }
        if wanted("speak") {
            let speak = model.tool("speak") as! SpeakTool, q = Speak.prompts[1]
            func page(_ name: String, _ tall: Double) async { await paint("speak-" + name, CGSize(width: 620, height: tall), SpeakPage(tool: speak)) }
            await page("idle", 220); let s = SpeakSession(prompt: q, phase: .asking); speak.card.begin(s, tool: speak); await page("asking", 330); s.answer = "People who read a lot just know more and the rest kind of stay the same"; await page("typed", 330)
            s.questions = [("Which is closest to what you mean?", ["Readers keep growing long after everyone else has stopped.", "What you read today is who you become."]), ("b", ["c"])]; s.meant = ["", ""]; s.phase = .clarify; await page("clarify", 340)
            s.phase = .thinking; await page("thinking", 260); s.polished = "Readers keep growing. Everyone else stays where they stopped."; s.phrases = [SpeakPhrase(term: "Keep growing", why: "Short, and it moves.")]; s.tip = "Say the point first, then the reason."; s.phase = .feedback; await page("feedback", 470); speak.card.dismiss()
        }
        if wanted("alert") {
            let card = Alerts.Card(symbol: "timer", tint: .orange, title: "Tea", subtitle: "5 min timer finished", actions: [.init(id: "snooze", title: "Snooze 5m"), .init(id: "restart", title: "Restart"), .init(id: "done", title: "Done", prominent: true)])
            notch.ringing.items = [.init(card: card, act: { _ in }), .init(card: card, act: { _ in })]; await paint("alert", CGSize(width: 600, height: 100), AlertPage()); notch.ringing.items = []
        }
        if wanted("pages") {
            for id in ["inbox", "tray", "clipboard", "wisdom", "awake", "media"] { if id == "tray" { await paint("pages-tray", CGSize(width: 640, height: 240), TrayPage(tray: notch.tray)) } else if let t = model.tool(id) { await paint("pages-" + id, CGSize(width: 680, height: 380), t.notchPage()) } }
            for id in ["home", "sky"] + Strip.all { state.about = id; await paint("pages-options-\(id)", CGSize(width: 540, height: 470), QuickOptions(state: state)) }
            for (n, text) in ["", "whatsapp", "25m tea", "20% of 85", "cal", "set", "call mum tomorrow 4pm"].enumerated() { state.query = text; await paint("pages-all-\(n)", CGSize(width: 680, height: 380), AllToolsPage(state: state)) }
            state.query = ""
        }
        if wanted("plan") {
            // An opened note: plain, being remembered, and a to-do, so the card can be judged for clutter.
            plan.show(.note)
            if let a = plan.add("Glib: fluent but shallow", kind: .note, parse: false), let b = plan.add("Foible", kind: .note, parse: false) {
                plan.update(b.id) { $0.body = "A small weakness in a person's character" }
                plan.expanded = a.id; await paint("plan-note", CGSize(width: 680, height: 330), PlanPage(tool: plan))
                plan.setRemembering(a.id, true); await paint("plan-remembering", CGSize(width: 680, height: 360), PlanPage(tool: plan))
                plan.delete(a.id); plan.delete(b.id)
            }
            plan.show(.todo)
            if let t = plan.add("Call mum tomorrow 4pm", kind: .todo) { plan.expanded = t.id; await paint("plan-todo", CGSize(width: 680, height: 330), PlanPage(tool: plan)); plan.delete(t.id) }
            plan.expanded = nil
        }
        if wanted("welcome") {
            UserDefaults.standard.set(true, forKey: Pref.movedHere); state.step = 0; await paint("welcome-moved", CGSize(width: 680, height: 420), WelcomePage(state: state)); UserDefaults.standard.removeObject(forKey: Pref.movedHere)
            for step in 0..<WelcomePage.steps { state.step = step; await paint("welcome-\(step)", CGSize(width: 680, height: 420), WelcomePage(state: state)) }
            await paint("welcome-allow", CGSize(width: 520, height: 170), AllowPage())
            await paint("welcome-arrange", CGSize(width: 680, height: 400), ArrangeHome(state: state))
            for tip in Tip.allCases { Tips.shared.preview(tip); await paint("tip-\(tip.rawValue)", CGSize(width: 480, height: 170), TipPage()) }
        }
        if wanted("sky") {
            WeatherStore.shared.choose(WeatherPlace(name: "Sydney", region: "Australia", latitude: -33.87, longitude: 151.21)); for _ in 0..<60 where WeatherStore.shared.report == nil { await wait(0.1) }
            func sky(_ name: String, _ by: Int) async {
                let w = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: 680, height: 360), styleMask: [.borderless], backing: .buffered, defer: false), h = NSHostingView(rootView: SkyPage().frame(width: 680, height: 360).background(Color(white: 0.06)).foregroundStyle(.white).environment(\.colorScheme, .dark))
                h.sizingOptions = []; w.contentView = h; await wait(0.8); if by > 0 { notch.keys["sky"]?.move(by); await wait(1) }
                if let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds) { h.cacheDisplay(in: h.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/\(name).png")) }
                w.isReleasedWhenClosed = false; w.contentView = nil; w.close()
            }
            await sky("sky-now", 0); await sky("sky-tomorrow", 1); await sky("sky-later", 4)
        }
        if wanted("timers") {
            func home(_ name: String) async { let tiles = HomeGrid.tiles("sky:0.4.6,timer:4.10.6,next:14.7.6"); let size = HomeBoard.size(tiles, rows: 6); await paint(name, CGSize(width: size.width + 30, height: size.height + 30), HomeBoard(tiles: tiles, rows: 6, room: 4000)) }
            await home("timers-1"); timer.add(seconds: 5400, name: "Roast"); await home("timers-2"); timer.add(seconds: 300); timer.add(seconds: 720, name: "Laundry"); await home("timers-4")
        }
        if wanted("new") {
            let chats = Chats.shared
            _ = chats.add("Mum", .messages, "+61400000001"); _ = chats.add("Sam Lee", .whatsapp, "+61400000002"); _ = chats.add("Ana", .instagram, "ana.b"); _ = chats.add("Mr Okafor", .teams, "okafor@school.edu"); _ = chats.add("Study group", .link, "https://discord.com/channels/1/2"); _ = chats.add("Dad", .telegram, "dad_x"); _ = chats.add("Work", .email, "boss@work.com")
            UserDefaults.standard.set("chats", forKey: Pref.inboxTab)
            let box = CGSize(width: 690, height: 360)
            await paint("new-chats", box, InboxPage())
            let id = chats.people[1].id
            chats.edit(id) { $0.draft = "Running ten minutes late, sorry! Start without me and I’ll bring the drinks." }
            chats.current = id; await paint("new-write", box, InboxPage())
            chats.edit(chats.people[0].id) { $0.draft = "Here’s the form"; $0.files = ["/System/Library/CoreServices/Finder.app", "/etc/hosts"] }
            chats.current = chats.people[0].id; await paint("new-write-files", box, InboxPage())
            chats.current = nil; chats.take("https://example.com/a-very-long-article-about-nothing-in-particular-at-all", []); await paint("new-holding", box, InboxPage()); chats.letGo()
            UserDefaults.standard.set("mail", forKey: Pref.inboxTab); await paint("new-mail", box, InboxPage())
            Remind.shared.take(PlanAbout(title: "The history of tea, part two", url: "https://example.com", bundle: "com.apple.Safari", app: "Safari")); await paint("new-remind", CGSize(width: 620, height: 190), RemindPage())
            if let plan = model.tool("plan") as? PlanTool, let timers = model.tool("timer") as? TimerTool {
                plan.add("Call the dentist", kind: .todo, parse: false).map { plan.remind($0.id, at: .now + 3600) }
                plan.add("Finish the chemistry report", kind: .todo, parse: false).map { i in plan.update(i.id) { $0.about = PlanAbout(title: "Report", url: "file:///etc/hosts") }; plan.remind(i.id, at: .now - 7200) }
                await paint("new-plan", CGSize(width: 700, height: 440), plan.notchPage())
                timers.inputMode = .study; await paint("new-study", CGSize(width: 670, height: 230), timers.notchPage())
                timers.study(subject: "Chemistry", plan: StudyPlan(focus: 1500, rest: 300, rounds: 4)); await paint("new-studying", CGSize(width: 670, height: 320), timers.notchPage())
            }
            await paint("new-tandem", CGSize(width: 560, height: 340), TandemPage())
        }
        if wanted("sharing") {
            UserDefaults.standard.set(true, forKey: Pref.clipSyncKeep)
            TandemDevice.remembered = [TandemDevice(id: "a", name: "Desk", os: "linux"), TandemDevice(id: "b", name: "Pixel", os: "android")]
            for (name, view) in [("sharing-clip", AnyView(Form { Section { SyncControls(way: .hub) } }.formStyle(.grouped))), ("sharing-tandem", model.tool("minicast")!.settings()), ("sharing-page", AnyView(TandemPage()))] { await paint(name, CGSize(width: name == "sharing-page" ? 620 : 560, height: name == "sharing-tandem" ? 760 : 420), view) }
        }
        if wanted("arrange") { await paint("arrange", CGSize(width: 680, height: 390), ArrangeHome(state: state)) }
        }
        await part()
    case "web":
        func part() async {
        // What real sites cost while you look, after you put them away, and once they are let go. Needs the internet. Nothing is signed in.
        let float = model.tool("float") as! FloatTool, me = getpid(), sites: [FeedSite] = ProcessInfo.processInfo.environment["PAGES"]?.split(separator: " ").compactMap { FeedSite(rawValue: String($0)) } ?? [.youtube, .instagram]
        let long = Double(ProcessInfo.processInfo.environment["MINUTES"] ?? "1")!
        // macOS credits a copy started from a shell to the terminal, so look for WebKit's processes that are new since we began and credited to the same app.
        let boss = Procs.responsible(me), before = Set(Procs.all())
        func pages() -> [pid_t] { Procs.all().filter { !before.contains($0) && Procs.responsible($0) == boss && Procs.path($0).contains("/com.apple.WebKit.") } }
        func say(_ name: String, _ seconds: Double) async {
            // Read every 15 seconds: pages that have gone by the end still count for what they used.
            var last: [pid_t: UInt64] = [:], mine = 0.0, theirs = 0.0, most = 0.0, count = 0, gone: Double?
            func look(_ at: Double) {
                let ids = pages(); var now: [pid_t: UInt64] = [:], memory = 0.0
                for id in ids + [me] { guard let u = Procs.usage(id) else { continue }; now[id] = u.cpu; if id != me { memory += Double(u.memory) / 1_048_576 } }
                if at > 0 { for (id, cpu) in now { let d = Double(cpu - min(cpu, last[id] ?? 0)) / 1e9; if id == me { mine += d } else { theirs += d } } }
                if count > 0, ids.count < count, gone == nil { gone = at }
                (last, most, count) = (now, max(most, memory), max(count, ids.count))
            }
            let t = CACurrentMediaTime(); look(0)
            while CACurrentMediaTime() - t < seconds { await wait(min(15, seconds - (CACurrentMediaTime() - t))); look(CACurrentMediaTime() - t) }
            let took = CACurrentMediaTime() - t
            print(String(format: "%-34@ Nook %5.1f%% %4.0f MB   %d web processes %5.2f%%, most %4.0f MB, %d left", name as NSString, mine / took * 100, Double(Procs.usage(me)?.memory ?? 0) / 1_048_576, count, theirs / took * 100, most, pages().count) + (gone.map { String(format: ", first left after %.0f s", $0) } ?? "")); fflush(stdout)
        }
        await say("nothing open", 5)
        for site in sites { float.showFeed(site) }; await wait(14); await say("open, just looking", 12)
        for w in float.state.windows { float.setHidden(w.id, true) }; await wait(3); await say("put away, first moments", 12)
        if long > 1 { await say("put away, the next \(Int(long) - 1) minutes", (long - 1) * 60) }
        for w in float.state.windows { float.controller(w.id)?.release() }; await wait(12); await say("let go", 12)
        }
        await part()
    case "memory":
        func part() async {
        // How much each page keeps, just opened and once it has settled, and what is left after closing.
        func mb() -> Double { Double(Procs.usage(getpid())?.memory ?? 0) / 1_048_576 }
        func parts(_ name: String) {
            guard ProcessInfo.processInfo.environment["PARTS_OF"]?.split(separator: " ").contains(where: { $0 == name }) == true else { return }
            let heap = ProcessInfo.processInfo.environment["HEAP"] != nil
            let p = Process(), out = Pipe(); p.executableURL = URL(filePath: heap ? "/usr/bin/heap" : "/usr/bin/footprint"); p.arguments = (heap ? ["-s", "--sortBySize"] : []) + ["\(getpid())"]; p.standardOutput = out; p.standardError = FileHandle.nullDevice; try? p.run()
            print(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").filter { !heap || $0.hasSuffix("Core") || $0.contains("   ") }.prefix(heap ? 70 : 26).map { $0.prefix(150) }.joined(separator: "\n"))
        }
        notch.hide(); await wait(4); print(String(format: "closed: %.0f MB", mb()))
        for id in ProcessInfo.processInfo.environment["PAGES"]?.split(separator: " ").map(String.init) ?? ["home", "timer", "plan", "clipboard", "inbox", "timer"] {
            if id == "unread" { (model.tool("book") as! BookTool).toggleFromKeyboard() } else if id == "reader" { notch.hide(); if let b = (model.tool("book") as! BookTool).state.records.first { (model.tool("book") as! BookTool).read(b.id) } } else if id.hasPrefix("wait:") { print("WAITING", getpid()); fflush(stdout); await wait(Double(id.dropFirst(5)) ?? 10) } else if id.hasPrefix("type:") { notch.show(on: screen, takeFocus: true); await wait(0.4); for (i, _) in id.dropFirst(5).enumerated() { notch.beginLine(String(id.dropFirst(5).prefix(i + 1))); await wait(0.15) } } else if id.hasPrefix("window:") { notch.hide(); model.settings.show(String(id.dropFirst(7))) } else { model.settings.close(); notch.show(on: screen, takeFocus: true); notch.select(id) }; await wait(0.7); let first = mb(); await wait(3.3); let then = mb(); await wait(6); print(String(format: "%@: %.0f, %.0f after 4 s, %.0f after 10 s", id, first, then, mb())); parts(id); fflush(stdout)
        }
        notch.hide(); await wait(11); print(String(format: "closed: %.0f MB", mb())); await wait(6); print(String(format: "let go: %.0f MB", mb())); fflush(stdout); parts("closed"); await wait(Double(ProcessInfo.processInfo.environment["HOLD"] ?? "0")!)
        }
        await part()
    case "film":
        func part() async {
        // The whole welcome as a video, from the notch's own window and nothing else on the screen.
        guard let out = ProcessInfo.processInfo.environment["OUT"], let film = QAFilm({ NSApp.windows.first { $0.title == "Nook Notch" && $0.isVisible } }, cut: screen.nookCutout?.size ?? .init(width: 180, height: 32), to: URL(fileURLWithPath: out + "/welcome.mp4")) else { check("film", false); return }
        guard await film.follow(Q.win) else { check("film", false, "no stream"); return }; notch.hide(); await wait(1.2); UserDefaults.standard.set(false, forKey: Pref.onboarded); film.start(); await wait(0.5)
        Welcome.start(); await wait(9)
        func next(_ stay: Double) async { _ = await press("Next"); await wait(stay) }
        func press(_ label: String) async -> Bool { guard let b = QAProbe.live.values.first(where: { $0.label == label && $0.enabled && $0.frame.width > 0 }) else { print("no button", label); return false }; await click(CGPoint(x: b.frame.midX, y: b.frame.midY)); return true }
        await next(15.5); await next(7.5); await next(9.5); await next(3.2)
        await next(1.2); UserDefaults.standard.set(HomeChoices.all[2].tiles, forKey: Pref.notchGrid); await wait(1.2); UserDefaults.standard.set(HomeChoices.all[0].tiles, forKey: Pref.notchGrid); await wait(1.2)
        await next(1.4); notch.resize(to: 1.12, live: false); await wait(1.4); notch.resize(to: 1, live: false); await wait(1.4)
        await next(3.4); await next(3); await next(3.6)
        _ = await press("Start using Nook"); await wait(2.4); notch.hide(); await wait(1); await film.end(); check("the film is there", FileManager.default.fileExists(atPath: out + "/welcome.mp4"), film.said)
        }
        await part()
    case "cost":
        func part() async {
        // What it costs to leave each page open and do nothing, and to move about in it.
        func used() -> Double { var r = rusage(); getrusage(RUSAGE_SELF, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6 }
        func percent(_ s: Double, _ body: () async -> Void) async -> Double { let a = used(), t = CACurrentMediaTime(); await body(); return (used() - a) / max(s, CACurrentMediaTime() - t) * 100 }
        let only = ProcessInfo.processInfo.environment["PAGES"]?.split(separator: " ").map(String.init)
        // The sky drifts for a moment and the dots drip out, then they must be still.
        // A sky that has drifted, fitted again at another size, still starts at its left edge.
        do {
            let w = NSWindow(contentRect: NSRect(x: -2000, y: -2000, width: 330, height: 490), styleMask: .borderless, backing: .buffered, defer: false)
            let sky = SkyPaintView(frame: NSRect(x: 0, y: 0, width: 330, height: 490)); w.contentView = sky; w.orderBack(nil)
            sky.update(SkyScene(cloud: 0.8, rain: 0.6), moves: true)
            for _ in 0..<300 where SkyPaintView.painting > 0 || true { await wait(0.1); if SkyPaintView.painting == 0 { break } }
            await wait(1.2); sky.setFrameSize(NSSize(width: 300, height: 470)); sky.layoutSubtreeIfNeeded()
            let edges = sky.edgesAfterRefit()
            check("the sky's clouds and rain start at its left edge after fitting again", edges.count == 2 && edges.allSatisfy { abs($0) < 0.5 }, "\(edges)")
            w.orderOut(nil)
        }
        // READERS=1: what each of Stats' readers costs, in release.
        if ProcessInfo.processInfo.environment["READERS"] != nil {
            func time(_ name: String, _ body: () -> Void) { _ = body; body(); let a = used(); for _ in 0..<10 { body() }; print(String(format: "reader %@: %.2f ms", name, (used() - a) * 100)) }
            time("cpu") { _ = CPUReader.ticks() }; time("memory") { _ = MemoryReader.read() }; time("gpu") { _ = GPUReader.read() }; time("battery") { _ = BatteryReader.read() }
            time("disk") { _ = DiskReader.counters() }; time("net") { _ = NetworkReader.counters() }; time("temps") { _ = SensorReader.temperatures() }; time("fans") { _ = SMC.fans() }
            let pw = PowerReader(); time("power") { _ = pw.read() }; time("volumes") { _ = DiskReader.volumes() }; time("netinfo") { _ = NetworkReader.info() }; time("procs") { _ = ProcessReader.totals() }
        }
        let moves: Set = ["home", "sky", "settings"]
        for id in (only ?? (ids + ["sky"])).filter({ !["mirror", "settings", "moving"].contains($0) }) { notch.select(id); await wait(moves.contains(id) ? 5.5 : 1.6); for _ in 0..<300 where SkyPaintView.painting > 0 { await wait(0.1) }
            let p = await percent(2) { await wait(2) }, still = await percent(3) { await wait(3) }
            print(String(format: "open %@: %.1f%% settling, then %.1f%%", id, p, still))
            check("\(id) rests", p < (id == "stats" ? 5 : 2.5), "\(p)")
            check("\(id) costs under 1% once still", still < (id == "stats" ? 1.5 : 1), "\(still)") }  // Stats reads everything again every 2 s while you look
        for part in ["home", "timer", "media"] where only?.contains("settings") ?? true { notch.options(part); await wait(moves.contains("settings") ? 5.5 : 1.8); let p = await percent(2) { await wait(2) }; print(String(format: "open settings %@: %.1f%%", part, p)); check("settings \(part) rests", p < 2.5, "\(p)") }
        if only?.contains("moving") ?? true {
            notch.select("home"); await wait(1.5)
            qaLayouts = [:]
            print(String(format: "swiping pages: %.0f%%", await percent(3) { for _ in 0..<3 { _ = aim(CGPoint(x: Q.win.frame.width / 2, y: 14)); await swipe(-60, 2); await wait(0.45); await swipe(60, 2); await wait(0.45) } }))
            func layouts() { print("   laid out:", qaLayouts.sorted { $0.value.1 > $1.value.1 }.map { String(format: "%@ %d× %.0f ms", $0.key, $0.value.0, $0.value.1 * 1000) }.joined(separator: ", ")); qaLayouts = [:] }; layouts()
            print(String(format: "turning the dial: %.0f%%", await percent(2) { if let f = QATiles.dial(in: Q.host.qaShown!) { _ = aim(CGPoint(x: f.midX, y: f.midY)); await swipe(-500, 2, steps: 120) } }))
            layouts()
            print(String(format: "opening and closing: %.0f%%", await percent(6) { for _ in 0..<4 { notch.hide(); await wait(0.8); notch.show(on: screen); await wait(0.7) } }))
            layouts()
            notch.hide(); await wait(3); print(String(format: "closed: %.2f%%", await percent(3) { await wait(3) }))
        }
        }
        await part()
    case "long":
        func part() async {
        // Somebody with a lot in Nook: how long it is held up, and that nothing is out of reach.
        let pulse = Pulse(), many = Int(ProcessInfo.processInfo.environment["MANY"] ?? "") ?? 500
        func mb() -> Double { Double(Procs.usage(getpid())?.memory ?? 0) / 1_048_576 }
        func held(_ what: String, _ after: Double = 0.7, _ body: () async -> Void) async -> Double { pulse.start(); await body(); await wait(after); let ms = pulse.ms(); print(String(format: "%@: held up for %.0f ms, %.0f MB", what, ms, mb())); fflush(stdout); return ms }
        func press(_ code: UInt16) async -> Double { pulse.start(); key(code); await wait(0.06); return pulse.ms() }
        func middle(_ v: [Double]) -> Double { v.sorted()[v.count / 2] }
        notch.select("home"); await wait(1)
        for i in 0..<many { plan.add("To-do number \(i)", kind: .todo, parse: false) }
        await wait(1.5)
        _ = await held("Plan opens with \(many)", 1.2) { notch.select("plan") }; fits("long plan")
        func scroller(_ v: NSView) -> NSScrollView? { (v as? NSScrollView).flatMap { $0.documentView.map { $0.frame.height > 400 } == true ? $0 : nil } ?? v.subviews.lazy.compactMap(scroller).first }
        guard let list = scroller(Q.host) else { check("the list scrolls", false); return }
        var steps: [Double] = []; for _ in 0..<40 { steps.append(await press(125)) }; print(String(format: "arrow down: %.0f ms in the middle, %.0f at worst", middle(steps), steps.max()!))
        check("the arrows bring the list along", list.contentView.bounds.minY > 600, "\(list.contentView.bounds)")
        var typed: [Double] = []; for c in "water the plants" { pulse.start(); key(0, String(c)); await wait(0.06); typed.append(pulse.ms()) }; print(String(format: "a letter in Plan: %.0f ms in the middle, %.0f at worst", middle(typed), typed.max()!))
        await wait(0.4); UserDefaults.standard.set("", forKey: Pref.planDraft)
        var ticks: [Double] = []; for i in 0..<5 { let id = plan.todos[3 + i].id; ticks.append(await held("tick", 0.9) { plan.toggleDone(id) }) }; print(String(format: "a tick: %.0f ms in the middle", middle(ticks)))
        // Type anything.
        notch.select("home"); await wait(0.8); for line in ["safari", "calendar", "call mum tomorrow 4pm"] {
            notch.select("all"); await wait(0.8); var each: [Double] = []; for c in line { pulse.start(); key(0, String(c)); await wait(0.09); each.append(pulse.ms()) }
            check("every letter of \(line) arrives", state.query == line, state.query); print(String(format: "typing “%@”: %.0f ms a letter in the middle, %.0f at worst", line, middle(each), each.max()!)); state.query = ""; await wait(0.4) }
        // Long things copied.
        let prose = "The quick brown fox jumps over a lazy dog, and then it rests — because it’s tired.\n"
        for i in 0..<150 { qaPasteboard.clearContents(); qaPasteboard.setString("\(i) " + String(repeating: prose, count: i % 15 == 0 ? 11_000 : 40), forType: .string); clips.check() }
        await wait(1.5); _ = await held("Clipboard opens with 150, ten of them long", 1) { notch.select("clipboard") }
        var search: [Double] = []; for c in "zebra" { pulse.start(); key(0, String(c)); await wait(0.15); search.append(pulse.ms()) }; print("a letter in Clipboard: " + search.map { String(format: "%.0f", $0) }.joined(separator: ", ") + " ms")
        pulse.stop()
        }
        await part()
    case "strip":
        func part() async {
        // Tools moved along the strip by hand, and the timer pulled until it comes away.
        func catchers(_ v: NSView) -> [TileCatcher.CatcherView] { (v as? TileCatcher.CatcherView).map { [$0] } ?? v.subviews.flatMap(catchers) }
        func centre(_ id: String) -> CGPoint? { catchers(Q.host).first { $0.handlers?.id == id && $0.handlers?.slide != nil }.map { v in let r = v.convert(v.bounds, to: nil); return CGPoint(x: r.midX, y: Q.win.frame.height - r.midY) } }
        func photo(_ name: String) { guard let out = ProcessInfo.processInfo.environment["OUT"], let v = Q.host.qaParts.first(where: { $0.0 == "dock" })?.1, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/strip-\(name).png")) }
        func slide(_ id: String, onto other: String, _ name: String, down: Double = 0) async {
            guard let a = centre(id), let b = centre(other) else { return check("\(name): found in the strip", false, "\(Strip.shown)") }
            mouse(.leftMouseDown, a); await wait(0.05)
            for i in 1...14 { let k = Double(i) / 14; mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + down * k)); await wait(0.016); if i == 8 { photo(name + "-going") } }
            photo(name + "-there"); mouse(.leftMouseUp, CGPoint(x: b.x, y: a.y + down)); await wait(0.9); photo(name + "-after")
        }
        notch.select("home"); await wait(0.6); let first = Strip.shown; photo("before")
        await slide("book", onto: "clipboard", "book"); check("Book goes in front of Clipboard", Array(Strip.shown.prefix(5)) == ["timer", "plan", "book", "clipboard", "media"] && Strip.shown.count == first.count, "\(first) → \(Strip.shown)"); check("and nothing opened", state.page == "home" && state.open, state.page)
        check("the strip shows the same order", NotchController.places.dropFirst().dropLast().map(\.id) == Strip.shown)
        await slide("timer", onto: "media", "timer"); check("Timer moves too, without starting one", Array(Strip.shown.prefix(5)) == ["plan", "book", "clipboard", "media", "timer"] && timer.timers.isEmpty, "\(Strip.shown)")
        await slide("media", onto: "plan", "wobbly", down: 60); check("a hand that drifts down keeps hold", Strip.shown.first == "media" && state.open, "\(Strip.shown)")
        if let a = centre("plan") { await click(a); await wait(0.6); check("a click still opens it", state.page == "plan", state.page) }
        // The camera: pulled a little, too far, back, and let go.
        notch.select("home"); await wait(0.5); let seam = screen.nookConnection ?? .zero, from = NSPoint(x: seam.midX, y: seam.minY + 8)
        func pull(_ to: CGFloat, steps: Int = 10) async -> Int {
            notch.show(on: screen); await wait(0.6); (state.pinned, state.held) = (false, false)
            guard let s = notch.pullTimer(from: from) else { check("a timer comes away", false); return 0 }
            for i in 1...steps { s.update(to: NSPoint(x: from.x + 30 * Double(i) / Double(steps), y: from.y - to * Double(i) / Double(steps))); await wait(0.02) }
            check("Home makes way for it", !state.open); await wait(0.5); check("its window is still there to let go of", Q.win.isVisible)
            s.end(); notch.endTimerDrag(); await wait(0.6); check("then it goes", !NSApp.windows.contains { $0.title == "Nook Notch" && $0.isVisible })
            defer { timer.stopAll() }; return timer.timers.count
        }
        let near = await pull(150), past = await pull(420); check("pulled a little, a timer starts", near == 1, "\(near)"); check("pulled until it snaps, it still starts", past == 1, "\(past)")
        // Every line of a settings menu can be chosen, and is one line.
        do {
            let box = FloatingPanel(), model = SettingsModel(); box.setFrame(NSRect(origin: NSPoint(x: 60, y: 60), size: SettingsView.size), display: false); model.go("stats")
            box.contentView = NSHostingView(rootView: SettingsView(model: model).allowsWindowActivationEvents(true)); box.orderFrontRegardless(); box.makeKey(); await wait(1)
            var lines: [(String, Bool)] = []
            let seen = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { note in nonisolated(unsafe) let m = note.object as! NSMenu; MainActor.assumeIsolated { m.update(); lines = m.items.filter { !$0.isSeparatorItem }.map { ($0.title, $0.isEnabled && $0.action != nil) }; DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { m.cancelTracking() } } }
            // “Every 2 seconds”, the first menu on the page.
            Aim.stage = box; await click(CGPoint(x: 787, y: 367)); await wait(0.9); Aim.stage = nil
            print("lines", lines); check("a settings menu has only lines you can choose", lines.count == StatsInterval.allCases.count && lines.allSatisfy { !$0.0.isEmpty && $0.1 }, "\(lines)")
            NotificationCenter.default.removeObserver(seen); box.orderOut(nil)
        }
        }
        await part()
    case "reach":
        func part() async {
        // On the menu bar, beside the camera and over it, where another window is in the way.
        for x in [-250.0, 200] { notch.select("home"); await wait(0.5); _ = aim(CGPoint(x: Q.win.frame.width / 2 + x, y: 14)); await swipe(-60, 2); await wait(0.5); check("swipe on the menu bar \(x)", state.page == ids[1], state.page) }
        do {
            final class Over: NSView { override func scrollWheel(with e: NSEvent) { _ = AppModel.shared.notch.scrolled(e, over: window) } }
            let over = NSPanel(contentRect: NSRect(x: Q.win.frame.midX - 90, y: Q.win.frame.maxY - 33, width: 180, height: 33), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            over.level = .nookShelf; over.alphaValue = 0.02; over.contentView = Over(); over.orderFrontRegardless()
            notch.select("home"); await wait(0.5); _ = aim(CGPoint(x: Q.win.frame.width / 2, y: 14)); Aim.over = over; await swipe(-60, 2); Aim.over = nil; await wait(0.5); over.orderOut(nil)
            check("swipe over the camera", state.page == ids[1], state.page)
        }
        // The dial turns at once after a hover, before any click has given the notch the keyboard.
        notch.select("home"); await wait(0.5); notch.hide(); await wait(0.9); notch.show(on: screen); await wait(0.9)
        if state.page == "home", let f = QATiles.dial(in: Q.host.qaShown!) {
            // Nook waits for a second without typing elsewhere before it takes the keyboard, so give it that long after any real typing.
            _ = aim(CGPoint(x: f.midX, y: f.midY)); for _ in 0..<25 where !Q.win.isKeyWindow { await wait(0.1) }
            check("pointing at it is enough to type", Q.win.isKeyWindow || CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) < 3, "key \(Q.win.isKeyWindow) canBecomeKey \(Q.win.canBecomeKey) open \(state.open) page \(state.page) type \(Pref.bool(Pref.notchType)) active \(NSApp.isActive) keyWin \(NSApp.keyWindow?.title ?? "none") front \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?")")
            UserDefaults.standard.removeObject(forKey: Pref.timerRecent)
            await swipe(-120, 2); await wait(0.8); check("dial swipe stays on Home", state.page == "home", "\(state.page) \(f)")
            notch.pageEnter(); await wait(0.3); let got = timer.timers.first?.duration ?? 0; check("dial turned without a click", got > 0 && got != 1500, "\(got)"); print("dial went to", got / 60); timer.timers.forEach { timer.stop($0.id) }
        } else { check("dial found", false, "\(state.page) timers \(timer.timers.count) open \(state.open) catchers \(QATiles.dial(in: Q.host) as Any)") }
        // A narrower page doesn't leave the pointer outside: it stays open until the pointer moves away.
        notch.hide(); await wait(0.9); notch.show(on: screen); notch.select("home"); await wait(1.2)
        let edge = NSPoint(x: Q.win.frame.midX + state.size.width / 2 - 20, y: Q.win.frame.maxY - 80); qaPointer = edge
        notch.select("awake"); await wait(1.0); notch.left(screen); await wait(1.2)
        check("a smaller page keeps it open under the pointer it left", state.open && state.page == "awake", "\(state.size) at \(edge)")
        qaPointer = NSPoint(x: Q.win.frame.midX + 700, y: Q.win.frame.maxY - 300); notch.left(screen); await wait(1.2)
        check("moving away still closes it", !state.open)
        // Esc closes it while the app you are in keeps the keyboard, and is handed back once you click in or it closes.
        let keys = AppModel.shared.hotkeys
        notch.hide(); await wait(0.9); qaPointer = NSPoint(x: 5, y: 5); notch.show(on: screen); await wait(0.4)
        check("Esc is borrowed while it is open without the keyboard", !Q.win.isKeyWindow && keys.escapeArmed, "key \(Q.win.isKeyWindow)")
        notch.pin(); await wait(0.3); check("clicked into, Esc is its own again", !keys.escapeArmed)
        notch.hide(); await wait(0.8); check("closed, Esc goes back", !keys.escapeArmed)
        notch.show(on: screen); await wait(0.4); keys.pressEscape(); await wait(0.7)
        check("Esc closes it", !state.open && !keys.escapeArmed)
        notch.showWhisper(stays: true); await wait(0.5)
        check("a line that stays until put away still goes with Esc", state.open && state.pinned && keys.escapeArmed, "\(state.page) open \(state.open)")
        keys.pressEscape(); await wait(0.7); check("and Esc puts it away", !state.open)
        notch.show(on: screen, takeFocus: true); await wait(0.5)
        }
        await part()
    default:
        func part() async {
        // Real actions, page by page.
        func tap(_ title: String) async { if let b = QAProbe.live.values.first(where: { $0.label == title && $0.visible }) { await click(CGPoint(x: b.frame.midX, y: b.frame.midY)); await wait(0.3) } else { check("find “\(title)”", false, "\(QAProbe.live.values.map(\.frame))") } }
        notch.select("timer"); await wait(0.6); await tap("play"); check("play starts", timer.timers.count == 1)
        await tap("Pause"); check("pause", timer.timers.first?.state == .paused); await tap("Resume"); check("resume", timer.timers.first?.state == .running)
        await tap("Add a minute"); check("add minute", (timer.timers.first?.remaining(at: .now) ?? 0) > 1550, "\(timer.timers.first?.remaining(at: .now) ?? 0)"); await tap("Stop"); await wait(0.4); check("stop", timer.timers.isEmpty)
        let awake = model.tool("awake") as! AwakeTool
        notch.select("awake"); await wait(0.6); await tap("30 min"); check("awake on", awake.state.manual != nil); await tap("Turn off"); check("awake off", awake.state.manual == nil)
        notch.select("clipboard"); await wait(0.6); let n = clips.history.clips.count; await tap("Delete"); check("delete a clip", clips.history.clips.count == n - 1); await tap("Pin"); check("pin a clip", clips.history.clips.contains(where: \.pinned))
        // Anything taken away can be put back, where it was: by its button, then with ⌘Z.
        do {
            let before = clips.history.clips.map(\.id); if let last = before.last { clips.delete(last) }; await wait(0.4); check("a deleted clip is gone", clips.history.clips.count == before.count - 1)
            await tap("Undo"); check("Undo puts the clip back in its place", clips.history.clips.map(\.id) == before); check("and the offer goes", state.restore == nil)
            let t = timer.add(seconds: 600, name: "Eggs"); timer.stop(t.id); await wait(0.3); check("a stopped timer is gone", !timer.timers.contains { $0.name == "Eggs" })
            NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: Q.win.windowNumber, context: nil, characters: "z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6)!, atStart: false); await wait(0.5)
            check("⌘Z puts the timer back", timer.timers.contains { $0.name == "Eggs" && $0.remaining(at: .now) > 590 }, "\(timer.timers.map(\.name)) offer \(state.restore != nil) says \(state.notice?.text ?? "-") page \(state.page) open \(state.open) field \(((Q.win.firstResponder as? NSTextView)?.string).map { "“\($0)”" } ?? "none")"); timer.stopAll(); notch.forgetRemoved(); await wait(0.3)
        }
        for clip in clips.history.clips.filter({ !$0.pinned }).prefix(5) { if !state.open { notch.show(on: screen, takeFocus: true) }; notch.select("clipboard"); await wait(0.8); if let b = QAProbe.live.values.first(where: { $0.label == "row " + clip.title && $0.visible }) {
            await click(CGPoint(x: b.frame.midX, y: b.frame.midY)); await wait(0.15); check("click copies \(clip.title)", qaPasteboard.string(forType: .string) == clip.text, qaPasteboard.string(forType: .string) ?? "") } else { check("row \(clip.title)", false) } }
        if !state.open { notch.show(on: screen, takeFocus: true) }; notch.select("clipboard"); await wait(0.8)
        for tab in ["Text", "Links", "Pinned", "All"] { await tap(tab); if let b = QAProbe.live.values.first(where: { $0.label == tab }) { check("tab \(tab)", b.presses > 0) } }
        await tap("Copy"); check("copy a clip", qaPasteboard.string(forType: .string)?.hasPrefix("Clip") == true)
        notch.select("plan"); await wait(0.6); notch.rehearse(); await wait(1.6); check("try it comes back", state.open && state.page == "plan", state.page); fits("try it")
        notch.select("plan"); await wait(0.6); if let item = plan.todos.first(where: { !$0.isDone }) {
            // Ticked off, it stays a moment so the tick is seen, then leaves the list.
            plan.toggleDone(item.id); check("a tick is seen", plan.settling.contains(item.id)); await wait(2.6); check("then it leaves the list", !plan.settling.contains(item.id) && plan.todos.contains { $0.id == item.id && $0.isDone }); plan.toggleDone(item.id); await wait(0.5); check("and can be put back", plan.todos.contains { $0.id == item.id && !$0.isDone })
        } else { check("a to-do to tick", false) }
        await tap("Back to Home"); check("back button", state.page == "home")
// Typing on any page: the first letter isn't lost, fast ones aren't either, and Esc gives the page back.
        notch.select("plan"); await wait(0.7); key(0, "w"); key(0, "h"); key(0, "a"); await wait(0.05); key(0, "t"); key(0, "s"); key(0, "a"); await wait(0.7)
        check("typing finds things", state.page == "all" && state.query == "whatsa", "\(state.page) \(state.query)"); fits("typing"); check("WhatsApp is first", Finding.find("whatsapp").first?.title == "WhatsApp", Finding.find("whatsapp").first?.title ?? "none")
        key(0, "p"); await wait(0.2); check("and takes more letters", state.query == "whatsap", state.query); key(53, "\u{1B}"); await wait(0.5); check("esc gives the page back", state.page == "plan" && state.query.isEmpty, state.page)
        notch.select("home"); await wait(0.5); let had = timer.timers.count; for c in "9m eggs" { key(0, String(c)); await wait(0.02) }; await wait(0.4); key(36, "\r"); await wait(0.5); check("Return starts the timer", timer.timers.count == had + 1 && state.page == "home", "\(timer.timers.count) \(state.page) \(state.query) first \(String(describing: Q.win.firstResponder).prefix(90)) tile \(notch.keyTile ?? "-")")
        for c in "6*7" { key(0, String(c)); await wait(0.03) }; await wait(0.3); key(36, "\r"); await wait(0.4); check("a sum is copied", qaPasteboard.string(forType: .string) == "42", qaPasteboard.string(forType: .string) ?? "")
        for c in "cpu" { key(0, String(c)); await wait(0.03) }; await wait(0.3); key(36, "\r"); await wait(0.6); check("a tool opens by another name", state.page == "stats", "\(state.page), found: " + Finding.find("cpu").map(\.title).joined(separator: ", ")); notch.select("home"); await wait(0.4)
        // A pointer left lying under the notch, where the last answer turns up. Return takes the best answer all the same, and the pointer's once it moves.
        for moves in [false, true] {
            notch.select("home"); await wait(0.5); qaOpened = []; for c in "cpu" { key(0, String(c)); await wait(0.03) }; await wait(0.5)
            let row: CGRect = QAProbe.live.values.map { $0.frame }.filter { (f: CGRect) in f.width > 250 && f.height < 60 }.max { (a: CGRect, b: CGRect) in a.midY < b.midY } ?? .zero
            let spot = NSPoint(x: Q.win.frame.minX + row.midX, y: Q.win.frame.maxY - row.midY)
            check("the last answer is there", row.width > 100, "\(QAProbe.live.values.map(\.frame))")
            if moves { qaPointer = NSPoint(x: spot.x + 3, y: spot.y) } else { qaPointer = spot; Lying.typed() }
            qaEnter(qaPointer, in: Q.win); await wait(0.2); key(36, "\r"); await wait(0.7)
            check(moves ? "Return takes the row you moved to" : "Return takes the best answer, not the one under a still pointer", moves ? qaOpened.count == 1 : qaOpened.isEmpty && state.page == "stats", "\(state.page) \(qaOpened)")
            qaPointer = NSPoint(x: 5, y: 5); if !state.open { notch.show(on: screen); await wait(0.6) }
        }
        notch.select("home"); await wait(0.4)
        // Search forgives: a slip, an ending, missing letters. A sentence still becomes a to-do first.
        for (typed, want) in [("timre", "Timer"), ("timers", "Timer"), ("clpbrd", "Clipboard"), ("clipbaord", "Clipboard")] {
            check("“\(typed)” finds \(want)", Finding.find(typed).first?.title == want, Finding.find(typed).map(\.title).joined(separator: ", "))
        }
        check("a sentence is still a to-do first", Finding.find("pick up the timre").first?.kind == .todo || Finding.find("pick up the timre").first?.kind == .line, Finding.find("pick up the timre").map(\.title).joined(separator: ", "))
        // Settings finds the setting itself, with the page it is on.
        for (typed, want) in [("swipe up", "Swipe up"), ("island", "Island shape and position"), ("open at login", "Open Nook at login"), ("clear glas", "Clear glass")] {
            let got = SettingsIndex.find(typed); check("Settings: “\(typed)” finds \(want)", got.prefix(3).contains { $0.title == want }, got.prefix(4).map(\.title).joined(separator: ", "))
        }
        check("Settings: a tool by a slip of a key", SettingsIndex.find("timre").first?.title == "Timer", SettingsIndex.find("timre").prefix(3).map(\.title).joined(separator: ", "))
        // What you pick for some letters is first the next time, and stays first as you type on.
        if let other = Finding.find("ca").dropFirst().first(where: \.learns) { Finding.chose(other, for: "ca"); check("it remembers your pick", Finding.find("ca").first?.id == other.id && Finding.find("ca").map(\.id) == Finding.find("ca").map(\.id), other.title); Finding.forget() }
        // Pointer gone: it closes by itself, quickly.
        notch.hide(); await wait(0.8); notch.show(on: screen); await wait(0.9); qaPointer = NSPoint(x: 5, y: 5); let t = CACurrentMediaTime(); notch.left(screen)
        while state.open, CACurrentMediaTime() - t < 3 { await wait(0.005) }; let shut = CACurrentMediaTime() - t
        while Q.win.isVisible, CACurrentMediaTime() - t < 3 { await wait(0.005) }
        print(String(format: "leaves %.2fs after the pointer, gone %.2fs", shut, CACurrentMediaTime() - t)); check("closes by itself", !state.open && !Q.win.isVisible)
        }
        await part()
    }
}
let delegate = Delegate()
app.delegate = delegate
app.run()

// Each in a function of its own: one that waits this often takes the compiler longer the more it holds.
@MainActor func checkShare(_ model: AppModel, _ notch: NotchController, on screen: NSScreen) async {
    // The shared tray: Nook running the real ClipSync, and a second real one as the other computer. Both keep to this run's folder.
    let here = FileManager.default.currentDirectoryPath, tool = ProcessInfo.processInfo.environment["NOOK_CLIPSYNC"]!
    // Two computers would both have the usual port. Here they are one, so Nook's is given another.
    let own = Process(); own.executableURL = URL(filePath: tool); own.arguments = ["init", "Mini", "127.0.0.1:43831"]; own.standardOutput = FileHandle.nullDevice; try? own.run(); own.waitUntilExit()
    let there = Peer(tool: tool, home: here + "/other"), host = SyncHost.shared, tray = notch.tray, d = UserDefaults.standard
    func until(_ s: Double, _ yes: () -> Bool) async -> Bool { let t = CACurrentMediaTime(); while CACurrentMediaTime() - t < s { if yes() { return true }; await wait(0.03) }; return yes() }
    func press(_ label: String) async -> Bool { guard let b = QAProbe.live.values.filter({ $0.label == label && $0.enabled && $0.frame.width > 0 }).max(by: { $0.order < $1.order }) else { print("no button", label, QAProbe.live.values.map(\.label)); return false }; await click(CGPoint(x: b.frame.midX, y: b.frame.midY)); return true }
    func photo(_ name: String) async { guard let out = ProcessInfo.processInfo.environment["OUT"], let w = Q.win as NSWindow? else { return }; if QAFilm.locked { QAFilm.still(w, to: out + "/share-\(name).png"); return }; let p = Process(); p.executableURL = URL(filePath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(w.windowNumber)", out + "/share-\(name).png"]; try? p.run(); while p.isRunning { await wait(0.02) } }
    func file(_ name: String, _ bytes: Int) -> URL { let u = URL(fileURLWithPath: here + "/" + name); var data = Data(count: bytes); data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, bytes) }; try? data.write(to: u); return u }
    func names() -> [String] { tray.items.files.map(\.lastPathComponent) }
    d.set("tray", forKey: Pref.notchStrip); let clips = model.tool("clipboard") as! ClipboardTool; Strip.set("clipboard", true); clips.start()
    func copied() -> [String] { clips.history.clips.compactMap(\.text) }
    func copy(_ s: String) { qaPasteboard.clearContents(); qaPasteboard.setString(s, forType: .string); clips.check() }
    let plan = file("Plan.pdf", 40_000); tray.items.add([plan]); notch.show(on: screen, takeFocus: true); notch.select("tray"); await wait(0.9); await photo("before")
    check("not shared until asked, and nothing running", !host.sharing && host.stage == .off && !Pref.bool(Pref.trayShare))
    model.handle(URL(string: "nook://tray/share?arg=on")!); await wait(0.5); check("a link only shows the switch", tray.asksToShare && !Pref.bool(Pref.trayShare) && host.stage == .off); await photo("asks")
    host.shareTray(true); check("on brings ClipSync up", await until(6) { host.sharing }, "\(host.stage) \(host.problem ?? "")"); await wait(0.8); await photo("nobody")
    check("what was in the tray is shared", await until(4) { host.shelf.map(\.name) == ["Plan.pdf"] }, "\(host.shelf.map(\.name))"); check("and still the same file here", tray.items.files == [plan])
    host.addPhone(); check("a phone's code comes up", await until(6) { host.phone?.url.isEmpty == false }, host.problem ?? ""); await wait(0.6); await photo("phone")
    if host.phone?.away.isEmpty == false { check("with one for anywhere", host.phone!.away != host.phone!.url && host.phone!.away.contains("://")); check("which can be chosen", await press("Anywhere")); await wait(0.5); await photo("phone-anywhere") } else { print("note: no Tailscale here, so no code for anywhere") }
    host.closeInvite(); check("on with nobody to pass copies to, and it knows", host.unconnected); notch.select("clipboard"); await wait(0.9); await photo("unconnected"); check("one press from there", await press("Connect one")); await wait(0.6); await photo("connect"); notch.select("tray"); await wait(0.6)
    host.addComputer(); check("a computer's code comes up", await until(4) { host.computer?.code.isEmpty == false }); await wait(0.6); await photo("computer"); host.closeInvite(); await wait(0.4)
    // The other computer, joined from here by looking for it.
    there.say(["do": "setup", "name": "Studio"]); check("the other one is up", await until(6) { there.last("status")?["configured"] as? Bool == true }); there.say(["do": "set", "id": "local", "what": "files", "on": true])
    let theirs = file("From Studio.txt", 9_000); there.say(["do": "shelf-add", "paths": [theirs.path]]); _ = await until(3) { (there.last("shelf")?["items"] as? [Any])?.count == 1 }
    there.say(["do": "invite"]); _ = await until(4) { there.last("invite") != nil }; guard let invite = there.last("invite") else { print(there.last("error") ?? "no word from it"); there.stop(); return }
    host.look(); check("it is found by itself", await until(6) { host.found.contains { $0.name == "Studio" } }, "\(host.found)")
    host.join(invite["address"] as! String, code: "0000 0000 0000 0000 0000"); check("a wrong code is refused", await until(20) { host.problem != nil } && host.sharing, host.problem ?? "no word"); await photo("wrong"); let still = host.shelf.map(\.name); check("and changes nothing here", still == ["Plan.pdf"], "\(still)")
    there.say(["do": "invite"]); _ = await until(4) { there.last("invite")?["code"] as? String != invite["code"] as? String }; let fresh = there.last("invite")!
    host.join(host.found.first { $0.name == "Studio" }?.address ?? fresh["address"] as! String, code: fresh["code"] as! String); check("joins with the code", await until(10) { host.devices.contains { $0.name == "Studio" && $0.here } }, "\(host.devices) \(host.problem ?? "")")
    check("their file comes into the tray", await until(10) { names().contains("From Studio.txt") }, "\(names())"); check("this one goes to them", await until(10) { there.items().contains { $0["name"] as? String == "Plan.pdf" && $0["here"] as? Bool == true } }, "\(there.items())")
    if let got = tray.items.files.first(where: { $0.lastPathComponent == "From Studio.txt" }) { check("whole", (try? Data(contentsOf: got)) == (try? Data(contentsOf: theirs))); check("and says who from", host.sender(got) == "Studio" && host.sender(plan) == nil) }
    await wait(0.8); await photo("shared"); tray.asksToShare = false; await wait(0.6); await photo("files")
    // Taken out on either side, it goes from both; undo brings it back to both.
    let count = there.items().count; tray.items.remove(plan); check("taken out here, gone there", await until(6) { there.items().count == count - 1 }, "\(there.items())"); check("the original stays", FileManager.default.fileExists(atPath: plan.path))
    tray.items.undoRemoval(); check("undo puts it back there", await until(8) { there.items().contains { $0["name"] as? String == "Plan.pdf" && $0["here"] as? Bool == true } })
    if let got = tray.items.files.first(where: { $0.lastPathComponent == "From Studio.txt" }) { tray.items.remove(got); check("theirs taken out here", await until(6) { !there.items().contains { $0["name"] as? String == "From Studio.txt" } }); tray.items.undoRemoval(); check("and undone", await until(10) { names().contains("From Studio.txt") && there.items().contains { $0["name"] as? String == "From Studio.txt" } }, "\(names()) \(there.items())") }
    if let id = there.items().first(where: { $0["name"] as? String == "Plan.pdf" })?["id"] as? String { there.say(["do": "shelf-remove", "id": id]); check("taken out there, gone here", await until(6) { !names().contains("Plan.pdf") }, "\(names())"); check("with nothing to undo here", FileManager.default.fileExists(atPath: plan.path)) }
    // A file that can't travel, and a big one with the notch closed.
    let folder = URL(fileURLWithPath: here + "/A folder"); try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); tray.items.add([folder]); check("a folder says it stays here", await until(5) { host.alone(folder) != nil }); await wait(0.4); await photo("alone")
    notch.hide(); await wait(0.8); let big = file("Film.mov", 60_000_000); there.say(["do": "shelf-add", "paths": [big.path]]); let t = CACurrentMediaTime()
    check("a big one arrives with the notch closed", await until(20) { names().contains("Film.mov") }); print(String(format: "60 MB in %.1f s", CACurrentMediaTime() - t)); check("and Nook says so", await until(3) { notch.isOpen && notch.state.page == "alert" }, notch.state.page); await wait(0.6); await photo("arrived"); check("by name", await press("Show")); check("Show opens the tray", await until(2) { notch.state.page == "tray" })
    // Away and back: ClipSync killed, and changes made while it is gone.
    there.stop(); check("notices the other has gone", await until(20) { !host.devices.contains { $0.here } }); if let film = tray.items.files.first(where: { $0.lastPathComponent == "Film.mov" }) { tray.items.remove(film) }
    there.start(); check("a change made while apart arrives", await until(40) { host.devices.contains { $0.here } && !there.items().isEmpty && !there.items().contains { $0["name"] as? String == "Film.mov" } }, "\(there.items().map { $0["name"] ?? "" })")
    // Copies, there and back, and the ones made while the other computer was asleep.
    there.say(["do": "clip", "text": "copied on the other one"]); check("a copy comes across and says who from", await until(5) { clips.history.clips.first?.text == "copied on the other one" && clips.history.clips.first?.app == "Studio" } && qaPasteboard.string(forType: .string) == "copied on the other one", "\(clips.history.clips.first.map { "\($0.text ?? "") from \($0.app ?? "")" } ?? "nothing")")
    copy("copied here"); check("and one goes back", await until(5) { there.last("clip")?["text"] as? String == "copied here" })
    // Pictures: several megabytes in one line, both ways, and nothing in Nook waits for one.
    func noise(_ side: Int) -> Data { let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: side * 3, bitsPerPixel: 24)!; arc4random_buf(r.bitmapData!, side * side * 3); return r.representation(using: .png, properties: [:])! }
    func kept() -> Data? { clips.history.clips.first?.image.flatMap { try? Data(contentsOf: ClipboardTool.imageFolder.appendingPathComponent($0)) } }
    let pulse = Pulse()
    for side in [300, 1580] {
        let png = noise(side), size = String(format: "%.1f MB", Double(png.count) / 1e6); await wait(0.5); pulse.start(); let t = CACurrentMediaTime(); there.say(png: png)
        let came = await until(30) { kept() == png }, took = CACurrentMediaTime() - t, froze = pulse.ms()
        check("a \(size) picture comes across whole", came && clips.history.clips.first?.app == "Studio" && qaPasteboard.data(forType: .png) == png, "kept \(kept()?.count ?? 0) of \(png.count)")
        print(String(format: "%@ in: %.2f s, Nook held up for %.0f ms at most", size, took, froze)); check("and nothing waits for it", froze < 250, "\(froze) ms")
        let mine = noise(side); await wait(0.5); pulse.start(); let u = CACurrentMediaTime(); qaPasteboard.clearContents(); qaPasteboard.setData(mine, forType: .png); clips.check()
        await wait(0.02); let sent = pulse.ms(); check("one goes back whole", await until(30) { (there.last("clip")?["png"] as? String).flatMap { Data(base64Encoded: $0) } == mine }); print(String(format: "%@ out: %.2f s, held up for %.0f ms", size, CACurrentMediaTime() - u, sent))
    }
    // Something copied straight after a picture is the newer of the two, here and on the other computer, however long the picture takes to save.
    for k in 1...5 {
        let mine = noise(1200); qaPasteboard.clearContents(); qaPasteboard.setData(mine, forType: .png); clips.check(); copy("right after \(k)")
        check("text after a picture is the newer one", await until(10) { clips.history.clips.first?.text == "right after \(k)" && clips.history.clips.dropFirst().first?.image != nil }, "\(clips.history.clips.prefix(2).map { $0.text ?? "a picture" })")
        await wait(0.8); check("and the newest over there", await until(10) { there.last("clip")?["text"] as? String == "right after \(k)" }, "\(there.last("clip")?["kind"] ?? "nothing")")
        let theirs = noise(1200); there.say(png: theirs); _ = await until(20) { qaPasteboard.data(forType: .png) == theirs }; there.say(["do": "clip", "text": "theirs after \(k)"])
        _ = await until(10) { copied().contains("theirs after \(k)") }; await wait(0.5); check("the same the other way", clips.history.clips.first?.text == "theirs after \(k)" && clips.history.clips.dropFirst().first?.image != nil, "\(clips.history.clips.prefix(2).map { $0.text ?? "a picture" })")
    }
    // A picture put in the tray outlives the history; one that wasn't goes with it.
    func picture() async -> URL? { let mine = noise(200); qaPasteboard.clearContents(); qaPasteboard.setData(mine, forType: .png); clips.check(); _ = await until(10) { kept() == mine }; return clips.history.clips.first?.image.map { ClipboardTool.imageFolder.appendingPathComponent($0) } }
    if let loose = await picture(), let held = await picture() {
        tray.items.add([held]); clips.clear(); notch.forgetRemoved(); await wait(0.3)
        check("a picture in the tray outlives the history", FileManager.default.fileExists(atPath: held.path)); check("and one that isn't goes with it", !FileManager.default.fileExists(atPath: loose.path)); tray.items.remove(held); await wait(0.6)
    } else { check("pictures to keep", false) }
    // A link can put a copy back, but never has it pasted.
    UserDefaults.standard.set("paste", forKey: Pref.clipboardAfter); copy("one"); copy("two"); let pastes = ClipboardTool.pastes; clips.perform(NookCommand(tool: "clipboard", action: "copy", args: ["2"]))
    await wait(0.4); check("a link copies without pasting", qaPasteboard.string(forType: .string) == "one" && ClipboardTool.pastes == pastes); UserDefaults.standard.removeObject(forKey: Pref.clipboardAfter)
    // The tray's own list lost while what was shared is remembered: the files come back, and nothing goes from the other computer.
    let shared = there.items().count, before = names(); NotchController.Tray.lost = true; tray.items = FileTray(); check("a lost tray comes back from the others", await until(10) { !names().isEmpty }, "\(names()) of \(before)"); await wait(1); check("and takes nothing off them", there.items().count >= shared, "\(there.items().count) of \(shared)")
    pulse.stop(); copy("after the pictures"); check("and copies still go after them", await until(5) { there.last("clip")?["text"] as? String == "after the pictures" })
    there.stop(); _ = await until(20) { !host.devices.contains { $0.here } }; copy("while the other slept"); await wait(0.3); there.start()
    check("it is there when the other wakes", await until(40) { (there.last("missed")?["clips"] as? [[String: Any]])?.last?["text"] as? String == "while the other slept" }, "\(there.last("missed") ?? [:])")
    host.stop(); await wait(1); there.say(["do": "clip", "text": "first missed"]); await wait(0.1); there.say(["do": "clip", "text": "second missed"]); await wait(0.3); host.woke()
    check("what this one missed is in its list, in order", await until(30) { Array(copied().prefix(2)) == ["second missed", "first missed"] }, "\(copied().prefix(4))"); check("and the newest is ready to paste", qaPasteboard.string(forType: .string) == "second missed"); check("each only once", Set(copied()).count == copied().count, "\(copied())")
    host.stop(); await wait(1); copy("this wakes it"); check("copying wakes a resting ClipSync, and still arrives", await until(30) { there.last("clip")?["text"] as? String == "this wakes it" || ((there.last("missed")?["clips"] as? [[String: Any]])?.contains { $0["text"] as? String == "this wakes it" } ?? false) }, "\(host.stage)")
    host.shareTray(false); check("off keeps the tray and stops sharing", await until(4) { !host.sharing && host.shelf.isEmpty } && !names().isEmpty); let kept = names(); tray.items.remove(tray.items.files[0]); await wait(0.6); check("taking one out then changes nothing there", !there.items().isEmpty || kept.isEmpty)
    host.turn(false); check("and disconnecting ends it", await until(4) { host.stage == .off } && !Pref.bool(Pref.syncOn))
    await checkRough(host, there, tray, copy, names); there.stop()
}
/// Switched fast, quit in the middle of a file, next to a ClipSync run by hand, and a device that vanishes without a goodbye.
@MainActor func checkRough(_ host: SyncHost, _ there: Peer, _ tray: NotchController.Tray, _ copy: (String) -> Void, _ names: () -> [String]) async {
    let env = ProcessInfo.processInfo.environment, here = FileManager.default.currentDirectoryPath
    func mine() -> Int { Mine.names(Mine.children()).filter { $0 == "clipsync" }.count - 1 }
    for i in 0..<21 { i % 2 == 0 ? ConnectedApp.clipsync.connect() : ConnectedApp.clipsync.disconnect(); await wait([0, 0.01, 0.05, 0.15][i % 4]) }
    check("switched twenty times fast, it ends on with one program", await until(12) { host.stage == .on && mine() == 1 }, "\(host.stage) \(mine()) \(host.problem ?? "")")
    check("still paired", await until(20) { host.devices.contains { $0.here } }, "\(host.devices)")
    for i in 0..<21 { i % 2 == 1 ? ConnectedApp.clipsync.connect() : ConnectedApp.clipsync.disconnect(); await wait([0, 0.01, 0.05, 0.15][i % 4]) }
    check("or off with none", await until(8) { host.stage == .off && mine() == 0 }, "\(host.stage) \(mine())")

    host.shareTray(true); check("on again, still paired", await until(20) { host.sharing && host.devices.contains { $0.here } }, "\(host.stage)")
    let big = URL(filePath: here + "/Long.bin"), size: UInt64 = 1_000_000_000
    FileManager.default.createFile(atPath: big.path, contents: nil); if let h = try? FileHandle(forWritingTo: big) { try? h.truncate(atOffset: size); try? h.close() }
    there.say(["do": "shelf-add", "paths": [big.path]])
    check("a long file is on its way", await until(10) { host.shelf.contains { $0.name == "Long.bin" } }); await wait(0.15); let early = names().contains("Long.bin")
    host.stop(); check("quitting in the middle leaves no half file in the tray", early || !names().contains("Long.bin")); check("and no program", await until(6) { mine() == 0 })
    print("quit with the file \(early ? "already here" : "partly here")")
    host.start(); check("opened again, all of it arrives", await until(60) { names().contains("Long.bin") }, "\(names()) \(host.shelf.map(\.name))")
    if let got = tray.items.files.first(where: { $0.lastPathComponent == "Long.bin" }) { check("whole", (try? got.resourceValues(forKeys: [.fileSizeKey]).fileSize) == Int(size)) }

    // ClipSync takes a gigabyte a file. More stays here, and says why.
    let huge = URL(filePath: here + "/Huge.bin"); FileManager.default.createFile(atPath: huge.path, contents: nil); if let h = try? FileHandle(forWritingTo: huge) { try? h.truncate(atOffset: 1_500_000_000); try? h.close() }
    tray.items.add([huge]); check("a file too big for it stays here, and says why", await until(10) { host.alone(huge)?.isEmpty == false } && names().contains("Huge.bin") && !there.items().contains { $0["name"] as? String == "Huge.bin" }, host.alone(huge) ?? "nothing said"); print("too big: \(host.alone(huge) ?? "")"); tray.items.remove(huge)

    there.freeze(true); await wait(0.5); let t = CACurrentMediaTime(); copy("sent into nothing"); check("a device that vanished never holds Nook up", CACurrentMediaTime() - t < 0.1); await wait(3); there.freeze(false)
    check("and has it when it is back", await until(40) { there.last("clip")?["text"] as? String == "sent into nothing" || ((there.last("missed")?["clips"] as? [[String: Any]])?.contains { $0["text"] as? String == "sent into nothing" } ?? false) }, "\(there.last("clip") ?? [:])")

    // This Mac sleeps and the other doesn't.
    await nap(8, leaving: there.pid); check("after a sleep the other computer is there again", await until(40) { host.stage == .on && mine() == 1 && host.devices.contains { $0.here } }, "\(host.stage) \(host.devices)")
    copy("copied after a sleep"); check("and copies go over", await until(15) { there.last("clip")?["text"] as? String == "copied after a sleep" }, "\(there.last("clip") ?? [:])")

    host.turn(false); _ = await until(4) { mine() == 0 }
    let own = Peer(tool: env["NOOK_CLIPSYNC"]!, home: env["CLIPSYNC_DIR"]!); _ = await until(5) { own.last("status") != nil }
    host.turn(true); check("a ClipSync run by itself is left alone, and said", await until(8) { host.stage == .busy }, "\(host.stage)")
    own.stop(); host.woke(); check("once that has gone, Nook does it", await until(10) { host.stage == .on }, "\(host.stage)")
    host.turn(false); check("and off leaves none", await until(6) { mine() == 0 && host.stage == .off }, "\(host.stage) \(mine())")
}

@MainActor func checkFlick(_ model: AppModel, _ notch: NotchController, on screen: NSScreen) async {
    let state = notch.state
    // Flick's pill, with a stand-in: no model, no microphone, nothing on this Mac controlled.
    notch.hide(); await wait(0.6)
    let link = FlickLink.shared, pill = FlickPill.shared, d = UserDefaults.standard, env = ProcessInfo.processInfo.environment
    func log() -> [[String: Any]] { ((try? String(contentsOfFile: env["FLICK_LOG"]!, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } }
    func last(_ what: String) -> [String: Any]? { log().last { $0["do"] as? String == what } }
    func until(_ s: Double, _ yes: () -> Bool) async -> Bool { let t = CACurrentMediaTime(); while CACurrentMediaTime() - t < s { if yes() { return true }; await wait(0.03) }; return yes() }
    var window: NSWindow? { NSApp.windows.first { $0.title == "Flick in Nook" && $0.isVisible } }
    func photo(_ name: String) async { guard let out = env["OUT"], let w = window else { return }; if QAFilm.locked { QAFilm.still(w, to: out + "/flick-\(name).png"); return }; let p = Process(); p.executableURL = URL(filePath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(w.windowNumber)", out + "/flick-\(name).png"]; try? p.run(); while p.isRunning { await wait(0.02) } }
    func press(_ label: String) async -> Bool {
        Aim.stage = window; defer { Aim.stage = nil }
        // Two buttons can share a name (one per row): the one that came most recently is the one showing.
        guard window != nil, let b = QAProbe.live.values.filter({ $0.label == label && $0.enabled && $0.frame.width > 0 }).max(by: { $0.order < $1.order }) else { print("no button", label, pill.out, QAProbe.live.values.map(\.label)); return false }
        let n = b.presses; await click(CGPoint(x: b.frame.midX, y: b.frame.midY)); await wait(0.1); return b.presses > n
    }
    func type(_ s: String) async { Aim.stage = window; for c in s { key(0, String(c)); await wait(0.02) }; Aim.stage = nil }
    func enter() { Aim.stage = window; key(36, "\r"); Aim.stage = nil }
    dom[Pref.notchActivity] = true; UserDefaults.standard.setVolatileDomain(dom, forName: UserDefaults.argumentDomain)
    LiveCenter.shared.start(); link.start()
    check("off until asked for", !Strip.isOn("flick") && link.stage == .off && log().isEmpty && !NotchController.places.contains { $0.id == "flick" })
    Strip.set("flick", true); check("turning it on finds Flick", await until(3) { link.stage == .on && link.state.ready }, "\(link.stage)"); check("in the strip", NotchController.places.contains { $0.id == "flick" })
    await wait(0.4); check("nothing shows while idle", !pill.out && window == nil && !LiveCenter.shared.items.contains { $0.kind == .flick })
    notch.show(on: screen, takeFocus: true); await wait(0.7); notch.select("flick")
    for i in 0..<6 { await wait(0.07); await photo("morph\(i)") }
    check("the notch gives way to the pill", await until(1.5) { !state.open && pill.out && pill.typing }); await wait(0.6); await photo("ready")
    check("Flick hears you're here", last("front")?["on"] as? Bool == true); check("and that you're about to type", last("opened") != nil)
    await type("find my notes"); check("typing goes in the line", await until(1) { link.text == "find my notes" }, link.text); check("nothing sent yet", last("submit") == nil); await photo("typing")
    enter(); check("Return sends it", await until(1) { last("submit")?["text"] as? String == "find my notes" }); check("the line empties", await until(1) { link.text.isEmpty }, link.text); check("it's working", await until(1) { link.state.working })
    check("it stays, as what Flick is doing", pill.out && !pill.typing); check("without the keyboard", window?.isKeyWindow == false); check("and isn't by the camera as well", !LiveCenter.shared.items.contains { $0.kind == .flick }); await wait(0.5); await photo("working")
    check("the answer opens under it", await until(4) { pill.out && link.state.answer.hasPrefix("**Done") }); await wait(0.7); await photo("answer")
    check("it goes by itself", await until(13) { !pill.out }); check("and is gone", await until(1) { window == nil })
    // Put away while it works, it waits by the camera.
    link.text = "slow one"; link.submit(); _ = await until(1) { pill.out }; await wait(0.6); pill.close(); check("closed while working, it's by the camera", await until(1.5) { !pill.out && LiveCenter.shared.items.contains { $0.kind == .flick && $0.text == "Working" } })
    pill.open(); check("and comes back out", await until(1) { pill.out }); pill.stopTyping(); await wait(0.5)
    check("pause", await press("Pause")); check("says so", await until(1) { link.state.paused }); await wait(0.5); await photo("paused"); check("carry on", await press("Carry on")); check("it does", await until(1) { !link.state.paused })
    link.text = "slow one"; link.submit(); await wait(0.9); check("stop", await press("Stop")); check("it stops", await until(1) { !link.state.working })
    // A permission.
    link.text = "allow mail"; link.submit(); check("it asks in the pill", await until(4) { !link.state.access.isEmpty && pill.out }); await wait(0.6); await photo("ask"); enter(); await wait(0.3); check("Return doesn't answer it", last("answer") == nil)
    check("Allow does", await press("Allow")); check("and names the question", await until(1) { last("answer")?["key"] as? String == "k1" && last("answer")?["allow"] as? Bool == true })
    link.text = "allow mail"; link.submit(); _ = await until(4) { !link.state.access.isEmpty }; await wait(0.5); check("deny", await press("Deny")); check("is passed on", await until(1) { last("answer")?["allow"] as? Bool == false })
    // What it would touch is under the question, and a long list leaves the buttons where they can be pressed.
    link.text = "allow all"; link.submit(); _ = await until(4) { !link.state.access.isEmpty }; await wait(0.6); await photo("ask-lines"); check("what it would touch comes too", link.state.accessLines.count == 30)
    check("Deny is in reach under a long list", await press("Deny")); check("and the list goes with the question", await until(1) { link.state.access.isEmpty && link.state.accessLines.isEmpty })
    // Several Flicks in a row. The words in the box stay with the one they were for.
    pill.open(); await wait(0.5); await type("for the first"); _ = await until(1) { link.text == "for the first" }
    check("+ adds another", await press("New Flick")); if env["OUT"] != nil { for i in 0..<5 { await wait(0.04); await photo("bud\(i)") } }; check("and opens it, empty", await until(2) { link.state.several && link.state.hue == 1 && link.text.isEmpty && pill.typing }, "\(link.state.row.map(\.id)) “\(link.text)”"); await wait(0.7); await photo("row")
    await type("slow job"); enter(); check("it works", await until(1) { link.state.working }); await wait(0.6)
    check("back to the first, by its mark", await press("Open Flick 1")); check("with its words", await until(1.5) { link.state.hue == 0 && link.text == "for the first" }, link.text); check("while the other works on beside it", link.state.after.first?.working == true); await wait(0.6); await photo("row-working")
    link.send(["do": "test-ask", "id": "f2"]); check("one that needs you says so", await until(1) { link.state.after.first?.asks == true }); await wait(0.5); await photo("row-asks")
    check("stop it from here", await press("Stop this Flick")); check("only that one stops", await until(1) { link.state.after.first?.working == false && last("halt")?["id"] as? String == "f2" }); await wait(0.4)
    check("and close it", await press("Close this Flick")); check("the row is one again", await until(1) { !link.state.several }); link.text = ""; pill.close(); await wait(0.7)
    // A very long request, as from a paste.
    link.text = "long " + String(repeating: "é word ", count: 3000); let whole = String(link.text.prefix(20_000)); link.submit(); check("a very long request arrives whole", await until(3) { last("submit")?["text"] as? String == whole } && link.stage == .on); _ = await until(4) { !link.state.working && !link.state.answer.isEmpty }; await wait(0.8); await photo("long")
    // Words you are still typing survive what Flick says.
    link.text = "half a thou"; link.send(["do": "pin"]); link.act("seen"); await wait(0.3); check("what you're typing is kept", link.text == "half a thou"); link.text = ""; await wait(0.4)
    // Talking.
    pill.open(); await wait(0.5); check("talk", await press("Talk to Flick")); check("the call shows", await until(1) { link.state.call && pill.out && !pill.typing }, "call \(link.state.call) out \(pill.out) typing \(pill.typing) talks \(log().count { $0["do"] as? String == "talk" })"); await wait(0.7); await photo("call"); check("only then does it ask for the level", last("watch")?["on"] as? Bool == true && link.level > 0.5)
    link.act("mute"); check("muted", await until(1) { link.state.muted }); await wait(0.5); await photo("muted"); link.act("hangup"); check("ended", await until(1) { !link.state.call }); check("and stops listening to the level", await until(3) { last("watch")?["on"] as? Bool == false })
    pill.open(); link.send(["do": "attach", "path": "/etc/hosts"]); check("a file shows as a chip", await until(1) { link.state.attachment == "hosts" }); await wait(0.7); await photo("file"); link.act("detach")
    link.text = "fail"; link.submit(); pill.stopTyping(); _ = await until(4) { link.state.failed }; await wait(0.7); await photo("failed"); pill.close(); await wait(0.8)
    // Flick's own shortcut opens and shuts it.
    link.send(["do": "test-show", "how": "toggle"]); check("its shortcut opens the line", await until(1) { pill.out && pill.typing }); await wait(0.5); link.send(["do": "test-show", "how": "toggle"]); check("and closes it", await until(1) { !pill.out }); await wait(0.7)
    // The notch and the pill are never both there.
    pill.open(); await wait(0.5); notch.show(on: screen); check("opening the notch puts it away", await until(1) { !pill.out }); notch.hide(); await wait(0.6)
    // Commands that a web page could also open only fill the line.
    let sent = log().count { ["submit", "talk", "answer"].contains($0["do"] as? String ?? "") }; model.tool("flick")!.perform(NookCommand(tool: "flick", action: "ask", args: ["delete", "everything"])); await wait(0.8)
    check("nook flick ask only fills the line", link.text == "delete everything" && pill.typing && log().count { ["submit", "talk", "answer"].contains($0["do"] as? String ?? "") } == sent); link.text = ""; pill.close(); await wait(0.8)
    d.set("left", forKey: Pref.flickPlace); pill.open(); for i in 0..<4 { await wait(0.07); await photo("left-morph\(i)") }; await wait(0.7); await photo("left"); pill.close(); await wait(0.8); d.set("below", forKey: Pref.flickPlace)
    // Unused.
    check("stays open unless asked", link.ends == nil); d.set(15, forKey: Pref.flickUnused); link.doze(); check("the countdown", abs((link.ends?.timeIntervalSinceNow ?? 0) - 900) < 5); pill.open(); await wait(0.5); check("not while you're using it", link.ends == nil); pill.close(); d.set(0, forKey: Pref.flickUnused); link.doze()
    // Turned off here, Flick keeps going in its own window.
    Strip.set("flick", false); check("turning it off lets go", await until(3) { link.stage == .off && (try? String(contentsOfFile: env["FLICK_LOG"]!, encoding: .utf8))?.contains("gone") == true } && last("quit") == nil); check("and leaves the strip", !NotchController.places.contains { $0.id == "flick" })
    // Flick's own pill pushed up into the notch comes in from where it was let go; pulled down, it goes back.
    let from = CGRect(x: screen.frame.midX - 243, y: screen.visibleFrame.maxY - 76, width: 486, height: 76)
    FlickDock.shared.take(from: from); await wait(0.05)
    check("pushed into the notch, Flick comes in", Strip.isOn("flick") && pill.morphing)
    for i in 0..<4 { await photo("dock\(i)"); await wait(0.06) }
    check("and settles in its place, ready to type", await until(3) { link.stage == .on && pill.out && pill.typing && pill.landing == nil }, "\(link.stage) \(pill.out) \(pill.typing)"); await wait(0.6); await photo("docked")
    check("no longer coming in once there", await until(1.5) { !pill.morphing })
    FlickDock.shared.giveBack()
    check("pulled out, it goes back to Flick", await until(3) { link.stage == .off && !Strip.isOn("flick") && !pill.out && window == nil }, "\(link.stage)")
    Strip.set("flick", true); check("and comes back", await until(3) { link.stage == .on }); link.turnOff(); check("quitting Flick is noticed", await until(2) { link.stage != .on }); pill.open(); await wait(0.8); await photo("closed"); pill.close()
}
