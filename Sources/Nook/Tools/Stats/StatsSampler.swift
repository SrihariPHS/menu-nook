import AppKit
import Foundation
import IOBluetooth

/// One reading of everything, made off the main thread.
nonisolated struct StatsSnapshot: Sendable {
    var at = Date()
    var cpu = CPUReading()
    var uptime: TimeInterval = 0
    var memory = MemoryReading()
    var gpu = GPUReading()
    var battery = BatteryReading()
    var down = 0.0, up = 0.0, totalDown = 0.0, totalUp = 0.0
    var read = 0.0, write = 0.0, totalRead = 0.0, totalWritten = 0.0
    var volumes: [VolumeInfo] = []
    var network = NetworkInfo()
    var temps: [Sensor] = []
    var fans: [FanReading] = []
    var power: PowerReader.Reading?
    var topCPU: [ProcessUse] = [], topMemory: [ProcessUse] = [], topDisk: [ProcessUse] = [], topEnergy: [ProcessUse] = []
    var bluetooth: [BluetoothDevice] = []

    var hottestCPU: Double? { SensorReader.hottestCPU(temps) }
    var ssdTemp: Double? { temps.first { $0.name.contains("SSD") }?.value }
    var batteryTemp: Double? { temps.first { $0.name == "Battery" }?.value }
    var mainVolume: VolumeInfo? { volumes.first { $0.path == "/" } ?? volumes.first }
}

nonisolated struct BluetoothDevice: Sendable, Identifiable, Hashable {
    var id: String { address }
    var name: String, address: String
    var battery: Int?, left: Int?, right: Int?, caseLevel: Int?
}

/// What to read on a tick: the cheap parts always, the rest only when on screen.
nonisolated struct StatsNeeds: Sendable {
    var processes = false
    var sensors = true
    var slow = false // volumes, network details, Bluetooth: every 10 s
    var bluetooth = false
}

/// Keeps the previous counters (CPU ticks, bytes, per-process totals) between ticks. Used only
/// on its own serial queue.
nonisolated final class StatsSampler: @unchecked Sendable {
    let queue = DispatchQueue(label: "nook.stats", qos: .utility)
    private var ticks: [CPUReader.Ticks] = []
    private var disk: (UInt64, UInt64)?
    private var net: (UInt64, UInt64)?
    private var procs: [pid_t: ProcessReader.Totals] = [:]
    private var lastAt: Date?, tempsAt: Date?
    private var procsAt: Date?
    private var powerReader: PowerReader?
    private var power: PowerReader {
        if let powerReader { return powerReader }
        let p = PowerReader()
        powerReader = p
        return p
    }
    private var cached = StatsSnapshot()

    func sample(_ needs: StatsNeeds) -> StatsSnapshot {
        var s = cached
        let now = Date()
        let seconds = lastAt.map { now.timeIntervalSince($0) } ?? 0
        lastAt = now
        s.at = now

        let t = CPUReader.ticks()
        if !ticks.isEmpty { s.cpu = CPUReader.reading(from: ticks, to: t) }
        ticks = t
        s.uptime = CPUReader.uptime
        s.memory = MemoryReader.read()
        s.gpu = GPUReader.read()
        s.battery = BatteryReader.read()

        let d = DiskReader.counters()
        if let disk, seconds > 0 {
            s.read = Double(d.0 &- disk.0) / seconds
            s.write = Double(d.1 &- disk.1) / seconds
        }
        disk = (d.read, d.write)
        s.totalRead = Double(d.read)
        s.totalWritten = Double(d.write)

        let n = NetworkReader.counters()
        if let net, seconds > 0 {
            s.down = Double(n.0 &- net.0) / seconds
            s.up = Double(n.1 &- net.1) / seconds
        }
        net = (n.down, n.up)
        s.totalDown = Double(n.down)
        s.totalUp = Double(n.up)

        if needs.sensors {
            // Asking every temperature sensor is by far the dearest thing here, and they change slowly.
            if tempsAt.map({ now.timeIntervalSince($0) >= 9 }) ?? true {
                s.temps = SensorReader.temperatures()
                s.fans = SMC.fans()
                tempsAt = now
            }
            s.power = power.read()
        }
        if needs.slow || s.volumes.isEmpty {
            s.volumes = DiskReader.volumes()
            s.network = NetworkReader.info()
            if needs.bluetooth { s.bluetooth = Bluetooth.devices() }
        }
        if needs.processes { processes(into: &s, now: now) } else { procs = [:]; procsAt = nil }
        cached = s
        return s
    }

    private func processes(into s: inout StatsSnapshot, now: Date) {
        let totals = ProcessReader.totals()
        let seconds = procsAt.map { now.timeIntervalSince($0) } ?? 0
        defer { procs = totals; procsAt = now }
        guard seconds > 0 else { return }
        var all = ProcessReader.usage(from: procs, to: totals, seconds: seconds)
        all += ProcessReader.others(skipping: Set(totals.keys))
        for i in all.indices where all[i].name.isEmpty { all[i].name = ProcessReader.name(all[i].pid) }
        s.topCPU = Array(all.sorted { $0.cpu > $1.cpu }.prefix(8))
        s.topMemory = Array(all.sorted { $0.memory > $1.memory }.prefix(8))
        s.topDisk = Array(all.filter { $0.diskRead + $0.diskWrite > 0 }.sorted { $0.diskRead + $0.diskWrite > $1.diskRead + $1.diskWrite }.prefix(8))
        s.topEnergy = Array(all.filter { $0.energy > 0 }.sorted { $0.energy > $1.energy }.prefix(8))
    }
}

// MARK: - Bluetooth

nonisolated enum Bluetooth {
    /// Connected devices and their batteries: Apple keyboards, mice and trackpads report through
    /// IOKit; AirPods and Beats through the Bluetooth device itself (left, right, case).
    static func devices() -> [BluetoothDevice] {
        var hid: [String: Int] = [:]
        for s in Sys.services("AppleDeviceManagementHIDEventService") {
            if let name = s["Product"] as? String, let level = s["BatteryPercent"] as? Int { hid[name] = level }
        }
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        return paired.filter { $0.isConnected() }.map { d in
            let name = d.name ?? d.addressString ?? "Device"
            var dev = BluetoothDevice(name: name, address: d.addressString ?? name)
            dev.battery = hid[name] ?? level(d, "batteryPercentSingle") ?? level(d, "batteryPercentCombined")
            dev.left = level(d, "batteryPercentLeft")
            dev.right = level(d, "batteryPercentRight")
            dev.caseLevel = level(d, "batteryPercentCase")
            return dev
        }
    }

    /// AirPods levels are methods IOBluetooth doesn't publish; asked for only if present.
    private static func level(_ d: IOBluetoothDevice, _ selector: String) -> Int? {
        let sel = NSSelectorFromString(selector)
        guard d.responds(to: sel), let imp = d.method(for: sel) else { return nil }
        typealias Getter = @convention(c) (AnyObject, Selector) -> UInt8
        let v = Int(unsafeBitCast(imp, to: Getter.self)(d, sel))
        return v > 0 && v <= 100 ? v : nil
    }
}
