import Foundation

// What Stats shows, whoever reads it.

extension Sys {
    static func bytes(_ n: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(max(0, n)), countStyle: .memory)
    }
    static func rate(_ bytesPerSecond: Double) -> String {
        bytesPerSecond < 1 ? "0 KB/s" : ByteCountFormatter.string(fromByteCount: Int64(bytesPerSecond), countStyle: .decimal) + "/s"
    }
}

nonisolated struct CPUReading: Sendable {
    /// 0…1 each.
    var user = 0.0, system = 0.0, idle = 1.0
    var cores: [Double] = []
    var efficiency = 0.0, performance = 0.0
    var load: (Double, Double, Double) = (0, 0, 0)
    var total: Double { user + system }
}

nonisolated struct MemoryReading: Sendable {
    var total = 0.0, app = 0.0, wired = 0.0, compressed = 0.0, cached = 0.0, free = 0.0
    var swapUsed = 0.0, swapTotal = 0.0
    /// 1 normal, 2 warning, 4 critical (the kernel's own level).
    var pressureLevel = 1
    var used: Double { app + wired + compressed }
    var usedFraction: Double { total > 0 ? used / total : 0 }
    var pressureLabel: String { pressureLevel >= 4 ? "Critical" : pressureLevel >= 2 ? "Warning" : "Normal" }
}

nonisolated struct GPUReading: Sendable {
    var model = "GPU", cores = 0
    var utilization = 0.0, renderer = 0.0, tiler = 0.0
    var memoryInUse = 0.0
}

nonisolated struct VolumeInfo: Sendable, Identifiable {
    var id: String { path }
    var name: String, path: String
    var total: Double, free: Double
    var used: Double { total - free }
}

nonisolated struct NetworkInfo: Sendable {
    var interface = "", kind = "", localIP = "", mac = ""
    var wifiRSSI: Int?, wifiRate: Double?, wifiChannel: Int?
}

nonisolated struct BatteryReading: Sendable {
    var present = false
    var percent = 0.0, charging = false, onAC = false, fullyCharged = false
    var source = "", timeLeft: Int?
    var cycles = 0, designCapacity = 0, maxCapacity = 0, currentCapacity = 0
    var voltage = 0.0, amperage = 0.0
    var adapterWatts = 0, adapterVoltage = 0.0, adapterCurrent = 0.0
    var systemPower = 0.0
    var notChargingReason = 0
    var health: Double { designCapacity > 0 ? Double(maxCapacity) / Double(designCapacity) : 0 }
    var power: Double { abs(voltage * amperage) }
}

nonisolated struct Sensor: Sendable, Identifiable, Hashable {
    var id: String { name }
    var name: String
    var value: Double
}

nonisolated struct FanReading: Sendable, Identifiable {
    var id: Int
    var rpm: Double, min: Double, max: Double
}

nonisolated struct ProcessUse: Sendable, Identifiable {
    var id: pid_t { pid }
    var pid: pid_t
    var name: String
    var cpu = 0.0
    var memory = 0.0
    var diskRead = 0.0, diskWrite = 0.0
    var energy = 0.0 // watts, from the kernel's billed energy
}

nonisolated struct PowerReading: Sendable {
    var cpuWatts = 0.0, gpuWatts = 0.0, aneWatts = 0.0, dramWatts = 0.0
    var eFreq = 0.0, pFreq = 0.0, gpuFreq = 0.0 // MHz
    var ane = 0.0 // 0…1, the Neural Engine's share of time busy (from its power)
}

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
    var power: PowerReading?
    var topCPU: [ProcessUse] = [], topMemory: [ProcessUse] = [], topDisk: [ProcessUse] = [], topEnergy: [ProcessUse] = []
    var bluetooth: [BluetoothDevice] = []

    var hottestCPU: Double? { temps.filter { $0.name.hasPrefix("CPU die") }.map(\.value).max() }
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
