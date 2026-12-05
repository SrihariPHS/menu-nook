import AppKit
import NookCore
import SwiftUI

/// Saver: cuts what other apps cost in battery, CPU and memory. Off until you turn it on.
///
/// - Pause an app in the background: it and its helpers are frozen (SIGSTOP, zero CPU, and macOS
///   can compress or swap its memory), and thawed the moment you switch to it. Checked on this
///   Mac: switching to a frozen app still reports it as activated, so it thaws at once.
/// - Unload heavy pages (Safari and other WebKit apps): ends the biggest web page processes,
///   freeing their memory; each page reloads when you look at it again.
/// - Quit when unused: asks the app to quit after a long while in the background.
/// - Low Power Mode, Spotlight indexing and Power Nap: macOS's own switches (macOS asks for your
///   password, since they change the whole Mac).
///
/// Battery: no polling. Rules run off app-switch notifications plus one timer for the next due
/// rule. The live CPU and memory list is read only while the panel is on screen.
@Observable
final class SaverTool: NookTool {
    let id = "saver"
    let name = "Saver"
    let symbol = "leaf.fill"
    var tint: Color { .mint }
    var hasPanel: Bool { true }
    var panelMorphs: Bool { true }
    var showsTile: Bool { Pref.bool(Pref.saverShow) }
    var badge: String? { state.paused.isEmpty ? nil : "\(Set(state.paused.map(\.app)).count)" }

    private(set) var state = SaverState()
    /// Memory freed by the last unload, for the panel to say so.
    var lastFreed: (app: String, bytes: UInt64)?
    @ObservationIgnored private let store = JSONStore<SaverState>.appSupport("saver")
    @ObservationIgnored private var pending: [pid_t: (at: Date, rule: SaverRule)] = [:]
    @ObservationIgnored private var timer: DispatchSourceTimer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var prefObserver: NSObjectProtocol?

    /// Never touched, whatever the rules say.
    static let protected: Set<String> = ["com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver",
                                         "com.apple.controlcenter", "com.apple.WindowManager", "com.apple.ActivityMonitor"]

    func start() {
        state = store.load().value ?? SaverState()
        // Anything still listed was frozen when Nook last stopped (a crash, a force quit): thaw it.
        resumeAll()
        prefObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rearm() }
        }
        rearm()
    }

    var active: Bool { Pref.bool(Pref.saverShow) && Pref.bool(Pref.saverOn) }

    /// Listens for app switches only while Saver is on; turning it off thaws everything.
    private func rearm() {
        if active, observers.isEmpty {
            let ws = NSWorkspace.shared.notificationCenter
            let on = { [weak self] (name: Notification.Name, act: @escaping @MainActor (SaverTool, NSRunningApplication) -> Void) in
                ws.addObserver(forName: name, object: nil, queue: .main) { n in
                    nonisolated(unsafe) let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    MainActor.assumeIsolated { if let self, let app { act(self, app) } }
                }
            }
            observers = [
                on(NSWorkspace.didActivateApplicationNotification) { $0.activated($1) },
                on(NSWorkspace.didDeactivateApplicationNotification) { $0.deactivated($1) },
                on(NSWorkspace.didTerminateApplicationNotification) { $0.terminated($1) },
            ]
        } else if !active, !observers.isEmpty {
            observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
            observers = []
            pending = [:]
            schedule()
            resumeAll()
        }
    }

    // MARK: Rules

    private func activated(_ app: NSRunningApplication) {
        pending[app.processIdentifier] = nil
        if state.isPaused(app: app.processIdentifier) { resume(app.processIdentifier) }
        schedule()
    }

    private func deactivated(_ app: NSRunningApplication) {
        let rule = state.rule(app.bundleIdentifier)
        guard rule != .leave, !Self.isProtected(app) else { return }
        let wait = rule == .quit ? SaverQuitAfter.current(Pref.saverQuitAfter).seconds : SaverWait.current(Pref.saverWait).seconds
        pending[app.processIdentifier] = (.now + wait, rule)
        schedule()
    }

    private func terminated(_ app: NSRunningApplication) {
        pending[app.processIdentifier] = nil
        if state.isPaused(app: app.processIdentifier) {
            state.paused.removeAll { $0.app == app.processIdentifier }
            save()
        }
        schedule()
    }

    /// One timer, for the soonest rule due. None while nothing is waiting.
    private func schedule() {
        timer?.cancel()
        timer = nil
        guard let next = SaverMath.next(pending.values.map(\.at)) else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(wallDeadline: .now() + max(0.1, next.timeIntervalSinceNow), leeway: .seconds(2))
        t.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.fire() } }
        t.resume()
        timer = t
    }

    private func fire() {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        for (pid, job) in pending where job.at <= .now.addingTimeInterval(1) {
            pending[pid] = nil
            guard pid != front, let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { continue }
            switch job.rule {
            case .pause: pause(app)
            case .quit: app.terminate()
            case .unload: unload(app)
            case .leave: break
            }
        }
        schedule()
    }

    static func isProtected(_ app: NSRunningApplication) -> Bool {
        app.processIdentifier == getpid() || app.activationPolicy != .regular || protected.contains(app.bundleIdentifier ?? "")
    }

    func setRule(_ rule: SaverRule, for bundle: String) {
        state.rules[bundle] = rule == .leave ? nil : rule
        save()
    }

    // MARK: Actions

    /// Freezes the app and its helpers. If it's in front it's hidden first, so switching back to
    /// it is a real switch that thaws it.
    func pause(_ app: NSRunningApplication) {
        guard !Self.isProtected(app), !state.isPaused(app: app.processIdentifier) else { return }
        if NSWorkspace.shared.frontmostApplication == app || app.isActive {
            app.hide()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, NSWorkspace.shared.frontmostApplication != app else { return }
                freeze(app)
            }
        } else {
            freeze(app)
        }
    }

    private func freeze(_ app: NSRunningApplication) {
        let bundle = app.bundleIdentifier ?? app.localizedName ?? "?"
        // Recorded and saved before freezing, so nothing frozen is ever unlisted.
        let family = Procs.family(of: app.processIdentifier)
        let entries = family.compactMap { pid in Procs.started(pid).map { SaverPaused(app: app.processIdentifier, pid: pid, start: $0, bundle: bundle) } }
        withAnimation(Motion.tick) { state.paused += entries }
        save()
        // Helpers first, then the app, so it never sees a helper vanish while it's still running.
        for e in entries.reversed() { kill(e.pid, SIGSTOP) }
    }

    func resume(_ app: pid_t) {
        let entries = state.paused.filter { $0.app == app }
        for e in entries where Procs.started(e.pid) == e.start { kill(e.pid, SIGCONT) }
        withAnimation(Motion.tick) { state.paused.removeAll { $0.app == app } }
        save()
    }

    func resumeAll() {
        guard !state.paused.isEmpty else { return }
        for e in state.paused where Procs.started(e.pid) == e.start { kill(e.pid, SIGCONT) }
        withAnimation(Motion.tick) { state.paused = [] }
        save()
    }

    /// Ends web page processes bigger than the "heavy" setting (or every page with `all`). The
    /// app shows each page again, reloaded, when you look at it. Returns the memory freed.
    @discardableResult
    func unload(_ app: NSRunningApplication, all: Bool = false) -> UInt64 {
        let floor = all ? 0 : SaverHeavy.current(Pref.saverHeavy).bytes
        var freed: UInt64 = 0
        for page in Procs.webPages(of: app.processIdentifier) where page.memory >= floor {
            if kill(page.pid, SIGTERM) == 0 { freed += page.memory }
        }
        if freed > 0 { lastFreed = (app.localizedName ?? "App", freed) }
        return freed
    }

    private func save() { try? store.save(state) }

    func willTerminate() { resumeAll() }

    // MARK: Tool

    func panel() -> AnyView { AnyView(SaverPanel(tool: self)) }
    func settings() -> AnyView { AnyView(SaverSettingsPage(tool: self)) }

    private func runningApp(_ name: String) -> NSRunningApplication? {
        let n = name.lowercased()
        return NSWorkspace.shared.runningApplications.first {
            $0.activationPolicy == .regular && ($0.localizedName?.lowercased() == n || $0.bundleIdentifier?.lowercased() == n)
        } ?? NSWorkspace.shared.runningApplications.first {
            $0.activationPolicy == .regular && ($0.localizedName?.lowercased().hasPrefix(n) == true)
        }
    }

    func perform(_ cmd: NookCommand) {
        let name = cmd.args.joined(separator: " ")
        switch cmd.action.lowercased() {
        case "on": UserDefaults.standard.set(true, forKey: Pref.saverShow); UserDefaults.standard.set(true, forKey: Pref.saverOn)
        case "off": UserDefaults.standard.set(false, forKey: Pref.saverOn)
        case "", "open", "show":
            UserDefaults.standard.set(true, forKey: Pref.saverShow)
            AppModel.shared.folder.open(select: id)
        case "pause": if let app = runningApp(name) { pause(app) }
        case "resume": name == "all" ? resumeAll() : runningApp(name).map { resume($0.processIdentifier) }
        case "unload": if let app = runningApp(name) { unload(app, all: false) }
        case "rule":
            guard let ruleWord = cmd.args.last, let rule = SaverRule(rawValue: ruleWord.lowercased()),
                  let app = runningApp(cmd.args.dropLast().joined(separator: " ")), let bundle = app.bundleIdentifier else { return }
            setRule(rule, for: bundle)
        default: break
        }
    }

    func cli(_ cmd: NookCommand) -> CLIResult {
        let s = store.load().value ?? SaverState()
        switch cmd.action.lowercased() {
        case "list", "status":
            if cmd.json {
                let rules = s.rules.map { "\"\($0.key)\": \"\($0.value.rawValue)\"" }.sorted().joined(separator: ", ")
                let paused = Set(s.paused.map(\.bundle)).sorted().map { "\"\($0)\"" }.joined(separator: ", ")
                return .output("{\"rules\": {\(rules)}, \"paused\": [\(paused)]}")
            }
            let rules = s.rules.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value.label)" }
            let paused = Set(s.paused.map(\.bundle)).sorted()
            return .output((rules.isEmpty ? ["No rules yet."] : rules).joined(separator: "\n") + "\nPaused now: " + (paused.isEmpty ? "none" : paused.joined(separator: ", ")))
        case "", "open", "show": return .forward("Opened Saver.")
        case "on": return .forward("Saver is on: your rules run.")
        case "off": return .forward("Saver is off: everything paused is thawed.")
        case "pause", "resume", "unload":
            guard !cmd.args.isEmpty else { return .failure("Usage: nook saver \(cmd.action) <app name>\(cmd.action == "resume" ? "|all" : "")") }
            return .forward("\(cmd.action.capitalized): \(cmd.args.joined(separator: " "))")
        case "rule":
            guard cmd.args.count >= 2, SaverRule(rawValue: cmd.args.last!.lowercased()) != nil else {
                return .failure("Usage: nook saver rule <app name> leave|pause|quit|unload")
            }
            return .forward("Rule set.")
        default: return .failure("Usage: nook saver [open|on|off|list|pause <app>|resume <app|all>|unload <app>|rule <app> leave|pause|quit|unload]")
        }
    }

    var cliUsage: [String] { ["nook saver [open|on|off|list|pause|resume|unload|rule]  battery, CPU and memory saver (off by default)"] }
}

// MARK: - Choices

nonisolated enum SaverWait: String, Choice {
    case short, medium, long
    var label: String { ["After 30 seconds", "After 2 minutes", "After 10 minutes"][Self.allCases.firstIndex(of: self)!] }
    var seconds: TimeInterval { [30, 120, 600][Self.allCases.firstIndex(of: self)!] }
}

nonisolated enum SaverQuitAfter: String, Choice {
    case short, medium, long
    var label: String { ["After 30 minutes", "After 1 hour", "After 3 hours"][Self.allCases.firstIndex(of: self)!] }
    var seconds: TimeInterval { [1800, 3600, 10800][Self.allCases.firstIndex(of: self)!] }
}

nonisolated enum SaverHeavy: String, Choice {
    case small, medium, large
    var label: String { ["Over 200 MB", "Over 500 MB", "Over 1 GB"][Self.allCases.firstIndex(of: self)!] }
    var bytes: UInt64 { [200, 500, 1000][Self.allCases.firstIndex(of: self)!] * 1_000_000 }
}

// MARK: - macOS switches

/// macOS's own power switches. Reading needs nothing; changing asks for your password (macOS's
/// own prompt), since each changes the whole Mac.
enum SystemSwitch: String, CaseIterable, Identifiable {
    case lowPower, indexing, powerNap
    var id: String { rawValue }
    var label: String { ["Low Power Mode", "Spotlight indexing", "Power Nap"][Self.allCases.firstIndex(of: self)!] }
    var symbol: String { ["battery.25percent", "magnifyingglass", "moon.zzz"][Self.allCases.firstIndex(of: self)!] }
    var help: String {
        switch self {
        case .lowPower: "Slower peak speed, dimmer, fewer background tasks: the biggest single battery saver."
        case .indexing: "Off stops Spotlight indexing your files (a big CPU user after updates or big copies). Spotlight search finds less while it's off."
        case .powerNap: "Off stops the Mac waking while asleep to check mail and back up."
        }
    }

    private func command(_ on: Bool) -> String {
        switch self {
        case .lowPower: "/usr/bin/pmset -a lowpowermode \(on ? 1 : 0)"
        case .indexing: "/usr/bin/mdutil -a -i \(on ? "on" : "off")"
        case .powerNap: "/usr/bin/pmset -a powernap \(on ? 1 : 0)"
        }
    }

    /// All three, read without admin.
    nonisolated static func read() async -> [SystemSwitch: Bool] {
        let pm = run("/usr/bin/pmset", ["-g"]) ?? ""
        let md = run("/usr/bin/mdutil", ["-s", "/"]) ?? ""
        func pmValue(_ key: String) -> Bool {
            pm.split(separator: "\n").first { $0.split(separator: " ").first == Substring(key) }?.split(separator: " ").last == "1"
        }
        return [.lowPower: pmValue("lowpowermode"), .powerNap: pmValue("powernap"), .indexing: md.contains("Indexing enabled")]
    }

    /// Asks macOS (with its password prompt) to change it. False if you cancelled.
    func set(_ on: Bool) async -> Bool {
        let script = "do shell script \"\(command(on))\" with administrator privileges"
        return await Task.detached { Self.run("/usr/bin/osascript", ["-e", script]) != nil }.value
    }

    nonisolated private static func run(_ tool: String, _ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
}

// MARK: - Panel

private struct AppRow: Identifiable {
    let app: NSRunningApplication
    var memory: UInt64
    var cpu: Double
    var web: Bool
    var id: pid_t { app.processIdentifier }
}

struct SaverPanel: View {
    let tool: SaverTool
    @Environment(\.panelMorph) private var morph
    @AppStorage(Pref.saverOn) private var on = true
    @State private var rows: [AppRow] = []
    @State private var last: Procs.Reading?
    @State private var switches: [SystemSwitch: Bool] = [:]
    @State private var busy: SystemSwitch?
    @State private var showAll = false
    @State private var size = CGSize(width: FolderView.panelWidth, height: 300)

    var body: some View {
        // From the tile's square to the panel's card, like the Mirror; the content arrives once
        // the card has nearly grown, and leaves first.
        let final = CGRect(x: (morph.width - size.width) / 2, y: 0, width: size.width, height: size.height)
        let now = morph.width > 0 ? morph.rect(for: final) : final
        let scale = max(now.width / size.width, now.height / size.height, 0.01)
        let clip = MorphShape(rect: now.offsetBy(dx: -final.minX, dy: -final.minY), radius: morph.radius(to: 22))
        let inside = min(max((morph.progress - 0.6) / 0.4, 0), 1)
        content
            .opacity(inside)
            .frame(width: FolderView.panelWidth)
            .background { Color.clear.nookSurface(radius: 22) }
            .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
            .scaleEffect(scale)
            .offset(x: now.midX - final.midX, y: now.midY - final.midY)
            .clipShape(clip)
            .opacity(min(1, morph.progress / 0.15))
            .task { await sampleLoop() }
            .task { switches = await SystemSwitch.read() }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Saver").font(.system(size: 15, weight: .semibold, design: .rounded))
                    Text(on ? "Your app rules run when apps go to the background." : "Rules are off. Nothing is paused.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: $on.animation(Motion.tick)).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            switchesRow
            if let freed = tool.lastFreed {
                Label("Freed \(bytes(freed.bytes)) from \(freed.app)", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.medium)).foregroundStyle(.green)
                    .transition(.opacity.combined(with: .offset(y: -4)))
            }
            appsList
            if !tool.state.paused.isEmpty {
                Button { tool.resumeAll() } label: { Label("Wake all paused apps", systemImage: "play.fill") }
                    .buttonStyle(ChipStyle())
            }
        }
        .padding(14)
        .animation(Motion.layout, value: rows.map(\.id))
        .animation(Motion.tick, value: tool.lastFreed?.bytes)
    }

    private var switchesRow: some View {
        HStack(spacing: 6) {
            ForEach(SystemSwitch.allCases) { s in
                let isOn = switches[s] ?? false
                Button {
                    busy = s
                    Task {
                        if await s.set(!isOn) { switches = await SystemSwitch.read() }
                        busy = nil
                    }
                } label: {
                    HStack(spacing: 4) {
                        if busy == s { ProgressView().controlSize(.mini) } else { Image(systemName: s.symbol) }
                        Text(s == .indexing ? "Indexing" : s.label.replacingOccurrences(of: " Mode", with: ""))
                    }
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity)
                    .background(isOn ? AnyShapeStyle(Color.mint.gradient) : AnyShapeStyle(.quaternary.opacity(0.6)), in: .capsule)
                    .contentShape(.capsule)
                }
                .buttonStyle(PressableStyle(scale: 0.95))
                .disabled(busy != nil)
                .help("\(s.label): \(isOn ? "on" : "off"). \(s.help)")
                .animation(Motion.tick, value: isOn)
            }
        }
    }

    private var appsList: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Using the most").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Text("Memory · CPU").font(.caption2).foregroundStyle(.tertiary)
            }
            if rows.isEmpty {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            ForEach(showAll ? rows : Array(rows.prefix(7))) { row in
                appRow(row).transition(.opacity)
            }
            if rows.count > 7 {
                Button(showAll ? "Fewer" : "All \(rows.count) apps") { withAnimation(Motion.layout) { showAll.toggle() } }
                    .buttonStyle(.plain).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            }
        }
    }

    private func appRow(_ row: AppRow) -> some View {
        let bundle = row.app.bundleIdentifier ?? ""
        let rule = tool.state.rule(bundle)
        let paused = tool.state.isPaused(app: row.id)
        return HStack(spacing: 8) {
            if let icon = row.app.icon { Image(nsImage: icon).resizable().frame(width: 20, height: 20) }
            VStack(alignment: .leading, spacing: 1) {
                Text(row.app.localizedName ?? bundle).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                if paused || rule != .leave {
                    Text(paused ? "Paused · wakes when you switch to it" : rule.label)
                        .font(.system(size: 10.5)).foregroundStyle(paused ? AnyShapeStyle(Color.mint) : AnyShapeStyle(.tertiary)).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Text(bytes(row.memory)).font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(row.memory > 1_000_000_000 ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
                .contentTransition(.numericText())
            Text(paused ? "0%" : "\(Int(row.cpu.rounded()))%").font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(row.cpu > 30 ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.tertiary))
                .frame(width: 36, alignment: .trailing)
                .contentTransition(.numericText())
            menu(row, bundle: bundle, rule: rule, paused: paused)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(paused ? AnyShapeStyle(Color.mint.opacity(0.12)) : AnyShapeStyle(.quaternary.opacity(0.3)), in: .rect(cornerRadius: 9, style: .continuous))
        .animation(Motion.tick, value: paused)
    }

    private func menu(_ row: AppRow, bundle: String, rule: SaverRule, paused: Bool) -> some View {
        let isProtected = SaverTool.isProtected(row.app)
        let web = row.web
        return Menu {
            if !isProtected {
                if paused {
                    Button("Wake it now") { tool.resume(row.id) }
                } else {
                    Button("Pause it now") { tool.pause(row.app) }
                }
                if web {
                    Button("Unload heavy pages now") { tool.unload(row.app) }
                    Button("Unload all its pages now") { tool.unload(row.app, all: true) }
                }
                Button("Quit it") { row.app.terminate() }
                Divider()
                Picker("In the background", selection: Binding(get: { rule }, set: { tool.setRule($0, for: bundle) })) {
                    ForEach(SaverRule.allCases.filter { $0 != .unload || web }, id: \.self) { Text($0.label).tag($0) }
                }
            } else {
                Text("macOS needs this one; Saver leaves it alone.")
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 13))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(.secondary)
    }

    /// Reads every 2 s while the panel is on screen; stops when it closes (the task is cancelled).
    private func sampleLoop() async {
        while !Task.isCancelled {
            let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            let pids = Set(apps.map(\.processIdentifier))
            let reading = await Task.detached(priority: .utility) { Procs.read(apps: pids) }.value
            let seconds = last.map { reading.at.timeIntervalSince($0.at) } ?? 0
            var next = apps.compactMap { app -> AppRow? in
                let pid = app.processIdentifier
                guard let memory = reading.memory[pid] else { return nil }
                let cpu = SaverMath.cpuPercent(before: last?.cpu[pid] ?? 0, after: reading.cpu[pid] ?? 0, seconds: last == nil ? 0 : seconds)
                return AppRow(app: app, memory: memory, cpu: cpu, web: reading.web.contains(pid))
            }
            next.sort { $0.memory > $1.memory }
            last = reading
            withAnimation(Motion.layout) { rows = next }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    private func bytes(_ n: UInt64) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .memory) }
}

// MARK: - Settings

private struct SaverSettingsPage: View {
    let tool: SaverTool
    @AppStorage(Pref.saverShow) private var show = false
    @AppStorage(Pref.saverOn) private var on = true

    var body: some View {
        Form {
            Section {
                Toggle("Show Saver in the folder", isOn: $show)
                Toggle("Run my app rules", isOn: $on).disabled(!show)
            } footer: {
                Note("Saver shows which apps use the most memory and CPU right now, and lets you pause, unload or quit them, by hand or by a rule that runs when an app goes to the background. It also switches Low Power Mode, Spotlight indexing and Power Nap (macOS asks for your password for those). Off, it costs nothing.")
            }
            Section("Rules") {
                ChoicePicker("Pause or unload", key: Pref.saverWait, SaverWait.self, segmented: false)
                ChoicePicker("Quit when unused", key: Pref.saverQuitAfter, SaverQuitAfter.self, segmented: false)
                ChoicePicker("A heavy page is", key: Pref.saverHeavy, SaverHeavy.self, segmented: false)
                ForEach(tool.state.rules.keys.sorted(), id: \.self) { bundle in
                    Picker(appName(bundle), selection: Binding(get: { tool.state.rule(bundle) }, set: { tool.setRule($0, for: bundle) })) {
                        ForEach(SaverRule.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                }
            }
            Section {
                Button("Wake all paused apps") { tool.resumeAll() }
            } footer: {
                Note("A paused app uses no CPU at all and wakes the moment you switch to it (Dock, ⌘Tab or a click). While paused it can't play sound, sync or download, so pick apps you leave idle. Unloading ends a web page's process: the page reloads when you look at it, so anything typed in it and not sent is lost. Nook wakes every paused app when it quits, and again on its next launch if it ever stopped unexpectedly.")
            }
        }
    }

    private func appName(_ bundle: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? bundle
    }
}
