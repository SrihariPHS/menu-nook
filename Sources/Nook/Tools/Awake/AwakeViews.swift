import AppKit
import NookCore
import SwiftUI
import UniformTypeIdentifiers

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

    var body: some View {
        Form {
            Section {
                Choose("Default session length", selection: $defaultLength, menu: true, options: AwakeTool.lengths.map { (String($0.1 ?? 0), $0.0) })
                Toggle("Keep the screen on too", isOn: $screen)
                Note("Off: the screen can dim and sleep, but the Mac keeps running (downloads, music, servers).")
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
                if !tool.lidHelperInstalled { Why("Press Set Up first.") }
                else if !lid { Why("Turn this on to change the two below.") }
                Toggle("Only while charging", isOn: $lidOnlyCharging).disabled(!lid)
                Choose("Stop when the battery reaches", selection: $lidFloor, menu: true, options: ["10", "15", "20", "25", "30", "40", "50"].map { ($0, "\($0)%") })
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
                Choose("Stop everything at", selection: $batteryFloor, menu: true, options: [("0", "Never")] + ["5", "10", "15", "20", "30"].map { ($0, "\($0)%") })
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
