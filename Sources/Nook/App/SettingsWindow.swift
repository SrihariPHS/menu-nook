import AppKit
import NookCore
#if !PORT
import ServiceManagement
#endif
import SwiftUI

/// One page of the settings window. Every setting Nook has is on one of these, and nowhere else.
struct SettingsPlace: Identifiable, Hashable {
    let id: String, title: String, symbol: String
    var detail = ""

    static let nook: [SettingsPlace] = [
        .init(id: "home", title: "Home", symbol: "house.fill", detail: "What the first page shows, and how big each part is."),
        .init(id: "tools", title: "Tools", symbol: "square.grid.2x2.fill", detail: "Turn tools on or off, and choose the few that stay under the notch."),
        .init(id: "camera", title: "Beside the camera", symbol: "inset.filled.topthird.rectangle", detail: "What you can see while Nook is closed."),
        .init(id: "look", title: "Look", symbol: "paintbrush.fill", detail: "Letters, glass, size and movement."),
        .init(id: "opening", title: "Opening", symbol: "cursorarrow.rays", detail: "How it opens and closes, and on which screens."),
        .init(id: "shortcuts", title: "Shortcuts", symbol: "command", detail: "Keys that work from any app."),
    ]
    static let connected: [SettingsPlace] = ConnectedApp.allCases.map { .init(id: $0.rawValue, title: $0.name, symbol: $0.symbol, detail: $0.blurb) }
    /// The ones that need another app are under Connected apps.
    static var tools: [SettingsPlace] { Strip.all.filter { !Strip.connected.contains($0) }.map { .init(id: $0, title: ToolCard.name($0), symbol: ToolCard.symbol($0), detail: Strip.blurb($0)) } }
    static let more: [SettingsPlace] = [
        .init(id: "general", title: "General", symbol: "gearshape.fill", detail: "Login, updates and starting again."),
        .init(id: "energy", title: "Energy", symbol: "leaf.fill", detail: "What Nook uses, and everything that can cost battery."),
        .init(id: "agents", title: "Commands", symbol: "terminal.fill", detail: "Run Nook from a terminal, a script or an agent."),
        .init(id: "about", title: "About", symbol: "info.circle.fill"),
    ]
    static func named(_ id: String) -> SettingsPlace? { (nook + connected + tools + more).first { $0.id == id } }
}

/// Where the settings window is. Any page can be asked for by name: "timer", "shortcuts", "flick".
@Observable
final class SettingsModel {
    private(set) var page = "home"
    var query = ""
    /// Names pages have had before, so old links and commands still land somewhere sensible.
    private static let before = ["notch": "home", "strip": "tools", "closed": "camera", "live": "camera", "displays": "opening", "folder": "general", "appearance": "look", "advanced": "energy", "minicast": "tandem"]

    func go(_ section: String) {
        query = ""
        let id = Self.before[section] ?? section
        if SettingsPlace.named(id) != nil { page = id }
    }
    func step(_ by: Int) {
        let all = (SettingsPlace.nook + SettingsPlace.connected + SettingsPlace.tools + SettingsPlace.more).map(\.id), i = (all.firstIndex(of: page) ?? 0) + by
        if all.indices.contains(i) { page = all[i] }
    }
}

/// A plain NSWindow hosting SwiftUI (the SwiftUI `Settings` scene is awkward to bring forward
/// from a menu-bar-only app). While it's open Nook becomes a regular app so the window can
/// take focus; closing it returns Nook to the menu bar only and frees the window.
final class SettingsWindowController: NSObject, NSWindowDelegate {
    let model = SettingsModel()
    private var window: NSWindow?

    func show(_ section: String? = nil) {
        if let section { withAnimation(window == nil ? nil : Motion.page) { model.go(section) } }
        if window == nil { AppModel.shared.notch.undo.begin() }
        AppModel.shared.notch.hide(animated: false)
        AppModel.shared.notch.letGo()
        // Once the notch has gone, so the two are never in memory together.
        DispatchQueue.main.async { [weak self] in self?.open() }
    }

    private func open() {
        let w = window ?? makeWindow()
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        if w.isMiniaturized { w.deminiaturize(nil) }
        // The nonactivating menu panel must give up key status before AppKit
        // promotes this window to a regular app window.
        DispatchQueue.main.async { [weak self, weak w] in
            guard let self, let w, self.window === w else { return }
            NSApp.activate()
            w.makeKeyAndOrderFront(nil)
            w.makeMain()
            #if !PORT  // On Windows starting Nook again opens the notch, over this.
            if !NSApp.isActive && Bundle.main.isApp {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                config.createsNewApplicationInstance = false
                NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config)
            }
            #endif
        }
    }

    private func makeWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: SettingsView.size),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Nook Settings"
        w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        // Dark in either appearance, like the notch it sets up.
        w.appearance = NSAppearance(named: .darkAqua)
        w.isOpaque = false
        w.backgroundColor = .clear
        // The editors are one width, so only the height is yours to choose.
        w.minSize = NSSize(width: SettingsView.size.width, height: 520)
        w.maxSize = NSSize(width: SettingsView.size.width, height: 1400)
        let host = NSHostingView(rootView: SettingsView(model: model))
        host.sizingOptions = []
        w.contentView = host
        w.center()
        w.setFrameAutosaveName("NookSettings2")
        w.delegate = self
        window = w
        return w
    }

    func close() { window?.close() }

    func windowWillClose(_ notification: Notification) {
        window?.contentView = nil
        window = nil
        NSApp.setActivationPolicy(.accessory)
        DispatchQueue.main.async { Memory.giveBack() }
    }
}

struct SettingsView: View {
    @Bindable var model: SettingsModel
    @FocusState private var searching: Bool
    private static let side: CGFloat = 214
    static let size = CGSize(width: side + SettingsPage.width + 56, height: 700)

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: Self.side)
            ScrollView {
                Group {
                    if searched { SearchResults(model: model) } else { SettingsBody(id: model.page) }
                }
                .formStyle(HoodForm(lazy: true))
                .frame(width: SettingsPage.width)
                .padding(.top, 26).padding(.bottom, 34)
                .frame(maxWidth: .infinity)
            }
            .id(searched ? "search" : model.page)
            .scrollEdgeEffectStyle(.soft, for: .top)
            // Clear of the window's round corners.
            .contentMargins(.vertical, 22, for: .scrollIndicators)
            // The page before it goes at once: two pages at a time cost twice the memory.
            .transition(.asymmetric(insertion: .blurFade, removal: .identity))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { SettingsGlass().ignoresSafeArea() }
        .ignoresSafeArea()
        .foregroundStyle(.white, .white.opacity(0.78), .white.opacity(0.6))
        .tint(.white)
        .environment(\.colorScheme, .dark)
        .animation(Motion.page, value: model.page)
        .animation(Motion.page, value: searched)
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in AppModel.shared.notch.undo.changed() }
        .background {
            // ⌘F to search, ⌘↑ and ⌘↓ between pages, ⌘Z, ⌘W to close: there is no menu to hold them.
            Group {
                Button("") { searching = true }.keyboardShortcut("f")
                Button("") { model.step(-1) }.keyboardShortcut(.upArrow)
                Button("") { model.step(1) }.keyboardShortcut(.downArrow)
                Button("") { withAnimation(Motion.layout) { AppModel.shared.notch.undo.undo() } }.keyboardShortcut("z")
                Button("") { AppModel.shared.settings.close() }.keyboardShortcut("w")
            }
            .opacity(0).accessibilityHidden(true)
        }
    }

    private var searched: Bool { !model.query.trimmingCharacters(in: .whitespaces).isEmpty }

    private var sidebar: some View {
        VStack(spacing: 10) {
            // The window's own buttons sit here, and it is moved by this.
            Color.clear.frame(height: 34).contentShape(.rect).gesture(WindowDragGesture())
            WellField(prompt: "Search", symbol: "magnifyingglass", text: $model.query, focus: $searching, submit: { if let first = SettingsIndex.find(model.query).first { withAnimation(Motion.page) { model.go(first.section) } } })
                .onExitCommand { model.query = ""; searching = false }
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        group(nil, SettingsPlace.nook)
                        group("Connected apps", SettingsPlace.connected)
                        group("Each tool", SettingsPlace.tools)
                        group("Nook itself", SettingsPlace.more)
                    }
                    .padding(.bottom, 16)
                }
                .scrollIndicators(.never).scrollEdgeEffectStyle(.soft, for: .all)
                .onChange(of: model.page, initial: true) { _, page in withAnimation(Motion.page) { scroller.scrollTo(page) } }
            }
        }
        .padding(.leading, 14).padding(.trailing, 4)
    }

    @ViewBuilder private func group(_ title: String?, _ places: [SettingsPlace]) -> some View {
        if let title { Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(0.6)).padding(.leading, 10).padding(.top, 14).padding(.bottom, 4).accessibilityAddTraits(.isHeader) }
        ForEach(places) { place in SideRow(place: place, here: !searched && model.page == place.id) { withAnimation(Motion.page) { model.go(place.id) } }.id(place.id) }
    }
}

private struct SideRow: View {
    let place: SettingsPlace, here: Bool
    let open: () -> Void
    @State private var over = false
    var body: some View {
        Press(action: open) {
            HStack(spacing: 10) {
                Glyph(place.symbol).font(.system(size: 13, weight: .medium)).frame(width: 20)
                Text(place.title).font(.system(size: 13, weight: here ? .semibold : .medium)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white.opacity(here || over ? 1 : 0.84))
            .padding(.horizontal, 10).frame(height: 30)
            .background(.white.opacity(here ? 0.18 : over ? 0.08 : 0), in: .rect(cornerRadius: 10, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(SoftPress(scale: 0.98))
        .onHover { over = $0 }.animation(Motion.hover, value: over)
        .accessibilityAddTraits(here ? .isSelected : [])
    }
}

/// Black at the top, clearing towards the foot, as the notch does. What is behind is blurred, so
/// words stay easy to read.
private struct SettingsGlass: View {
    @Environment(\.accessibilityReduceTransparency) private var solid
    var body: some View {
        if solid { Color(white: 0.09) } else {
            Behind().overlay(LinearGradient(stops: [.init(color: .black.opacity(0.94), location: 0), .init(color: .black.opacity(0.78), location: 0.3), .init(color: .black.opacity(0.58), location: 1)], startPoint: .top, endPoint: .bottom))
        }
    }
    private struct Behind: NSViewRepresentable {
        func makeNSView(context: Context) -> NSVisualEffectView {
            let v = NSVisualEffectView()
            (v.material, v.blendingMode, v.state) = (.hudWindow, .behindWindow, .followsWindowActiveState)
            return v
        }
        func updateNSView(_ view: NSVisualEffectView, context: Context) {}
    }
}

// MARK: - Pages

/// A page: its name, what it is for, then everything in it.
private struct SettingsBody: View {
    let id: String
    var body: some View {
        let state = AppModel.shared.notch.state, place = SettingsPlace.named(id)
        if let place {
            VStack(alignment: .leading, spacing: 22) {
                PageHead(place: place)
                switch id {
                case "home": ArrangeHome(state: state); Form { WeatherSection() }
                case "tools": ArrangeTools(state: state); ToolGrid()
                case "camera": ClosedSettings(state: state)
                case "look": LookSettings(state: state); Form { MovementSection() }
                case "opening": Form { ScreensSection() }; OpeningSettings()
                case "shortcuts": ShortcutsPage()
                case "general": GeneralPage()
                case "energy": AdvancedPage()
                case "agents": AgentsPage()
                case "about": AboutPage()
                default: if let app = ConnectedApp(rawValue: id) { ConnectedPage(app: app) } else { ToolOptions(id: id) }
                }
            }
        }
    }
}

private struct PageHead: View {
    let place: SettingsPlace
    @State private var changed = 0
    var body: some View {
        let _ = changed, undo = AppModel.shared.notch.undo, part = SettingsPage.Part(rawValue: place.id), tool = Strip.all.contains(place.id) ? place.id : nil
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(place.title).titled(26).accessibilityAddTraits(.isHeader)
                if !place.detail.isEmpty { Text(place.detail).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.78)).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 12)
            if place.id == "opening" { HoodButton(title: "Try it", symbol: "play.fill", filled: true, label: true) { AppModel.shared.notch.rehearse() } }
            if part != nil || place.id == "shortcuts" {
                HoodButton(title: "Undo", symbol: "arrow.uturn.backward") { withAnimation(Motion.layout) { undo.undo() } }.opacity(undo.steps.isEmpty ? 0.4 : 1).disabled(undo.steps.isEmpty)
            }
            if let part { HoodButton(title: "Put this page back to normal", symbol: "arrow.counterclockwise") { part.reset() } }
            if let tool {
                Toggle(isOn: Binding(get: { Strip.isOn(tool) }, set: { Strip.set(tool, $0) })) { EmptyView() }.toggleStyle(HoodSwitch())
                    .accessibilityLabel(place.title).help(Strip.isOn(tool) ? "Turn off" : "Turn on").padding(.top, 5)
            }
        }
        .padding(.leading, 4)
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in if tool != nil { changed += 1 } }
    }
}

// MARK: Home, Look and Opening

private struct WeatherSection: View {
    @AppStorage(Pref.weather) private var on = false
    @State private var query = ""
    @State private var found: [WeatherPlace]?
    @State private var searching = false
    @FocusState private var focused: Bool
    private var store: WeatherStore { .shared }

    var body: some View {
        Section {
            LabeledContent("City") {
                HStack(spacing: 8) {
                    if on, let place = store.place { Text(place.name).foregroundStyle(.secondary); Button("Turn off") { withAnimation(Motion.layout) { on = false; store.choose(nil) } } }
                    WellField(prompt: on ? "Change city" : "Type a city, then Return", symbol: "location.fill", text: $query, focus: $focused, submit: search).frame(width: 230)
                }
            }
            if searching { Note("Searching…") }
            if let found {
                if found.isEmpty { Note("No city found with that name. Check the spelling.") }
                ForEach(found.prefix(4)) { place in
                    LabeledContent { Button("Choose") { withAnimation(Motion.layout) { on = true; store.choose(place); self.found = nil; query = "" } } } label: { Text(place.name); Text(place.region).font(.system(size: 11.5)).foregroundStyle(.secondary) }
                }
            }
        } header: { Text("Weather") } footer: { Note("From Open-Meteo, and only checked when you open the notch.") }
    }

    private func search() {
        let name = query.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !searching else { return }
        searching = true
        Task {
            let places = await WeatherStore.search(name)
            searching = false
            withAnimation(Motion.layout) { found = places ?? [] }
        }
    }
}

private struct MovementSection: View {
    var body: some View {
        Section("Movement and colour") {
            ChoicePicker("Motion", key: Pref.motion, MotionMode.self)
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { Note("Reduce Motion is on in System Settings, so Nook uses gentle fades.") }
            AccentPicker("Alert colour", key: Pref.accent)
        }
    }
}

private struct ScreensSection: View {
    @AppStorage(Pref.islandMotion) private var movement = "standard"
    @AppStorage(Pref.islandPosition) private var position = 0.0
    @AppStorage(Pref.islandLocked) private var locked = false
    @AppStorage(Pref.island) private var island = "always"
    @AppStorage("float.edgeDrop") private var drop = true
    var body: some View {
        Section("Island shape and position") {
            IslandChoices()
            Choose("Show the island", selection: $island, options: [("always", "Always"), ("activity", "During activity"), ("never", "Never")])
            if island != "never" {
                Choose("Island movement", selection: $movement, options: [("still", "None"), ("standard", "Smooth"), ("quick", "Quick")])
                LabeledContent("Horizontal position") {
                    Slider(value: $position, in: -1...1).frame(maxWidth: 190)
                    Button("Center") { position = 0 }.disabled(position == 0)
                }
                Toggle("Lock island position", isOn: $locked)
                Note("Hold Option and drag the closed island left or right. Position applies to every floating island. The camera stays fixed.")
            }
            if island != "always" { Note("On a screen with neither, a small Nook icon appears in the menu bar so you can always get in.") }
        }
        Section("Dragging") { Toggle("Take files, videos and links dragged to the notch", isOn: $drop) }
    }
}

// MARK: - Tools

/// A tool as it is in the grid: what it is, and whether you have it.
struct ToolCard: View {
    let id: String
    let open: () -> Void
    @State private var over = false

    static var all: [String] { Strip.all }
    static func name(_ id: String) -> String { id == "menubar" ? "Menu bar icons" : NotchController.made(id)?.name ?? id }
    static func symbol(_ id: String) -> String { NotchController.made(id)?.symbol ?? "square" }

    var body: some View {
        let on = Strip.isOn(id), placed = Strip.shown.contains(id)
        Press(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    Glyph(Self.symbol(id)).font(.system(size: 19, weight: .medium)).frame(height: 24).opacity(on ? 1 : 0.5)
                    Spacer()
                    // Its own button, so it flips without opening the card.
                    Press { withAnimation(Motion.spring(0.3, bounce: 0.2)) { Strip.set(id, !on) } } label: { SwitchMark(on: on).scaleEffect(0.84, anchor: .trailing).padding(6).contentShape(.rect) }
                        .buttonStyle(SoftPress(scale: 0.92)).padding(-6)
                        .accessibilityLabel(Self.name(id)).accessibilityValue(on ? "On" : "Off").help(on ? "Turn off" : "Turn on")
                }
                Spacer(minLength: 8)
                Text(Self.name(id)).font(.system(size: 14, weight: .semibold)).opacity(on ? 1 : 0.7)
                Text(Strip.blurb(id)).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.7)).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading).padding(.top, 2)
                Press { withAnimation(Motion.layout) { if placed { Strip.drop(id) } else { Strip.add(id) } } } label: {
                    Label(placed ? "In the strip" : "Add to the strip", systemImage: placed ? "checkmark" : "plus").font(.system(size: 11, weight: .semibold)).contentTransition(.opacity)
                        .padding(.horizontal, 9).frame(height: 24).background(.white.opacity(placed ? 0.2 : 0.09), in: .capsule)
                }
                .buttonStyle(SoftPress(scale: 0.94)).opacity(on ? 1 : 0).disabled(!on).padding(.top, 8).help(placed ? "Click to take it off the strip" : "Show it under the notch")
            }
            .padding(14).frame(maxWidth: .infinity).frame(height: 152)
            .well(radius: 20, lit: over)
        }
        .buttonStyle(SoftPress(scale: 0.97))
        .onHover { over = $0 }
        .accessibilityElement(children: .contain).accessibilityHint("Opens its options")
    }
}

/// Every tool with its switch. Click one for its own page.
private struct ToolGrid: View {
    @State private var changed = 0
    var body: some View {
        let _ = changed
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
            ForEach(ToolCard.all, id: \.self) { id in ToolCard(id: id) { AppModel.shared.settings.show(id) } }
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in changed += 1 }
    }
}

/// One tool: where it is, its shortcut, then everything it can be told.
private struct ToolOptions: View {
    let id: String
    @State private var changed = 0
    var body: some View {
        let _ = changed, on = Strip.isOn(id), does = Strip.shortcutDoes(id)
        VStack(alignment: .leading, spacing: 24) {
            Form {
                Section {
                    LabeledContent { HoodRecorder(key: Strip.shortcut(id)) } label: { Text("Shortcut"); Text(does.prefix(1).uppercased() + does.dropFirst()).font(.system(size: 11.5)).foregroundStyle(.secondary) }
                    if on { Toggle("Keep it in the strip under the notch", isOn: Binding(get: { Strip.shown.contains(id) }, set: { if $0 { Strip.add(id) } else { Strip.drop(id) }; changed += 1 })) }
                }
            }
            if !LiveKind.of(id).isEmpty { LiveSwitches(tool: id) }
            if id == "media" { Form { Section { MusicOptions() } } }
            if let tool = AppModel.shared.tool(id) { tool.settings() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in if Strip.isOn(id) != on { changed += 1 } }
    }
}

/// Whether this tool's things show by the camera while the notch is closed.
struct LiveSwitches: View {
    let tool: String
    @AppStorage(Pref.liveKinds) private var kinds = LiveKind.standard
    @AppStorage(Pref.notchActivity) private var on = true
    @AppStorage(Pref.liveSides) private var sides = ""
    @AppStorage(Pref.liveSide) private var side = LiveSide.right.rawValue
    @AppStorage(Pref.liveShape) private var shape = LiveShape.dot.rawValue

    var body: some View {
        let mine = LiveKind.of(tool), shown = on ? LiveKind.list(kinds) : []
        Form {
            Section("Beside the camera") {
                ForEach(mine) { kind in
                    Toggle(kind.asks, isOn: Binding(get: { shown.contains(kind) }, set: { LiveCenter.set(kind, $0) }))
                    if shown.contains(kind), shape != LiveShape.notch.rawValue {
                        Choose("Where", selection: Binding(get: { LiveSide.own(sides)[kind] ?? LiveSide(rawValue: side) ?? .right }, set: { LiveSide.put(kind, $0); AppModel.shared.notch.islands?.refreshActivity() }),
                               options: LiveSide.allCases.map { ($0, $0.label) })
                    }
                }
                Note("You can also drag it: along the row, to the other side or below the camera, or away to hide it.")
            }
        }
    }
}

// MARK: - Search

/// What can be found, in the words people use for it.
struct SettingsIndex: Identifiable {
    let title: String, words: String, section: String
    var isTool = false
    /// One setting by its own label (`labels`, written by scripts/settings-labels.py), rather than a whole page.
    var isSetting = false
    var id: String { title + section }
    var symbol: String { SettingsPlace.named(section)?.symbol ?? "gearshape" }
    var place: String { SettingsPlace.named(section)?.title ?? "General" }

    static let all: [SettingsIndex] = [
        .init(title: "Arrange Home", words: "tiles size resize small wide tall layout widgets height order", section: "home"),
        .init(title: "Tools in the strip", words: "icons order dock hide size", section: "tools"),
        .init(title: "What shows beside the camera", words: "live dots pills timer music charging battery reminders word headphones airpods calendar island closed standby colour size", section: "camera"),
        .init(title: "Glass, corners and letters", words: "look font numbers calendar weight bold clear theme style transparency tiles", section: "look"),
        .init(title: "Opening and closing", words: "hover click speed delay wait distance pointer cursor leave away swipe animation pour grow", section: "opening"),
        .init(title: "Weather and city", words: "temperature forecast location", section: "home"),
        .init(title: "Displays and the island", words: "external monitor screen no notch dynamic island pill dot dip indent camera shape move drag position lock", section: "opening"),
        .init(title: "Volume and brightness by the camera", words: "sound levels", section: "camera"),
        .init(title: "Dragging files to the notch", words: "drop video link tray airdrop", section: "opening"),
        .init(title: "Open at login", words: "start startup launch", section: "general"),
        .init(title: "Updates", words: "version install automatically", section: "general"),
        .init(title: "Motion and accent", words: "animation reduce bouncy calm colour", section: "look"),
        .init(title: "Reminders about things to set up", words: "tips tour help first days suggestions", section: "general"),
        .init(title: "Show the welcome again", words: "tour onboarding introduction", section: "general"),
        .init(title: "Restore default settings", words: "reset clear", section: "general"),
        .init(title: "Memory, CPU and battery use", words: "energy power performance wakeups advanced low thrifty apple intelligence", section: "energy"),
        .init(title: "The nook command", words: "cli terminal agents script install", section: "agents"),
        .init(title: "Quit Nook", words: "about version exit", section: "about"),
        .init(title: "All shortcuts", words: "keys keyboard hotkeys record", section: "shortcuts"),
        .init(title: "Timer sound, alerts and haptics", words: "banner glow snooze trackpad drag scale", section: "timer"),
        .init(title: "Reader look and library", words: "book pdf page dark sepia fade locked bookmarks", section: "book"),
        .init(title: "Finished to-dos", words: "done ticked clear forget completed", section: "plan"),
        .init(title: "Spotify and Music", words: "player play pause quit silent hidden window volume", section: "media"),
        .init(title: "Apple Reminders and Calendar", words: "sync agenda events to-do plan card", section: "plan"),
        .init(title: "Clipboard history", words: "copy paste maccy keep number clips nine", section: "clipboard"),
        .init(title: "Copy between this Mac, your phone and other computers", words: "clipsync share phone iphone android windows linux hub pair qr code clipboard universal tailscale", section: "clipsync"),
        .init(title: "The same tray on all your devices", words: "clipsync share files shelf send phone iphone android computer sync airdrop tailscale", section: "tray"),
        .init(title: "Versions of Flick, ClipSync and Tandem", words: "update updates included inside", section: "general"),
        .init(title: "Floating videos and subtitles", words: "player captions ads corner picture in picture pip", section: "float"),
        .init(title: "X filters and sign-in", words: "twitter instagram whatsapp sites feeds reposts", section: "feeds"),
        .init(title: "Awake rules and closed lid", words: "sleep caffeine amphetamine battery charging display downloading", section: "awake"),
        .init(title: "Stats in the menu bar", words: "cpu gpu memory network temperature interval bluetooth ip", section: "stats"),
        .init(title: "Speaking questions", words: "schedule coach voice", section: "speak"),
        .init(title: "Quotes", words: "wisdom schedule lines card", section: "wisdom"),
        .init(title: "Remind me about this", words: "reminder later page selection services right click", section: "shortcuts"),
        .init(title: "Copy words or a colour from the screen", words: "ocr text picture screenshot eyedropper color paste numbers", section: "clipboard"),
        .init(title: "Study sessions", words: "pomodoro focus break rounds subject", section: "timer"),
        .init(title: "Messages, people and mail", words: "inbox chats whatsapp telegram instagram imessage text unread reply favourites contacts full disk access gmail", section: "inbox"),
        .init(title: "Tandem: use your other computers here, and this Mac from them", words: "phone android iphone screen viewer minicast computer remote control tailscale rest unused", section: "tandem"),
        .init(title: "Flick in the notch, and when it quits", words: "voice talk control computer use agent codex claude ask assistant pill below left", section: "flick"),
        .init(title: "Hide other apps’ menu bar icons", words: "bartender ice hidden divider", section: "menubar"),
    ]

    /// Every word typed has to start a word somewhere in it; names count for more.
    /// Tools, pages and single settings, best first: by name, then by the words people use for them, forgiving a
    /// slip of a key or a missing letter (`TypedSearch`). The same letters always give the same order.
    static func find(_ query: String) -> [SettingsIndex] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        let tools = ToolCard.all.map { SettingsIndex(title: ToolCard.name($0), words: Strip.blurb($0), section: $0, isTool: true) }
        let typed = TypedSearch.Typed(query)
        var seen = Set<String>()
        #if PORT
        // Pages here leave these out: they are Apple's.
        let labels = (all + labels).filter { x in !["aptic", "Tick on every", "Apple ", "eminders", "alendar", "Today's agenda", "Messages on", "newest conversations", "Full Disk", "opening Messages", "Comes out"].contains { x.title.contains($0) } }
        #else
        let labels = all + labels
        #endif
        return (tools + labels).enumerated().compactMap { n, item -> (SettingsIndex, Int, Int)? in
            let words = item.words.split(separator: " ").map(String.init) + (item.isSetting ? [item.place] : [])
            guard var score = typed.score(name: item.title, also: words) else { return nil }
            // Its words only describe a page. A setting whose own name starts with what was typed comes first.
            if !item.isTool, score == 95 { score = 88 }
            // A whole page or tool before one of its settings, when both answer as well.
            if !item.isSetting { score += 1 }
            return (item, score, n)
        }
        .sorted { ($0.1, -$0.2) > ($1.1, -$1.2) }
        .filter { seen.insert($0.0.id).inserted }
        .prefix(12).map(\.0)
    }
}

private struct SearchResults: View {
    let model: SettingsModel
    var body: some View {
        let found = SettingsIndex.find(model.query)
        VStack(spacing: 6) {
            ForEach(found) { item in
                Press { withAnimation(Motion.page) { model.go(item.section) } } label: {
                    HStack(spacing: 13) {
                        Glyph(item.symbol).font(.system(size: 15, weight: .medium)).frame(width: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                            Text(item.isSetting ? "Setting on \(item.place)" : item.place).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(.white.opacity(0.5))
                    }
                    .padding(.horizontal, 15).frame(height: 50).well(radius: 17)
                }
                .buttonStyle(SoftPress(scale: 0.98))
            }
            if found.isEmpty { Text("Nothing matches “\(model.query)”").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.78)).padding(.top, 60) }
        }
        .animation(Motion.page, value: found.map(\.id))
    }
}

// MARK: - Nook itself

struct GeneralPage: View {
    @AppStorage(Pref.tips) private var tips = true
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var confirmReset = false

    var body: some View {
        Form {
            Section {
                Toggle("Open Nook at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        UserDefaults.standard.set(on, forKey: Pref.loginItem)
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            loginError = nil
                        } catch {
                            loginError = "macOS refused: \(error.localizedDescription)"
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
                if let loginError { Note(loginError) }
            }
            UpdatesSection()
            Section {
                LabeledContent("Welcome") { Button("Show it again") { Welcome.start() } }
                Toggle("Remind me about things I haven’t set up, for the first few days", isOn: Binding(get: { tips }, set: { on in tips = on; on ? Tips.shared.begin() : Tips.shared.stop() }))
            }
            Section {
                Button("Restore default settings…", role: .destructive) { confirmReset = true }
                    .confirmationDialog("Reset Nook’s settings and shortcuts?", isPresented: $confirmReset) {
                        Button("Restore Defaults", role: .destructive) {
                            UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier ?? "app.nook.Nook")
                        }
                    } message: {
                        Text("Your timers, books and saved notes will stay on this Mac.")
                    }
            } footer: {
                Note("Resets every setting and shortcut. Timers and books are kept.")
            }
        }
    }
}

private struct UpdatesSection: View {
    private let updater = AppModel.shared.updater

    var body: some View {
        Section {
            ChoicePicker("Install updates", key: Pref.updates, UpdateMode.self)
            LabeledContent("Version \(Updater.current)") {
                Button(updater.available.map { "Update to \($0)" } ?? "Check now") {
                    Task { await updater.check(userAsked: true) }
                }
                .disabled(updater.busy)
            }
            if !updater.status.isEmpty { Note(updater.status) }
        } header: {
            Text("Updates")
        } footer: {
            Note((Updater.parts.isEmpty ? "" : "\(Updater.parts.map(\.name).formatted(.list(type: .and))) \(Updater.parts.count == 1 ? "comes" : "come") with it and \(Updater.parts.count == 1 ? "is" : "are") updated at the same time. ")
                + "Nook checks GitHub once a day, downloads the new version and restarts itself. Nothing runs in between.")
        }
    }
}

struct ShortcutsPage: View {
    var body: some View {
        Form {
            Section("Nook") {
                row("macbook", "Nook", "Opens or closes it, from any app", Pref.shortcutNotch)
                row("bell.fill", "Remind me about this", "Asks when, for the page, file or words in front of you", "shortcut.remind")
            }
            Section {
                ForEach(Strip.all, id: \.self) { id in
                    row(ToolCard.symbol(id), ToolCard.name(id), Strip.shortcutDoes(id).prefix(1).capitalized + Strip.shortcutDoes(id).dropFirst(), Strip.shortcut(id))
                }
            } header: { Text("Tools") } footer: {
                Note("Click, then press your keys. Include ⌘, ⌥ or ⌃. Esc cancels.")
            }
            Section("While Nook is open") {
                ForEach(Self.inside, id: \.0) { keys, does in
                    LabeledContent(does) { Text(keys).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white.opacity(0.78)) }
                }
            }
        }
    }
    private static let inside = [("⌘F", "Find a tool, an action or a setting"), ("← →", "Next and previous page"), ("⌘1 to ⌘9", "A place in the strip. Hold ⌘ to see the numbers"), ("Just type", "A timer, to-do, link or tool’s name"),
                                 ("⌘T  ⌘N", "New to-do, new note"), ("⌘,", "Settings for the page you’re on"), ("Esc", "Back to Home, then close")]
    private func row(_ symbol: String, _ name: String, _ does: String, _ key: String) -> some View {
        LabeledContent { HoodRecorder(key: key) } label: {
            HStack(spacing: 13) {
                Glyph(symbol).font(.system(size: 15, weight: .medium)).frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.system(size: 13, weight: .semibold))
                    Text(does).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                }
            }
        }
        .frame(minHeight: 48)
    }
}

struct AgentsPage: View {
    @State private var installedAt = CLIInstaller.installedPath
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("nook command") {
                    HStack {
                        Text(installedAt ?? "Not installed").foregroundStyle(.secondary).textSelection(.enabled)
                        Button(installedAt == nil ? "Install" : "Reinstall") {
                            message = CLIInstaller.install()
                            installedAt = CLIInstaller.installedPath
                        }
                    }
                }
                if let message { Note(message).textSelection(.enabled) }
            } footer: {
                Note("Agents and scripts drive the running app with `nook`. Commands travel as nook:// links, so nothing listens in the background.")
            }
            Section {
                DisclosureGroup("Every command") {
                    Text(CLI.usage)
                        .font(.system(size: 10.5, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                LabeledContent("Copy them all") {
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(CLI.usage, forType: .string)
                    }
                }
            }
            Section {
                Button("Show state files in Finder") {
                    let dir = JSONStore<Int>.appSupport("x").url.deletingLastPathComponent()
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    NSWorkspace.shared.activateFileViewerSelecting([dir])
                }
                if let guide = Bundle.main.url(forResource: "AGENTS", withExtension: "md") {
                    Button("Open the agent guide (AGENTS.md)") { NSWorkspace.shared.open(guide) }
                }
            }
        }
    }
}

struct AboutPage: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text("Nook").titled(30)
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")")
                .foregroundStyle(.secondary)
            Text("Small tools in your Mac’s notch.\nNative Swift, with nothing running while you’re not using it.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Quit Nook") { NSApp.terminate(nil) }.buttonStyle(HoodCapsule())
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity).padding(.top, 40)
    }
}

#if PORT
/// Lets a terminal find `nook`, which is beside the app.
enum CLIInstaller {
    static var installedPath: String? { let v = Windows.values("app.terminal"); return v.yes("on") ? v.text("path") : nil }
    static func install() -> String { Windows.values("app.terminal", ["set": true]).yes("ok") ? "Done. In a new terminal, try: nook timer 25m" : "Couldn’t change where Windows looks for commands." }
}
#else
/// Symlinks the app binary as `nook`.
enum CLIInstaller {
    static let candidates = ["/usr/local/bin/nook", NSHomeDirectory() + "/.local/bin/nook"]

    static var installedPath: String? {
        candidates.first { (try? FileManager.default.destinationOfSymbolicLink(atPath: $0)) != nil }
    }

    static func install() -> String {
        guard let target = Bundle.main.executablePath else { return "Couldn't find the app binary." }
        let fm = FileManager.default
        for path in candidates {
            let dir = (path as NSString).deletingLastPathComponent
            try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
            if (try? fm.destinationOfSymbolicLink(atPath: path)) != nil { try? fm.removeItem(atPath: path) }
            do {
                try fm.createSymbolicLink(atPath: path, withDestinationPath: target)
                let onPath = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").contains { $0 == dir }
                return onPath || dir == "/usr/local/bin"
                    ? "Installed at \(path). Try: nook timer 25m"
                    : "Installed at \(path). Add to your shell profile: export PATH=\"$HOME/.local/bin:$PATH\""
            } catch {
                continue
            }
        }
        return "Couldn't install. Run: ln -s \"\(target)\" /usr/local/bin/nook"
    }
}
#endif
