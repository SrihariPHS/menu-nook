import AppKit
import NookCore
import SwiftUI
import UniformTypeIdentifiers

/// The Awake panel in the folder: one big switch, lengths, and what's keeping the Mac awake.
struct AwakePanel: View {
    let tool: AwakeTool
    @AppStorage(Pref.awakeScreen) private var screen = true
    @AppStorage(Pref.awakeLid) private var lid = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: statusSymbol)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(tool.reason == nil ? Color.secondary : Color.orange)
                    .frame(width: 30)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if tool.state.manual != nil {
                    Button("Stop") { tool.end() }
                        .help("End the manual session. Any active automatic rule can continue.")
                } else {
                    Button("Start") { tool.begin(for: AwakeTool.defaultLength) }
                        .disabled(tool.blockedBatteryPercent != nil)
                        .help("Start an Awake session using the default duration.")
                }
            }
            HStack(spacing: 6) {
                ForEach(AwakeTool.lengths.prefix(3), id: \.0) { label, minutes in
                    Button(label) { start(minutes) }
                }
                Menu("More…") {
                    ForEach(AwakeTool.lengths.dropFirst(3), id: \.0) { label, minutes in
                        Button(label) { start(minutes) }
                    }
                }
                .fixedSize()
                .accessibilityLabel("More durations")
            }
            .disabled(tool.blockedBatteryPercent != nil)
            HStack(spacing: 14) {
                Toggle("Keep screen on", isOn: $screen)
                if tool.lidHelperInstalled {
                    Toggle("Lid closed", isOn: $lid)
                        .help("Allow Awake to keep the Mac awake with the lid closed.")
                } else {
                    Button("Closed-lid settings…") { AppModel.shared.settings.show(tool.id) }
                }
            }
            .toggleStyle(.checkbox)
            .font(.callout)
        }
        .buttonStyle(.bordered)
        .padding(14)
        .frame(width: 372)
    }

    private var statusSymbol: String {
        if tool.blockedBatteryPercent != nil { return "battery.25percent" }
        if tool.assertionFailed { return "exclamationmark.circle" }
        return tool.reason == nil ? "cup.and.saucer" : "cup.and.heat.waves.fill"
    }

    private var title: String {
        if tool.blockedBatteryPercent != nil { return "Paused for low battery" }
        if tool.assertionFailed { return "Couldn’t keep Mac awake" }
        return tool.reason == nil ? "Sleep allowed" : "Staying awake"
    }

    private var detail: String {
        if let percent = tool.blockedBatteryPercent {
            let floor = Pref.string(Pref.awakeBatteryFloor)
            return "Battery at \(percent)%. Awake pauses at \(floor)% on battery power."
        }
        if tool.assertionFailed {
            return "macOS didn’t apply the sleep setting."
        }
        switch tool.reason {
        case nil: return tool.manualStoppedForBattery ? "Low battery ended your last session." : "Start a session or choose a duration."
        case .manual(let until):
            guard let until else { return "Until you stop it" }
            let day: Date.FormatStyle.DateStyle = Calendar.current.isDateInToday(until) ? .omitted : .abbreviated
            return "Until \(until.formatted(date: day, time: .shortened))"
        case .app(let name): return "While \(name) is open"
        case .schedule: return "On your schedule"
        case .charging: return "While connected to power"
        case .display: return "With an external display"
        case .download: return "While a file downloads"
        }
    }

    private func start(_ minutes: Int?) { tool.begin(for: minutes.map { TimeInterval($0 * 60) }) }
}

struct AwakeSettingsPage: View {
    let tool: AwakeTool
    @AppStorage(Pref.awakeShow) private var show = true
    @AppStorage(Pref.awakeDefault) private var defaultLength = "0"
    @AppStorage(Pref.awakeScreen) private var screen = true
    @AppStorage(Pref.awakeLid) private var lid = false
    @AppStorage(Pref.awakeLidOnlyCharging) private var lidOnlyCharging = false
    @AppStorage(Pref.awakeLidFloor) private var lidFloor = "25"
    @AppStorage(Pref.awakeBatteryFloor) private var batteryFloor = "10"
    @AppStorage(Pref.awakeWhileCharging) private var whileCharging = false
    @AppStorage(Pref.awakeWhileDisplay) private var whileDisplay = false
    @AppStorage(Pref.awakeWhileDownloading) private var whileDownloading = false
    @AppStorage(Pref.pinned("awake")) private var pinned = false

    var body: some View {
        Form {
            Section {
                Toggle("Show the Awake tile in the folder", isOn: $show)
                Toggle("Own icon in the menu bar (click to start or stop)", isOn: $pinned)
                Picker("Default session length", selection: $defaultLength) {
                    ForEach(AwakeTool.lengths, id: \.0) { label, minutes in
                        Text(label).tag(String(minutes ?? 0))
                    }
                }
                Toggle("Keep the screen on too", isOn: $screen)
                Note("Off: the screen can dim and sleep, but the Mac keeps running (downloads, music, servers).")
                LabeledContent("Shortcut") { ShortcutRecorder(key: Pref.shortcutAwake) }
            }

            Section("Lid closed") {
                LabeledContent("Closed-lid mode") {
                    if tool.lidHelperInstalled {
                        Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Set Up…") { tool.installLidHelper() }
                    }
                }
                Toggle("Stay awake with the lid closed", isOn: $lid).disabled(!tool.lidHelperInstalled)
                Toggle("Only while charging", isOn: $lidOnlyCharging).disabled(!lid)
                Picker("Stop when the battery reaches", selection: $lidFloor) {
                    ForEach(["10", "15", "20", "25", "30", "40", "50"], id: \.self) { Text("\($0)%").tag($0) }
                }
                .disabled(!lid)
                Note("Set Up asks for administrator approval. It lets your Mac account turn system sleep on and off with pmset without another password prompt. Nook restores sleep when the session ends or you quit. If Nook crashes, reopen it to restore the setting. Keep the Mac ventilated.")
                if tool.lidHelperInstalled {
                    Button("Remove Closed-Lid Permission…", role: .destructive) { tool.removeLidHelper() }
                }
            }

            Section("Also stay awake") {
                AppsList(tool: tool)
                ScheduleEditor(tool: tool)
                Toggle("While connected to power", isOn: $whileCharging)
                Toggle("With an external display", isOn: $whileDisplay)
                Toggle("While a file downloads", isOn: $whileDownloading)
                Note("Downloads: Nook watches the Downloads folder for files still arriving (Safari, Chrome, Firefox and others). macOS asks once for access to Downloads.")
            }

            Section("Battery") {
                Picker("Stop everything at", selection: $batteryFloor) {
                    Text("Never").tag("0")
                    ForEach(["5", "10", "15", "20", "30"], id: \.self) { Text("\($0)%").tag($0) }
                }
                Note("On battery only. Nook listens for battery changes from macOS; it never checks on a timer.")
            }
        }
    }
}

private struct AppsList: View {
    let tool: AwakeTool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("While these apps are open")
                Spacer()
                Button("Add App…", action: add)
            }
            ForEach(tool.state.apps, id: \.self) { id in
                HStack(spacing: 8) {
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                        Image(nsImage: IconCache.app(url.path)).resizable().frame(width: 18, height: 18)
                        Text(url.deletingPathExtension().lastPathComponent)
                    } else {
                        Text(id)
                    }
                    Spacer()
                    Button { tool.setApps(tool.state.apps.filter { $0 != id }) } label: { Image(systemName: "minus.circle.fill") }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func add() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let ids = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
        tool.setApps(Array(NSOrderedSet(array: tool.state.apps + ids)) as! [String])
    }
}

private struct ScheduleEditor: View {
    let tool: AwakeTool
    private let calendar = Calendar.current

    var body: some View {
        let s = tool.state.schedule
        VStack(alignment: .leading, spacing: 8) {
            Toggle("On a schedule", isOn: Binding(get: { s.on }, set: { var n = s; n.on = $0; tool.setSchedule(n) }))
            if s.on {
                HStack(spacing: 4) {
                    ForEach((0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }, id: \.self) { day in
                        let on = s.days.contains(day)
                        Button(calendar.veryShortWeekdaySymbols[day - 1]) {
                            var n = s
                            if on { n.days.remove(day) } else { n.days.insert(day) }
                            tool.setSchedule(n)
                        }
                        .buttonStyle(ChipStyle(selected: on))
                        .accessibilityLabel(calendar.weekdaySymbols[day - 1])
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                HStack {
                    DatePicker("From", selection: time(\.from), displayedComponents: .hourAndMinute)
                    DatePicker("To", selection: time(\.to), displayedComponents: .hourAndMinute)
                }
                if s.days.isEmpty {
                    Note("Choose at least one day.")
                } else if s.from == s.to {
                    Note("Choose different start and end times.")
                } else if s.to < s.from {
                    Note("Ends on the following day.")
                }
            }
        }
    }

    private func time(_ key: WritableKeyPath<AwakeSchedule, Int>) -> Binding<Date> {
        Binding(get: {
            // The picker edits a time of day. Anchor it to a day without a missing DST hour.
            var reference = Calendar(identifier: .gregorian)
            reference.timeZone = calendar.timeZone
            let minute = tool.state.schedule[keyPath: key]
            return reference.date(from: DateComponents(year: 2001, month: 1, day: 15, hour: minute / 60, minute: minute % 60)) ?? Date()
        }, set: { d in
            let c = calendar.dateComponents([.hour, .minute], from: d)
            guard let hour = c.hour, let minute = c.minute else { return }
            var n = tool.state.schedule
            n[keyPath: key] = hour * 60 + minute
            tool.setSchedule(n)
        })
    }
}
