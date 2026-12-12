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
            HStack(spacing: 12) {
                Image(systemName: tool.reason == nil ? "cup.and.saucer" : "cup.and.heat.waves.fill")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(tool.reason == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.orange.gradient))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail).font(.caption).foregroundStyle(.secondary).contentTransition(.opacity)
                }
                Spacer()
                Toggle("", isOn: Binding(get: { tool.state.manual != nil }, set: { $0 ? tool.begin(for: AwakeTool.defaultLength) : tool.end() }))
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            HStack(spacing: 6) {
                ForEach(AwakeTool.lengths, id: \.0) { label, minutes in
                    Button(short(label, minutes)) { tool.begin(for: minutes.map { TimeInterval($0 * 60) }) }
                        .buttonStyle(ChipStyle())
                }
            }
            HStack(spacing: 14) {
                Toggle("Screen on", isOn: $screen)
                Toggle("Lid closed", isOn: Binding(get: { lid && tool.lidHelperInstalled }, set: { on in
                    if on, !tool.lidHelperInstalled { AppModel.shared.settings.show(tool.id) } else { lid = on }
                }))
                .help("Stay awake with the lid closed, even without an external display. Set it up in Awake settings first.")
            }
            .toggleStyle(.checkbox)
            .font(.callout)
        }
        .padding(14)
        .frame(width: 372)
        .animation(Motion.layout, value: tool.reason)
    }

    private var title: String { tool.reason == nil ? "Sleeps as usual" : "Staying awake" }

    private var detail: String {
        switch tool.reason {
        case nil: tool.stoppedForBattery ? "Stopped: the battery got low." : "Click a length, or flip the switch."
        case .manual(let until): until.map { "Until \($0.formatted(date: .omitted, time: .shortened))" } ?? "Until you stop it"
        case .app(let name): "While \(name) is open"
        case .schedule: "On your schedule"
        case .charging: "While charging"
        case .display: "With an external display"
        case .download: "While a file downloads"
        }
    }

    private func short(_ label: String, _ minutes: Int?) -> String {
        guard let minutes else { return "∞" }
        return minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h"
    }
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
                Picker("A click keeps it awake", selection: $defaultLength) {
                    Text("Until I stop it").tag("0")
                    ForEach([15, 30, 60, 120, 240, 480], id: \.self) { m in Text(m < 60 ? "For \(m) minutes" : "For \(m / 60) hour\(m == 60 ? "" : "s")").tag("\(m)") }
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
                Toggle("While charging", isOn: $whileCharging)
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
    private let symbols = Calendar.current.veryShortWeekdaySymbols

    var body: some View {
        let s = tool.state.schedule
        VStack(alignment: .leading, spacing: 8) {
            Toggle("On a schedule", isOn: Binding(get: { s.on }, set: { var n = s; n.on = $0; tool.setSchedule(n) }))
            if s.on {
                HStack(spacing: 4) {
                    ForEach(1...7, id: \.self) { day in
                        let on = s.days.contains(day)
                        Button(symbols[day - 1]) {
                            var n = s
                            if on { n.days.remove(day) } else { n.days.insert(day) }
                            tool.setSchedule(n)
                        }
                        .buttonStyle(ChipStyle(selected: on))
                    }
                }
                HStack {
                    DatePicker("From", selection: time(\.from), displayedComponents: .hourAndMinute)
                    DatePicker("to", selection: time(\.to), displayedComponents: .hourAndMinute)
                }
            }
        }
    }

    private func time(_ key: WritableKeyPath<AwakeSchedule, Int>) -> Binding<Date> {
        Binding(get: {
            Calendar.current.date(bySettingHour: tool.state.schedule[keyPath: key] / 60, minute: tool.state.schedule[keyPath: key] % 60, second: 0, of: Date())!
        }, set: { d in
            let c = Calendar.current.dateComponents([.hour, .minute], from: d)
            var n = tool.state.schedule
            n[keyPath: key] = c.hour! * 60 + c.minute!
            tool.setSchedule(n)
        })
    }
}
