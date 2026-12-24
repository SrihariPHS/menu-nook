import NookCore
import SwiftUI

/// What the gear opens: the few things people change about the page they are on, right there. Each
/// is the same setting the Settings window has, and "All settings" goes to the rest of them.
struct QuickOptions: View {
    let state: NotchController.State

    var body: some View {
        let id = state.about, notch = AppModel.shared.notch, tool = Strip.all.contains(id), _ = state.arranged
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text(tool ? ToolCard.name(id) : NotchController.place(id)?.name ?? "Nook").titled(20).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                HoodButton(title: "All settings", symbol: "gearshape", label: true) { AppModel.shared.settings.show(tool ? id : id == "sky" ? "home" : nil) }
                HoodButton(title: "Done", symbol: "checkmark", filled: true, label: true) { notch.back() }
            }
            Form {
                Section {
                    options(id)
                    if id == "home" || id == "sky" { LiveHome(about: id) }
                }
                if !LiveKind.of(id).isEmpty { Section("While Nook is closed") { LiveToggles(tool: id) } }
                if tool {
                    Section {
                        LabeledContent { HoodRecorder(key: Strip.shortcut(id)) } label: { Text("Shortcut") }
                        if Strip.isOn(id) { Toggle("Keep it in the strip below", isOn: Binding(get: { Strip.shown.contains(id) }, set: { on in withAnimation(Motion.layout) { if on { Strip.add(id) } else { Strip.drop(id) } } })) }
                    }
                }
            }
            .formStyle(HoodForm(gap: 10))
        }
        .frame(width: 500)
        .id(id)
    }

    @ViewBuilder private func options(_ id: String) -> some View {
        switch id {
        case "timer":
            Flip("Sound when it ends", Pref.timerSound)
            Flip("Several timers at once", Pref.timerMultiple)
            #if !PORT
            ChoicePicker("Ticks you can feel", key: Pref.timerHaptics, HapticStrength.self)
            #endif
        case "plan":
#if !PORT
            Flip("Keep to-dos in Apple Reminders too", Pref.planReminders)
            Flip("Show today’s calendar here", Pref.planAgenda)
#endif
            ChoicePicker("Finished to-dos", key: Pref.planFinished, FinishedTodos.self)
        case "clipboard":
            ChoicePicker("Keep the newest", key: Pref.clipboardKeep, ClipboardKeep.self, segmented: false)
            ChoicePicker("Choosing a copy", key: Pref.clipboardAfter, ClipboardAfter.self, segmented: false)
            Flip("Paste the last nine with ⌃⌘1 to ⌃⌘9", Pref.clipboardQuick)
        case "book":
            ChoicePicker("Pages", key: Pref.bookPageLook, PageLook.self)
            ChoicePicker("Layout", key: Pref.bookLayout, PageLayout.self, segmented: false)
            Flip("Show reading time left", Pref.bookTimeLeft)
        case "media": MusicOptions()
        case "tray":
            Flip("Take files dragged to the notch", "float.edgeDrop", true)
            if Pref.bool(Pref.trayShare) { Flip("Tell me when a file arrives", Pref.trayTell, true) }
        case "float":
            Flip("Block ads and trackers", Pref.floatBlockAds)
            Flip("New windows stay on top", Pref.floatPinNew)
            Corner()
        case "feeds":
            Flip("Block ads and trackers", Pref.floatBlockAds)
            Flip("Phone layout, for narrow windows", Pref.floatMobile)
            Flip("Hide reposts on X", "feeds.reposts")
        #if !PORT
        case "inbox": InboxOptions()
        #endif
        case "awake":
            Flip("Keep the screen on too", Pref.awakeScreen)
            Flip("Stay awake while charging", Pref.awakeWhileCharging)
        case "stats":
            ChoicePicker("Update", key: Pref.statsInterval, StatsInterval.self, segmented: false)
            ChoicePicker("Temperatures in", key: Pref.statsUnit, TempUnit.self)
            Flip("Show a readout in the menu bar", Pref.statsBar)
        case "mirror":
            Flip("Flip it like a real mirror", Pref.mirrorFlip)
            ChoicePicker("Save photos to", key: Pref.mirrorSaveTo, MirrorSaveTo.self)
        case "speak": if let tool = AppModel.shared.tool(id) as? SpeakTool { Often("Ask me through the day", on: Pref.speakSchedule, every: Pref.speakEvery, [30, 60, 120, 180], set: tool.setSchedule, changed: tool.syncSchedule) }
        case "wisdom": if let tool = AppModel.shared.tool(id) as? WisdomTool { Often("Show one through the day", on: Pref.wisdomSchedule, every: Pref.wisdomEvery, [30, 60, 120, 240], set: tool.setSchedule, changed: tool.syncSchedule) }
        case "flick": Rest("Quit Flick when unused for", Pref.flickUnused) { FlickLink.shared.doze() }
        case "minicast": Rest("Turn off when unused for", Pref.tandemUnused) { TandemService.shared.rest() }
        case "menubar": ChoicePicker("Hide them again", key: Pref.menuBarRehide, RehideMode.self)
        default: EmptyView()
        }
    }
}

// MARK: Rows

/// A switch for one setting.
private struct Flip: View {
    let title: String
    @AppStorage private var on: Bool
    init(_ title: String, _ key: String, _ normal: Bool = false) { (self.title, _on) = (title, AppStorage(wrappedValue: normal, key)) }
    var body: some View { Toggle(title, isOn: $on) }
}

private struct Corner: View {
    @AppStorage(Pref.floatCorner) private var corner = "3"
    var body: some View { Choose("New windows open", selection: $corner, menu: true, options: FloatTool.cornerNames.enumerated().map { (String($0.offset), $0.element) }) }
}

private struct Often: View {
    let title: String, choices: [Int], set: (Bool) -> Void, changed: () -> Void
    @AppStorage private var on: Bool
    @AppStorage private var every: Int
    init(_ title: String, on: String, every: String, _ choices: [Int], set: @escaping (Bool) -> Void, changed: @escaping () -> Void) {
        (self.title, self.choices, self.set, self.changed) = (title, choices, set, changed)
        (_on, _every) = (AppStorage(wrappedValue: false, on), AppStorage(wrappedValue: 60, every))
    }
    var body: some View {
        Toggle(title, isOn: Binding(get: { on }, set: { set($0) }))
        if on { Choose("Every", selection: Binding(get: { every }, set: { every = $0; changed() }), options: (choices.contains(every) ? choices : (choices + [every]).sorted()).map { ($0, Fmt.short(Double($0) * 60)) }) }
    }
}

private struct Rest: View {
    let title: String, changed: () -> Void
    @AppStorage private var minutes: Int
    init(_ title: String, _ key: String, changed: @escaping () -> Void) { (self.title, self.changed, _minutes) = (title, changed, AppStorage(wrappedValue: 0, key)) }
    var body: some View { Choose(title, selection: $minutes, menu: true, options: OnDemand.choices.map { ($0.minutes, $0.label) }).onChange(of: minutes) { changed() } }
}

private struct InboxOptions: View {
    @AppStorage(Pref.chatHistory) private var reads = false
    @AppStorage(Pref.chatDirect) private var direct = false
    var body: some View {
        Toggle("Show my newest conversations", isOn: $reads)
            .onChange(of: reads) { ChatHistory.shared.settingChanged(); if reads { ChatHistory.shared.askForNames() } }
        Toggle("Send without opening Messages", isOn: $direct)
    }
}

/// Used by the Music page's gear and by its page in Settings.
struct MusicOptions: View {
    @AppStorage(Pref.musicPlayer) private var player = MusicPlayer.either.rawValue
    @AppStorage(Pref.musicUnused) private var unused = 15
    var body: some View {
        Choose("Show", selection: $player, options: MusicPlayer.allCases.map { ($0.rawValue, $0.label) })
        Choose("If Nook opened it, quit it after a pause of", selection: $unused, menu: true, options: OnDemand.choices.map { ($0.minutes, $0.label) })
        Flip("Volume on this page", Pref.musicVolume)
        Flip("Volume by the camera when it changes", Pref.notchLevels)
    }
}

/// Home's few: how Nook opens, and what the strip says.
private struct LiveHome: View {
    let about: String
    @AppStorage(Pref.notchOpen) private var opens = "hover"
    var body: some View {
        if about == "home" {
            LabeledContent("What’s on Home, and where") { Button("Arrange…") { AppModel.shared.settings.show("home") } }
            LabeledContent("Tools in the strip below") { Button("Choose…") { AppModel.shared.settings.show("tools") } }
            Flip("Names under the icons", Pref.notchStripNames)
            Choose("Opens with", selection: $opens, options: [("hover", "Pointing"), ("click", "A click")])
            Flip("Type as soon as it opens", Pref.notchType)
            LabeledContent { HoodRecorder(key: Pref.shortcutNotch) } label: { Text("Open Nook from the keyboard") }
        } else {
            LabeledContent("City and weather on Home") { Button("Change…") { AppModel.shared.settings.show("home") } }
        }
    }
}

/// Whether a tool's things show by the camera while Nook is closed.
struct LiveToggles: View {
    let tool: String
    @AppStorage(Pref.liveKinds) private var kinds = LiveKind.standard
    @AppStorage(Pref.notchActivity) private var on = true
    var body: some View {
        let shown = on ? LiveKind.list(kinds) : []
        ForEach(LiveKind.of(tool)) { kind in Toggle(kind.asks, isOn: Binding(get: { shown.contains(kind) }, set: { LiveCenter.set(kind, $0) })) }
    }
}
