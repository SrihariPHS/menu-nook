import AppKit
import Darwin
import IOKit.pwr_mgt

/// Reading other processes, as your own user (no admin): who they belong to, how much memory and
/// CPU they use, and freezing or ending them. Grouped by app the way Activity Monitor does: an
/// app's helpers (Safari's web pages, Chrome's renderers) count as the app's.
nonisolated enum Procs {
    /// Native APIs fill fixed-length buffers. Ignore trailing bytes, even when no NUL was written.
    static func decoded(_ buffer: [CChar]) -> String {
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// The app a helper works for (Safari for its web page processes). A private libSystem call
    /// Activity Monitor relies on; without it, helpers fall back to their parent process.
    private static let responsibleFn: (@convention(c) (pid_t) -> pid_t)? = {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(sym, to: (@convention(c) (pid_t) -> pid_t).self)
    }()

    /// rusage times are in Mach ticks on Apple silicon (41.67 ns), nanoseconds on Intel.
    private static let tick: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom)
    }()

    static func nanos(_ ticks: UInt64) -> UInt64 { UInt64(Double(ticks) * tick) }

    static func all() -> [pid_t] {
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(n) + 64)
        let got = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return pids.prefix(Int(max(got, 0))).filter { $0 > 0 }
    }

    static func responsible(_ pid: pid_t) -> pid_t {
        if let r = responsibleFn?(pid), r > 0 { return r }
        var info = proc_bsdinfo()
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 ? pid_t(info.pbi_ppid) : 0
    }

    /// Memory as Activity Monitor's "Memory" column counts it, and CPU time used so far (ns).
    static func usage(_ pid: pid_t) -> (memory: UInt64, cpu: UInt64, energy: UInt64)? {
        var info = rusage_info_v6()
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
        }
        guard ok == 0 else { return nil }
        return (info.ri_phys_footprint, UInt64(Double(info.ri_user_time + info.ri_system_time) * tick), info.ri_energy_nj)
    }

    /// When the process started (µs since 1970): tells a live process from a reused pid.
    static func started(_ pid: pid_t) -> UInt64? {
        var info = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return nil }
        return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }

    static func path(_ pid: pid_t) -> String {
        var buf = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? decoded(buf) : ""
    }

    /// The app and every helper working for it.
    static func family(of app: pid_t, among pids: [pid_t]? = nil) -> [pid_t] {
        [app] + (pids ?? all()).filter { $0 != app && responsible($0) == app }
    }

    /// One reading of every app you have open: its whole family's memory and CPU time.
    struct Reading: Sendable {
        var memory: [pid_t: UInt64] = [:]
        var cpu: [pid_t: UInt64] = [:]
        /// Energy used so far (nJ), as the kernel accounts it.
        var energy: [pid_t: UInt64] = [:]
        /// Apps with web page processes (Safari, Mail…): they can unload pages.
        var web: Set<pid_t> = []
        var at = Date()
    }

    static func read(apps: Set<pid_t>) -> Reading {
        var r = Reading()
        for pid in all() {
            var owner = responsible(pid)
            if !apps.contains(owner) { owner = pid }
            guard apps.contains(owner), let u = usage(pid) else { continue }
            r.memory[owner, default: 0] += u.memory
            r.cpu[owner, default: 0] += u.cpu
            r.energy[owner, default: 0] += u.energy
            if owner != pid, !r.web.contains(owner), path(pid).contains("/com.apple.WebKit.WebContent") { r.web.insert(owner) }
        }
        return r
    }

    /// Apps busy with something you'd notice stopping: playing sound or video, on a call,
    /// downloading or keeping the Mac awake. Read from macOS's power assertions (what
    /// `pmset -g assertions` lists), credited to the app the asserting process works for.
    static func busyApps() -> Set<pid_t> {
        var d: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&d) == kIOReturnSuccess, let dict = d?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        let kinds: Set<String> = ["PreventUserIdleSystemSleep", "PreventUserIdleDisplaySleep", "NoIdleSleepAssertion", "NoDisplaySleepAssertion", "PreventSystemSleep"]
        var out = Set<pid_t>()
        for (pid, list) in dict {
            for a in list where kinds.contains(a["AssertType"] as? String ?? "") {
                let who = (a["AssertionOnBehalfOfPID"] as? NSNumber)?.int32Value ?? pid.int32Value
                out.insert(who)
                out.insert(responsible(who))
            }
        }
        return out
    }

    /// Web page processes (Safari, Mail, any WebKit app) of an app, heaviest first.
    static func webPages(of app: pid_t) -> [(pid: pid_t, memory: UInt64)] {
        family(of: app).dropFirst()
            .filter { path($0).contains("/com.apple.WebKit.WebContent") }
            .compactMap { pid in usage(pid).map { (pid, $0.memory) } }
            .sorted { $0.memory > $1.memory }
    }
}
