import AppKit
import IOKit.ps
import IOKit.pwr_mgt
import NookCore
import SwiftUI

/// Keeps the Mac awake, like Amphetamine: for a while, until a time, or until you stop it, and on
/// its own while chosen apps run, on a schedule, while charging, with an external display, or
/// while a file downloads. Optionally with the lid closed (closed-display mode, even without an
/// external display), which needs a one-time admin approval.
///
/// Battery: an IOKit power assertion is free; nothing polls. Each trigger is an event (an app
/// launching, the power source changing, a display arriving, the Downloads folder changing) or
/// one timer for the next schedule boundary or session end.
@Observable
final class AwakeTool: NookTool {
    let id = "awake"
    let name = "Awake"
    var symbol: String { reason == nil ? "cup.and.saucer" : "cup.and.heat.waves.fill" }
    var tint: Color { .orange }
    var hasPanel: Bool { true }
    var showsTile: Bool { Pref.bool(Pref.awakeShow) }
    var badge: String? {
        switch reason {
        case nil: nil
        case .manual(let until): AwakeRules.badge(until: until, now: Date())
        default: "auto"
        }
    }

    private(set) var state = AwakeState()
    /// Why the Mac is kept awake right now (nil: it isn't).
    private(set) var reason: AwakeReason?
    private(set) var lidHelperInstalled = LidHelper.installed
    /// The current battery level when the configured floor blocks new and automatic sessions.
    private(set) var blockedBatteryPercent: Int?
    private(set) var manualStoppedForBattery = false
    private(set) var assertionFailed = false
    @ObservationIgnored private let store = JSONStore<AwakeState>.appSupport("awake")
    @ObservationIgnored private var assertion: IOPMAssertionID = 0
    @ObservationIgnored private var assertionKind: String?
    @ObservationIgnored private var timer: DispatchSourceTimer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var powerSource: CFRunLoopSource?
    @ObservationIgnored private var downloads: DispatchSourceFileSystemObject?
    @ObservationIgnored private var watchingDownloads = false
    @ObservationIgnored private var downloading = false
    @ObservationIgnored private var lastPrefs: [String] = []

    func start() {
        state = store.load().value ?? AwakeState()
        // A session left from before a crash or restart: closed-lid mode back off if no longer wanted.
        if state.manual == nil { setLid(false) }
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if self?.state.apps.isEmpty == false { self?.evaluate() } }
            })
        }
        observers.append(ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate() }
        })
        for name in [NSNotification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.evaluate() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if Pref.bool(Pref.awakeWhileDisplay) { self?.evaluate() } }
        })
        observers.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.prefsChanged() }
        })
        // Power source changes (charger in or out, battery level): an IOKit callback, no polling.
        let source = IOPSNotificationCreateRunLoopSource({ _ in
            DispatchQueue.main.async { (AppModel.shared.tool("awake") as? AwakeTool)?.evaluate() }
        }, nil)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        powerSource = source
        prefsChanged()
    }

    func willTerminate() {
        release()
        setLid(false)
        try? store.save(state)
    }

    private func prefsChanged() {
        let now = [Pref.awakeWhileDownloading, Pref.awakeWhileCharging, Pref.awakeWhileDisplay, Pref.awakeScreen, Pref.awakeLid, Pref.awakeLidOnlyCharging]
            .map { Pref.bool($0) ? "1" : "0" } + [Pref.string(Pref.awakeBatteryFloor), Pref.string(Pref.awakeLidFloor)]
        guard now != lastPrefs else { return }
        lastPrefs = now
        if watchingDownloads != Pref.bool(Pref.awakeWhileDownloading) {
            watchDownloads(Pref.bool(Pref.awakeWhileDownloading))
        }
        evaluate()
    }

    // MARK: Sessions

    /// Starts a session: `for` seconds, until a date, or (both nil) until you stop it.
    func begin(for seconds: TimeInterval? = nil, until date: Date? = nil) {
        let now = Date()
        state.manual = AwakeSession(started: now, until: date ?? seconds.map { now.addingTimeInterval($0) })
        manualStoppedForBattery = false
        save()
        evaluate()
    }

    func end() {
        state.manual = nil
        save()
        evaluate()
    }

    func toggle() {
        if state.manual != nil { end() } else { begin(for: Self.defaultLength) }
    }

    /// The length a click starts (Settings): nil is indefinitely.
    static var defaultLength: TimeInterval? {
        let m = Int(Pref.string(Pref.awakeDefault)) ?? 0
        return m > 0 ? TimeInterval(m * 60) : nil
    }

    func setApps(_ ids: [String]) {
        state.apps = ids
        save()
        evaluate()
    }

    func setSchedule(_ s: AwakeSchedule) {
        state.schedule = s
        save()
        evaluate()
    }

    private func save() { try? store.save(state) }

    // MARK: Deciding

    /// Works out whether to keep the Mac awake now, applies it, and schedules the next check.
    func evaluate() {
        let now = Date()
        if let m = state.manual, !m.isActive(at: now) { state.manual = nil; save() }
        let power = Power.read()
        let floor = Int(Pref.string(Pref.awakeBatteryFloor)) ?? 0
        let batteryTooLow = AwakeRules.batteryTooLow(percent: power.percent, onBattery: power.onBattery, floor: floor)
        let blockedPercent = batteryTooLow ? power.percent : nil
        if blockedBatteryPercent != blockedPercent { blockedBatteryPercent = blockedPercent }
        if batteryTooLow {
            if state.manual != nil {
                manualStoppedForBattery = true
                state.manual = nil
                save()
            }
            release()
            setLid(false)
            reason = nil
            assertionFailed = false
            AppModel.shared.status.refreshPinned(id)
            return scheduleNext(now)
        }
        let apps = state.apps.isEmpty ? [] : NSWorkspace.shared.runningApplications
        let names = Dictionary(apps.compactMap { app in
            app.bundleIdentifier.map { ($0, app.localizedName ?? $0) }
        }, uniquingKeysWith: { first, _ in first })
        let new = AwakeRules.reason(state: state, now: now, runningApps: Set(names.keys), appNames: names,
                                    charging: !power.onBattery, whileCharging: Pref.bool(Pref.awakeWhileCharging),
                                    externalDisplay: Self.externalDisplay, whileDisplay: Pref.bool(Pref.awakeWhileDisplay),
                                    downloading: downloading, whileDownloading: Pref.bool(Pref.awakeWhileDownloading))
        if new != nil { hold() } else { release() }
        let activeReason = assertionKind == nil ? nil : new
        if activeReason != reason { reason = activeReason }
        let failed = new != nil && activeReason == nil
        if failed != assertionFailed { assertionFailed = failed }
        let lidFloor = Int(Pref.string(Pref.awakeLidFloor)) ?? 0
        let lidOK = activeReason != nil && Pref.bool(Pref.awakeLid) && lidHelperInstalled
            && !(Pref.bool(Pref.awakeLidOnlyCharging) && power.onBattery)
            && !AwakeRules.batteryTooLow(percent: power.percent, onBattery: power.onBattery, floor: lidFloor)
        setLid(lidOK)
        AppModel.shared.status.refreshPinned(id)
        scheduleNext(now)
    }

    /// One timer for the next moment anything can change: the session's end or a schedule edge.
    private func scheduleNext(_ now: Date) {
        timer?.cancel()
        timer = nil
        let next = [state.manual?.until, state.schedule.nextChange(after: now)].compactMap { $0 }.filter { $0 > now }.min()
        guard let next else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(wallDeadline: .now() + next.timeIntervalSince(now) + 0.05, leeway: Precision.leeway(.milliseconds(500)))
        t.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.evaluate() } }
        t.resume()
        timer = t
    }

    private func hold() {
        let kind = Pref.bool(Pref.awakeScreen) ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep
        guard assertionKind != kind else { return }
        release()
        var id: IOPMAssertionID = 0
        if IOPMAssertionCreateWithName(kind as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Nook: Awake" as CFString, &id) == kIOReturnSuccess {
            assertion = id
            assertionKind = kind
        }
    }

    private func release() {
        guard assertionKind != nil else { return }
        IOPMAssertionRelease(assertion)
        assertion = 0
        assertionKind = nil
    }

    private func setLid(_ on: Bool) {
        guard on != Pref.bool(Pref.awakeLidSet) else { return }
        if LidHelper.set(on) { UserDefaults.standard.set(on, forKey: Pref.awakeLidSet) }
    }

    func installLidHelper() {
        LidHelper.install { [weak self] ok in
            self?.lidHelperInstalled = LidHelper.installed
            if ok { UserDefaults.standard.set(true, forKey: Pref.awakeLid) }
            self?.evaluate()
        }
    }

    func removeLidHelper() {
        setLid(false)
        LidHelper.uninstall { [weak self] _ in
            self?.lidHelperInstalled = LidHelper.installed
            UserDefaults.standard.set(false, forKey: Pref.awakeLid)
        }
    }

    static var externalDisplay: Bool {
        NSScreen.screens.contains { s in
            let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
            return CGDisplayIsBuiltin(n) == 0
        }
    }

    // MARK: Downloads (opt-in)

    /// Watches the Downloads folder itself (one kernel event source, no polling): a write there
    /// re-lists it for files still arriving. Opening it can ask for Downloads access once.
    private func watchDownloads(_ on: Bool) {
        watchingDownloads = on
        downloads?.cancel()
        downloads = nil
        downloading = false
        guard on else { return }
        let url = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let fd = open(url.path, O_EVTONLY)
            guard fd >= 0 else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.watchingDownloads, self.downloads == nil else { close(fd); return }
                let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
                src.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.checkDownloads(url) } }
                src.setCancelHandler { close(fd) }
                src.resume()
                self.downloads = src
                self.checkDownloads(url)
            }
        }
    }

    private func checkDownloads(_ url: URL) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        let now = names.contains(where: AwakeRules.isPartialDownload)
        guard now != downloading else { return }
        downloading = now
        evaluate()
    }

    // MARK: Folder, menus, commands

    func panel() -> AnyView { AnyView(AwakePanel(tool: self)) }
    func settings() -> AnyView { AnyView(AwakeSettingsPage(tool: self)) }

    /// Pinned in the menu bar, a click starts or stops a session; in the folder, the panel opens.
    func click(from origin: NSRect?) {
        if let origin, origin.maxY >= (NSScreen.screens.first { $0.frame.intersects(origin) }?.frame.maxY ?? .infinity) - 40 {
            toggle()
        } else {
            AppModel.shared.folder.toggleSelection(id)
        }
    }

    /// Press on the tile (or the pinned icon) and pull down to pick how long, like the Timer.
    func makeDrag(from origin: NSRect) -> (any DragHandler)? {
        let step = max(8, Pref.double(Pref.timerSensitivity) * 1.4)
        return PullDragSession(origin: origin, measure: { dy, _ in AwakePull.value(dy: dy, pointsPerStep: step) },
                               label: { AwakePull.label($0.seconds) }) { [weak self] v in
            self?.begin(for: v.seconds.isInfinite ? nil : v.seconds)
        }
    }

    func menu() -> NSMenu? {
        var items: [NSMenuItem] = [
            ClosureMenuItem(state.manual == nil ? "Stay Awake" : "End Manual Session", symbol: state.manual == nil ? "cup.and.heat.waves" : "moon.zzz") { self.toggle() },
            .separator(),
        ]
        for (label, minutes) in Self.lengths {
            items.append(ClosureMenuItem(label, symbol: nil) { self.begin(for: minutes.map { TimeInterval($0 * 60) }) })
        }
        items += [
            .separator(),
            ClosureMenuItem("Keep the Screen On", checked: Pref.bool(Pref.awakeScreen)) { UserDefaults.standard.set(!Pref.bool(Pref.awakeScreen), forKey: Pref.awakeScreen) },
            ClosureMenuItem("Also With the Lid Closed", checked: Pref.bool(Pref.awakeLid) && lidHelperInstalled) {
                if self.lidHelperInstalled { UserDefaults.standard.set(!Pref.bool(Pref.awakeLid), forKey: Pref.awakeLid) } else { self.installLidHelper() }
            },
            ClosureMenuItem("Awake Settings…", symbol: "slider.horizontal.3") { AppModel.shared.settings.show(self.id) },
        ]
        return NSMenu(items: items)
    }

    static let lengths: [(String, Int?)] = [("15 Minutes", 15), ("30 Minutes", 30), ("1 Hour", 60), ("2 Hours", 120), ("4 Hours", 240), ("8 Hours", 480), ("Until I Stop It", nil)]

    func perform(_ cmd: NookCommand) {
        let rest = cmd.args.joined(separator: " ")
        switch cmd.action.lowercased() {
        case "on", "start":
            if rest.isEmpty { begin() } else if let t = TimeInput.parse(rest) { begin(until: t.endDate(after: Date())) }
        case "off", "stop": end()
        case "toggle": toggle()
        case "screen": UserDefaults.standard.set(cmd.args.first != "off", forKey: Pref.awakeScreen)
        case "lid":
            if cmd.args.first == "off" { UserDefaults.standard.set(false, forKey: Pref.awakeLid) }
            else if cmd.args.first == "on" { AppModel.shared.settings.show(id) }
        case "open", "": AppModel.shared.folder.open(select: id)
        default: break
        }
    }

    func cli(_ cmd: NookCommand) -> CLIResult {
        let usage = "Usage: nook awake [on [25m|2h|until 5pm]|off|toggle|status|screen on|off|lid on|off]"
        let rest = cmd.args.joined(separator: " ")
        switch cmd.action.lowercased() {
        case "status", "":
            let s = store.load().value ?? AwakeState()
            let active = s.manual?.isActive(at: Date()) == true
            if cmd.json {
                let until = s.manual?.until.map { ISO8601DateFormatter().string(from: $0) }
                return .output("{\"manual\": \(active), \"until\": \(until.map { "\"\($0)\"" } ?? "null"), \"apps\": \(s.apps.count), \"schedule\": \(s.schedule.on)}")
            }
            guard active, let m = s.manual else { return .output("Not keeping the Mac awake by hand.") }
            return .output(m.until.map { "Awake until \($0.formatted(date: .omitted, time: .shortened))." } ?? "Awake until you stop it.")
        case "on", "start":
            let text = rest.hasPrefix("until ") ? String(rest.dropFirst(6)) : rest
            if text.isEmpty { return .forward("Keeping the Mac awake until you stop it.") }
            guard let t = TimeInput.parse(text) else { return .failure(usage) }
            return .forward("Keeping the Mac awake until \(t.endDate(after: Date()).formatted(date: .omitted, time: .shortened)).",
                            NookCommand(tool: id, action: "on", args: [text]))
        case "off", "stop": return .forward("Ending the manual Awake session.")
        case "toggle": return .forward("Toggled.")
        case "screen", "lid":
            guard ["on", "off"].contains(cmd.args.first ?? "") else { return .failure(usage) }
            return .forward(cmd.action == "lid" && cmd.args.first == "on"
                            ? "Confirm closed-lid mode in Awake settings." : "Done.")
        default: return .failure(usage)
        }
    }

    var cliUsage: [String] {
        [
            "nook awake on [25m|2h|until 5pm]          keep the Mac awake (until you stop it, by default)",
            "nook awake off|toggle|status [--json]     stop, toggle, or see what's keeping it awake",
            "nook awake screen on|off                  keep the screen on too, or let it sleep",
            "nook awake lid on|off                     open closed-lid settings or turn the feature off",
        ]
    }
}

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
