import NookCore
#if !PORT
import ServiceManagement
#endif
import SwiftUI

// The half of the welcome that sets Nook up. Everything in it is a setting you can change later.

// MARK: - Home

/// A few Homes that are ready to use, drawn with what is really on this Mac.
struct HomeChoices: View {
    struct Layout: Identifiable { let id: String, detail: String, tiles: String }
    static let all = [Layout(id: "A bit of everything", detail: "Date, timer, book, to-dos, copies", tiles: "sky:0.6.6,timer:0.9.6,book:0.5.6,next:0.7.3,clipboard:3.7.3"),
                      Layout(id: "Just the day", detail: "The date and what’s next", tiles: "sky:0.6.6,next:0.7.3,week:3.7.3"),
                      Layout(id: "Studying", detail: "Focus, to-dos and your book", tiles: "timer:0.9.6,next:0.7.6,book:0.5.6"),
                      Layout(id: "At a glance", detail: "Music, websites, files and copies", tiles: "sky:0.6.6,music:0.7.2,sites:2.7.2,tray:4.7.2,clipboard:0.7.6")]
    @AppStorage(Pref.notchGrid) private var saved = ""
    /// The Home you had when you came here, if you made your own.
    @State private var own: Layout?
    private var picked: String { saved.isEmpty ? Self.all[0].tiles : saved }

    var body: some View {
        let shown = Array(((own.map { [$0] } ?? []) + Self.all).prefix(4))
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
            ForEach(shown) { layout in
                let tiles = HomeGrid.tiles(layout.tiles), full = HomeBoard.size(tiles, rows: 6), on = HomeGrid.tiles(picked) == tiles
                Press { Haptic.tick(major: false); withAnimation(Motion.page) { saved = layout.tiles } } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HomeBoard(tiles: tiles, rows: 6, room: min(272, full.width * 66 / full.height)).environment(\.previewing, true).allowsHitTesting(false).accessibilityHidden(true)
                            .frame(width: 272, height: 66, alignment: .leading)
                        HStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(layout.id).font(.system(size: 13, weight: .semibold))
                                Text(layout.detail).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                            }
                            .lineLimit(1)
                            Spacer(minLength: 0)
                            Glyph(on ? "checkmark.circle.fill" : "circle").font(.system(size: 17, weight: .medium)).opacity(on ? 1 : 0.35)
                        }
                    }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading).well(radius: 20, lit: on)
                }
                .buttonStyle(SoftPress(scale: 0.97))
                .accessibilityLabel("\(layout.id). \(layout.detail)").accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .onAppear {
            guard own == nil, !saved.isEmpty, !Self.all.contains(where: { HomeGrid.tiles($0.tiles) == HomeGrid.tiles(saved) }) else { return }
            own = Layout(id: "The one you have", detail: "As you arranged it", tiles: saved)
        }
    }
}

// MARK: - Yours

/// The few settings nearly everyone changes.
struct MakeItYours: View {
    @AppStorage(Pref.notchOpen) private var mode = "hover"
    @AppStorage(Pref.notchScale) private var scale = 1.0
    @AppStorage(Pref.notchLevels) private var levels = false
    @AppStorage(Pref.weather) private var weather = false
    @State private var store = WeatherStore.shared
    @State private var changing = false
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var failed = false

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 14) {
                name("Weather for")
                if weather, let place = store.place, !changing {
                    Label(place.name, systemImage: "checkmark.circle.fill").font(.system(size: 13.5, weight: .semibold))
                    Spacer()
                    HoodButton(title: "Change", symbol: "pencil", label: true) { withAnimation(Motion.page) { changing = true } }
                } else { CityField { changing = false } }
            }
            .modifier(Row(tall: nil))
            HStack(spacing: 14) {
                name("Open with")
                LensPicker(options: [("hover", "Pointing at it"), ("click", "Only a click")], selection: Binding(get: { mode }, set: { mode = $0 ?? mode }))
            }
            .modifier(Row())
            HStack(spacing: 14) {
                name("Size")
                LensPicker(options: [(0.9, "Smaller"), (1.0, "Usual"), (1.12, "Larger")], selection: Binding(get: { [0.9, 1, 1.12].min { abs($0 - scale) < abs($1 - scale) } }, set: { AppModel.shared.notch.resize(to: $0 ?? 1, live: false) }))
            }
            .modifier(Row())
            Toggle("Show volume and brightness by the camera", isOn: $levels).toggleStyle(HoodRowSwitch()).modifier(Row())
            Toggle(failed ? "macOS didn’t allow that. Try System Settings, Login Items." : "Open Nook when I log in", isOn: Binding(get: { login }, set: set)).toggleStyle(HoodRowSwitch()).modifier(Row())
        }
        .font(.system(size: 13.5, weight: .semibold))
    }

    private func name(_ text: String) -> some View { Text(text).frame(width: 92, alignment: .leading) }
    private struct Row: ViewModifier {
        var tall: CGFloat? = 45
        func body(content: Content) -> some View { content.padding(.horizontal, 14).padding(.vertical, tall == nil ? 6 : 0).frame(minHeight: 45).frame(height: tall).well(radius: 17) }
    }
    private func set(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Pref.loginItem)
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            failed = false
        } catch { failed = true }
        login = SMAppService.mainApp.status == .enabled
    }
}

/// Type a city, then pick it from what Open-Meteo finds.
struct CityField: View {
    var done: () -> Void = {}
    @State private var query = WeatherStore.guess
    @State private var found: [WeatherPlace]?
    @State private var searching = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("City", text: $query).textFieldStyle(.plain).font(.system(size: 14, weight: .medium))
                    .padding(.horizontal, 13).frame(minWidth: 180, maxWidth: 230).frame(height: 32).background(.black.opacity(0.36), in: .capsule)
                    .onSubmit(search)
                HoodButton(title: searching ? "Searching" : "Search", symbol: "magnifyingglass", filled: true, label: true, action: search)
            }
            if let found {
                if found.isEmpty { Text("No city found. Check the spelling and your connection.").font(.system(size: 12, weight: .medium)) }
                HStack(spacing: 7) {
                    ForEach(found.prefix(3)) { place in
                        Press {
                            UserDefaults.standard.set(true, forKey: Pref.weather)
                            WeatherStore.shared.choose(place)
                            withAnimation(Motion.page) { self.found = nil; done() }
                        } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(place.name).font(.system(size: 12.5, weight: .semibold))
                                Text(place.region).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.75))
                            }
                            .lineLimit(1).padding(.horizontal, 12).frame(height: 40).background(.black.opacity(0.36), in: .rect(cornerRadius: 12))
                        }
                        .buttonStyle(SoftPress())
                    }
                }
                .transition(.blurFade)
            }
        }
    }

    private func search() {
        let name = query.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !searching else { return }
        searching = true
        Task {
            let places = await WeatherStore.search(name)
            searching = false
            withAnimation(Motion.page) { found = places ?? [] }
        }
    }
}

// MARK: - Shortcuts

/// The few shortcuts worth having, ready to press. Pick a set, or click one and press your own.
struct ShortcutChoices: View {
    @State private var looked = 0
    private static let rows: [(key: String, name: String, detail: String, symbol: String)] = [
        (Pref.shortcutNotch, "Open Nook", "Ready to type", "rectangle.topthird.inset.filled"), (Pref.shortcutX, "First website", "Press again to hide it", "macwindow.on.rectangle"),
        (Pref.shortcutBook, "Your book", "At your page", "book.closed.fill"), ("shortcut.clipboard", "Clipboard", "What you copied", "doc.on.clipboard"),
        (Pref.shortcutTimer, "New timer", "Type a time", "timer"), (Pref.shortcutPlan, "New to-do", "Type it, press Return", "checklist")]

    var body: some View {
        let _ = looked, set = ShortcutSet.now
        VStack(spacing: 8) {
            LensPicker(options: ShortcutSet.allCases.map { ($0, $0.rawValue) }, selection: Binding(get: { set }, set: { $0?.use(); looked += 1 }))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                ForEach(Self.rows, id: \.key) { row in ShortcutRow(key: row.key, name: row.name, detail: row.detail, symbol: row.symbol) }
            }
            Text(set == .arrows ? "With these, ⌥ and an arrow no longer jumps by a word or paragraph while you type." : "Every tool can have one, in Settings, Shortcuts.")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.78)).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 4).contentTransition(.opacity)
        }
        .animation(Motion.page, value: set)
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in looked += 1 }
    }
}

private struct ShortcutRow: View {
    let key: String, name: String, detail: String, symbol: String
    @AppStorage private var stored: String
    @State private var recorder: KeyRecorder
    init(key: String, name: String, detail: String, symbol: String) {
        (self.key, self.name, self.detail, self.symbol) = (key, name, detail, symbol)
        _stored = AppStorage(wrappedValue: "", key)
        _recorder = State(initialValue: KeyRecorder(key: key))
    }
    var body: some View {
        let recording = recorder.recording, mine = Shortcut(stored: stored), taken = AppModel.shared.hotkeys.unavailable.contains(key)
        Press {
            // The first click takes the keys it shows. After that, a click is for keys of your own.
            if mine == nil, !recording, let new = recorder.suggested { recorder.assign(new) }
            else if recording { recorder.stop() } else { AppModel.shared.notch.pin(); recorder.start() } } label: {
            HStack(spacing: 12) {
                Glyph(symbol).font(.system(size: 17, weight: .medium)).frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.system(size: 13.5, weight: .semibold))
                    Text(recorder.message ?? (taken ? "Another app has these keys" : mine == nil ? "Click to use these keys" : detail)).font(.system(size: 11.5, weight: .medium)).foregroundStyle(recorder.message != nil || taken ? .orange : .white.opacity(0.78))
                }
                .lineLimit(1)
                Spacer(minLength: 4)
                if recording { Text("Press keys").font(.system(size: 12.5, weight: .semibold)).transition(.blurFade) }
                // Faint: not set yet, only what it could be.
                else if let keys = mine ?? recorder.suggested { KeyCaps(shortcut: keys, side: 27).opacity(mine == nil ? 0.4 : 1).transition(.blurFade) }
            }
            .padding(.horizontal, 14).frame(height: 62).well(radius: 18, lit: recording)
        }
        .buttonStyle(SoftPress(scale: 0.97))
        .contextMenu {
            if mine == nil, let new = recorder.suggested { Button("Use \(new.label)") { recorder.assign(new) } }
            if mine != nil { Button("Remove the shortcut") { recorder.clear() } }
        }
        .animation(Motion.page, value: recording)
        .onDisappear { recorder.stop() }
        .accessibilityLabel("\(name), \(mine?.label ?? "no shortcut")").accessibilityHint("Records a new shortcut")
    }
}

// MARK: - Worth setting up

/// What needs a minute before it is any use. Do it here, or be reminded of the rest.
struct WorthSettingUp: View {
    @AppStorage(Pref.tips) private var remind = true
    @State private var mail = MailBox.shared
    @State private var looked = 0

    var body: some View {
        let _ = looked, rows = Tip.allCases.filter { ![.weather, .phone].contains($0) && $0.possible }
        VStack(spacing: 8) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                ForEach(rows) { tip in
                    let done = tip.done
                    HStack(spacing: 12) {
                        TipMark(tip: tip, size: 30).frame(width: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tip.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                            Text(tip == .mail && mail.problem(.all) != nil ? "macOS said no. Try again, or allow it in System Settings." : tip.detail).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.78))
                                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        if done { Image(systemName: "checkmark.circle.fill").font(.system(size: 19, weight: .medium)).transition(.blurFade).accessibilityLabel("Done") }
                        else { HoodButton(title: tip.action, symbol: "plus", label: true) { tip.act(); looked += 1 } }
                    }
                    .padding(.horizontal, 13).frame(height: 68).well(radius: 18)
                }
            }
            Toggle("Remind me about the rest over the next few days", isOn: $remind)
                .toggleStyle(HoodRowSwitch()).font(.system(size: 13.5, weight: .semibold)).padding(.horizontal, 14).frame(height: 46).well(radius: 17)
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in withAnimation(Motion.page) { looked += 1 } }
    }
}

struct OtherApps: View {
    var body: some View { VStack(spacing: 10) { ForEach(ConnectedApp.allCases) { ConnectCard(app: $0, roomy: false) } } }
}

// MARK: - Ready

/// Three things to do first, each a press away, and where to find the rest.
struct FirstThings: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                thing("Set a timer", "Type a time, like 10m tea", "timer", "timer")
                thing("Write a to-do", "Add a day and it reminds you", "checklist", "plan")
                thing("Open a book", "Any PDF, always at your page", "book.closed.fill", "book")
            }
            VStack(spacing: 0) {
                line("gearshape.fill", "The gear at the top right", "has the settings for the page you’re on.")
                line("pin.fill", "The pin beside it", "keeps Nook open while you use other apps.")
                line("magnifyingglass", "Can’t find something?", "Just type its name. Everything Nook does is there.")
            }
            .padding(.vertical, 4).well(radius: 20)
        }
    }
    private func thing(_ title: String, _ detail: String, _ symbol: String, _ id: String) -> some View {
        Press { Welcome.finish(to: id) } label: {
            VStack(alignment: .leading, spacing: 3) {
                Glyph(symbol).font(.system(size: 21, weight: .medium))
                Spacer(minLength: 0)
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.78)).lineLimit(1).minimumScaleFactor(0.85)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).frame(height: 106).well(radius: 20)
        }
        .buttonStyle(SoftPress(scale: 0.96))
    }
    private func line(_ symbol: String, _ lead: String, _ rest: String) -> some View {
        HStack(spacing: 12) {
            Glyph(symbol).font(.system(size: 14, weight: .medium)).frame(width: 22)
            Text("\(Text(lead).fontWeight(.semibold)) \(Text(rest).foregroundStyle(.white.opacity(0.82)))").font(.system(size: 13, weight: .medium))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 15).frame(height: 38).accessibilityElement(children: .combine)
    }
}
