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
    Pref.notchOpen: "click", Pref.hideNookIcon: true, Pref.preferIsland: false, Pref.notchActivity: false,
    Pref.timerBanner: false, Pref.timerSound: false, Pref.menuBarHide: false, Pref.miniCastShow: true, Pref.mirrorShow: false, Pref.statsShow: true,
    Pref.planAgenda: false, Pref.planReminders: false, Pref.planCalendar: false, Pref.floatRestore: false, Pref.speakSchedule: false, Pref.wisdomSchedule: false,
    Pref.onboarded: true, Pref.weather: true, Pref.clipboardWatch: "switching", "float.edgeDrop": false]
if mine { dom[Pref.notchNumbers] = "wide"; dom[Pref.notchCalendar] = "serif"; dom[Pref.notchScale] = 1.13 }
UserDefaults.standard.setVolatileDomain(dom, forName: UserDefaults.argumentDomain)
@MainActor func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
var good = 0, bad = 0
@MainActor func check(_ name: String, _ ok: Bool, _ more: @autoclosure () -> String = "") { if ok { good += 1 } else { bad += 1; print("FAIL", name, more()); fflush(stdout) } }
final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) { Task { @MainActor in await run(); if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }; print("ok \(good)  failed \(bad)"); exit(bad == 0 ? 0 : 1) } }
}
enum Aim { @MainActor static var over: NSWindow? }
enum Q { @MainActor static var win: NSWindow { NSApp.windows.first { $0.title == "Nook Notch" }! }; @MainActor static var host: NotchHost { win.contentView as! NotchHost } }
/// Points are in the window, from the top left.
@MainActor func aim(_ p: CGPoint) -> NSPoint { let q = NSPoint(x: p.x, y: Q.win.frame.height - p.y); qaPointer = Q.win.convertPoint(toScreen: q); return q }
@MainActor func mouse(_ t: NSEvent.EventType, _ p: CGPoint) { NSApp.postEvent(NSEvent.mouseEvent(with: t, location: aim(p), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: Q.win.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false) }
@MainActor func click(_ p: CGPoint) async { mouse(.leftMouseDown, p); await wait(0.05); mouse(.leftMouseUp, p); await wait(0.06) }
@MainActor func key(_ code: UInt16, _ chars: String = "") { NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: Q.win.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!, atStart: false) }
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
    try? JSONStore<WeatherStore.Saved>.appSupport("weather").save(.init(place: WeatherPlace(name: "Testville", region: "Nowhere", latitude: 0, longitude: 0), report: report, hidden: nil))
}
@MainActor func run() async {
    try? FileManager.default.createDirectory(atPath: "Nook", withIntermediateDirectories: true); sampleWeather()
    let notch = AppModel.shared.notch, state = notch.state, screen = NSScreen.screens.first { $0.nookCutout != nil } ?? NSScreen.main!, model = AppModel.shared
    let timer = model.tool("timer") as! TimerTool, plan = model.tool("plan") as! PlanTool, book = model.tool("book") as! BookTool, clips = model.tool("clipboard") as! ClipboardTool
    for name in ["One", "Two", "Three"] {
        let u = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(name + ".pdf")
        var box = CGRect(x: 0, y: 0, width: 420, height: 600); let c = CGContext(u as CFURL, mediaBox: &box, nil)!
        for _ in 0..<20 { c.beginPDFPage(nil); c.endPDFPage() }; c.closePDF(); book.add(url: u, page: 5)
    }
    for i in 0..<4 { plan.add("Task number \(i) tomorrow 4pm", kind: .todo) }
    for i in 0..<8 { qaPasteboard.clearContents(); qaPasteboard.setString("Clip \(i)", forType: .string); clips.check() }
    let part = ProcessInfo.processInfo.environment["PART"] ?? "press"
    func fits(_ where_: String) {
        let want = Q.host.qaMeasured, have = state.size
        check("\(where_): hood fits \(state.page)", want.map { abs($0.width - have.width) < 1 && abs(min($0.height, 700) - have.height) < 1 } ?? false, "page \(want ?? .zero) hood \(have)")
        let drawn = Q.host.qaDrawn
        check("\(where_): drawn size \(state.page)", abs(drawn.height - have.height) < 2, "drawn \(drawn) want \(have)")
        check("\(where_): page in place", abs(Q.host.qaOffset) < 0.5, "offset \(Q.host.qaOffset)")
    }
    // The live items never need the keyboard, so that part can run while someone is typing.
    if !["live", "hand", "paint"].contains(part) { notch.show(on: screen, takeFocus: true); await wait(1.2) }
    let ids = NotchController.places.map(\.id)
    switch part {
    case "press":
        let dead = ["mirror"]
        for id in ids + ["sky", "welcome"] where !dead.contains(id) {
            notch.select(id); await wait(0.7); fits("press")
            for (n, b) in QAProbe.live.values.sorted(by: { $0.frame.minY < $1.frame.minY }).enumerated() where b.enabled && !b.label.hasPrefix("menu") && !b.label.hasPrefix("row ") {  // rows are clicked for real in "acts"
                let p = CGPoint(x: b.frame.midX, y: b.frame.midY)
                guard b.visible, b.frame.width > 4, p.y < state.size.height + 70, abs(p.x - Q.win.frame.width / 2) < max(state.size.width, 900) / 2 else { continue }
                let before = b.presses
                mouse(.leftMouseDown, p); await wait(0.03)
                mouse(.leftMouseDragged, CGPoint(x: p.x, y: 790)); await wait(0.012); mouse(.leftMouseUp, CGPoint(x: p.x, y: 790)); await wait(0.012)
                if b.presses == before { await wait(0.2); if b.presses > before { print("slow: \(id) button \(n) \(b.label)") } }
                check("\(id) button \(n) \(b.label)", b.presses > before, "at \(p) size \(b.frame.size)")
                if state.page != id { print("note: \(id) button \(n) left for \(state.page)"); notch.select(id); await wait(0.5) }
                if !state.open { print("note: \(id) button \(n) closed it"); notch.show(on: screen, takeFocus: true); notch.select(id); await wait(1) }
            }
            print("\(id): \(QAProbe.live.values.filter(\.enabled).count) buttons"); fflush(stdout)
        }
        // The dock, by clicking.
        notch.select("home"); await wait(0.6)
        for id in ids where !["mirror", "book"].contains(id) {
            guard let f = QATiles.frame(id, in: Q.host) else { check("dock \(id)", false, "no tile"); continue }
            await click(CGPoint(x: f.midX, y: f.midY)); await wait(0.45)
            check("dock click \(id)", state.page == id, "is \(state.page)"); fits("dock")
        }
    case "arrows":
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
        notch.select("plan"); await wait(0.6); key(125); await wait(0.1); key(125); await wait(0.1); key(36, "\r"); await wait(0.3)
        check("return ticks the second to-do", plan.todos.filter(\.isDone).count == 1, "\(plan.todos.map(\.isDone))")
        key(53, "\u{1B}"); await wait(0.5); check("esc goes home", state.page == "home" && state.open); key(53, "\u{1B}"); await wait(0.8); check("esc closes", !state.open)
        // Open, close, reopen mid-flight.
        for _ in 0..<8 { notch.show(on: screen); await wait(0.09); notch.hide(); await wait(0.05) }
        notch.show(on: screen, takeFocus: true); await wait(1); check("open after flapping", state.open); fits("flapping")
        for s in [0.85, 1.2, 1.0] { notch.resize(to: s, live: false); await wait(0.7); fits("scale \(s)") }
    case "map":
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
    case "menu":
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
    case "motion":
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
    case "draw":
        notch.resize(to: 1, live: false)
        _ = (model.tool("float") as! FloatTool)
        timer.add(seconds: 1500, name: "Tea"); timer.add(seconds: 3600, name: "Laundry")
        func draw(_ name: String) {
            let v = Q.host.qaShown!, r = NSRect(x: (v.bounds.width - state.size.width) / 2, y: 0, width: state.size.width, height: min(v.bounds.height, state.size.height))
            let flip = v.isFlipped ? r : NSRect(x: r.minX, y: v.bounds.height - r.height, width: r.width, height: r.height)
            let rep = v.bitmapImageRepForCachingDisplay(in: flip)!; v.cacheDisplay(in: flip, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["OUT"]! + "/\(name).png"))
        }
        for part in SettingsPage.Part.allCases { notch.settings(part); await wait(1.1); draw("settings-" + "\(part)") }
        Welcome.start(); for i in 0..<WelcomePage.steps { state.step = i; await wait(0.9); draw("welcome-\(i)") }; Welcome.finish()
        for (name, offers) in [("video", Set<DropSpot>([.float, .tray, .airdrop])), ("file", [.tray, .airdrop]), ("link", [.float])] { notch.select("drop"); state.offers = offers; state.spot = DropSpot.spots(offers)[0].spot; await wait(0.8); draw("drop-" + name) }
        for id in ["home", "timer", "stats", "media", "float", "inbox", "speak", "wisdom", "minicast", "clean", "feeds", "book", "plan", "clipboard", "awake"] { notch.select(id); await wait(0.9); draw(id) }
    case "settings":
        func drag(_ from: CGPoint, _ to: CGPoint) async {
            mouse(.leftMouseDown, from); await wait(0.05)
            for i in 1...14 { let k = Double(i) / 14; mouse(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * k, y: from.y + (to.y - from.y) * k)); await wait(0.022) }
            await wait(0.12); mouse(.leftMouseUp, to); await wait(0.55)
        }
        let mid = Q.win.frame.width / 2, top = state.strip + 6 + 36 + 12
        func spot(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: mid + x, y: top + y) }
        notch.resize(to: 1, live: false)
        notch.settings(.home); await wait(1); fits("home tab")
        let first = HomeBoard.tiles, text = HomeGrid.text(first)
        // The date is first and tall; drag it past the timer.
        await drag(spot(-240, 100), spot(60, 100)); let moved = HomeGrid.text(HomeBoard.tiles)
        check("dragging moves a tile", moved != text && !moved.hasPrefix("sky") && moved.contains("sky"), moved)
        notch.undo.undo(); await wait(0.6); check("undo puts it back", HomeBoard.tiles == first, HomeGrid.text(HomeBoard.tiles))
        await drag(spot(-240, 100), spot(-240, 260)); check("dragging off removes it", !HomeBoard.tiles.contains { $0.id == "sky" }, HomeGrid.text(HomeBoard.tiles)); fits("removed")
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
        notch.settings(.tools); await wait(1); fits("tools tab")
        let strip = Strip.order.filter(Strip.isOn); print("strip", strip.joined(separator: " "))
        let pitch = min(40, 612 / Double(strip.count) - 3) + 3, left = -pitch * Double(strip.count) / 2 + pitch / 2
        await drag(spot(left, 31), spot(left + pitch * 3 + 6, 31)); let after = Strip.order.filter(Strip.isOn)
        check("dragging moves a tool", after != strip && after.first == strip[1] && after.count == strip.count, after.joined(separator: " "))
        check("the strip follows", NotchController.places.dropFirst().map(\.id) == after)
        await drag(spot(left, 31), spot(left, 130)); check("dragging off puts a tool away", !Strip.isOn(after[0]), after[0])
        notch.undo.undo(); await wait(0.5); check("undo brings the tool back", Strip.isOn(after[0]))
        notch.settings(.closed); await wait(1); fits("closed tab")
        let kinds = Pref.string(Pref.liveKinds); await drag(spot(-295, 145), spot(-295, 290)); check("a live item can be pulled off", Pref.string(Pref.liveKinds) != kinds, Pref.string(Pref.liveKinds))
        notch.settings(.look); await wait(0.8); fits("look tab"); await click(spot(-150, 22)); await wait(0.6); check("a look is worn", Pref.string(Pref.notchNumbers) != "plain" || Pref.double(Pref.notchGlass) != 0.7, Pref.string(Pref.notchNumbers))
        notch.settings(.opening); await wait(0.8); fits("opening tab")
        await click(CGPoint(x: mid + 150, y: top + 18)); await wait(0.6); check("changing how it opens leaves it open", state.open)
        notch.select("feeds"); await wait(1); fits("quick view")
        let sites = Pref.string(Pref.feedSites), y = state.strip + 6 + 36 + 12 + 38
        await drag(CGPoint(x: mid - 228, y: y), CGPoint(x: mid + 10, y: y)); check("dragging moves a site", Pref.string(Pref.feedSites) != sites && FeedsTool.sites().count == 5, Pref.string(Pref.feedSites))
        Welcome.start(); await wait(0.9); fits("welcome")
        for i in 1..<WelcomePage.steps { key(124, "\u{F703}"); await wait(0.7); check("welcome step \(i)", state.step == i, "\(state.step)"); fits("welcome \(i)") }
        key(36, "\r"); await wait(0.8); check("the welcome ends on Home", state.page == "home" && !state.touring, state.page)
        notch.beginLine("remember ephemeral: short lived"); await wait(0.2); notch.commitLine(); await wait(0.2); check("remember makes a note that returns", plan.items.contains { $0.remember == 0 && $0.title.hasPrefix("ephemeral") })
    case "live":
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
    case "hand":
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
        check("tools open in the notch", notch.leads)
    case "routes":
        let speak = model.tool("speak") as! SpeakTool; notch.hide(animated: false); await wait(0.3)
        for id in ids + ["sky"] where !["home", "mirror", "sky"].contains(id) {
            model.folder.open(select: id); await wait(0.45); check("\(id) opens in the notch", notch.isOpen && state.page == id && !model.folder.isOpen, "\(state.page) folder \(model.folder.isOpen)"); notch.hide(animated: false); await wait(0.1)
        }
        // A question, from being asked to feedback, without leaving the notch.
        let q = speak.question(); speak.ask(q, focus: true); await wait(0.9); check("answering is in the notch", state.page == "speak" && speak.card.session?.prompt.id == q.id && !NSApp.windows.contains { $0.isVisible && $0 is FloatingPanel && $0.title != "Nook Notch" }); fits("answering")
        speak.card.session?.answer = "People who read a lot just know more"; await wait(0.2); notch.hide(); await wait(0.9); notch.select("speak"); await wait(0.8); check("half an answer survives closing", speak.card.session?.answer.hasPrefix("People") == true); fits("answer kept")
        UserDefaults.standard.set(false, forKey: Pref.speakCoach); speak.card.submit(); await wait(0.6); check("saved without a coach", speak.state.history.first?.answer.hasPrefix("People") == true && speak.card.session?.phase == .feedback); fits("feedback"); speak.card.dismiss(); await wait(0.6); check("back to the questions", speak.card.session == nil); fits("speak")
        if let past = speak.state.history.first { speak.review(past); await wait(0.6); check("a past answer opens in the notch", speak.card.session?.record?.id == past.id && state.page == "speak"); speak.card.dismiss() }
        // One arriving by itself waits its hour and never takes over a page.
        notch.hide(animated: false); await wait(0.3); speak.ask(speak.question(), focus: false); await wait(0.8); check("a question arrives quietly", state.page == "ask" && !state.pinned); fits("ask"); speak.answerWaiting(); await wait(0.6); check("and is answered in place", state.page == "speak" && speak.waiting == nil); speak.card.dismiss()
        // Alerts take turns and give the page back.
        notch.select("plan"); await wait(0.6); var did: [String] = []
        for n in ["first", "second"] { Alerts.card(.init(symbol: "timer", tint: .orange, title: n, subtitle: "5 min timer finished", actions: [.init(id: "snooze", title: "Snooze 5m"), .init(id: "done", title: "Done", prominent: true)])) { did.append(n + $0) } }
        await wait(0.7); check("an alert comes down", state.page == "alert" && notch.ringing.items.count == 2); fits("alert"); key(36, "\r"); await wait(0.2); check("Return meant for something else is ignored", did.isEmpty); await wait(0.6); key(36, "\r"); await wait(0.5); notch.answer("snooze"); await wait(0.6)
        check("both answered, in turn", did == ["firstdone", "secondsnooze"], "\(did)"); check("and your page is back", state.page == "plan" && state.open, state.page)
        AirDrop.send([URL(fileURLWithPath: "/nowhere/a.pdf")]); await wait(0.6); check("a missing file is said", notch.ringing.items.first?.card.title == "One file couldn’t be found"); notch.hide(); await wait(0.9); check("closing clears it", notch.ringing.items.isEmpty)
        check("a site by name", QuickCommand.parse("whatsapp", tools: NotchController.lineNames, now: .now) == .tool("site:whatsapp") && QuickCommand.parse("mail", tools: NotchController.lineNames, now: .now) == .tool("inbox") && QuickCommand.parse("messages", tools: NotchController.lineNames, now: .now) == .tool("messages") && QuickCommand.parse("timer", tools: NotchController.lineNames, now: .now) == .tool("timer"))
    case "swipes":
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
        check("low spot starts ours", lands(qaPointer), "\(state.page) \(state.size) at \(low)"); await swipe(46, 2); await wait(0.6); check("to awake", state.page == "awake", state.page); check("held when the page shrinks", lands(qaPointer), "\(state.size) at \(low)")
        await wait(0.8); check("stays open while held", state.open); await swipe(46, 2); await wait(0.6); check("next swipe still counts", state.page == "inbox", state.page)
        // Up and down never close it.
        notch.select("home"); await wait(0.6); _ = aim(CGPoint(x: Q.win.frame.width / 2 - 350, y: 120))
        for dy in [-120.0, 120, -40, 300] { await swipe(1, dy); await wait(0.3) }
        check("vertical swipes keep it open", state.open && state.page == "home")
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
    case "paint":
        // Drawn to files without opening anything: Home with every tile at every ready-made size, and the settings window.
        let out = ProcessInfo.processInfo.environment["OUT"] ?? "."
        timer.add(seconds: 1500, name: "Tea")
        func paint<V: View>(_ name: String, _ size: CGSize, _ view: V) async {
            let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -9000, y: -9000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            let h = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Color(white: 0.13)).foregroundStyle(.white, .white.opacity(0.78), .white.opacity(0.6)).environment(\.colorScheme, .dark)); w.isReleasedWhenClosed = false
            h.sizingOptions = []; w.contentView = h; await wait(name.hasPrefix("pages-look") ? 2 : 0.9)
            if let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds) { h.cacheDisplay(in: h.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/\(name).png")) }
            w.contentView = nil; w.close()
        }
        let want = ProcessInfo.processInfo.environment["PAGES"]?.split(separator: " ").map(String.init)
        func wanted(_ name: String) -> Bool { want?.contains { name.hasPrefix($0) } ?? true }
        for sizing in TileSizing.allCases where wanted("tiles") {
            let tiles = HomeTile.allCases.reduce([HomeGrid.Tile]()) { all, tile in let s = sizing.size(of: tile); return HomeGrid.add(HomeGrid.Tile(tile.rawValue, wide: s.wide, tall: s.tall), to: all, rows: 6) }
            let size = HomeBoard.size(tiles, rows: 6); await paint("tiles-\(sizing)", CGSize(width: size.width + 30, height: size.height + 30), HomeBoard(tiles: tiles, rows: 6, room: 4000))
        }
        for section in ["notch", "tools", "shortcuts", "general", "folder", "agents", "energy", "about"] + ToolCard.all where section != "mirror" && wanted("window-" + section) {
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
            for part in SettingsPage.Part.allCases { state.about = part == .tools ? "float" : nil; state.part = part; await paint("pages-look-\(part)", CGSize(width: 700, height: 460), SettingsPage(state: state)) }
        }
        if wanted("arrange") { await paint("arrange", CGSize(width: 680, height: 390), ArrangeHome(state: state)) }
    case "cost":
        // What it costs to leave each page open and do nothing, and to move about in it.
        func used() -> Double { var r = rusage(); getrusage(RUSAGE_SELF, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6 }
        func percent(_ s: Double, _ body: () async -> Void) async -> Double { let a = used(), t = CACurrentMediaTime(); await body(); return (used() - a) / max(s, CACurrentMediaTime() - t) * 100 }
        let only = ProcessInfo.processInfo.environment["PAGES"]?.split(separator: " ").map(String.init)
        // The sky drifts for a moment and the dots drip out, then they must be still.
        let moves: Set = ["home", "sky", "settings"]
        for id in (only ?? (ids + ["sky"])).filter({ !["mirror", "settings", "moving"].contains($0) }) { notch.select(id); await wait(moves.contains(id) ? 5.5 : 1.6); let p = await percent(2) { await wait(2) }; print(String(format: "open %@: %.1f%%", id, p)); check("\(id) rests", p < 2.5, "\(p)") }
        for part in SettingsPage.Part.allCases where only?.contains("settings") ?? true { notch.settings(part); await wait(moves.contains("settings") ? 5.5 : 1.8); let p = await percent(2) { await wait(2) }; print(String(format: "open settings %@: %.1f%%", part.rawValue, p)); check("settings \(part) rests", p < 2.5, "\(p)") }
        if only?.contains("moving") ?? true {
            notch.select("home"); await wait(1.5)
            print(String(format: "swiping pages: %.0f%%", await percent(3) { for _ in 0..<3 { _ = aim(CGPoint(x: Q.win.frame.width / 2, y: 14)); await swipe(-60, 2); await wait(0.45); await swipe(60, 2); await wait(0.45) } }))
            print(String(format: "turning the dial: %.0f%%", await percent(2) { if let f = QATiles.dial(in: Q.host.qaShown!) { _ = aim(CGPoint(x: f.midX, y: f.midY)); await swipe(-500, 2, steps: 120) } }))
            notch.hide(); await wait(3); print(String(format: "closed: %.2f%%", await percent(3) { await wait(3) }))
        }
    case "reach":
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
            _ = aim(CGPoint(x: f.midX, y: f.midY)); check("notch has no keyboard", !Q.win.isKeyWindow)
            UserDefaults.standard.removeObject(forKey: Pref.timerRecent)
            await swipe(-120, 2); await wait(0.8); check("dial swipe stays on Home", state.page == "home", "\(state.page) \(f)")
            notch.pageEnter(); await wait(0.3); let got = timer.timers.first?.duration ?? 0; check("dial turned without a click", got > 0 && got != 1500, "\(got)"); print("dial went to", got / 60); timer.timers.forEach { timer.stop($0.id) }
        } else { check("dial found", false, "\(state.page) timers \(timer.timers.count) open \(state.open) catchers \(QATiles.dial(in: Q.host) as Any)") }
        notch.show(on: screen, takeFocus: true); await wait(0.5)
    default:
        // Real actions, page by page.
        func tap(_ title: String) async { if let b = QAProbe.live.values.first(where: { $0.label == title && $0.visible }) { await click(CGPoint(x: b.frame.midX, y: b.frame.midY)); await wait(0.3) } else { check("find “\(title)”", false, "\(QAProbe.live.values.map(\.label))") } }
        notch.select("timer"); await wait(0.6); await tap("play"); check("play starts", timer.timers.count == 1)
        await tap("Pause"); check("pause", timer.timers.first?.state == .paused); await tap("Resume"); check("resume", timer.timers.first?.state == .running)
        await tap("Add a minute"); check("add minute", (timer.timers.first?.remaining(at: .now) ?? 0) > 1550, "\(timer.timers.first?.remaining(at: .now) ?? 0)"); await tap("Stop"); await wait(0.4); check("stop", timer.timers.isEmpty)
        let awake = model.tool("awake") as! AwakeTool
        notch.select("awake"); await wait(0.6); await tap("30 min"); check("awake on", awake.state.manual != nil); await tap("Turn off"); check("awake off", awake.state.manual == nil)
        notch.select("clipboard"); await wait(0.6); let n = clips.history.clips.count; await tap("Delete"); check("delete a clip", clips.history.clips.count == n - 1); await tap("Pin"); check("pin a clip", clips.history.clips.contains(where: \.pinned))
        for clip in clips.history.clips.filter({ !$0.pinned }).prefix(5) { if !state.open { notch.show(on: screen, takeFocus: true) }; notch.select("clipboard"); await wait(0.8); if let b = QAProbe.live.values.first(where: { $0.label == "row " + clip.title && $0.visible }) {
            await click(CGPoint(x: b.frame.midX, y: b.frame.midY)); await wait(0.15); check("click copies \(clip.title)", qaPasteboard.string(forType: .string) == clip.text, qaPasteboard.string(forType: .string) ?? "") } else { check("row \(clip.title)", false) } }
        if !state.open { notch.show(on: screen, takeFocus: true) }; notch.select("clipboard"); await wait(0.8)
        for tab in ["Text", "Links", "Pinned", "All"] { await tap(tab); if let b = QAProbe.live.values.first(where: { $0.label == tab }) { check("tab \(tab)", b.presses > 0) } }
        await tap("Copy"); check("copy a clip", qaPasteboard.string(forType: .string)?.hasPrefix("Clip") == true)
        notch.settings(.opening); await wait(0.6); await wait(0.3); await tap("Try it"); await wait(1.6); check("try it comes back", state.open && state.page == "look", state.page); fits("try it")
        notch.select("plan"); await wait(0.6); await tap("Notes"); check("notes tab", plan.tab == .note); await tap("To-dos  4"); check("to-do tab", plan.tab == .todo)
        await tap("Back to Home"); check("back button", state.page == "home")
        key(0, "b"); await wait(0.4); check("typing opens the line", state.line == "b", "\(state.line ?? "nil")"); key(53, "\u{1B}"); await wait(0.4); check("esc ends the line", state.line == nil)
        // Pointer gone: it closes by itself, quickly.
        notch.hide(); await wait(0.8); notch.show(on: screen); await wait(0.9); qaPointer = NSPoint(x: 5, y: 5); let t = CACurrentMediaTime(); notch.left(screen)
        while state.open, CACurrentMediaTime() - t < 3 { await wait(0.005) }; let shut = CACurrentMediaTime() - t
        while Q.win.isVisible, CACurrentMediaTime() - t < 3 { await wait(0.005) }
        print(String(format: "leaves %.2fs after the pointer, gone %.2fs", shut, CACurrentMediaTime() - t)); check("closes by itself", !state.open && !Q.win.isVisible)
    }
}
let delegate = Delegate()
app.delegate = delegate
app.run()
