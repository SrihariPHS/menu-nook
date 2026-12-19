import AppKit
import NookCore
import ServiceManagement
import SwiftUI

/// Where the settings window is. Any page can be asked for by name: "timer", "shortcuts", "notch".
@Observable
final class SettingsModel {
    enum Tab: String, CaseIterable { case notch = "Notch", tools = "Tools", shortcuts = "Shortcuts", general = "General" }
    enum More: String, CaseIterable { case general = "Nook", folder = "Menu bar", agents = "Agents", energy = "Energy", about = "About" }
    var tab = Tab.notch
    var more = More.general
    /// The tool whose options are open.
    var tool: String?
    var query = ""

    func go(_ section: String) {
        query = ""
        switch section {
        case "notch", "home", "look": (tab, tool) = (.notch, nil)
        case "tools": (tab, tool) = (.tools, nil)
        case "shortcuts": tab = .shortcuts
        case "general": (tab, more) = (.general, .general)
        case "folder", "appearance": (tab, more) = (.general, .folder)
        case "agents": (tab, more) = (.general, .agents)
        case "advanced", "energy": (tab, more) = (.general, .energy)
        case "about": (tab, more) = (.general, .about)
        default: if ToolCard.all.contains(section) { (tab, tool) = (.tools, section) }
        }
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
        AppModel.shared.notch.hide(animated: false)
        AppModel.shared.folder.releaseForSettings()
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
            if !NSApp.isActive && Bundle.main.bundleURL.pathExtension == "app" {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                config.createsNewApplicationInstance = false
                NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config)
            }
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
        w.minSize = NSSize(width: SettingsView.size.width, height: 480)
        w.maxSize = NSSize(width: SettingsView.size.width, height: 1400)
        let host = NSHostingView(rootView: SettingsView(model: model))
        host.sizingOptions = []
        w.contentView = host
        w.center()
        w.setFrameAutosaveName("NookSettingsWindow")
        w.delegate = self
        window = w
        return w
    }

    func close() { window?.close() }

    func windowWillClose(_ notification: Notification) {
        window?.contentView = nil
        window = nil
        NSApp.setActivationPolicy(.accessory)
        DispatchQueue.main.async { DispatchQueue.global(qos: .utility).async { _ = malloc_zone_pressure_relief(nil, 0) } }
    }
}

struct SettingsView: View {
    @Bindable var model: SettingsModel
    @FocusState private var searching: Bool
    static let size = CGSize(width: 704, height: 640)

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                Group {
                    if !model.query.trimmingCharacters(in: .whitespaces).isEmpty { SearchResults(model: model) }
                    else {
                        switch model.tab {
                        case .notch: NotchTab()
                        case .tools: if let tool = model.tool { ToolOptions(id: tool) { withAnimation(Motion.page) { model.tool = nil } }.id(tool) } else { ToolGrid { id in withAnimation(Motion.page) { model.tool = id } } }
                        case .shortcuts: ShortcutsPage()
                        case .general: GeneralTab(model: model)
                        }
                    }
                }
                .transition(.blurFade)
                .formStyle(HoodForm())
                .frame(width: SettingsPage.width)
                .padding(.top, 6).padding(.bottom, 30)
                .frame(maxWidth: .infinity)
            }
            .id("\(model.tab)\(model.tool ?? "")\(model.more)")
            .scrollEdgeEffectStyle(.soft, for: .top)
            .transition(.blurFade)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { SettingsGlass().ignoresSafeArea() }
        .ignoresSafeArea()
        .foregroundStyle(.white, .white.opacity(0.78), .white.opacity(0.6))
        .tint(.white)
        .environment(\.colorScheme, .dark)
        .animation(Motion.page, value: model.tab)
        .animation(Motion.page, value: model.tool)
        .animation(Motion.page, value: model.more)
        .background {
            // ⌘1 to ⌘4 for the tabs, ⌘F to search, ⌘[ back, ⌘W to close: there is no menu to hold them.
            Group {
                ForEach(Array(SettingsModel.Tab.allCases.enumerated()), id: \.offset) { i, tab in
                    Button("") { pick(tab) }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
                }
                Button("") { searching = true }.keyboardShortcut("f")
                Button("") { model.tool = nil }.keyboardShortcut("[")
                Button("") { AppModel.shared.settings.close() }.keyboardShortcut("w")
            }
            .opacity(0).accessibilityHidden(true)
        }
    }

    private func pick(_ tab: SettingsModel.Tab) {
        withAnimation(Motion.page) {
            model.query = ""
            // Choosing the tab you are on goes back to its first page.
            if model.tab == tab || tab == .tools { model.tool = nil }
            model.tab = tab
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            LensPicker(options: SettingsModel.Tab.allCases.map { ($0, $0.rawValue) }, selection: Binding(get: { model.query.isEmpty ? model.tab : nil }, set: { if let t = $0 { pick(t) } })).frame(width: 372)
            WellField(prompt: "Search", symbol: "magnifyingglass", text: $model.query, focus: $searching, submit: { if let first = SettingsIndex.find(model.query).first { withAnimation(Motion.page) { model.go(first.section, part: first.part) } } })
                .onExitCommand { model.query = ""; searching = false }
        }
        .frame(width: SettingsPage.width - 72)
        .padding(.leading, 72)
        .frame(maxWidth: .infinity).padding(.top, 10).padding(.bottom, 12)
        .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) }
        .onChange(of: searching) { _, on in if on { withAnimation(Motion.page) { } } }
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

// MARK: - Notch

/// The same editors as in the notch, then what it does on each display.
private struct NotchTab: View {
    var body: some View {
        VStack(spacing: 26) {
            SettingsPage(state: AppModel.shared.notch.state, inWindow: true)
            Form { NotchSettings() }
        }
    }
}

// MARK: - Tools

/// A tool as it is in the grid: what it is, and whether you have it.
struct ToolCard: View {
    let id: String
    let open: () -> Void
    @State private var over = false

    static var all: [String] { Strip.order + ["menubar"] }
    static func name(_ id: String) -> String { id == "menubar" ? "Menu bar icons" : NotchController.made(id)?.name ?? id }
    static func symbol(_ id: String) -> String { id == "menubar" ? "menubar.rectangle" : NotchController.made(id)?.symbol ?? "square" }
    static func blurb(_ id: String) -> String { id == "menubar" ? "Hides other apps’ menu bar icons until you want them." : Strip.blurb(id) }
    static func isOn(_ id: String) -> Bool { id == "menubar" ? Pref.bool(Pref.menuBarHide) : Strip.isOn(id) }
    static func set(_ id: String, _ on: Bool) {
        if id == "menubar" { (AppModel.shared.tool("menubar") as? MenuBarTool)?.setHiding(on) } else { Strip.set(id, on) }
    }

    var body: some View {
        let on = Self.isOn(id)
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    Image(systemName: Self.symbol(id)).font(.system(size: 19, weight: .medium)).frame(height: 24).opacity(on ? 1 : 0.5)
                    Spacer()
                    // Its own button, so it flips without opening the card.
                    Button { withAnimation(Motion.spring(0.3, bounce: 0.2)) { Self.set(id, !on) } } label: { SwitchMark(on: on).scaleEffect(0.84, anchor: .trailing).padding(6).contentShape(.rect) }
                        .buttonStyle(SoftPress(scale: 0.92)).padding(-6)
                        .accessibilityLabel(Self.name(id)).accessibilityValue(on ? "On" : "Off").help(on ? "Turn off" : "Turn on")
                }
                Spacer(minLength: 8)
                Text(Self.name(id)).font(.system(size: 14, weight: .semibold)).opacity(on ? 1 : 0.7)
                Text(Self.blurb(id)).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.7)).lineLimit(3, reservesSpace: true).multilineTextAlignment(.leading).padding(.top, 2)
            }
            .padding(14).frame(maxWidth: .infinity).frame(height: 138)
            .well(radius: 20, lit: over)
        }
        .buttonStyle(SoftPress(scale: 0.97))
        .onHover { over = $0 }
        .accessibilityElement(children: .contain).accessibilityHint("Opens its options")
    }
}

private struct ToolGrid: View {
    let open: (String) -> Void
    @State private var changed = 0
    var body: some View {
        let _ = changed
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(ToolCard.all, id: \.self) { id in ToolCard(id: id) { open(id) } }
            }
            Note("Click a tool for its options. Drag them into order under Notch, Tools. Turned off, a tool stops working as well as leaving the notch.").padding(.horizontal, 6)
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in changed += 1 }
    }
}

/// One tool: what it is, its switch and shortcut, then everything it can be told.
private struct ToolOptions: View {
    let id: String
    let back: () -> Void
    @State private var changed = 0
    var body: some View {
        let _ = changed
        let on = ToolCard.isOn(id)
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    HoodButton(title: "All tools", symbol: "chevron.left", action: back)
                    Image(systemName: ToolCard.symbol(id)).font(.system(size: 24, weight: .medium)).frame(width: 34)
                    Text(ToolCard.name(id)).titled(24)
                    Spacer()
                    Toggle(isOn: Binding(get: { on }, set: { ToolCard.set(id, $0) })) { EmptyView() }.toggleStyle(HoodSwitch())
                        .accessibilityLabel(ToolCard.name(id)).help(on ? "Turn off" : "Turn on")
                }
                Text(ToolCard.blurb(id)).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.78))
                HStack(spacing: 10) {
                    HoodRecorder(key: id == "menubar" ? Pref.shortcutMenuBar : Strip.shortcut(id))
                    Text(id == "menubar" ? "Shows or hides the icons" : Strip.shortcutDoes(id).prefix(1).capitalized + Strip.shortcutDoes(id).dropFirst()).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.78))
                }
            }
            if !LiveKind.of(id).isEmpty { LiveSwitches(tool: id) }
            if let tool = AppModel.shared.tool(id) { tool.settings() }
            else { HoodButton(title: "Open \(ToolCard.name(id))", symbol: "arrow.up.right", label: true) { AppModel.shared.notch.select(id) } }
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in if ToolCard.isOn(id) != on { changed += 1 } }
    }
}

/// Whether this tool's things show by the camera while the notch is closed.
private struct LiveSwitches: View {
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

// MARK: - General

private struct GeneralTab: View {
    @Bindable var model: SettingsModel
    var body: some View {
        VStack(spacing: 24) {
            LensPicker(options: SettingsModel.More.allCases.map { ($0, $0.rawValue) }, selection: Binding(get: { model.more }, set: { if let m = $0 { model.more = m } }))
            switch model.more {
            case .general: GeneralPage()
            case .folder: FolderPage()
            case .agents: AgentsPage()
            case .energy: AdvancedPage()
            case .about: AboutPage()
            }
        }
    }
}

// MARK: - Search

/// What can be found, in the words people use for it.
struct SettingsIndex: Identifiable {
    let title: String, words: String, section: String
    var part: SettingsPage.Part?
    var id: String { title + section }
    var symbol: String { part != nil || section == "notch" ? "macbook" : section == "shortcuts" ? "command" : ToolCard.all.contains(section) ? ToolCard.symbol(section) : "gearshape" }
    var place: String {
        if let part { return "Notch, " + part.rawValue }
        if ToolCard.all.contains(section) { return "Tools, " + ToolCard.name(section) }
        return ["notch": "Notch", "shortcuts": "Shortcuts", "folder": "General, Menu bar", "advanced": "General, Energy", "agents": "General, Agents", "about": "General, About"][section] ?? "General"
    }

    static let all: [SettingsIndex] = [
        .init(title: "Arrange Home", words: "tiles size resize small wide tall layout widgets height order", section: "notch", part: .home),
        .init(title: "Tools in the strip", words: "icons order dock hide size", section: "notch", part: .tools),
        .init(title: "What shows beside the camera", words: "live dots pills timer music charging battery reminders word headphones airpods calendar island closed standby colour size", section: "notch", part: .closed),
        .init(title: "Glass, corners and letters", words: "look font numbers calendar weight bold clear theme style transparency tiles", section: "notch", part: .look),
        .init(title: "Opening and closing", words: "hover click speed delay swipe animation pour grow", section: "notch", part: .opening),
        .init(title: "Weather and city", words: "temperature forecast location", section: "notch"),
        .init(title: "Displays and the floating island", words: "external monitor screen", section: "notch"),
        .init(title: "Volume and brightness by the camera", words: "sound levels", section: "notch"),
        .init(title: "Dragging files to the notch", words: "drop video link tray airdrop", section: "notch"),
        .init(title: "Hide Nook’s menu bar icon", words: "notch only status", section: "notch"),
        .init(title: "Open at login", words: "start startup launch", section: "general"),
        .init(title: "Updates", words: "version install automatically", section: "general"),
        .init(title: "Motion and accent", words: "animation reduce bouncy calm colour", section: "general"),
        .init(title: "Show the welcome again", words: "tour onboarding introduction", section: "general"),
        .init(title: "Restore default settings", words: "reset clear", section: "general"),
        .init(title: "Menu bar folder", words: "style tile size layout pin icons", section: "folder"),
        .init(title: "Memory, CPU and battery use", words: "energy power performance wakeups advanced low thrifty apple intelligence", section: "advanced"),
        .init(title: "The nook command", words: "cli terminal agents script install", section: "agents"),
        .init(title: "Quit Nook", words: "about version exit", section: "about"),
        .init(title: "All shortcuts", words: "keys keyboard hotkeys record", section: "shortcuts"),
        .init(title: "Timer sound, alerts and haptics", words: "banner glow snooze trackpad drag scale", section: "timer"),
        .init(title: "Reader look and library", words: "book pdf page dark sepia fade locked bookmarks", section: "book"),
        .init(title: "Apple Reminders and Calendar", words: "sync agenda events to-do plan card", section: "plan"),
        .init(title: "Clipboard history and ClipSync", words: "copy paste maccy share mac windows linux hub pair keep number clips", section: "clipboard"),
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
        .init(title: "Tandem, and when it turns off", words: "phone android mirror screen viewer minicast computer remote battery auto unused", section: "minicast"),
        .init(title: "Flick in the notch, and when it quits", words: "voice talk control computer use agent codex claude ask assistant", section: "flick"),
        .init(title: "Hide other apps’ menu bar icons", words: "bartender ice hidden divider", section: "menubar"),
    ]

    /// Every word typed has to start a word somewhere in it; names count for more.
    static func find(_ query: String) -> [SettingsIndex] {
        let typed = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        guard !typed.isEmpty else { return [] }
        let tools = ToolCard.all.map { SettingsIndex(title: ToolCard.name($0), words: ToolCard.blurb($0), section: $0) }
        return (tools + all).compactMap { item -> (SettingsIndex, Int)? in
            func starts(_ text: String, _ word: Substring) -> Bool { text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains { $0.hasPrefix(word) } }
            guard typed.allSatisfy({ starts(item.title + " " + item.words, $0) }) else { return nil }
            return (item, typed.count { starts(item.title, $0) })
        }
        .sorted { $0.1 > $1.1 }.prefix(9).map(\.0)
    }
}

extension SettingsModel {
    func go(_ section: String, part: SettingsPage.Part?) {
        go(section)
        if let part { AppModel.shared.notch.state.part = part }
    }
}

private struct SearchResults: View {
    let model: SettingsModel
    var body: some View {
        let found = SettingsIndex.find(model.query)
        VStack(spacing: 6) {
            ForEach(found) { item in
                Button { withAnimation(Motion.page) { model.go(item.section, part: item.part) } } label: {
                    HStack(spacing: 13) {
                        Image(systemName: item.symbol).font(.system(size: 15, weight: .medium)).frame(width: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title).font(.system(size: 13.5, weight: .semibold))
                            Text(item.place).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.7))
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

// MARK: - Pages

struct GeneralPage: View {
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
            Section("Look and feel") {
                ChoicePicker("Motion", key: Pref.motion, MotionMode.self)
                if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { Note("Reduce Motion is on in System Settings, so Nook uses gentle fades.") }
                AccentPicker("Accent", key: Pref.accent)
                Note("The accent colours alerts and the menu bar. The notch and this window stay clear.")
                Button("Show the welcome again") { Welcome.start() }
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
            Note("Nook checks GitHub once a day, downloads the new version and restarts itself. Nothing runs in between.")
        }
    }
}

private struct PinToggle: View {
    let tool: any NookTool
    @AppStorage private var pinned: Bool

    init(tool: any NookTool) {
        self.tool = tool
        _pinned = AppStorage(wrappedValue: false, Pref.pinned(tool.id))
    }

    var body: some View {
        Toggle(isOn: $pinned) { Label { Text(tool.name) } icon: { tool.glyph(size: 14) } }
    }
}

private struct AppearancePreview: View {
    @AppStorage(Pref.tileSize) private var size = TileSize.medium.rawValue
    @AppStorage(Pref.motion) private var motion = MotionMode.bouncy.rawValue
    @AppStorage(Pref.accent) private var accent = Accent.blue.rawValue
    @State private var selected = 1
    private let tiles: [(String, String, Color)] = [
        ("Timer", "timer", .orange), ("Book", "book.closed", .mint), ("Plan", "checklist", .green)
    ]

    var body: some View {
        let side = (TileSize(rawValue: size) ?? .medium).side
        let moves = motion != MotionMode.reduced.rawValue && Motion.moves
        Group {
            HStack(spacing: 10) {
                ForEach(tiles.indices, id: \.self) { i in
                    let (name, icon, tint) = tiles[i]
                    Button { withAnimation(Motion.pop) { selected = selected == i ? -1 : i } } label: {
                        VStack(spacing: 5) {
                            Image(systemName: icon).font(.system(size: side * 0.32, weight: .medium))
                                .symbolRenderingMode(.hierarchical)
                                .frame(height: side * 0.4)
                            Text(name).font(.system(size: side < 70 ? 10 : 11.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(Color.primary)
                        }
                        .frame(width: side, height: side)
                        .nookTile(tint: tint, selected: selected == i)
                    }
                    .accessibilityLabel("Preview " + name)
                    .accessibilityAddTraits(selected == i ? .isSelected : [])
                    .buttonStyle(PressableStyle())
                    .scaleEffect(moves && selected == i ? 1.05 : 1)
                    .offset(y: moves && selected == i ? -4 : 0)
                }
            }
        }
        .nookTray(side: side)
        .frame(maxWidth: .infinity, minHeight: 122)
        .background {
            RadialGradient(colors: [(Accent(rawValue: accent) ?? .blue).color.opacity(0.34), .clear],
                           center: .center, startRadius: 0, endRadius: 155)
                .clipShape(.rect(cornerRadius: 16))
        }
        .animation(moves ? Motion.layout : nil, value: size)
        .animation(moves ? Motion.tile : nil, value: moves)
    }
}

/// The folder that drops from the menu bar icon, for anyone who keeps it.
struct FolderPage: View {
    @AppStorage(Pref.folderPages) private var pages = false
    @AppStorage(Pref.hideNookIcon) private var hideIcon = true

    var body: some View {
        Form {
            Section {
                AppearancePreview().listRowInsets(EdgeInsets())
            } header: { Text("Click a tile to try the motion") } footer: {
                if hideIcon { Note("The folder opens from Nook’s menu bar icon, which is hidden. Turn off “Use the notch only” under Notch to bring it back.") }
            }
            Section {
                ChoicePicker("Style", key: Pref.style, AppStyle.self)
                ChoicePicker("Tile size", key: Pref.tileSize, TileSize.self)
                ChoicePicker("Layout", key: Pref.folderLayout, FolderLayout.self)
                ChoicePicker("Close when the pointer moves", key: Pref.folderAway, FolderAway.self)
                Toggle("Swipe between pages", isOn: $pages)
                Button("Preview the folder") { AppModel.shared.folder.open() }
            }
            Section {
                ForEach(AppModel.shared.tools, id: \.id) { PinToggle(tool: $0) }
            } header: {
                Text("Pin to the menu bar")
            } footer: {
                Note("A pinned tool gets its own menu bar icon. A pinned timer can be dragged straight from the menu bar.")
            }
        }
    }
}

struct ShortcutsPage: View {
    var body: some View {
        Form {
            Section("Nook") {
                row("macbook", "Notch", "Opens or closes it", Pref.shortcutNotch)
                row("folder", "Menu bar folder", "Opens it", Pref.shortcutFolder)
                row("menubar.rectangle", "Menu bar icons", "Shows or hides them", Pref.shortcutMenuBar)
                row("bell.fill", "Remind me about this", "Asks when, for the page, file or words in front of you", "shortcut.remind")
            }
            Section {
                ForEach(Strip.order, id: \.self) { id in
                    row(ToolCard.symbol(id), ToolCard.name(id), Strip.shortcutDoes(id).prefix(1).capitalized + Strip.shortcutDoes(id).dropFirst(), Strip.shortcut(id))
                }
            } header: { Text("Tools") } footer: {
                Note("Click, then press your keys. Include ⌘, ⌥ or ⌃. Esc cancels.")
            }
        }
    }
    private func row(_ symbol: String, _ name: String, _ does: String, _ key: String) -> some View {
        LabeledContent { HoodRecorder(key: key) } label: {
            HStack(spacing: 13) {
                Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(width: 24)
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
