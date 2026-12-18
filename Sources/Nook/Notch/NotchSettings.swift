import NookCore
import SwiftUI

nonisolated enum ActivityPlace: String, Choice {
    case beside, below
    var label: String { self == .beside ? "Beside the camera" : "Below the camera" }
}

nonisolated enum NotchOpening: String, Choice {
    case pour, bloom
    var label: String { self == .pour ? "Pour" : "Bloom" }
    static var now: Hood.Opening { current(Pref.notchOpening) == .pour ? .pour : .bloom }
}

struct NotchSettings: View {
    @AppStorage(Pref.notchOpen) private var mode = "hover"
    @AppStorage(Pref.notchHoverDelay) private var hoverDelay = 0.08
    @AppStorage(Pref.hideNookIcon) private var hideIcon = true
    @AppStorage(Pref.preferIsland) private var preferIsland = false
    @AppStorage(Pref.island) private var island = "always"
    @AppStorage(Pref.notchActivity) private var activity = true
    @AppStorage(Pref.notchLevels) private var levels = false
    @AppStorage(Pref.notchCompact) private var compact = false
    @AppStorage("float.edgeDrop") private var drop = true
    @AppStorage(Pref.menuBarHide) private var hideIcons = false
    @AppStorage(Pref.weather) private var weather = false
    @AppStorage(Pref.notchLeaveDelay) private var leaveDelay = 0.12
    @AppStorage(Pref.notchOpenSpeed) private var openSpeed = 1.0
    @AppStorage(Pref.notchCloseSpeed) private var closeSpeed = 1.0
    @AppStorage(Pref.notchSwipeClose) private var swipeClose = false

    private func seconds(_ v: Double) -> String { v < 0.005 ? "None" : String(format: "%.2f s", v) }
    private func amount(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ words: @escaping (Double) -> String) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: value, in: range).frame(width: 180).accessibilityLabel(title)
                Text(words(value.wrappedValue)).monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
            }
        }
    }

    var body: some View {
        Form {
            Section("Opening") {
                Picker("Open from the top", selection: $mode) {
                    Text("Hover or click").tag("hover")
                    Text("Click only").tag("click")
                    Text("Off").tag("off")
                }
                if mode == "hover" {
                    amount("Wait before opening", $hoverDelay, 0...0.5, seconds)
                    amount("Wait before closing", $leaveDelay, 0...1, seconds)
                }
                ChoicePicker("Movement", key: Pref.notchOpening, NotchOpening.self)
                Note("Pour runs down out of the camera and settles softly. Bloom grows outward with a small bounce.")
                amount("Opening speed", $openSpeed, 0.5...2) { String(format: "%.1f×", $0) }
                amount("Closing speed", $closeSpeed, 0.5...2) { String(format: "%.1f×", $0) }
                Toggle("Swipe up with two fingers to close", isOn: $swipeClose)
                LabeledContent("Show or hide") { ShortcutRecorder(key: Pref.shortcutNotch) }
                Button("Open the notch") { AppModel.shared.notch.show(takeFocus: true) }
                Note("Click to keep it open. Press Esc or click elsewhere to close it. ← and → change page, ↑ and ↓ move within it. Press the camera and pull down to set a timer.")
            }
            Section("Home") {
                Picker("Size", selection: $compact) {
                    Text("Roomy").tag(false)
                    Text("Compact").tag(true)
                }.pickerStyle(.segmented)
                LabeledContent("Fonts, size and glass") { Button("Change in the Notch…") { AppModel.shared.notch.select("look") } }
                Note("Or drag a lower corner of the notch to resize it.")
                LabeledContent("Weather") {
                    HStack {
                        if let place = WeatherStore.shared.place, weather { Text(place.name).foregroundStyle(.secondary) }
                        Button(weather ? "Change…" : "Choose Your City…") { AppModel.shared.notch.select("sky") }
                        if weather { Button("Turn Off") { weather = false; WeatherStore.shared.choose(nil) } }
                    }
                }
                Note("Weather comes from Open-Meteo, which gets your city’s rough location when you open the notch. Nothing runs in the background.")
                Toggle("Take files, videos and links dragged to the notch", isOn: $drop)
                Note("Type anything while the notch is open: “25m tea”, a link, “call mum tomorrow 4pm” or a tool’s name. ⌘1–9 switches tools.")
            }
            Section("Around the camera") {
                Toggle("Show a running timer or video", isOn: $activity)
                if activity { ChoicePicker("Where", key: Pref.notchPlace, ActivityPlace.self) }
                Toggle("Show volume and brightness changes", isOn: $levels)
                Note("macOS keeps showing its own indicator as well. Nook listens for changes, so nothing runs in between.")
            }
            .disabled(mode == "off")
            Section("Displays") {
                Picker("With a notch", selection: $preferIsland) {
                    Text("Part of the camera").tag(false)
                    Text("Floating island").tag(true)
                }.pickerStyle(.segmented)
                Picker(preferIsland ? "Floating island" : "Without a notch", selection: $island) {
                    Text("During activity").tag("activity")
                    Text("Always").tag("always")
                    Text("Never").tag("never")
                }
            }
            .disabled(mode == "off")
            Section("The menu bar icon") {
                Toggle("Use the notch only", isOn: $hideIcon).disabled(mode == "off")
                ChoicePicker("Clicking the icon shows", key: Pref.menuBarClick, NookClick.self, segmented: false)
                Note("With Notch only, Nook’s icon, pinned tools and the Stats readout leave the menu bar. The icon comes back if no display can show the notch.")
                if hideIcons { Note("Option-click the camera to show or hide your other menu bar icons.") }
            }
        }
    }
}
