import AppKit
import SwiftUI

/// The Stats panel: a tab strip (icons; the chosen one names itself) over one dense page.
struct StatsPanel: View {
    @Bindable var tool: StatsTool
    @Namespace private var tabs
    @AppStorage(Pref.statsUnit) private var unitRaw = TempUnit.celsius.rawValue
    @State private var direction: CGFloat = 1
    @Environment(\.panelWidth) private var width
    private var notch: Bool { width > 400 }

    private var s: StatsSnapshot { tool.now }
    private var h: StatsHistory { tool.history }
    var unit: TempUnit { TempUnit(rawValue: unitRaw) ?? .celsius }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            tabBar
            ScrollView {
                page
                    // Rings are stroked past their frames, and the scroll view clips at its edge.
                    .padding(.top, 5).padding(.horizontal, 2)
                    .id(tool.tab)
                    .transition(Motion.moves
                                ? .asymmetric(insertion: .offset(x: 18 * direction).combined(with: .opacity),
                                              removal: .offset(x: -18 * direction).combined(with: .opacity))
                                : .opacity)
            }
            .scrollBounceBehavior(.basedOnSize)
            // Over clear glass a permanent scroll bar lands on the numbers.
            .scrollIndicators(notch ? .never : .automatic)
            .padding(.top, -5).padding(.horizontal, -2)
            .frame(maxHeight: 470)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: width)
        .onAppear { tool.panelAppeared() }
        .pageKeys("stats", move: { by in
            let all = StatsTab.allCases, i = (all.firstIndex(of: tool.tab) ?? 0) + by
            guard all.indices.contains(i) else { return }
            direction = CGFloat(by)
            withAnimation(Motion.pop) { tool.tab = all[i] }
        })
        .onDisappear { tool.panelGone() }
    }

    // MARK: Tabs

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(StatsTab.allCases) { t in
                let on = tool.tab == t
                Button {
                    let all = StatsTab.allCases
                    direction = (all.firstIndex(of: t) ?? 0) >= (all.firstIndex(of: tool.tab) ?? 0) ? 1 : -1
                    withAnimation(Motion.pop) { tool.tab = t }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: t.symbol).font(.system(size: 11, weight: .semibold))
                        if on { Text(t.label).font(.system(size: 11, weight: .semibold, design: .rounded)).fixedSize() }
                    }
                    .foregroundStyle(on ? AnyShapeStyle(ToolInk(.primary, notch: .black)) : AnyShapeStyle(.secondary))
                    .padding(.horizontal, notch ? 12 : on ? 9 : 7)
                    .padding(.vertical, notch ? 8 : 5)
                    .frame(maxWidth: notch ? .infinity : nil)
                    .background {
                        if on { Capsule().fill(ToolInk(Color(nsColor: .windowBackgroundColor).opacity(0.7), notch: .white.opacity(0.92))).matchedGeometryEffect(id: "tab", in: tabs) }
                    }
                    .contentShape(.capsule)
                }
                .buttonStyle(PressableStyle(scale: 0.94))
                .help(t.label)
            }
        }
        .padding(3)
        .frame(maxWidth: .infinity)
        .background(.primary.opacity(0.085), in: .capsule)
    }

    @ViewBuilder private var page: some View {
        switch tool.tab {
        case .overview: overview
        case .cpu: cpu
        case .gpu: gpu
        case .memory: memory
        case .disk: disk
        case .network: network
        case .battery: battery
        case .sensors: sensors
        case .bluetooth: bluetooth
        }
    }

    // MARK: Overview

    private var overview: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                tileRing("CPU", s.cpu.total, .blue, sub: s.hottestCPU.map { unit.format($0) }) { pick(.cpu) }
                tileRing("GPU", s.gpu.utilization, .purple, sub: "\(s.gpu.cores) cores") { pick(.gpu) }
                tileRing("Memory", s.memory.usedFraction, pressureColor, sub: s.memory.pressureLabel) { pick(.memory) }
                tileRing("Disk", s.mainVolume.map { $0.used / max($0.total, 1) } ?? 0, .orange,
                         sub: s.mainVolume.map { Sys.bytes($0.free) + " free" }) { pick(.disk) }
            }
            Card {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Rate(symbol: "arrow.down", value: s.down, color: .blue)
                        Rate(symbol: "arrow.up", value: s.up, color: .red)
                    }
                    .frame(width: 104, alignment: .leading)
                    DualSpark(down: h.down, up: h.up).frame(height: 38)
                }
            }
            .onTapGesture { pick(.network) }
            HStack(spacing: 8) {
                if s.battery.present {
                    Card {
                        HStack(spacing: 10) {
                            BatteryGlyph(level: s.battery.percent, charging: s.battery.charging, plugged: s.battery.onAC).frame(width: 34, height: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(StatsFormat.pct(s.battery.percent)).font(.system(size: notch ? 19 : 15, weight: .semibold, design: notch ? .default : .rounded).monospacedDigit())
                                Text(batteryState).font(.system(size: notch ? 11.5 : 10)).foregroundStyle(ToolInk.quiet).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    .onTapGesture { pick(.battery) }
                }
                Card {
                    HStack(spacing: 10) {
                        Image(systemName: "thermometer.medium").font(.system(size: 15)).foregroundStyle(tempColor(s.hottestCPU))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.hottestCPU.map { unit.format($0) } ?? "–").font(.system(size: notch ? 19 : 15, weight: .semibold, design: notch ? .default : .rounded).monospacedDigit())
                            Text(s.ssdTemp.map { "CPU · SSD \(unit.format($0))" } ?? "CPU").font(.system(size: notch ? 11.5 : 10)).foregroundStyle(ToolInk.quiet).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .onTapGesture { pick(.sensors) }
            }
            HStack {
                Label("Up \(StatsFormat.duration(s.uptime))", systemImage: "clock")
                Spacer()
                if s.battery.systemPower > 0 { Label(String(format: "Mac drawing %.1f W", s.battery.systemPower), systemImage: "bolt") }
            }
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(ToolInk.quiet)
            .labelStyle(TightLabel())
        }
    }

    private func pick(_ t: StatsTab) {
        direction = 1
        withAnimation(Motion.pop) { tool.tab = t }
    }

    private func tileRing(_ title: String, _ v: Double, _ color: Color, sub: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if notch { tileLines(title, v, sub: sub) } else { VStack(spacing: 5) {
                Ring(value: v, color: color, size: 52, line: 5)
                Text(title).font(.system(size: 10.5, weight: .semibold))
                Text(sub ?? " ").font(.system(size: 9)).foregroundStyle(ToolInk.quiet).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(.primary.opacity(0.059), in: .rect(cornerRadius: 12, style: .continuous))
            .contentShape(.rect) }
        }
        .buttonStyle(PressableStyle(scale: 0.96))
    }

    /// The notch's own way of telling a level: the number, and the dial's lines.
    private func tileLines(_ title: String, _ v: Double, sub: String?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.78))
            Text(StatsFormat.pct(v)).lettered(30).monospacedDigit().padding(.top, 2)
            // It changes every two seconds, so it only moves when there is something to see, and briefly.
            LevelLines(value: v, count: 13, tall: 26).animation(Motion.hover, value: (v * 26).rounded()).padding(.top, 6)
            Text(sub ?? " ").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.78)).lineLimit(1).minimumScaleFactor(0.8).padding(.top, 7)
        }
        .padding(13).frame(maxWidth: .infinity, alignment: .leading).well(radius: 18)
    }

    // MARK: CPU

    private var cpu: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                Ring(value: s.cpu.efficiency, color: .teal, size: 50, line: 4, caption: CPUReader.names.1).frame(maxWidth: .infinity)
                Ring(value: s.cpu.total, color: .blue, size: 74, line: 7, caption: "Total").frame(maxWidth: .infinity)
                Ring(value: s.cpu.performance, color: .indigo, size: 50, line: 4, caption: CPUReader.names.0).frame(maxWidth: .infinity)
            }
            Header("Usage history")
            Spark(values: h.cpu, max: 1, color: .blue).frame(height: 44)
            CoreBars(cores: s.cpu.cores, efficiency: CPUReader.efficiencyCores)
            Header("Details")
            Group {
                StatRow("System", StatsFormat.pct(s.cpu.system), dot: .red)
                StatRow("User", StatsFormat.pct(s.cpu.user), dot: .blue)
                StatRow("Idle", StatsFormat.pct(s.cpu.idle), dot: .gray)
                StatRow("\(CPUReader.names.1) cores (\(CPUReader.efficiencyCount))", StatsFormat.pct(s.cpu.efficiency), dot: .teal)
                StatRow("\(CPUReader.names.0) cores (\(CPUReader.performanceCount))", StatsFormat.pct(s.cpu.performance), dot: .indigo)
                if let p = s.power, p.pFreq > 0 {
                    StatRow("\(CPUReader.names.1) frequency", "\(Int(p.eFreq)) MHz")
                    StatRow("\(CPUReader.names.0) frequency", "\(Int(p.pFreq)) MHz")
                }
                if let t = s.hottestCPU { StatRow("Temperature (hottest)", unit.format(t)) }
                StatRow("Load average", String(format: "%.2f · %.2f · %.2f", s.cpu.load.0, s.cpu.load.1, s.cpu.load.2))
                StatRow("Uptime", StatsFormat.duration(s.uptime))
                StatRow("Chip", CPUReader.model)
            }
            Header("Top processes")
            ProcessList(items: s.topCPU) { StatsFormat.pct($0.cpu) }
        }
    }

    // MARK: GPU

    private var gpu: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                Ring(value: s.gpu.renderer, color: .pink, size: 50, line: 4, caption: "Render").frame(maxWidth: .infinity)
                Ring(value: s.gpu.utilization, color: .purple, size: 74, line: 7, caption: "Usage").frame(maxWidth: .infinity)
                Ring(value: s.gpu.tiler, color: .orange, size: 50, line: 4, caption: "Tiler").frame(maxWidth: .infinity)
            }
            Header("Usage history")
            Spark(values: h.gpu, max: 1, color: .purple).frame(height: 44)
            Header("Details")
            StatRow("Model", s.gpu.model)
            StatRow("Cores", "\(s.gpu.cores)")
            StatRow("Usage", StatsFormat.pct(s.gpu.utilization), dot: .purple)
            StatRow("Render", StatsFormat.pct(s.gpu.renderer), dot: .pink)
            StatRow("Tiler", StatsFormat.pct(s.gpu.tiler), dot: .orange)
            StatRow("Memory in use", Sys.bytes(s.gpu.memoryInUse))
            if let p = s.power {
                if p.gpuFreq > 0 { StatRow("Frequency", "\(Int(p.gpuFreq)) MHz") }
                if p.gpuWatts > 0 { StatRow("Power", String(format: "%.2f W", p.gpuWatts)) }
            }
        }
    }

    // MARK: Memory

    private var pressureColor: Color { s.memory.pressureLevel >= 4 ? .red : s.memory.pressureLevel >= 2 ? .orange : .green }

    private var memory: some View {
        let m = s.memory
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                PressureGauge(level: m.pressureLevel).frame(maxWidth: .infinity)
                Ring(value: m.usedFraction, color: pressureColor, size: 74, line: 7, caption: "\(Sys.bytes(m.used)) used").frame(maxWidth: .infinity)
                Ring(value: m.swapTotal > 0 ? m.swapUsed / m.swapTotal : 0, color: .gray, size: 50, line: 4, caption: "Swap").frame(maxWidth: .infinity)
            }
            Header("Usage history")
            Spark(values: h.memory, max: 1, color: .green).frame(height: 44)
            SegmentBar(parts: [(m.app, .blue), (m.wired, .orange), (m.compressed, .purple)], total: m.total).frame(height: 8)
            Header("Details")
            StatRow("App memory", Sys.bytes(m.app), dot: .blue)
            StatRow("Wired", Sys.bytes(m.wired), dot: .orange)
            StatRow("Compressed", Sys.bytes(m.compressed), dot: .purple)
            StatRow("Cached files", Sys.bytes(m.cached), dot: .gray)
            StatRow("Free", Sys.bytes(m.free))
            StatRow("Total", Sys.bytes(m.total))
            StatRow("Swap used", Sys.bytes(m.swapUsed))
            StatRow("Pressure", m.pressureLabel)
            Header("Top processes")
            ProcessList(items: s.topMemory) { Sys.bytes($0.memory) }
        }
    }

    // MARK: Disk

    private var disk: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(s.volumes) { v in
                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: v.path == "/" ? "internaldrive.fill" : "externaldrive.fill").foregroundStyle(ToolInk.quiet)
                            Text(v.name).font(.system(size: 12.5, weight: .semibold))
                            Spacer()
                            Text(StatsFormat.pct(v.used / max(v.total, 1))).font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                        }
                        SegmentBar(parts: [(v.used, v.free / max(v.total, 1) < 0.1 ? .red : .orange)], total: v.total).frame(height: 6)
                        Text("\(Sys.bytes(v.free)) free of \(Sys.bytes(v.total))").font(.system(size: 10.5)).foregroundStyle(ToolInk.quiet)
                    }
                }
            }
            Header("Activity")
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Rate(symbol: "arrow.down.doc", value: s.read, color: .blue, label: "Read")
                    Rate(symbol: "arrow.up.doc", value: s.write, color: .red, label: "Write")
                }
                .frame(width: 128, alignment: .leading)
                DualSpark(down: h.read, up: h.write).frame(height: 40)
            }
            Header("Details")
            StatRow("Read since start-up", Sys.bytes(s.totalRead))
            StatRow("Written since start-up", Sys.bytes(s.totalWritten))
            if let t = s.ssdTemp { StatRow("SSD temperature", unit.format(t)) }
            Header("Top processes")
            if s.topDisk.isEmpty {
                Text("Nothing reading or writing right now.").font(.caption).foregroundStyle(ToolInk.quiet)
            }
            ProcessList(items: s.topDisk) { "↓\(Sys.rate($0.diskRead)) ↑\(Sys.rate($0.diskWrite))" }
        }
    }

    // MARK: Network

    private var network: some View {
        let n = s.network
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                BigRate(value: s.down, label: "Download", color: .blue).frame(maxWidth: .infinity)
                BigRate(value: s.up, label: "Upload", color: .red).frame(maxWidth: .infinity)
            }
            Header("Usage history")
            DualSpark(down: h.down, up: h.up).frame(height: 56)
            Header("Connection")
            StatRow("Status", n.interface.isEmpty ? "Offline" : "Connected", dot: n.interface.isEmpty ? .red : .green)
            StatRow("Interface", n.interface.isEmpty ? "–" : "\(n.kind) (\(n.interface))")
            if let rssi = n.wifiRSSI { StatRow("Wi-Fi signal", "\(rssi) dBm · \(signalWord(rssi))") }
            if let rate = n.wifiRate, rate > 0 { StatRow("Wi-Fi speed", "\(Int(rate)) Mb/s") }
            if let ch = n.wifiChannel { StatRow("Wi-Fi channel", "\(ch)") }
            StatRow("Local IP", n.localIP.isEmpty ? "–" : n.localIP)
            if Pref.bool(Pref.statsPublicIP) { StatRow("Public IP", tool.publicIP ?? "…") }
            if !n.mac.isEmpty { StatRow("Hardware address", n.mac) }
            Header("Since start-up")
            StatRow("Downloaded", Sys.bytes(s.totalDown), dot: .blue)
            StatRow("Uploaded", Sys.bytes(s.totalUp), dot: .red)
        }
    }

    private func signalWord(_ rssi: Int) -> String { rssi > -55 ? "excellent" : rssi > -67 ? "good" : rssi > -75 ? "fair" : "weak" }

    // MARK: Battery

    private var batteryState: String {
        let b = s.battery
        if b.charging { return b.timeLeft.map { "Charging · \(StatsFormat.minutes($0)) to full" } ?? "Charging" }
        if b.onAC { return b.fullyCharged ? "Charged" : "On hold (plugged in)" }
        return b.timeLeft.map { "\(StatsFormat.minutes($0)) left" } ?? "On battery"
    }

    @ViewBuilder private var battery: some View {
        let b = s.battery
        if !b.present {
            Text("This Mac has no battery.").font(.callout).foregroundStyle(ToolInk.quiet).padding(.vertical, 8)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 16) {
                    BatteryGlyph(level: b.percent, charging: b.charging, plugged: b.onAC).frame(width: 74, height: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(StatsFormat.pct(b.percent)).font(.system(size: 28, weight: .semibold, design: .rounded).monospacedDigit())
                            
                        Text(batteryState).font(.caption).foregroundStyle(ToolInk.quiet)
                    }
                    Spacer()
                }
                .padding(.vertical, 4)
                Header("Power draw")
                Spark(values: h.power, max: nil, color: .yellow).frame(height: 36)
                Header("Battery")
                StatRow("Source", b.source)
                StatRow("Health", "\(StatsFormat.pct(b.health))" + (b.health < 0.8 ? " · service soon" : ""), dot: b.health < 0.8 ? .orange : .green)
                StatRow("Charge cycles", "\(b.cycles)")
                StatRow("Capacity", "\(b.maxCapacity) of \(b.designCapacity) mAh")
                StatRow("Charge now", "\(b.currentCapacity) mAh")
                StatRow("Voltage", String(format: "%.2f V", b.voltage))
                StatRow("Current", String(format: "%.2f A", b.amperage))
                if b.power > 0.05 { StatRow("Battery power", String(format: "%.1f W", b.power)) }
                if b.systemPower > 0 { StatRow("Whole Mac drawing", String(format: "%.1f W", b.systemPower)) }
                if let t = s.batteryTemp { StatRow("Temperature", unit.format(t)) }
                if b.onAC {
                    Header("Power adapter")
                    StatRow("Adapter", b.adapterWatts > 0 ? "\(b.adapterWatts) W" : "Connected")
                    if b.adapterVoltage > 0 { StatRow("Voltage", String(format: "%.1f V", b.adapterVoltage)) }
                    if b.adapterCurrent > 0 { StatRow("Current", String(format: "%.2f A", b.adapterCurrent)) }
                    StatRow("Charging", b.charging ? "Yes" : b.fullyCharged ? "No · full" : "No · on hold to protect the battery")
                }
                Header("Using the most energy")
                if s.topEnergy.isEmpty { Text("Measuring…").font(.caption).foregroundStyle(ToolInk.quiet) }
                ProcessList(items: s.topEnergy) { String(format: "%.2f W", $0.energy) }
            }
        }
    }

    // MARK: Sensors

    @State private var allSensors = false

    private var sensors: some View {
        let grouped = sensorGroups
        return VStack(alignment: .leading, spacing: 10) {
            Header("Temperature history (hottest CPU)")
            Spark(values: h.temp, max: nil, color: .orange).frame(height: 40)
            ForEach(grouped, id: \.0) { group in
                Header(group.0)
                ForEach(group.1) { sensor in
                    StatRow(sensor.name, unit.format(sensor.value), dot: tempColor(sensor.value))
                }
            }
            if !s.fans.isEmpty {
                Header("Fans")
                ForEach(s.fans) { f in StatRow("Fan \(f.id + 1)", "\(Int(f.rpm)) rpm" + (f.max > 0 ? " of \(Int(f.max))" : "")) }
            } else {
                StatRow("Fans", "None (silent design)")
            }
            Button(allSensors ? "Fewer sensors" : "All \(s.temps.count) sensors") { withAnimation(Motion.layout) { allSensors.toggle() } }
                .buttonStyle(.plain).font(.caption.weight(.medium)).foregroundStyle(ToolInk.quiet)
        }
    }

    private var sensorGroups: [(String, [Sensor])] {
        let temps = s.temps
        let cpu = temps.filter { $0.name.hasPrefix("CPU die") }
        var summary: [Sensor] = []
        if !cpu.isEmpty {
            summary.append(Sensor(name: "CPU (hottest)", value: cpu.map(\.value).max() ?? 0))
            summary.append(Sensor(name: "CPU (average)", value: cpu.map(\.value).reduce(0, +) / Double(cpu.count)))
        }
        if let ssd = s.ssdTemp { summary.append(Sensor(name: "SSD", value: ssd)) }
        if let bat = s.batteryTemp { summary.append(Sensor(name: "Battery", value: bat)) }
        let soc = temps.filter { $0.name.hasPrefix("SoC") }
        if !soc.isEmpty { summary.append(Sensor(name: "Chip (average)", value: soc.map(\.value).reduce(0, +) / Double(soc.count))) }
        guard allSensors else { return [("Temperatures", summary)] }
        return [("Temperatures", summary), ("CPU cores", cpu), ("Chip", soc),
                ("Other", temps.filter { !$0.name.hasPrefix("CPU die") && !$0.name.hasPrefix("SoC") })].filter { !$0.1.isEmpty }
    }

    private func tempColor(_ t: Double?) -> Color {
        guard let t else { return .secondary }
        return t >= 90 ? .red : t >= 75 ? .orange : t >= 60 ? .yellow : .green
    }

    // MARK: Bluetooth

    @AppStorage(Pref.statsBluetooth) private var bluetoothOn = false

    @ViewBuilder private var bluetooth: some View {
        if !bluetoothOn {
            VStack(alignment: .leading, spacing: 8) {
                Text("See your connected Bluetooth devices and their batteries: AirPods (each bud and the case), keyboards, mice and trackpads.")
                    .font(.callout).foregroundStyle(ToolInk.quiet).fixedSize(horizontal: false, vertical: true)
                Button("Show Bluetooth batteries") { bluetoothOn = true }.buttonStyle(.glass)
                Text("macOS asks once for Bluetooth permission.").font(.caption).foregroundStyle(ToolInk.faint)
            }
            .padding(.vertical, 4)
        } else if s.bluetooth.isEmpty {
            Text("No Bluetooth devices connected.").font(.callout).foregroundStyle(ToolInk.quiet).padding(.vertical, 8)
        } else {
            VStack(spacing: 6) {
                ForEach(s.bluetooth) { d in
                    Card {
                        HStack {
                            Image(systemName: btSymbol(d.name)).foregroundStyle(ToolInk.quiet).frame(width: 18)
                            Text(d.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                            Spacer()
                            HStack(spacing: 8) {
                                if let l = d.left { BTLevel(label: "L", value: l) }
                                if let r = d.right { BTLevel(label: "R", value: r) }
                                if let c = d.caseLevel { BTLevel(label: "Case", value: c) }
                                if d.left == nil, d.right == nil, let b = d.battery { BTLevel(label: nil, value: b) }
                            }
                        }
                    }
                }
            }
        }
    }

    private func btSymbol(_ name: String) -> String {
        let n = name.lowercased()
        if n.contains("airpods") || n.contains("beats") || n.contains("buds") { return "airpods" }
        if n.contains("keyboard") { return "keyboard" }
        if n.contains("mouse") { return "computermouse" }
        if n.contains("trackpad") { return "rectangle.and.hand.point.up.left" }
        return "dot.radiowaves.left.and.right"
    }
}

// MARK: - Pieces

private struct Ring: View {
    var value: Double
    var color: Color
    var size: CGFloat
    var line: CGFloat
    var caption: String?

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle().stroke(.primary.opacity(0.14), lineWidth: line)
                Circle()
                    .trim(from: 0, to: min(max(value, 0), 1))
                    .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(StatsFormat.pct(value))
                    .font(.system(size: size * 0.24, weight: .semibold, design: .rounded).monospacedDigit())
                    
            }
            .frame(width: size, height: size)
            .animation(Motion.tick, value: value)
            if let caption {
                Text(caption).font(.system(size: 10, weight: .medium)).foregroundStyle(ToolInk.quiet).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
    }
}

/// Memory pressure as a half dial, like Activity Monitor's graph colours.
private struct PressureGauge: View {
    var level: Int
    var body: some View {
        let v = level >= 4 ? 0.9 : level >= 2 ? 0.55 : 0.2
        let color: Color = level >= 4 ? .red : level >= 2 ? .orange : .green
        VStack(spacing: 4) {
            ZStack {
                Circle().trim(from: 0.5, to: 1).stroke(.primary.opacity(0.14), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                Circle().trim(from: 0.5, to: 0.5 + v / 2).stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
            }
            // Half the ring, with room for its round ends and stroke.
            .frame(width: 50, height: 50)
            .frame(width: 56, height: 32, alignment: .top)
            .padding(.top, 8)
            .animation(Motion.tick, value: level)
            Text(level >= 4 ? "Critical" : level >= 2 ? "Warning" : "Normal").font(.system(size: 10, weight: .medium)).foregroundStyle(ToolInk.quiet)
            Text("Pressure").font(.system(size: 9)).foregroundStyle(ToolInk.faint)
        }
    }
}

private struct Header: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        HStack(spacing: 6) {
            Text(text.uppercased()).font(.system(size: 9, weight: .semibold)).tracking(0.6).foregroundStyle(ToolInk.faint).fixedSize()
            Rectangle().fill(.primary.opacity(0.14)).frame(height: 0.5)
        }
        .padding(.top, 2)
    }
}

private struct StatRow: View {
    var label: String, value: String, dot: Color?
    init(_ label: String, _ value: String, dot: Color? = nil) {
        self.label = label
        self.value = value
        self.dot = dot
    }
    var body: some View {
        HStack(spacing: 6) {
            if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
            Text(label).foregroundStyle(ToolInk.quiet).lineLimit(1)
            Spacer(minLength: 8)
            Text(value).fontWeight(.medium).monospacedDigit().lineLimit(1)
        }
        .font(.system(size: 11.5))
    }
}

private struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.panelWidth) private var width
    var body: some View {
        content
            .padding(width > 400 ? 13 : 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(width > 400 ? 0.10 : 0.059), in: .rect(cornerRadius: width > 400 ? 18 : 12, style: .continuous))
            .contentShape(.rect)
    }
}

/// A filled line of recent values.
private struct Spark: View {
    var values: [Double]
    var max: Double?
    var color: Color

    var body: some View {
        Canvas { ctx, size in
            guard values.count > 1 else { return }
            let top = Swift.max(max ?? (values.max() ?? 1) * 1.15, 0.0001)
            let step = size.width / CGFloat(StatsHistory.length - 1)
            let x0 = size.width - step * CGFloat(values.count - 1)
            var line = Path()
            for (i, v) in values.enumerated() {
                let p = CGPoint(x: x0 + step * CGFloat(i), y: size.height * (1 - CGFloat(Swift.min(v / top, 1))))
                i == 0 ? line.move(to: p) : line.addLine(to: p)
            }
            var fill = line
            fill.addLine(to: CGPoint(x: size.width, y: size.height))
            fill.addLine(to: CGPoint(x: x0, y: size.height))
            fill.closeSubpath()
            ctx.fill(fill, with: .linearGradient(Gradient(colors: [color.opacity(0.35), color.opacity(0.04)]),
                                                 startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            ctx.stroke(line, with: .color(color), lineWidth: 1.3)
        }
        .background(.primary.opacity(0.043), in: .rect(cornerRadius: 8, style: .continuous))
        .clipShape(.rect(cornerRadius: 8, style: .continuous))
    }
}

/// Download below the middle line, upload above, on one shared scale (like Stats' network chart).
private struct DualSpark: View {
    var down: [Double]
    var up: [Double]

    var body: some View {
        Canvas { ctx, size in
            let top = Swift.max((down + up).max() ?? 0, 1024)
            let mid = size.height / 2
            let step = size.width / CGFloat(StatsHistory.length - 1)
            func draw(_ values: [Double], _ color: Color, _ sign: CGFloat) {
                guard values.count > 1 else { return }
                let x0 = size.width - step * CGFloat(values.count - 1)
                var p = Path()
                p.move(to: CGPoint(x: x0, y: mid))
                for (i, v) in values.enumerated() {
                    p.addLine(to: CGPoint(x: x0 + step * CGFloat(i), y: mid - sign * (mid - 1) * CGFloat(Swift.min(v / top, 1))))
                }
                p.addLine(to: CGPoint(x: size.width, y: mid))
                p.closeSubpath()
                ctx.fill(p, with: .color(color.opacity(0.55)))
            }
            draw(up, .red, 1)
            draw(down, .blue, -1)
            ctx.fill(Path(CGRect(x: 0, y: mid - 0.25, width: size.width, height: 0.5)), with: .color(.secondary.opacity(0.4)))
        }
        .background(.primary.opacity(0.043), in: .rect(cornerRadius: 8, style: .continuous))
        .clipShape(.rect(cornerRadius: 8, style: .continuous))
    }
}

private struct CoreBars: View {
    var cores: [Double]
    var efficiency: Set<Int>
    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(Array(cores.enumerated()), id: \.offset) { i, v in
                let color: Color = efficiency.contains(i) ? .teal : .indigo
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 2.5).fill(.primary.opacity(0.102))
                    RoundedRectangle(cornerRadius: 2.5).fill(color).frame(height: Swift.max(2, 26 * v))
                }
                .frame(height: 26)
                .animation(Motion.tick, value: v)
                .help("Core \(i + 1) (\(efficiency.contains(i) ? CPUReader.names.1 : CPUReader.names.0)): \(StatsFormat.pct(v))")
            }
        }
    }
}

private struct SegmentBar: View {
    var parts: [(Double, Color)]
    var total: Double
    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 1) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                    Rectangle().fill(p.1).frame(width: geo.size.width * CGFloat(p.0 / Swift.max(total, 1)))
                }
                Spacer(minLength: 0)
            }
            .background(.primary.opacity(0.102))
            .clipShape(.capsule)
        }
        .animation(Motion.tick, value: parts.map(\.0))
    }
}

private struct Rate: View {
    var symbol: String, value: Double, color: Color
    var label: String?
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(color).frame(width: 14)
            if let label { Text(label).font(.system(size: 10.5)).foregroundStyle(ToolInk.quiet) }
            Text(Sys.rate(value)).font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
        }
    }
}

private struct BigRate: View {
    var value: Double, label: String, color: Color
    var body: some View {
        VStack(spacing: 2) {
            Text(Sys.rate(value)).font(.system(size: 20, weight: .semibold, design: .rounded).monospacedDigit())
            HStack(spacing: 4) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(label).font(.system(size: 10.5)).foregroundStyle(ToolInk.quiet)
            }
        }
    }
}

private struct BatteryGlyph: View {
    var level: Double, charging: Bool, plugged: Bool
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            HStack(spacing: w * 0.03) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: h * 0.28).stroke(.secondary, lineWidth: 1.2)
                    RoundedRectangle(cornerRadius: h * 0.2)
                        .fill((level < 0.2 && !plugged ? Color.red : charging ? Color.green : Color.primary.opacity(0.75)))
                        .frame(width: Swift.max(2, (w * 0.9 - 4) * level))
                        .padding(2)
                    if charging || plugged {
                        Image(systemName: charging ? "bolt.fill" : "powerplug.fill")
                            .font(.system(size: h * 0.55, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(width: w * 0.9)
                RoundedRectangle(cornerRadius: 1).fill(.secondary).frame(width: w * 0.05, height: h * 0.4)
            }
        }
        .animation(Motion.tick, value: level)
    }
}

private struct BTLevel: View {
    var label: String?
    var value: Int
    var body: some View {
        HStack(spacing: 3) {
            if let label { Text(label).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(ToolInk.faint) }
            Text("\(value)%").font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(value <= 20 ? AnyShapeStyle(Color.red) : AnyShapeStyle(.primary))
        }
    }
}

/// Top processes: name (with the app's icon), the figure, and a right-click to quit or pause.
private struct ProcessList: View {
    var items: [ProcessUse]
    var value: (ProcessUse) -> String

    var body: some View {
        VStack(spacing: 3) {
            ForEach(items) { p in
                let app = NSRunningApplication(processIdentifier: p.pid)
                HStack(spacing: 7) {
                    Group {
                        if let icon = app?.icon { Image(nsImage: icon).resizable() } else { Image(systemName: "gearshape").resizable().scaledToFit().foregroundStyle(ToolInk.faint) }
                    }
                    .frame(width: 14, height: 14)
                    Text(p.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 6)
                    Text(value(p)).fontWeight(.medium).monospacedDigit().lineLimit(1)
                }
                .font(.system(size: 11.5))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .contextMenu {
                    if let app, app.activationPolicy == .regular {
                        Button("Quit \(p.name)") { app.terminate() }
                    } else if kill(p.pid, 0) == 0 {
                        Button("End process \(p.name)") { kill(p.pid, SIGTERM) }
                    } else {
                        Text("A macOS process: only macOS can stop it.")
                    }
                }
            }
        }
    }
}
