import Darwin
import Foundation
import IOKit
import IOKit.ps

// Everything Stats shows, read straight from macOS as your own user: no admin, no helper, no
// network. Ideas and private-API shapes learned from the open-source Stats app (exelban/Stats,
// MIT) and macmon (vladkens/macmon, MIT); the code here is Nook's own.
//
// Battery: nothing here runs on its own. A reader runs only when Stats samples, which happens
// only while its panel is on screen or you've put a readout in the menu bar.

// MARK: - Small helpers

nonisolated enum Sys {
    static func int(_ name: String) -> Int? {
        var v = 0, size = MemoryLayout<Int>.size
        return sysctlbyname(name, &v, &size, nil, 0) == 0 ? v : nil
    }
    static func int32(_ name: String) -> Int32? {
        var v: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &v, &size, nil, 0) == 0 ? v : nil
    }
    static func string(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        return sysctlbyname(name, &buf, &size, nil, 0) == 0 ? Procs.decoded(buf) : nil
    }

    /// Properties of every IOKit service of a class.
    static func services(_ cls: String) -> [[String: Any]] {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(cls), &iter) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iter) }
        var out: [[String: Any]] = []
        var s = IOIteratorNext(iter)
        while s != 0 {
            var props: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(s, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS, let d = props?.takeRetainedValue() as? [String: Any] {
                out.append(d)
            }
            IOObjectRelease(s)
            s = IOIteratorNext(iter)
        }
        return out
    }

    static func bytes(_ n: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(max(0, n)), countStyle: .memory)
    }
    static func rate(_ bytesPerSecond: Double) -> String {
        bytesPerSecond < 1 ? "0 KB/s" : ByteCountFormatter.string(fromByteCount: Int64(bytesPerSecond), countStyle: .decimal) + "/s"
    }
}

// MARK: - CPU

nonisolated struct CPUReading: Sendable {
    /// 0…1 each.
    var user = 0.0, system = 0.0, idle = 1.0
    var cores: [Double] = []
    var efficiency = 0.0, performance = 0.0
    var load: (Double, Double, Double) = (0, 0, 0)
    var total: Double { user + system }
}

nonisolated enum CPUReader {
    struct Ticks: Sendable { var user, system, idle, nice: UInt64 }

    static let model = Sys.string("machdep.cpu.brand_string") ?? "Apple silicon"
    static let performanceCount = Sys.int("hw.perflevel0.logicalcpu") ?? 0
    static let efficiencyCount = Sys.int("hw.perflevel1.logicalcpu") ?? 0
    static let names = (Sys.string("hw.perflevel0.name") ?? "Performance", Sys.string("hw.perflevel1.name") ?? "Efficiency")

    /// Which logical CPUs are efficiency cores, from the device tree ("cluster-type" E or P).
    static let efficiencyCores: Set<Int> = {
        var set = Set<Int>()
        var iter: io_iterator_t = 0
        guard let match = IOServiceNameMatching("cpus") as NSMutableDictionary?,
              IOServiceGetMatchingServices(kIOMainPortDefault, match, &iter) == KERN_SUCCESS else { return set }
        defer { IOObjectRelease(iter) }
        let parent = IOIteratorNext(iter)
        defer { IOObjectRelease(parent) }
        var children: io_iterator_t = 0
        guard parent != 0, IORegistryEntryGetChildIterator(parent, kIODeviceTreePlane, &children) == KERN_SUCCESS else { return set }
        defer { IOObjectRelease(children) }
        var c = IOIteratorNext(children)
        while c != 0 {
            let type = IORegistryEntryCreateCFProperty(c, "cluster-type" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data
            let id = IORegistryEntryCreateCFProperty(c, "logical-cpu-id" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber
            if let type, let id, type.first == UInt8(ascii: "E") { set.insert(id.intValue) }
            IOObjectRelease(c)
            c = IOIteratorNext(children)
        }
        // No device tree answer: Apple silicon numbers the efficiency cores first.
        return set.isEmpty ? Set(0..<efficiencyCount) : set
    }()

    static func ticks() -> [Ticks] {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS, let info else { return [] }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride)) }
        return (0..<Int(count)).map { i in
            let b = i * Int(CPU_STATE_MAX)
            return Ticks(user: UInt64(UInt32(bitPattern: info[b + Int(CPU_STATE_USER)])),
                         system: UInt64(UInt32(bitPattern: info[b + Int(CPU_STATE_SYSTEM)])),
                         idle: UInt64(UInt32(bitPattern: info[b + Int(CPU_STATE_IDLE)])),
                         nice: UInt64(UInt32(bitPattern: info[b + Int(CPU_STATE_NICE)])))
        }
    }

    static func reading(from a: [Ticks], to b: [Ticks]) -> CPUReading {
        var r = CPUReading()
        guard a.count == b.count, !a.isEmpty else { return r }
        var u = 0.0, s = 0.0, i = 0.0
        var eSum = 0.0, pSum = 0.0, eN = 0.0, pN = 0.0
        for (k, (x, y)) in zip(a, b).enumerated() {
            let du = Double(y.user &- x.user) + Double(y.nice &- x.nice), ds = Double(y.system &- x.system), di = Double(y.idle &- x.idle)
            let t = max(du + ds + di, 1)
            u += du; s += ds; i += di
            let busy = (du + ds) / t
            r.cores.append(busy)
            if efficiencyCores.contains(k) { eSum += busy; eN += 1 } else { pSum += busy; pN += 1 }
        }
        let t = max(u + s + i, 1)
        r.user = u / t; r.system = s / t; r.idle = i / t
        r.efficiency = eN > 0 ? eSum / eN : 0
        r.performance = pN > 0 ? pSum / pN : 0
        var l = [Double](repeating: 0, count: 3)
        getloadavg(&l, 3)
        r.load = (l[0], l[1], l[2])
        return r
    }

    static var uptime: TimeInterval {
        var tv = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &tv, &size, nil, 0) == 0 else { return 0 }
        return Date().timeIntervalSince1970 - Double(tv.tv_sec)
    }
}

// MARK: - Memory

nonisolated struct MemoryReading: Sendable {
    var total = 0.0, app = 0.0, wired = 0.0, compressed = 0.0, cached = 0.0, free = 0.0
    var swapUsed = 0.0, swapTotal = 0.0
    /// 1 normal, 2 warning, 4 critical (the kernel's own level).
    var pressureLevel = 1
    var used: Double { app + wired + compressed }
    var usedFraction: Double { total > 0 ? used / total : 0 }
    var pressureLabel: String { pressureLevel >= 4 ? "Critical" : pressureLevel >= 2 ? "Warning" : "Normal" }
}

nonisolated enum MemoryReader {
    static let total = Double(Sys.int("hw.memsize") ?? 0)

    /// Activity Monitor's sums: Memory Used = App + Wired + Compressed.
    static func read() -> MemoryReading {
        var r = MemoryReading(total: total)
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard ok == KERN_SUCCESS else { return r }
        let page = Double(Sys.int("hw.pagesize") ?? 16384)
        r.app = Double(Int64(stats.internal_page_count) - Int64(stats.purgeable_count)) * page
        r.wired = Double(stats.wire_count) * page
        r.compressed = Double(stats.compressor_page_count) * page
        r.cached = Double(stats.external_page_count + stats.purgeable_count) * page
        r.free = max(0, total - r.used)
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 {
            r.swapUsed = Double(swap.xsu_used)
            r.swapTotal = Double(swap.xsu_total)
        }
        r.pressureLevel = Int(Sys.int32("kern.memorystatus_vm_pressure_level") ?? 1)
        return r
    }
}

// MARK: - GPU

nonisolated struct GPUReading: Sendable {
    var model = "GPU", cores = 0
    var utilization = 0.0, renderer = 0.0, tiler = 0.0
    var memoryInUse = 0.0
}

nonisolated enum GPUReader {
    /// The graphics service, its name and its core count, found once: only its statistics change.
    nonisolated(unsafe) private static var found: (service: io_service_t, model: String, cores: Int)?
    private static let lock = NSLock()

    static func read() -> GPUReading {
        lock.lock(); defer { lock.unlock() }
        if found == nil {
            var iter: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iter) == KERN_SUCCESS else { return GPUReading() }
            defer { IOObjectRelease(iter) }
            var s = IOIteratorNext(iter)
            while s != 0 {
                if IORegistryEntryCreateCFProperty(s, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0) != nil {
                    let model = IORegistryEntryCreateCFProperty(s, "model" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String ?? ""
                    let cores = IORegistryEntryCreateCFProperty(s, "gpu-core-count" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int ?? 0
                    found = (s, model, cores)
                    break
                }
                IOObjectRelease(s)
                s = IOIteratorNext(iter)
            }
        }
        guard let (service, model, cores) = found else { return GPUReading() }
        var r = GPUReading()
        r.model = model
        r.cores = cores
        // Only the one property that changes, not the whole entry.
        guard let perf = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] else {
            IOObjectRelease(service); found = nil
            return r
        }
        r.utilization = Double(perf["Device Utilization %"] as? Int ?? 0) / 100
        r.renderer = Double(perf["Renderer Utilization %"] as? Int ?? 0) / 100
        r.tiler = Double(perf["Tiler Utilization %"] as? Int ?? 0) / 100
        r.memoryInUse = Double(perf["In use system memory"] as? Int ?? 0)
        return r
    }
}

// MARK: - Disk

nonisolated struct VolumeInfo: Sendable, Identifiable {
    var id: String { path }
    var name: String, path: String
    var total: Double, free: Double
    var used: Double { total - free }
}

nonisolated enum DiskReader {
    /// Bytes read and written by every disk since boot.
    static func counters() -> (read: UInt64, write: UInt64) {
        var r: UInt64 = 0, w: UInt64 = 0
        for s in Sys.services("IOBlockStorageDriver") {
            guard let st = s["Statistics"] as? [String: Any] else { continue }
            r += (st["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            w += (st["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
        }
        return (r, w)
    }

    /// Mounted volumes you'd see in Finder; "free" counts what macOS can clear for you, like Finder.
    static func volumes() -> [VolumeInfo] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
                                      .volumeAvailableCapacityKey, .volumeIsBrowsableKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return urls.compactMap { url in
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.volumeIsBrowsable != false, let total = v.volumeTotalCapacity, total > 0 else { return nil }
            let free = v.volumeAvailableCapacityForImportantUsage.map(Double.init) ?? Double(v.volumeAvailableCapacity ?? 0)
            return VolumeInfo(name: v.volumeName ?? url.lastPathComponent, path: url.path, total: Double(total), free: free)
        }
    }
}

// MARK: - Network

nonisolated struct NetworkInfo: Sendable {
    var interface = "", kind = "", localIP = "", mac = ""
    var wifiRSSI: Int?, wifiRate: Double?, wifiChannel: Int?
}

nonisolated enum NetworkReader {
    /// Whether each interface is a real link, by its number. Names don't change while it exists, so each is asked once.
    nonisolated(unsafe) private static var links: [UInt16: Bool] = [:]
    private static let lock = NSLock()
    private static func physical(_ index: UInt16) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if let known = links[index] { return known }
        var name = [CChar](repeating: 0, count: Int(IFNAMSIZ))
        guard if_indextoname(UInt32(index), &name) != nil else { return false }
        let real = Procs.decoded(name).hasPrefix("en")
        links[index] = real
        return real
    }

    /// Total bytes in and out across physical interfaces (64-bit counters).
    static func counters() -> (down: UInt64, up: UInt64) {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len = 0
        guard sysctl(&mib, 6, nil, &len, nil, 0) == 0, len > 0 else { return (0, 0) }
        var buf = [UInt8](repeating: 0, count: len)
        guard sysctl(&mib, 6, &buf, &len, nil, 0) == 0 else { return (0, 0) }
        var down: UInt64 = 0, up: UInt64 = 0
        var off = 0
        buf.withUnsafeBytes { raw in
            while off + MemoryLayout<if_msghdr>.size <= len {
                let hdr = raw.load(fromByteOffset: off, as: if_msghdr.self)
                if Int32(hdr.ifm_type) == RTM_IFINFO2 {
                    let h2 = raw.load(fromByteOffset: off, as: if_msghdr2.self)
                    // Real links only: Wi-Fi/Ethernet (en*), not loopback, tunnels or bridges.
                    if physical(h2.ifm_index) {
                        down += h2.ifm_data.ifi_ibytes
                        up += h2.ifm_data.ifi_obytes
                    }
                }
                off += Int(hdr.ifm_msglen)
                if hdr.ifm_msglen == 0 { break }
            }
        }
        return (down, up)
    }

    static func info() -> NetworkInfo {
        var r = NetworkInfo()
        // The interface the default route uses.
        if let store = SCDynamicStoreCreate(nil, "Nook" as CFString, nil, nil),
           let g = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any] {
            r.interface = g["PrimaryInterface"] as? String ?? ""
        }
        var addrs: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&addrs) == 0 {
            var p = addrs
            while let a = p?.pointee {
                defer { p = a.ifa_next }
                guard String(cString: a.ifa_name) == r.interface, let sa = a.ifa_addr else { continue }
                if sa.pointee.sa_family == UInt8(AF_INET) {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
                    r.localIP = Procs.decoded(host)
                } else if sa.pointee.sa_family == UInt8(AF_LINK) {
                    sa.withMemoryRebound(to: sockaddr_dl.self, capacity: 1) { dl in
                        let d = dl.pointee
                        guard d.sdl_alen == 6 else { return }
                        let bytes = withUnsafeBytes(of: d.sdl_data) { Array($0) }
                        let start = Int(d.sdl_nlen)
                        r.mac = bytes[start..<start + 6].map { String(format: "%02x", $0) }.joined(separator: ":")
                    }
                }
            }
            freeifaddrs(addrs)
        }
        if let wifi = CWWiFiClient.shared().interface(), wifi.interfaceName == r.interface {
            r.kind = "Wi-Fi"
            r.wifiRSSI = wifi.rssiValue()
            r.wifiRate = wifi.transmitRate()
            r.wifiChannel = wifi.wlanChannel()?.channelNumber
        } else if !r.interface.isEmpty {
            r.kind = "Ethernet"
        }
        return r
    }
}

// MARK: - Battery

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

nonisolated enum BatteryReader {
    static func read() -> BatteryReading {
        var r = BatteryReading()
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for ps in list {
                guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                      d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
                r.present = true
                let cur = d[kIOPSCurrentCapacityKey] as? Int ?? 0, max = d[kIOPSMaxCapacityKey] as? Int ?? 100
                r.percent = Double(cur) / Double(Swift.max(max, 1))
                r.charging = d[kIOPSIsChargingKey] as? Bool ?? false
                r.fullyCharged = d[kIOPSIsChargedKey] as? Bool ?? false
                r.onAC = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
                r.source = r.onAC ? "Power adapter" : "Battery"
                let t = r.charging ? d[kIOPSTimeToFullChargeKey] as? Int : d[kIOPSTimeToEmptyKey] as? Int
                r.timeLeft = (t ?? -1) > 0 ? t : nil
            }
        }
        if let s = Sys.services("AppleSmartBattery").first {
            // Newer Macs keep the capacities inside BatteryData.
            let data = s["BatteryData"] as? [String: Any] ?? [:]
            func int(_ k: String) -> Int { s[k] as? Int ?? data[k] as? Int ?? 0 }
            r.cycles = int("CycleCount")
            r.designCapacity = int("DesignCapacity")
            r.maxCapacity = int("AppleRawMaxCapacity")
            r.currentCapacity = int("AppleRawCurrentCapacity")
            r.voltage = Double(s["Voltage"] as? Int ?? 0) / 1000
            r.amperage = Double(s["InstantAmperage"] as? Int ?? s["Amperage"] as? Int ?? 0) / 1000
            if let a = s["AdapterDetails"] as? [String: Any] {
                r.adapterWatts = a["Watts"] as? Int ?? 0
                r.adapterVoltage = Double(a["AdapterVoltage"] as? Int ?? 0) / 1000
                r.adapterCurrent = Double(a["Current"] as? Int ?? 0) / 1000
            }
            if let t = s["PowerTelemetryData"] as? [String: Any] {
                r.systemPower = Double(t["SystemPowerIn"] as? Int ?? 0) / 1000
            }
            if let c = s["ChargerData"] as? [String: Any] { r.notChargingReason = c["NotChargingReason"] as? Int ?? 0 }
        }
        return r
    }
}

// MARK: - Sensors (temperatures)

// IOHIDEventSystemClient: how Apple silicon reports its temperature sensors (Stats and macmon
// read them the same way). Exported by IOKit, declared here.
@_silgen_name("IOHIDEventSystemClientCreate") nonisolated private func IOHIDEventSystemClientCreate(_ a: CFAllocator?) -> Unmanaged<AnyObject>?
@_silgen_name("IOHIDEventSystemClientSetMatching") nonisolated private func IOHIDEventSystemClientSetMatching(_ c: AnyObject, _ m: CFDictionary) -> Int32
@_silgen_name("IOHIDEventSystemClientCopyServices") nonisolated private func IOHIDEventSystemClientCopyServices(_ c: AnyObject) -> Unmanaged<CFArray>?
@_silgen_name("IOHIDServiceClientCopyProperty") nonisolated private func IOHIDServiceClientCopyProperty(_ s: AnyObject, _ k: CFString) -> Unmanaged<AnyObject>?
@_silgen_name("IOHIDServiceClientCopyEvent") nonisolated private func IOHIDServiceClientCopyEvent(_ s: AnyObject, _ type: Int64, _ a: Int32, _ b: Int64) -> Unmanaged<AnyObject>?
@_silgen_name("IOHIDEventGetFloatValue") nonisolated private func IOHIDEventGetFloatValue(_ e: AnyObject, _ field: Int32) -> Double

nonisolated struct Sensor: Sendable, Identifiable, Hashable {
    var id: String { name }
    var name: String
    var value: Double
}

nonisolated enum SensorReader {
    private static let temperature: Int64 = 15 // kIOHIDEventTypeTemperature

    /// Every temperature sensor, averaged per name (Apple silicon lists several dies per name).
    static func temperatures() -> [Sensor] {
        guard let client = IOHIDEventSystemClientCreate(kCFAllocatorDefault)?.takeRetainedValue() else { return [] }
        _ = IOHIDEventSystemClientSetMatching(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        guard let services = IOHIDEventSystemClientCopyServices(client)?.takeRetainedValue() as? [AnyObject] else { return [] }
        var sums: [String: (Double, Int)] = [:]
        for s in services {
            guard let name = IOHIDServiceClientCopyProperty(s, "Product" as CFString)?.takeRetainedValue() as? String,
                  let event = IOHIDServiceClientCopyEvent(s, temperature, 0, 0)?.takeRetainedValue() else { continue }
            let v = IOHIDEventGetFloatValue(event, Int32(temperature << 16))
            guard v > 0, v < 150 else { continue }
            let label = pretty(name)
            sums[label, default: (0, 0)].0 += v
            sums[label, default: (0, 0)].1 += 1
        }
        return sums.map { Sensor(name: $0.key, value: $0.value.0 / Double($0.value.1)) }.sorted { $0.name < $1.name }
    }

    /// Plain names for Apple's sensor codes.
    static func pretty(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("PMU tdie") { return "CPU die " + s.dropFirst(8) }
        if s.hasPrefix("PMU2 tdie") { return "CPU die " + s.dropFirst(9) + "b" }
        if s.hasPrefix("PMU tdev") { return "SoC sensor " + s.dropFirst(8) }
        if s.hasPrefix("PMU2 tdev") { return "SoC sensor " + s.dropFirst(9) + "b" }
        if s.hasPrefix("PMU TP") || s.hasPrefix("PMU2 TP") { return "Power manager " + (s.split(separator: " ").last ?? "") }
        if s.contains("NAND") { return "SSD (NAND)" }
        if s.contains("gas gauge") { return "Battery" }
        if s.contains("tcal") { return "Calibration" }
        return s
    }

    /// The figure to show for "the CPU": the hottest die.
    static func hottestCPU(_ all: [Sensor]) -> Double? { all.filter { $0.name.hasPrefix("CPU die") }.map(\.value).max() }
}

// MARK: - Fans (SMC)

nonisolated struct FanReading: Sendable, Identifiable {
    var id: Int
    var rpm: Double, min: Double, max: Double
}

/// The System Management Controller, for fan speeds (Macs without fans report none).
nonisolated enum SMC {
    private struct KeyData {
        var key: UInt32 = 0
        var vers = (UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt16(0))
        var pLimit = (UInt16(0), UInt16(0), UInt32(0), UInt32(0), UInt32(0))
        var keyInfo = (UInt32(0), UInt32(0), UInt8(0))
        var result: UInt8 = 0, status: UInt8 = 0, data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: (UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0)
    }

    private static let connection: io_connect_t? = {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var conn: io_connect_t = 0
        return IOServiceOpen(service, mach_task_self_, 0, &conn) == KERN_SUCCESS ? conn : nil
    }()

    private static func code(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    private static func call(_ input: inout KeyData) -> KeyData? {
        guard let connection else { return nil }
        var output = KeyData()
        var size = MemoryLayout<KeyData>.stride
        let r = IOConnectCallStructMethod(connection, 2, &input, MemoryLayout<KeyData>.stride, &output, &size)
        return r == KERN_SUCCESS && output.result == 0 ? output : nil
    }

    /// A key's value as a number (fpe2, flt, ui8/16/32).
    static func value(_ key: String) -> Double? {
        var info = KeyData()
        info.key = code(key)
        info.data8 = 9 // read key info
        guard let i = call(&info) else { return nil }
        var read = KeyData()
        read.key = code(key)
        read.keyInfo.0 = i.keyInfo.0
        read.data8 = 5 // read bytes
        guard let out = call(&read) else { return nil }
        let size = Int(i.keyInfo.0)
        let type = i.keyInfo.1
        let b = withUnsafeBytes(of: out.bytes) { Array($0.prefix(max(size, 0))) }
        switch type {
        case code("flt "): return b.count >= 4 ? Double(b.withUnsafeBytes { $0.load(as: Float.self) }) : nil
        case code("fpe2"): return b.count >= 2 ? Double(UInt16(b[0]) << 6 | UInt16(b[1]) >> 2) : nil
        case code("ui8 "): return b.first.map(Double.init)
        case code("ui16"): return b.count >= 2 ? Double(UInt16(b[0]) << 8 | UInt16(b[1])) : nil
        case code("ui32"): return b.count >= 4 ? Double(b.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }) : nil
        default: return nil
        }
    }

    static func fans() -> [FanReading] {
        let n = Int(value("FNum") ?? 0)
        return (0..<n).compactMap { i in
            guard let rpm = value("F\(i)Ac") else { return nil }
            return FanReading(id: i, rpm: rpm, min: value("F\(i)Mn") ?? 0, max: value("F\(i)Mx") ?? 0)
        }
    }
}

// MARK: - Power and frequency (IOReport)

/// Live power (CPU, GPU, Neural Engine) and average core frequencies, from IOReport, the private
/// library powermetrics uses. Loaded on first use; if this macOS changes it, these simply hide.
nonisolated final class PowerReader: @unchecked Sendable {
    struct Reading: Sendable {
        var cpuWatts = 0.0, gpuWatts = 0.0, aneWatts = 0.0, dramWatts = 0.0
        var eFreq = 0.0, pFreq = 0.0, gpuFreq = 0.0 // MHz
        var ane = 0.0 // 0…1, the Neural Engine's share of time busy (from its power)
    }

    private typealias CopyChannels = @convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFMutableDictionary>?
    private typealias Merge = @convention(c) (CFMutableDictionary, CFMutableDictionary, CFTypeRef?) -> Void
    private typealias Subscribe = @convention(c) (UnsafeRawPointer?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, UInt64, CFTypeRef?) -> OpaquePointer?
    private typealias Samples = @convention(c) (OpaquePointer, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias Delta = @convention(c) (CFDictionary, CFDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias ChannelString = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    private typealias SimpleInt = @convention(c) (CFDictionary, Int32) -> Int64
    private typealias StateCount = @convention(c) (CFDictionary) -> Int32
    private typealias StateName = @convention(c) (CFDictionary, Int32) -> Unmanaged<CFString>?
    private typealias StateResidency = @convention(c) (CFDictionary, Int32) -> Int64

    private let lib = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW)
    private func fn<T>(_ name: String, _: T.Type) -> T? { lib.flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: T.self) } }

    private var subscription: OpaquePointer?
    private var channels: CFMutableDictionary?
    private var last: (CFDictionary, Date)?
    private let eTable = PowerReader.frequencies("voltage-states1-sram")
    private let pTable = PowerReader.frequencies("voltage-states5-sram")
    private let gpuTable = PowerReader.frequencies("voltage-states9")

    private let lock = NSLock()

    init() {
        guard let copy = fn("IOReportCopyChannelsInGroup", CopyChannels.self), let merge = fn("IOReportMergeChannels", Merge.self),
              let subscribe = fn("IOReportCreateSubscription", Subscribe.self) else { return }
        let groups: [(String, String?)] = [("Energy Model", nil), ("CPU Stats", "CPU Core Performance States"), ("GPU Stats", "GPU Performance States")]
        var all: CFMutableDictionary?
        for (g, sub) in groups {
            guard let c = copy(g as CFString, sub as CFString?, 0, 0, 0)?.takeRetainedValue() else { continue }
            if let all { merge(all, c, nil) } else { all = c }
        }
        guard let all else { return }
        var subbed: Unmanaged<CFMutableDictionary>?
        subscription = subscribe(nil, all, &subbed, 0, nil)
        channels = subbed?.takeRetainedValue()
    }

    var available: Bool { subscription != nil && channels != nil }

    /// Power and frequency since the last call (first call returns nil: it only starts the clock).
    func read() -> Reading? {
        lock.lock(); defer { lock.unlock() }
        guard let subscription, let channels, let samples = fn("IOReportCreateSamples", Samples.self),
              let delta = fn("IOReportCreateSamplesDelta", Delta.self) else { return nil }
        guard let now = samples(subscription, channels, nil)?.takeRetainedValue() else { return nil }
        defer { last = (now, Date()) }
        guard let (prev, at) = last, let d = delta(prev, now, nil)?.takeRetainedValue() else { return nil }
        let seconds = max(Date().timeIntervalSince(at), 0.001)
        guard let list = (d as NSDictionary)["IOReportChannels"] as? [CFDictionary] else { return nil }
        let group = fn("IOReportChannelGetGroup", ChannelString.self), name = fn("IOReportChannelGetChannelName", ChannelString.self)
        let unit = fn("IOReportChannelGetUnitLabel", ChannelString.self), value = fn("IOReportSimpleGetIntegerValue", SimpleInt.self)
        let count = fn("IOReportStateGetCount", StateCount.self), stateName = fn("IOReportStateGetNameForIndex", StateName.self)
        let residency = fn("IOReportStateGetResidency", StateResidency.self)
        var r = Reading()
        var eFreq: [Double] = [], pFreq: [Double] = []
        for ch in list {
            let g = group?(ch)?.takeUnretainedValue() as String? ?? ""
            let n = name?(ch)?.takeUnretainedValue() as String? ?? ""
            if g == "Energy Model" {
                let u = unit?(ch)?.takeUnretainedValue() as String? ?? "mJ"
                let scale = u == "nJ" ? 1e-9 : u == "uJ" ? 1e-6 : 1e-3
                let watts = Double(value?(ch, 0) ?? 0) * scale / seconds
                if n == "CPU Energy" { r.cpuWatts = watts }
                else if n == "GPU Energy" { r.gpuWatts = watts }
                else if n.hasPrefix("ANE") { r.aneWatts += watts }
                else if n.hasPrefix("DRAM") { r.dramWatts += watts }
            } else if let count, let stateName, let residency {
                let table: [Double]
                if g == "CPU Stats", n.hasPrefix("ECPU") || n.hasPrefix("MCPU") { table = eTable }
                else if g == "CPU Stats", n.hasPrefix("PCPU") { table = pTable }
                else if g == "GPU Stats", n == "GPUPH" { table = gpuTable }
                else { continue }
                let states = Int(count(ch))
                var active = 0.0, weighted = 0.0
                var k = 0
                for i in 0..<states {
                    let s = stateName(ch, Int32(i))?.takeUnretainedValue() as String? ?? ""
                    let res = Double(residency(ch, Int32(i)))
                    if s == "IDLE" || s == "OFF" || s == "DOWN" { continue }
                    if k < table.count { weighted += res * table[k]; active += res }
                    k += 1
                }
                guard active > 0 else { continue }
                let mhz = weighted / active
                if g == "GPU Stats" { r.gpuFreq = mhz } else if table == eTable { eFreq.append(mhz) } else { pFreq.append(mhz) }
            }
        }
        r.eFreq = eFreq.isEmpty ? 0 : eFreq.reduce(0, +) / Double(eFreq.count)
        r.pFreq = pFreq.isEmpty ? 0 : pFreq.reduce(0, +) / Double(pFreq.count)
        return r
    }

    /// A frequency table from the power manager in the device tree, in MHz (non-zero steps).
    private static func frequencies(_ key: String) -> [Double] {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleARMIODevice"), &iter) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iter) }
        var s = IOIteratorNext(iter)
        while s != 0 {
            defer { IOObjectRelease(s); s = IOIteratorNext(iter) }
            var name = [CChar](repeating: 0, count: 128)
            IORegistryEntryGetName(s, &name)
            guard Procs.decoded(name) == "pmgr",
                  let data = IORegistryEntryCreateCFProperty(s, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data else { continue }
            var out: [Double] = []
            data.withUnsafeBytes { raw in
                var i = 0
                while i + 8 <= raw.count {
                    let f = Double(raw.load(fromByteOffset: i, as: UInt32.self))
                    if f > 0 { out.append(f) }
                    i += 8
                }
            }
            // Older chips list Hz, newer ones kHz.
            let scale = (out.max() ?? 0) > 100_000_000 ? 1e-6 : 1e-3
            return out.map { $0 * scale }
        }
        return []
    }
}

// MARK: - Processes

nonisolated struct ProcessUse: Sendable, Identifiable {
    var id: pid_t { pid }
    var pid: pid_t
    var name: String
    var cpu = 0.0
    var memory = 0.0
    var diskRead = 0.0, diskWrite = 0.0
    var energy = 0.0 // watts, from the kernel's billed energy
}

nonisolated enum ProcessReader {
    struct Totals: Sendable { var cpu: UInt64, read: UInt64, write: UInt64, energy: UInt64, memory: UInt64 }

    static func totals() -> [pid_t: Totals] {
        var out: [pid_t: Totals] = [:]
        for pid in Procs.all() {
            var info = rusage_info_v6()
            let ok = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
            }
            guard ok == 0 else { continue }
            out[pid] = Totals(cpu: Procs.nanos(info.ri_user_time + info.ri_system_time), read: info.ri_diskio_bytesread,
                              write: info.ri_diskio_byteswritten, energy: info.ri_energy_nj, memory: info.ri_phys_footprint)
        }
        return out
    }

    static func name(_ pid: pid_t) -> String {
        if let app = NSRunningApplicationName.name(pid) { return app }
        var buf = [CChar](repeating: 0, count: 256)
        proc_name(pid, &buf, UInt32(buf.count))
        let n = Procs.decoded(buf)
        return n.isEmpty ? (Procs.path(pid) as NSString).lastPathComponent : n
    }

    /// System processes (root's) can't be read directly; `ps` can see their CPU (a short running
    /// average) and memory, so the top lists include WindowServer, backups and indexing too.
    static func others(skipping known: Set<pid_t>) -> [ProcessUse] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-Aceo", "pid=,pcpu=,rss=,comm="]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line in
            let f = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard f.count == 4, let pid = pid_t(f[0]), !known.contains(pid), let cpu = Double(f[1]), let rss = Double(f[2]) else { return nil }
            var name = String(f[3])
            // ps brackets a name it could only read cut short, "(BackgroundShortc)": ask the kernel.
            if name.hasPrefix("("), name.hasSuffix(")") {
                let full = Self.name(pid)
                name = full.isEmpty ? String(name.dropFirst().dropLast()) : full
            }
            return ProcessUse(pid: pid, name: name, cpu: cpu / 100, memory: rss * 1024)
        }
    }

    /// Usage between two readings, every process.
    static func usage(from a: [pid_t: Totals], to b: [pid_t: Totals], seconds: Double) -> [ProcessUse] {
        guard seconds > 0 else { return [] }
        return b.compactMap { pid, t in
            let p = a[pid]
            return ProcessUse(pid: pid, name: "",
                              cpu: Double(t.cpu &- (p?.cpu ?? t.cpu)) / 1e9 / seconds,
                              memory: Double(t.memory),
                              diskRead: Double(t.read &- (p?.read ?? t.read)) / seconds,
                              diskWrite: Double(t.write &- (p?.write ?? t.write)) / seconds,
                              energy: Double(t.energy &- (p?.energy ?? t.energy)) / 1e9 / seconds)
        }
    }
}

/// App names for pids, without touching AppKit off the main thread.
nonisolated enum NSRunningApplicationName {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var names: [pid_t: String] = [:]
    static func update(_ apps: [pid_t: String]) { lock.lock(); names = apps; lock.unlock() }
    static func name(_ pid: pid_t) -> String? { lock.lock(); defer { lock.unlock() }; return names[pid] }
}

import CoreWLAN
import SystemConfiguration
