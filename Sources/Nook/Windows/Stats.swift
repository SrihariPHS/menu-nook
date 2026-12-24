import AppKit
import NookCore

// Everything Stats shows, read by Windows. The panel it is shown in is the Mac's.

nonisolated enum Sys {}
nonisolated enum CPUReader {
    private static let about: [String: Any] = MainActor.assumeIsolated { Windows.values("stats.about") }
    static var model: String { about.text("cpu") ?? "Processor" }
    static var performanceCount: Int { about.whole("performance") ?? ProcessInfo.processInfo.processorCount }
    static var efficiencyCount: Int { about.whole("efficiency") ?? 0 }
    static let names = ("Performance", "Efficiency")
    static var efficiencyCores: Set<Int> { Set((about["efficiencyCores"] as? [NSNumber] ?? []).map(\.intValue)) }
}
nonisolated enum NSRunningApplicationName { static func update(_ apps: [pid_t: String]) {} }
nonisolated enum Procs {
    static func all() -> [pid_t] { [] }
    static func path(_ pid: pid_t) -> String { "" }
}
nonisolated final class StatsSampler: @unchecked Sendable {
    let queue = DispatchQueue.main
    func sample(_ needs: StatsNeeds) -> StatsSnapshot {
        let v = MainActor.assumeIsolated { Windows.values("stats.sample", ["processes": needs.processes, "sensors": needs.sensors, "slow": needs.slow, "bluetooth": needs.bluetooth]) }
        var s = StatsSnapshot()
        func n(_ d: [String: Any], _ k: String) -> Double { d.number(k) ?? 0 }
        func part(_ k: String) -> [String: Any] { v[k] as? [String: Any] ?? [:] }
        func uses(_ k: String) -> [ProcessUse] { (v[k] as? [[String: Any]] ?? []).map { ProcessUse(pid: pid_t($0.whole("pid") ?? 0), name: $0.text("name") ?? "", cpu: n($0, "cpu"), memory: n($0, "memory"), diskRead: n($0, "read"), diskWrite: n($0, "write"), energy: n($0, "energy")) } }
        let c = part("cpu"), m = part("memory"), g = part("gpu"), b = part("battery"), w = part("network")
        s.cpu = CPUReading(user: n(c, "user"), system: n(c, "system"), idle: n(c, "idle"), cores: (c["cores"] as? [NSNumber] ?? []).map(\.doubleValue), efficiency: n(c, "efficiency"), performance: n(c, "performance"), load: (n(c, "load1"), n(c, "load5"), n(c, "load15")))
        s.uptime = n(v, "uptime")
        s.memory = MemoryReading(total: n(m, "total"), app: n(m, "app"), wired: n(m, "wired"), compressed: n(m, "compressed"), cached: n(m, "cached"), free: n(m, "free"), swapUsed: n(m, "swapUsed"), swapTotal: n(m, "swapTotal"), pressureLevel: m.whole("pressure") ?? 1)
        s.gpu = GPUReading(model: g.text("model") ?? "GPU", cores: 0, utilization: n(g, "use"), renderer: n(g, "renderer"), tiler: 0, memoryInUse: n(g, "memory"))
        s.battery.present = b.yes("present"); s.battery.percent = n(b, "percent"); s.battery.charging = b.yes("charging"); s.battery.onAC = b.yes("onAC"); s.battery.fullyCharged = b.yes("full"); s.battery.source = b.text("source") ?? ""; s.battery.timeLeft = b.whole("timeLeft")
        s.battery.cycles = b.whole("cycles") ?? 0; s.battery.designCapacity = b.whole("design") ?? 0; s.battery.maxCapacity = b.whole("max") ?? 0; s.battery.currentCapacity = b.whole("current") ?? 0; s.battery.voltage = n(b, "voltage"); s.battery.amperage = n(b, "amperage"); s.battery.systemPower = n(b, "systemPower")
        (s.down, s.up, s.totalDown, s.totalUp) = (n(v, "down"), n(v, "up"), n(v, "totalDown"), n(v, "totalUp"))
        (s.read, s.write, s.totalRead, s.totalWritten) = (n(v, "read"), n(v, "write"), n(v, "totalRead"), n(v, "totalWritten"))
        s.volumes = (v["volumes"] as? [[String: Any]] ?? []).map { VolumeInfo(name: $0.text("name") ?? "", path: $0.text("path") ?? "", total: n($0, "total"), free: n($0, "free")) }
        s.network = NetworkInfo(interface: w.text("interface") ?? "", kind: w.text("kind") ?? "", localIP: w.text("ip") ?? "", mac: w.text("mac") ?? "", wifiRSSI: w.whole("rssi"), wifiRate: w.number("rate"), wifiChannel: w.whole("channel"))
        s.temps = (v["temps"] as? [[String: Any]] ?? []).map { Sensor(name: $0.text("name") ?? "", value: n($0, "value")) }
        s.fans = (v["fans"] as? [[String: Any]] ?? []).enumerated().map { FanReading(id: $0.offset, rpm: n($0.element, "rpm"), min: n($0.element, "min"), max: n($0.element, "max")) }
        (s.topCPU, s.topMemory, s.topDisk, s.topEnergy) = (uses("topCPU"), uses("topMemory"), uses("topDisk"), uses("topEnergy"))
        s.bluetooth = (v["bluetooth"] as? [[String: Any]] ?? []).map { BluetoothDevice(name: $0.text("name") ?? "", address: $0.text("address") ?? "", battery: $0.whole("battery")) }
        return s
    }
}
