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
    @AppStorage(Pref.notchHoverDelay) private var hoverDelay = 0.11
    @AppStorage(Pref.hideNookIcon) private var hideIcon = true
    @AppStorage(Pref.preferIsland) private var preferIsland = false
    @AppStorage(Pref.island) private var island = "always"
    @AppStorage(Pref.notchActivity) private var activity = true
    @AppStorage(Pref.notchLevels) private var levels = false
    @AppStorage(Pref.notchCompact) private var compact = false
    @AppStorage("float.edgeDrop") private var drop = true
    @AppStorage(Pref.menuBarHide) private var hideIcons = false
    @AppStorage(Pref.weather) private var weather = false

    var body: some View {
        Form {
            Section("Opening") {
                Picker("Open from the top", selection: $mode) {
                    Text("Hover or click").tag("hover")
                    Text("Click only").tag("click")
                    Text("Off").tag("off")
                }
                if mode == "hover" {
                    Picker("Hover delay", selection: $hoverDelay) {
                        Text("Instant").tag(0.0)
                        Text("Quick").tag(0.11)
                        Text("Deliberate").tag(0.32)
                    }.pickerStyle(.segmented)
                }
                ChoicePicker("Movement", key: Pref.notchOpening, NotchOpening.self)
                Note("Pour runs down out of the camera and settles softly. Bloom grows outward with a small bounce.")
                LabeledContent("Show or hide") { ShortcutRecorder(key: Pref.shortcutNotch) }
                Button("Open the notch") { AppModel.shared.notch.show(takeFocus: true) }
                Note("Click to keep it open. Swipe up, press Esc or click elsewhere to put it away. Press the camera and pull down to set a timer.")
            }
            Section("Home") {
                Picker("Size", selection: $compact) {
                    Text("Roomy").tag(false)
                    Text("Compact").tag(true)
                }.pickerStyle(.segmented)
                LabeledContent("Lettering, size and glass") { Button("Change in the Notch…") { AppModel.shared.notch.select("look") } }
                Note("Or drag a lower corner of the notch to resize it.")
                LabeledContent("Weather") {
                    HStack {
                        if let place = WeatherStore.shared.place, weather { Text(place.name).foregroundStyle(.secondary) }
                        Button(weather ? "Change…" : "Choose a Place…") { AppModel.shared.notch.select("sky") }
                        if weather { Button("Turn Off") { weather = false; WeatherStore.shared.choose(nil) } }
                    }
                }
                Note("Weather comes from Open-Meteo, which receives the place’s rough coordinates when you open the notch. Nothing runs in the background.")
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
