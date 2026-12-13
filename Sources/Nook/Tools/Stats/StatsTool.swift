import AppKit
import NookCore
import SwiftUI

/// Stats: the Mac's vital signs in the folder, like the Stats app. CPU (per core, efficiency and
/// performance, frequency, load), GPU, memory (pressure, compressed, swap), disk (space,
/// read/write), network (speed, Wi-Fi, addresses), battery (health, cycles, power), every
/// temperature sensor, fans, Bluetooth batteries, and the processes behind each. Optionally a
/// compact readout in the menu bar. Off until you turn it on.
///
/// Battery: Stats reads nothing unless its panel is open or the menu bar readout is on. Then it
/// reads once per interval (1, 2 or 5 s, with leeway) on a background queue; the expensive
/// parts (every process, sensors) only when what shows them is on screen.
@Observable
final class StatsTool: NookTool {
    let id = "stats"
    let name = "Stats"
    let symbol = "gauge.with.dots.needle.50percent"
    var tint: Color { .blue }
    var hasPanel: Bool { true }
    var panelMorphs: Bool { true }
    var showsTile: Bool { Pref.bool(Pref.statsShow) }
    var badge: String? { nil }

    private(set) var now = StatsSnapshot()
    private(set) var history = StatsHistory()
    var tab: StatsTab = StatsTab(rawValue: Pref.string(Pref.statsTab)) ?? .overview {
        didSet { UserDefaults.standard.set(tab.rawValue, forKey: Pref.statsTab); rearm(); if panelOpen > 0 { tick() } }
    }
    private(set) var publicIP: String?

    @ObservationIgnored private let sampler = StatsSampler()
    @ObservationIgnored private var timer: DispatchSourceTimer?
    @ObservationIgnored private var panelOpen = 0
    @ObservationIgnored private var ticks = 0
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var prefObserver: NSObjectProtocol?
    @ObservationIgnored private let bar = StatsBar()
    @ObservationIgnored private var publicIPAt: Date?

    func start() {
        prefObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rearm() }
        }
        bar.onClick = { AppModel.shared.folder.open(select: "stats") }
        rearm()
    }

    func panelAppeared() {
        panelOpen += 1
        rearm()
        tick()
    }

    func panelGone() {
        panelOpen = max(0, panelOpen - 1)
        rearm()
    }

    func launcherChanged() { rearm() }

    private var barOn: Bool { !AppModel.shared.status.hiddenForNotch && Pref.bool(Pref.statsShow) && Pref.bool(Pref.statsBar) }

    /// One repeating read while something shows the numbers; none otherwise.
    private func rearm() {
        bar.show(barOn)
        let wanted = panelOpen > 0 || barOn
        let interval = StatsInterval.current(Pref.statsInterval).seconds
        guard wanted else {
            timer?.cancel()
            timer = nil
            return
        }
        if let timer, timerInterval == interval { _ = timer; return }
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(Int(interval * 150)))
        t.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.tick() } }
        t.resume()
        timer = t
        timerInterval = interval
    }

    @ObservationIgnored private var timerInterval: Double = 0

    private func tick() {
        guard !busy else { return }
        busy = true
        ticks += 1
        let open = panelOpen > 0
        var needs = StatsNeeds()
        needs.processes = open && tab.showsProcesses
        needs.sensors = open ? tab.needsSensors : StatsBar.needsSensors
        needs.slow = ticks % 5 == 1
        needs.bluetooth = open && tab == .bluetooth && Pref.bool(Pref.statsBluetooth)
        NSRunningApplicationName.update(Dictionary(NSWorkspace.shared.runningApplications.compactMap { app in
            app.localizedName.map { (app.processIdentifier, $0) }
        }, uniquingKeysWith: { a, _ in a }))
        let sampler = sampler
        sampler.queue.async { [weak self, needs] in
            let snap = sampler.sample(needs)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.received(snap) }
            }
        }
        if open, tab == .network, Pref.bool(Pref.statsPublicIP), publicIPAt.map({ Date().timeIntervalSince($0) > 600 }) ?? true {
            publicIPAt = .now
            fetchPublicIP()
        }
    }

    private func received(_ snap: StatsSnapshot) {
        busy = false
        now = snap
        history.add(snap)
        bar.update(snap)
    }

    /// Asked only if you turn it on: one request to ipify (a plain public-IP echo), at most every 10 minutes.
    private func fetchPublicIP() {
        Task { [weak self] in
            guard let url = URL(string: "https://api.ipify.org"),
                  let (data, _) = try? await URLSession.shared.data(from: url) else { return }
            let ip = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            self?.publicIP = ip.count < 46 ? ip : nil
        }
    }

    func panel() -> AnyView { AnyView(StatsPanel(tool: self)) }
    func settings() -> AnyView { AnyView(StatsSettingsPage()) }

    func perform(_ cmd: NookCommand) {
        let d = UserDefaults.standard
        switch cmd.action.lowercased() {
        case "on": d.set(true, forKey: Pref.statsShow)
        case "off": d.set(false, forKey: Pref.statsShow)
        case "bar":
            let on = cmd.args.first?.lowercased() != "off"
            if on { d.set(true, forKey: Pref.statsShow) }
            d.set(on, forKey: Pref.statsBar)
        case "", "open", "show":
            d.set(true, forKey: Pref.statsShow)
            if let t = cmd.args.first.flatMap({ StatsTab(rawValue: $0.lowercased()) }) { tab = t }
            AppModel.shared.folder.open(select: id)
        default:
            if let t = StatsTab(rawValue: cmd.action.lowercased()) {
                d.set(true, forKey: Pref.statsShow)
                tab = t
                AppModel.shared.folder.open(select: id)
            }
        }
    }

    /// `nook stats` reads the Mac directly in the command's own process (one second apart, so
    /// CPU and speeds are real), whether or not Nook is running.
    func cli(_ cmd: NookCommand) -> CLIResult {
        switch cmd.action.lowercased() {
        case "", "now", "status":
            let sampler = StatsSampler()
            var needs = StatsNeeds()
            needs.slow = true
            needs.processes = true
            _ = sampler.sample(needs)
            Thread.sleep(forTimeInterval: 1)
            let s = sampler.sample(needs)
            return .output(cmd.json ? StatsText.json(s) : StatsText.plain(s))
        case "open", "show", "on", "off": return .forward(cmd.action.lowercased() == "off" ? "Stats is hidden." : "Stats is in the folder.")
        case "bar": return .forward(cmd.args.first?.lowercased() == "off" ? "Menu bar readout off." : "Menu bar readout on.")
        default:
            if StatsTab(rawValue: cmd.action.lowercased()) != nil { return .forward("Opened Stats.") }
            return .failure("Usage: nook stats [--json] | open [cpu|gpu|memory|disk|network|battery|sensors|bluetooth] | on|off | bar on|off")
        }
    }

    var cliUsage: [String] { ["nook stats [--json]                       CPU, GPU, memory, disk, network, battery, temperatures (opt-in tile; bar on|off)"] }
}

// MARK: - History

/// The last 60 readings of each line drawn in the panel and the menu bar.
struct StatsHistory {
    static let length = 60
    var cpu: [Double] = [], gpu: [Double] = [], memory: [Double] = []
    var down: [Double] = [], up: [Double] = [], read: [Double] = [], write: [Double] = []
    var temp: [Double] = [], power: [Double] = []

    mutating func add(_ s: StatsSnapshot) {
        func push(_ a: inout [Double], _ v: Double) {
            a.append(v)
            if a.count > Self.length { a.removeFirst(a.count - Self.length) }
        }
        push(&cpu, s.cpu.total)
        push(&gpu, s.gpu.utilization)
        push(&memory, s.memory.usedFraction)
        push(&down, s.down)
        push(&up, s.up)
        push(&read, s.read)
        push(&write, s.write)
        if let t = s.hottestCPU { push(&temp, t) }
        push(&power, s.battery.systemPower)
    }
}

// MARK: - Choices

enum StatsTab: String, CaseIterable, Identifiable {
    case overview, cpu, gpu, memory, disk, network, battery, sensors, bluetooth
    var id: String { rawValue }
    var label: String {
        switch self {
        case .overview: "Overview"
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "Memory"
        case .disk: "Disk"
        case .network: "Network"
        case .battery: "Battery"
        case .sensors: "Sensors"
        case .bluetooth: "Bluetooth"
        }
    }
    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2.fill"
        case .cpu: "cpu"
        case .gpu: "cube.transparent"
        case .memory: "memorychip"
        case .disk: "internaldrive"
        case .network: "arrow.up.arrow.down"
        case .battery: "battery.75percent"
        case .sensors: "thermometer.medium"
        case .bluetooth: "headphones"
        }
    }
    var showsProcesses: Bool { [.cpu, .memory, .disk, .battery].contains(self) }
    var needsSensors: Bool { [.overview, .cpu, .gpu, .disk, .battery, .sensors].contains(self) }
}

nonisolated enum StatsInterval: String, Choice {
    case fast, normal, slow
    var label: String { ["Every second", "Every 2 seconds", "Every 5 seconds"][Self.allCases.firstIndex(of: self)!] }
    var seconds: Double { [1, 2, 5][Self.allCases.firstIndex(of: self)!] }
}

nonisolated enum TempUnit: String, Choice {
    case celsius, fahrenheit
    var label: String { self == .celsius ? "°C" : "°F" }
    func format(_ c: Double) -> String {
        self == .celsius ? "\(Int(c.rounded()))°" : "\(Int((c * 9 / 5 + 32).rounded()))°"
    }
}

// MARK: - Text output (CLI)

enum StatsText {
    static func plain(_ s: StatsSnapshot) -> String {
        var lines = [
            "CPU      \(pct(s.cpu.total))  (user \(pct(s.cpu.user)), system \(pct(s.cpu.system)); \(CPUReader.names.1.lowercased()) \(pct(s.cpu.efficiency)), \(CPUReader.names.0.lowercased()) \(pct(s.cpu.performance)))  load \(String(format: "%.2f %.2f %.2f", s.cpu.load.0, s.cpu.load.1, s.cpu.load.2))",
            "GPU      \(pct(s.gpu.utilization))  (\(s.gpu.model), \(s.gpu.cores) cores)",
            "Memory   \(Sys.bytes(s.memory.used)) of \(Sys.bytes(s.memory.total)) used  (app \(Sys.bytes(s.memory.app)), wired \(Sys.bytes(s.memory.wired)), compressed \(Sys.bytes(s.memory.compressed)); swap \(Sys.bytes(s.memory.swapUsed)); pressure \(s.memory.pressureLabel.lowercased()))",
        ]
        if let v = s.mainVolume { lines.append("Disk     \(Sys.bytes(v.free)) free of \(Sys.bytes(v.total))  (read \(Sys.rate(s.read)), write \(Sys.rate(s.write)))") }
        lines.append("Network  ↓ \(Sys.rate(s.down))  ↑ \(Sys.rate(s.up))  (\(s.network.kind) \(s.network.interface) \(s.network.localIP))")
        if s.battery.present {
            lines.append("Battery  \(pct(s.battery.percent)) \(s.battery.charging ? "charging" : s.battery.onAC ? "on power" : "on battery")  (health \(pct(s.battery.health)), \(s.battery.cycles) cycles; Mac drawing \(String(format: "%.1f", s.battery.systemPower)) W)")
        }
        if let t = s.hottestCPU { lines.append("Temp     CPU \(Int(t))°C" + (s.ssdTemp.map { ", SSD \(Int($0))°C" } ?? "")) }
        lines.append("Uptime   \(StatsFormat.duration(s.uptime))")
        lines.append("Top CPU  " + s.topCPU.prefix(5).map { "\($0.name) \(Int(($0.cpu * 100).rounded()))%" }.joined(separator: ", "))
        return lines.joined(separator: "\n")
    }

    static func json(_ s: StatsSnapshot) -> String {
        var o: [String: Any] = [
            "cpu": ["total": s.cpu.total, "user": s.cpu.user, "system": s.cpu.system, "efficiency": s.cpu.efficiency, "performance": s.cpu.performance,
                    "cores": s.cpu.cores, "load": [s.cpu.load.0, s.cpu.load.1, s.cpu.load.2], "model": CPUReader.model],
            "gpu": ["utilization": s.gpu.utilization, "renderer": s.gpu.renderer, "tiler": s.gpu.tiler, "model": s.gpu.model, "cores": s.gpu.cores],
            "memory": ["total": s.memory.total, "used": s.memory.used, "app": s.memory.app, "wired": s.memory.wired, "compressed": s.memory.compressed,
                       "cached": s.memory.cached, "swap": s.memory.swapUsed, "pressure": s.memory.pressureLabel.lowercased()],
            "disk": ["read": s.read, "write": s.write, "volumes": s.volumes.map { ["name": $0.name, "path": $0.path, "total": $0.total, "free": $0.free] }],
            "network": ["down": s.down, "up": s.up, "interface": s.network.interface, "kind": s.network.kind, "ip": s.network.localIP],
            "temperatures": Dictionary(s.temps.map { ($0.name, $0.value) }, uniquingKeysWith: { a, _ in a }),
            "fans": s.fans.map { ["rpm": $0.rpm, "min": $0.min, "max": $0.max] },
            "uptime": s.uptime,
            "top": s.topCPU.map { ["name": $0.name, "pid": Int($0.pid), "cpu": $0.cpu, "memory": $0.memory] },
        ]
        if s.battery.present {
            o["battery"] = ["percent": s.battery.percent, "charging": s.battery.charging, "onAC": s.battery.onAC, "cycles": s.battery.cycles,
                            "health": s.battery.health, "systemWatts": s.battery.systemPower, "adapterWatts": s.battery.adapterWatts]
        }
        let data = (try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    private static func pct(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
}

enum StatsFormat {
    static func duration(_ t: TimeInterval) -> String {
        let m = Int(t) / 60, h = m / 60, d = h / 24
        return d > 0 ? "\(d)d \(h % 24)h" : h > 0 ? "\(h)h \(m % 60)m" : "\(m)m"
    }
    static func minutes(_ m: Int) -> String { m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m" }
    static func pct(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
}

// MARK: - Menu bar readout

/// The compact readout in the menu bar, Stats-style: a tiny label over each value. Drawn as one
/// image, redrawn only when a value it shows changes.
final class StatsBar: NSObject {
    private var item: NSStatusItem?
    private var lastText = ""
    var onClick: (() -> Void)?

    static var needsSensors: Bool { Pref.bool(Pref.statsBarTemp) }

    func show(_ on: Bool) {
        if on, item == nil {
            let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            i.autosaveName = "NookStats"
            i.button?.target = self
            i.button?.action = #selector(clicked)
            i.button?.setAccessibilityLabel("Nook Stats")
            item = i
            lastText = ""
        } else if !on, let item {
            NSStatusBar.system.removeStatusItem(item)
            self.item = nil
        }
    }

    @objc private func clicked() { onClick?() }

    func update(_ s: StatsSnapshot) {
        guard let button = item?.button else { return }
        var parts: [(String, String)] = []
        if Pref.bool(Pref.statsBarCPU) { parts.append(("CPU", StatsFormat.pct(s.cpu.total))) }
        if Pref.bool(Pref.statsBarGPU) { parts.append(("GPU", StatsFormat.pct(s.gpu.utilization))) }
        if Pref.bool(Pref.statsBarRAM) { parts.append(("RAM", StatsFormat.pct(s.memory.usedFraction))) }
        if Pref.bool(Pref.statsBarTemp), let t = s.hottestCPU { parts.append(("TEMP", TempUnit.current(Pref.statsUnit).format(t))) }
        if Pref.bool(Pref.statsBarPower), s.battery.systemPower > 0 { parts.append(("POWER", String(format: "%.1fW", s.battery.systemPower))) }
        if Pref.bool(Pref.statsBarDisk), let v = s.mainVolume { parts.append(("SSD", StatsFormat.pct(v.used / max(v.total, 1)))) }
        var net: (String, String)?
        if Pref.bool(Pref.statsBarNet) { net = (Self.short(s.up), Self.short(s.down)) }
        let text = parts.map { $0.0 + $0.1 }.joined() + (net.map { $0.0 + $0.1 } ?? "")
        guard text != lastText else { return }
        lastText = text
        button.image = Self.render(parts, net: net)
        button.image?.isTemplate = true
    }

    private static func short(_ bps: Double) -> String {
        if bps < 1000 { return "0 KB/s" }
        if bps < 1_000_000 { return "\(Int(bps / 1000)) KB/s" }
        return String(format: "%.1f MB/s", bps / 1_000_000)
    }

    /// Tiny label above, value below; network as two stacked lines (↑ up, ↓ down).
    private static func render(_ parts: [(String, String)], net: (String, String)?) -> NSImage {
        let label: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 7, weight: .semibold), .foregroundColor: NSColor.black]
        let value: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.black]
        let small: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .semibold), .foregroundColor: NSColor.black]
        let gap: CGFloat = 7
        var widths = parts.map { max(($0.0 as NSString).size(withAttributes: label).width, ($0.1 as NSString).size(withAttributes: value).width) }
        let netWidth = net.map { max(("↑ " + $0.0 as NSString).size(withAttributes: small).width, ("↓ " + $0.1 as NSString).size(withAttributes: small).width) } ?? 0
        if net != nil { widths.append(netWidth) }
        let width = max(widths.reduce(0, +) + gap * CGFloat(max(widths.count - 1, 0)), 10)
        let height: CGFloat = 22
        return NSImage(size: NSSize(width: ceil(width), height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for (i, p) in parts.enumerated() {
                let w = widths[i]
                (p.0 as NSString).draw(at: NSPoint(x: x + (w - (p.0 as NSString).size(withAttributes: label).width) / 2, y: 13), withAttributes: label)
                (p.1 as NSString).draw(at: NSPoint(x: x + (w - (p.1 as NSString).size(withAttributes: value).width) / 2, y: -1), withAttributes: value)
                x += w + gap
            }
            if let net {
                ("↑ " + net.0 as NSString).draw(at: NSPoint(x: x, y: 10.5), withAttributes: small)
                ("↓ " + net.1 as NSString).draw(at: NSPoint(x: x, y: 0), withAttributes: small)
            }
            return true
        }
    }
}

// MARK: - Settings

private struct StatsSettingsPage: View {
    @AppStorage(Pref.statsShow) private var show = false
    @AppStorage(Pref.statsBar) private var bar = false
    @AppStorage(Pref.statsBarCPU) private var cpu = true
    @AppStorage(Pref.statsBarGPU) private var gpu = false
    @AppStorage(Pref.statsBarRAM) private var ram = true
    @AppStorage(Pref.statsBarNet) private var net = true
    @AppStorage(Pref.statsBarTemp) private var temp = false
    @AppStorage(Pref.statsBarPower) private var power = false
    @AppStorage(Pref.statsBarDisk) private var disk = false
    @AppStorage(Pref.statsBluetooth) private var bluetooth = false
    @AppStorage(Pref.statsPublicIP) private var publicIP = false

    var body: some View {
        Form {
            Section {
                Toggle("Show Stats in the folder", isOn: $show)
                ChoicePicker("Update", key: Pref.statsInterval, StatsInterval.self, segmented: false)
                ChoicePicker("Temperatures in", key: Pref.statsUnit, TempUnit.self)
            } footer: {
                Note("CPU, GPU, memory, disk, network, battery, temperatures, fans and Bluetooth batteries, with the processes behind each. Stats reads nothing unless its panel is open or the menu bar readout is on. Also: nook stats.")
            }
            Section {
                Toggle("Show a readout in the menu bar", isOn: $bar).disabled(!show)
                Group {
                    Toggle("CPU", isOn: $cpu)
                    Toggle("GPU", isOn: $gpu)
                    Toggle("Memory", isOn: $ram)
                    Toggle("Network speed", isOn: $net)
                    Toggle("CPU temperature", isOn: $temp)
                    Toggle("Power draw", isOn: $power)
                    Toggle("Disk space", isOn: $disk)
                }
                .disabled(!show || !bar)
            } header: {
                Text("Menu bar")
            } footer: {
                Note("The readout updates at the rate above, which costs a little battery all the time (most of it a tiny read every second or two). Click it to open Stats.")
            }
            Section("Extras") {
                Toggle("Bluetooth device batteries", isOn: $bluetooth)
                Toggle("Show my public IP address", isOn: $publicIP)
            }
            Section {
            } footer: {
                Note("Public IP asks api.ipify.org (it only echoes your address back), at most every 10 minutes and only while the Network page shows. Bluetooth asks macOS for permission the first time. Readings come straight from macOS, the same sources the open-source Stats app uses.")
            }
        }
    }
}
