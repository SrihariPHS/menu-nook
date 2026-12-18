import NookCore
import SwiftUI

nonisolated enum ActivityPlace: String, Choice {
    case beside, below
    var label: String { self == .beside ? "Beside the camera" : "Below the camera" }
}

nonisolated enum NotchOpening: String, Choice {
    case pour, bloom
    var label: String { self == .pour ? "Pour down" : "Grow outward" }
    static var now: Hood.Opening { current(Pref.notchOpening) == .pour ? .pour : .bloom }
}

/// What the notch does around itself. How it looks, what is in it and how it opens are set in the
/// notch (`SettingsPage`), where you can see them change.
struct NotchSettings: View {
    @AppStorage(Pref.notchOpen) private var mode = "hover"
    @AppStorage(Pref.hideNookIcon) private var hideIcon = true
    @AppStorage(Pref.preferIsland) private var preferIsland = false
    @AppStorage(Pref.island) private var island = "always"
    @AppStorage(Pref.notchActivity) private var activity = true
    @AppStorage(Pref.notchLevels) private var levels = false
    @AppStorage("float.edgeDrop") private var drop = true
    @AppStorage(Pref.menuBarHide) private var hideIcons = false
    @AppStorage(Pref.weather) private var weather = false

    var body: some View {
        Section("What it does") {
            Choose("Open from the top", selection: $mode, options: [("hover", "Pointing or a click"), ("click", "Only a click"), ("off", "Off")])
            LabeledContent("Weather") {
                HStack {
                    if let place = WeatherStore.shared.place, weather { Text(place.name).foregroundStyle(.secondary) }
                    Button(weather ? "Change…" : "Choose Your City…") { AppModel.shared.notch.select("sky") }
                    if weather { Button("Turn Off") { weather = false; WeatherStore.shared.choose(nil) } }
                }
            }
            Toggle("Take files, videos and links dragged to the notch", isOn: $drop)
            Toggle("Use the notch only", isOn: $hideIcon).disabled(mode == "off")
            if !hideIcon { ChoicePicker("Clicking the menu bar icon shows", key: Pref.menuBarClick, NookClick.self, segmented: false) }
            Note("With the notch only, Nook’s icon, pinned tools and the Stats readout leave the menu bar. The icon comes back if no display can show the notch.")
            if hideIcons { Note("Option-click the camera to show or hide your other menu bar icons.") }
        }
        Section("Beside the camera") {
            Toggle("Show volume and brightness changes", isOn: $levels)
            Note("macOS keeps showing its own indicator as well. Nook listens for changes, so nothing runs in between.")
        }
        .disabled(mode == "off")
        Section("Displays") {
            Choose("With a notch", selection: $preferIsland, options: [(false, "Part of the camera"), (true, "Floating island")])
            Choose(preferIsland ? "Show the island" : "Without a notch, show an island", selection: $island, options: [("activity", "During activity"), ("always", "Always"), ("never", "Never")])
        }
        .disabled(mode == "off")
    }
}
