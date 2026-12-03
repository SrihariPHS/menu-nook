import NookCore
import SwiftUI
import UserNotifications

struct TimerSettingsPage: View {
    @AppStorage(Pref.timerScale) private var scale = DragScaleMode.progressive.rawValue
    @AppStorage(Pref.timerSensitivity) private var sensitivity = 9.0
    @AppStorage(Pref.timerLinearMax) private var linearMax = 60
    @AppStorage(Pref.timerHaptics) private var haptics = HapticStrength.subtle.rawValue
    @AppStorage(Pref.timerHapticEveryStep) private var everyStep = true
    @AppStorage(Pref.timerMultiple) private var multiple = true
    @AppStorage(Pref.timerBanner) private var banner = true
    @AppStorage(Pref.timerSound) private var sound = true
    @AppStorage(Pref.timerSoundName) private var soundName = "Glass"
    @AppStorage(Pref.timerGlow) private var glow = true
    @AppStorage(Pref.timerOverlay) private var overlay = false
    @AppStorage(Pref.timerSnooze) private var snooze = 5
    @State private var notificationsOff = false

    static let sounds = ["Glass", "Ping", "Hero", "Submarine", "Funk", "Purr", "Pop", "Blow", "Bottle", "Frog", "Morse", "Sosumi", "Tink", "Basso"]

    var body: some View {
        Form {
            Section {
                ChoicePicker("Drag scale", key: Pref.timerScale, DragScaleMode.self)
                Note(scaleNote)
                if scale == DragScaleMode.linear.rawValue {
                    Picker("Full drag equals", selection: $linearMax) {
                        ForEach([15, 30, 60, 90, 120, 180, 240], id: \.self) { Text(Fmt.short(Double($0) * 60)).tag($0) }
                    }
                }
                LabeledContent("Drag sensitivity") {
                    HStack {
                        Text("Precise").font(.caption).foregroundStyle(.secondary)
                        Slider(value: $sensitivity, in: 6...14, step: 1).frame(width: 160)
                        Text("Roomy").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Toggle("Allow several timers at once", isOn: $multiple)
            } header: {
                Text("Setting a timer")
            }

            Section {
                ChoicePicker("Haptics", key: Pref.timerHaptics, HapticStrength.self)
                Toggle("Tick on every step", isOn: $everyStep)
                    .disabled(haptics == HapticStrength.off.rawValue)
            } header: {
                Text("Haptics")
            } footer: {
                Note(everyStep ? "A light tick per step, a firmer one on 1m, 5m, 15m, 30m and each hour. Felt on a Force Touch trackpad."
                               : "Only round numbers tick. Felt on a Force Touch trackpad.")
            }

            Section {
                Toggle("Notification banner", isOn: $banner)
                if notificationsOff && banner {
                    HStack {
                        Note("Notifications are off for Nook in System Settings.")
                        Button("Open") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                        }
                    }
                }
                Toggle("Sound", isOn: $sound)
                if sound {
                    Picker("Sound", selection: $soundName) {
                        ForEach(Self.sounds, id: \.self) { Text($0).tag($0) }
                    }
                    .onChange(of: soundName) { NSSound(named: soundName)?.play() }
                }
                Toggle("Screen-edge glow", isOn: $glow)
                if glow { AccentPicker("Glow colour", key: Pref.timerGlowColor) }
                Toggle("Big overlay card until dismissed", isOn: $overlay)
                Stepper("Snooze for \(snooze) min", value: $snooze, in: 1...60)
                Button("Test alert") { (AppModel.shared.tool("timer") as? TimerTool)?.alerts.preview() }
            } header: {
                Text("When a timer ends")
            }

            Section("Menu bar") {
                ChoicePicker("Show", key: Pref.timerMenuBar, MenuBarCountdown.self, segmented: false)
                Note("The ring redraws only when it visibly moves. Seconds update once a second while a timer runs.")
            }
        }
        .task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            notificationsOff = settings.authorizationStatus == .denied
        }
    }

    private var scaleNote: String {
        switch DragScaleMode(rawValue: scale) ?? .progressive {
        case .progressive: "Fine near the icon, coarser further down: 5 s steps, then minutes, then 5 and 15 minutes, up to 3 hours."
        case .sideways: "Drag down to add time. Drift left for 5-second steps, right for 15-minute steps, like scrubbing a video."
        case .linear: "Even spacing from 1 minute up to the maximum."
        }
    }
}
