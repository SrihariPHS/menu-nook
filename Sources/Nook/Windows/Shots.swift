import AppKit
#if canImport(Darwin)
import ImageIO
#endif
import NookCore
import SwiftUI

/// Draws every page the way Windows does, to put next to the Mac's own: on Windows from its screen, and on a Mac without a
/// Windows machine. Only for `scripts/port-check.sh` and `scripts/windows/shots.ps1`, which give it a home of its own: it never
/// sees your data.
enum Shots {
    static let out = ProcessInfo.processInfo.environment["NOOK_SHOTS"]
    private static func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    private static var window: NSWindow? { NSWindow._all.first { $0.title == "Nook Notch" } }

    #if canImport(Darwin)
    static func save(_ i: CGImage?, _ name: String) {
        guard let i, let out, let d = CGImageDestinationCreateWithURL(URL(filePath: out).appending(path: name + ".png") as CFURL, "public.png" as CFString, 1, nil) else { return print("no picture", name) }
        CGImageDestinationAddImage(d, i, nil); CGImageDestinationFinalize(d)
    }
    private static func shoot(_ name: String) { save(window?._picture(behind: NSColor(srgbRed: 0.47, green: 0.55, blue: 0.6, alpha: 1)), name) }
    private static let home = FileManager.default.homeDirectoryForCurrentUser.path
    #else
    /// What is really on the screen where a window is, or a part of it.
    private static func shoot(_ name: String, of title: String = "Nook Notch", part: CGRect? = nil) {
        var v: Windows.Values = ["file": (out ?? ".") + "/" + name + ".png", "title": title]
        if let r = part { v["part"] = [r.minX, r.minY, r.width, r.height].map(Double.init) }
        if (Windows.call("app.shoot", v) as? [String: Any])?.yes("ok") != true { print("no picture", name) }
    }
    private static let home = ProcessInfo.processInfo.environment["NOOK_DATA"] ?? ""
    #endif

    static func begin() {
        guard home.contains("nook-shots") else { print("Needs a home of its own"); exit(2) }
        let d = UserDefaults.standard
        Pref.register()
        d.setVolatileDomain([Pref.notchOpen: "click", Pref.notchActivity: false, Pref.timerBanner: false, Pref.timerSound: false, Pref.miniCastShow: true, Pref.mirrorShow: false, Pref.statsShow: true, Pref.speakShow: true, Pref.wisdomShow: true,
                             Pref.planAgenda: false, Pref.planReminders: false, Pref.planCalendar: false, Pref.preferIsland: false, Pref.floatRestore: false, Pref.speakSchedule: false, Pref.wisdomSchedule: false, Pref.onboarded: true, Pref.weather: true,
                             Pref.notchStripPicks: "timer,plan,clipboard,book,media,float,awake,stats,inbox,minicast"], forName: UserDefaults.argumentDomain)
        weather()
        #if canImport(Darwin)
        AppModel.shared.startIfNeeded()
        #endif
        Task { await run(); exit(0) }
    }
    private static func weather() {
        let start = Calendar.current.startOfDay(for: .now).timeIntervalSince1970, days = 0..<7, hours = 0..<168
        let json: [String: Any] = [
            "utc_offset_seconds": TimeZone.current.secondsFromGMT(),
            "current": ["temperature_2m": 19, "weather_code": 3, "apparent_temperature": 20, "relative_humidity_2m": 83, "wind_speed_10m": 7.3],
            "hourly": ["time": hours.map { start + Double($0) * 3600 }, "temperature_2m": hours.map { 18 + Double($0 % 24) / 3 }, "weather_code": hours.map { [0, 2, 3, 61][$0 / 5 % 4] }, "precipitation_probability": hours.map { $0 * 7 % 100 }],
            "daily": ["time": days.map { start + Double($0) * 86400 }, "weather_code": [3, 61, 0, 2, 95, 71, 45], "sunrise": days.map { start + Double($0) * 86400 + 20000 }, "sunset": days.map { start + Double($0) * 86400 + 72000 },
                      "temperature_2m_max": [22, 31, -5, 24, 19, 28, 40], "temperature_2m_min": [18, 17, -12, 14, 12, 16, 25], "precipitation_probability_max": [80, 100, 0, 10, 95, 60, 5], "uv_index_max": [9, 3, 12, 1, 4, 6, 11], "wind_speed_10m_max": [20, 112, 8, 15, 60, 9, 22]]]
        guard let raw = try? JSONSerialization.data(withJSONObject: json) else { return }
        try? JSONStore<WeatherStore.Saved>.appSupport("weather").save(.init(place: WeatherPlace(name: "Testville", region: "Nowhere", latitude: 0, longitude: 0), report: WeatherReport.parse(raw, now: .now), hidden: nil))
    }
    /// The page alone, as `scripts/notch-check.sh draw` has it on a Mac.
    private static func page(_ name: String) async {
        for _ in 0..<60 where SkyPaintView.painting > 0 { await wait(0.1) }
        let z = AppModel.shared.notch.state.size
        #if canImport(Darwin)
        guard let w = window, let all = w._picture() else { return }
        let k = CGFloat(all.width) / w.frame.width
        save(all.cropping(to: CGRect(x: (w.frame.width - z.width) / 2 * k, y: 0, width: z.width * k, height: z.height * k)), "page-" + name)
        #else
        guard let w = window else { return }
        shoot("page-" + name, part: CGRect(x: (w.frame.width - z.width) / 2, y: 0, width: z.width, height: z.height))
        #endif
        shoot(name)
    }
    private static func run() async {
        let env = ProcessInfo.processInfo.environment, model = AppModel.shared, notch = model.notch, state = notch.state
        let only = env["PAGES"]?.split(separator: " ").map(String.init)
        func wanted(_ n: String) -> Bool { only.map { $0.contains { n.hasPrefix($0) } } ?? true }
        if let plan = model.tool("plan") as? PlanTool { for i in 0..<4 { plan.add("Task number \(i) tomorrow 4pm", kind: .todo) } }
        if let clips = model.tool("clipboard") as? ClipboardTool { for i in 0..<8 { NSPasteboard.general.clearContents(); NSPasteboard.general.setString("Clip \(i)", forType: .string); clips.check() } }
        if let timer = model.tool("timer") as? TimerTool, env["TIMERS"] != "none" { timer.add(seconds: 1500, name: "Tea"); timer.add(seconds: 3600, name: "Laundry") }
        await wait(0.3)
        shoot("closed")
        notch.show(on: NSScreen.main, takeFocus: true)
        await wait(1.4)
        for id in ["home", "timer", "media", "clipboard"] where wanted("options-" + id) { notch.options(id); await wait(1.1); await page("options-" + id) }
        if wanted("welcome") { Welcome.start(); for i in 0..<WelcomePage.steps { state.step = i; await wait(0.9); await page("welcome-\(i)") }; Welcome.finish() }
        for (name, offers) in [("video", Set<DropSpot>([.float, .tray, .airdrop])), ("file", [.tray, .airdrop]), ("link", [.float])] where wanted("drop-" + name) { notch.select("drop"); state.offers = offers; state.spot = DropSpot.spots(offers)[0].spot; await wait(0.8); await page("drop-" + name) }
        for id in ["home", "timer", "stats", "media", "float", "inbox", "speak", "wisdom", "minicast", "clean", "feeds", "book", "plan", "clipboard", "awake", "all", "sky", "tray"] where wanted(id) {
            notch.select(id); await wait(1); await page(id); print(id, state.page, state.size)
        }
        if wanted("settings") {
            let settings = SettingsModel(), box = FloatingPanel()
            box.title = "Nook Settings"
            box.setFrame(NSRect(origin: NSPoint(x: 60, y: 60), size: SettingsView.size), display: false)
            box.contentView = NSHostingView(rootView: SettingsView(model: settings)); box.orderFrontRegardless(); box.makeKey()
            for p in SettingsPlace.nook + SettingsPlace.connected + SettingsPlace.tools + SettingsPlace.more { settings.go(p.id); await wait(0.6)
                #if canImport(Darwin)
                save(box._picture(behind: NSColor(srgbRed: 0.1, green: 0.1, blue: 0.11, alpha: 1)), "settings-" + p.id)
                #else
                shoot("settings-" + p.id, of: box.title)
                #endif
            }
        }
    }
}
