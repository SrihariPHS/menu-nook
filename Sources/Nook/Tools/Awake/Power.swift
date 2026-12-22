import AppKit
import IOKit.ps
import IOKit.pwr_mgt

// What macOS says about the battery and sleep. Windows has its own of this file.

// MARK: - Power

enum Power {
    /// Battery percent (nil on a desktop) and whether it's running on battery.
    static func read() -> (percent: Int?, onBattery: Bool) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return (nil, false) }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            let cur = d[kIOPSCurrentCapacityKey] as? Int, max = d[kIOPSMaxCapacityKey] as? Int
            let percent = cur.flatMap { c in max.map { $0 > 0 ? c * 100 / $0 : c } }
            return (percent, d[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue)
        }
        return (nil, false)
    }
}

/// Tells of the charger going in or out and the battery's level changing: an IOKit callback, no polling.
final class PowerListener {
    private var source: CFRunLoopSource?
    private let act: () -> Void
    init(_ act: @escaping () -> Void) {
        self.act = act
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let me = Unmanaged<PowerListener>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { me.act() }
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
    }
    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        source = nil
    }
}

/// Keeps the Mac, and the screen too if asked, from going to sleep until it is stopped.
struct KeepAwake {
    let screen: Bool
    private let id: IOPMAssertionID
    init?(screen: Bool) {
        var id: IOPMAssertionID = 0
        let kind = screen ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep
        guard IOPMAssertionCreateWithName(kind as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Nook: Awake" as CFString, &id) == kIOReturnSuccess else { return nil }
        (self.screen, self.id) = (screen, id)
    }
    func stop() { IOPMAssertionRelease(id) }
}

// MARK: - Closed-lid mode

/// With the lid closed and no external display, a Mac sleeps whatever any app asks; only
/// `pmset disablesleep 1` stops that, and it needs root. So once, with your approval (macOS's own
/// password prompt), Nook adds a sudoers rule allowing exactly two commands: `pmset -a
/// disablesleep 1` and `… 0`, for your account only. Nook turns it back off whenever nothing
/// keeps the Mac awake, when it quits, and on its next launch after a crash.
enum LidHelper {
    static let rule = "/etc/sudoers.d/nook-awake"
    static var installed: Bool { FileManager.default.fileExists(atPath: rule) }

    /// True when the change was applied.
    @discardableResult
    static func set(_ on: Bool) -> Bool {
        guard installed else { return !on }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        p.arguments = ["-n", "/usr/bin/pmset", "-a", "disablesleep", on ? "1" : "0"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    /// Whether macOS currently refuses to sleep with the lid closed.
    static var sleepDisabled: Bool {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = ["-g"]
        p.standardOutput = out
        try? p.run()
        p.waitUntilExit()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return text.split(separator: "\n").contains { $0.contains("SleepDisabled") && $0.trimmingCharacters(in: .whitespaces).hasSuffix("1") }
    }

    /// The sudoers line, for the user running Nook. Checked with `visudo` before it's put in place.
    static func line(user: String) -> String {
        "\(user) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 1, /usr/bin/pmset -a disablesleep 0\n"
    }

    static func install(_ done: @escaping @MainActor (Bool) -> Void) {
        let user = NSUserName()
        guard user.allSatisfy({ $0.isLetter || $0.isNumber || "._-".contains($0) }) else { return done(false) }
        // Keep the validated file in the protected destination directory until the atomic move.
        let entry = line(user: user).trimmingCharacters(in: .newlines)
        let script = """
        set -e
        candidate=$(/usr/bin/mktemp /etc/sudoers.d/.nook-awake.XXXXXXXX)
        trap '/bin/rm -f "$candidate"' EXIT
        echo '\(entry)' > "$candidate"
        /usr/sbin/chown root:wheel "$candidate"
        /bin/chmod 0440 "$candidate"
        /usr/sbin/visudo -cf "$candidate"
        /bin/mv "$candidate" '\(rule)'
        """
        admin(script) { done($0 && installed) }
    }

    static func uninstall(_ done: @escaping @MainActor (Bool) -> Void) {
        admin("/usr/bin/pmset -a disablesleep 0 && /bin/rm -f '\(rule)'") { done($0 && !installed) }
    }

    /// Runs `script` as root after macOS's own administrator prompt (you type the password).
    /// `osascript` in its own process: NSAppleScript isn't safe off the main thread, and the
    /// prompt mustn't block Nook.
    private static func admin(_ script: String, _ done: @escaping @MainActor (Bool) -> Void) {
        let script = script.replacingOccurrences(of: "\n", with: "; ")
        let source = "do shell script \"\(script.replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges with prompt \"Nook wants to keep your Mac awake with the lid closed.\""
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", source]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { proc in
            let ok = proc.terminationStatus == 0
            DispatchQueue.main.async { done(ok) }
        }
        do { try p.run() } catch { done(false) }
    }
}
