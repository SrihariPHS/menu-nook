import AppKit
import NookCore
import ServiceManagement
import SwiftUI

@Observable
final class SettingsModel {
    var section = "general"
}

/// A plain NSWindow hosting SwiftUI (the SwiftUI `Settings` scene is awkward to bring forward
/// from a menu-bar-only app). While it's open Nook becomes a regular app so the window can
/// take focus; closing it returns Nook to the menu bar only and frees the window.
final class SettingsWindowController: NSObject, NSWindowDelegate {
    let model = SettingsModel()
    private var window: NSWindow?

    func show(_ section: String? = nil) {
        // Old names for what is now General and Menu bar folder.
        if let section { model.section = ["notch": "general", "appearance": "folder"][section] ?? section }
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
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 600),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Nook Settings"
        w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        w.titlebarAppearsTransparent = true
        w.toolbarStyle = .unified
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 620, height: 420)
        w.contentView = NSHostingView(rootView: SettingsView(model: model))
        w.center()
        w.setFrameAutosaveName("NookSettings")
        w.delegate = self
        window = w
        return w
    }

    func close() { window?.close() }

    func windowWillClose(_ notification: Notification) {
        window = nil
        NSApp.setActivationPolicy(.accessory)
    }
}

struct SettingsView: View {
    @Bindable var model: SettingsModel
    private let tools = AppModel.shared.tools

    var body: some View {
        NavigationSplitView {
            List(selection: $model.section) {
                Section {
                    Label("General", systemImage: "gearshape").tag("general")
                    Label("Shortcuts", systemImage: "command").tag("shortcuts")
                }
                Section("Tools") {
                    ForEach(tools, id: \.id) { tool in
                        Label { Text(tool.name) } icon: { tool.glyph(size: 14).foregroundStyle(tool.tint) }
                            .tag(tool.id)
                    }
                }
                Section {
                    Label("Menu bar folder", systemImage: "folder").tag("folder")
                    Label("Agents", systemImage: "terminal").tag("agents")
                    Label("Advanced", systemImage: "leaf").tag("advanced")
                    Label("About", systemImage: "info.circle").tag("about")
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 198)
            .navigationTitle("Nook Settings")
        } detail: {
            Group {
                switch model.section {
                case "general": GeneralPage()
                case "folder": FolderPage()
                case "shortcuts": ShortcutsPage()
                case "agents": AgentsPage()
                case "advanced": AdvancedPage()
                case "about": AboutPage()
                default:
                    if let tool = tools.first(where: { $0.id == model.section }) { tool.settings() } else { GeneralPage() }
                }
            }
            .navigationTitle(model.section == "folder" ? "Menu bar folder" :
                             tools.first { $0.id == model.section }?.name ?? model.section.capitalized)
            .formStyle(.grouped)
            .transition(.opacity)
            .animation(Motion.exit, value: model.section)
        }
    }
}

// MARK: - Shared controls

/// A picker for any `Choice` enum stored under `key`.
struct ChoicePicker<C: Choice>: View {
    let title: String
    var segmented = true
    @AppStorage private var raw: String

    init(_ title: String, key: String, _ type: C.Type, segmented: Bool = true) {
        self.title = title
        self.segmented = segmented
        _raw = AppStorage(wrappedValue: C.allCases[0].rawValue, key)
    }

    var body: some View {
        let picker = Picker(title, selection: $raw) {
            ForEach(C.allCases) { Text($0.label).tag($0.rawValue) }
        }
        if segmented { picker.pickerStyle(.segmented) } else { picker.pickerStyle(.menu) }
    }
}

/// Row of colour dots.
struct AccentPicker: View {
    let title: String
    @AppStorage private var raw: String

    init(_ title: String, key: String) {
        self.title = title
        _raw = AppStorage(wrappedValue: Accent.blue.rawValue, key)
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                ForEach(Accent.allCases) { accent in
                    Button { raw = accent.rawValue } label: {
                        Circle()
                            .fill(accent.color.gradient)
                            .frame(width: 18, height: 18)
                            .overlay { Circle().strokeBorder(.primary.opacity(raw == accent.rawValue ? 0.9 : 0), lineWidth: 2).padding(-3) }
                    }
                    .buttonStyle(PressableStyle(scale: 0.88))
                    .help(accent.label)
                    .accessibilityLabel(accent.label)
                }
            }
            .animation(Motion.press, value: raw)
        }
    }
}

struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.caption).foregroundStyle(.secondary) }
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
            NotchSettings()
            Section("Look and feel") {
                ChoicePicker("Motion", key: Pref.motion, MotionMode.self)
                if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { Note("Reduce Motion is on in System Settings, so Nook uses gentle fades.") }
                AccentPicker("Accent", key: Pref.accent)
                Note("The accent colours alerts, the menu bar and this window. The notch stays clear.")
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
                if hideIcon { Note("The folder opens from Nook’s menu bar icon, which is hidden. Turn off “Use the notch only” in General to bring it back.") }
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
                LabeledContent("Open or close the notch") { ShortcutRecorder(key: Pref.shortcutNotch) }
                LabeledContent("Open the menu bar folder") { ShortcutRecorder(key: Pref.shortcutFolder) }
                LabeledContent("Show or hide menu bar icons") { ShortcutRecorder(key: Pref.shortcutMenuBar) }
            }
            Section {
                ForEach(Strip.order, id: \.self) { id in
                    LabeledContent {
                        ShortcutRecorder(key: Strip.shortcut(id))
                    } label: {
                        Text(NotchController.made(id)?.name ?? id)
                        Text(Strip.shortcutDoes(id).prefix(1).capitalized + Strip.shortcutDoes(id).dropFirst())
                    }
                }
            } header: { Text("Tools") } footer: {
                Note("Click Record and press your keys. Include ⌘, ⌥ or ⌃. Esc cancels and Delete clears the shortcut.")
            }
        }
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
            Section("Try it") {
                Text(CLI.usage)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(CLI.usage, forType: .string)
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
            Text("Nook").font(.largeTitle.weight(.semibold))
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")")
                .foregroundStyle(.secondary)
            Text("A menu bar folder of small tools.\nNative Swift, no third-party code, nothing running while idle.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Quit Nook") { NSApp.terminate(nil) }
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
