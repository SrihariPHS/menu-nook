import AppKit
import ApplicationServices
import NookCore
import SwiftUI

/// Your other menu bar apps, two ways (either or both, in Settings):
/// - **A folder inside the folder**: the Menu Bar tile lists them; click one to open its menu.
/// - **Tucked away** (like Ice or Hidden Bar): a divider sits left of Nook's icon. Icons you
///   ⌘-drag to its left are pushed off the menu bar, and come back while the folder is open.
///
/// Battery: nothing is watched. The list is read when the panel opens; the divider is a plain
/// status item whose width changes when the folder opens and closes.
@Observable
final class MenuBarTool: NookTool {
    let id = "menubar"
    let name = "Menu Bar"
    let symbol = "menubar.rectangle"
    var tint: Color { .teal }
    var hasPanel: Bool { true }
    var showsTile: Bool { Pref.bool(Pref.menuBarTile) }
    var isFolder: Bool { true }
    var tileIcon: AnyView? {
        let paths = apps.map(\.url.path)
        return paths.isEmpty ? nil : AnyView(FolderPreview(count: paths.count) { Image(nsImage: IconCache.app(paths[$0])).resizable().scaledToFit() })
    }

    private(set) var apps: [MenuBarApp] = []
    @ObservationIgnored let hider = MenuBarHider()

    func start() {
        hider.sync()
        refresh()
    }

    // MARK: Listing

    /// With Accessibility allowed: every app that really has a menu bar icon. Without it: apps
    /// running in the background from your Applications folders, which is nearly always the same.
    func refresh() {
        let trusted = AXIsProcessTrusted()
        let me = ProcessInfo.processInfo.processIdentifier
        apps = NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.processIdentifier != me, app.bundleIdentifier != Bundle.main.bundleIdentifier ?? "app.nook.Nook",
                  let url = app.bundleURL, Self.isUserApp(url) else { return nil }
            if trusted {
                guard Self.statusItems(app.processIdentifier).isEmpty == false else { return nil }
            } else if app.activationPolicy != .accessory {
                return nil
            }
            return MenuBarApp(pid: app.processIdentifier, name: app.localizedName ?? url.deletingPathExtension().lastPathComponent, url: url)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// An app you installed, not part of macOS and not a helper inside another app.
    private static func isUserApp(_ url: URL) -> Bool {
        let path = url.path
        let home = NSHomeDirectory()
        let inApps = path.hasPrefix("/Applications/") || path.hasPrefix(home + "/Applications/")
        return inApps && url.pathExtension == "app" && !path.dropFirst().contains(".app/")
    }

    private static func statusItems(_ pid: pid_t) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var bar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXExtrasMenuBarAttribute as CFString, &bar) == .success,
              let bar, CFGetTypeID(bar) == AXUIElementGetTypeID() else { return [] }
        var kids: CFTypeRef?
        guard AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &kids) == .success else { return [] }
        return kids as? [AXUIElement] ?? []
    }

    // MARK: Opening

    /// Opens the app's own menu, as if you'd clicked its icon. Without Accessibility, asks for it
    /// once and meanwhile opens the app (most menu bar apps show their window or menu then).
    func open(_ app: MenuBarApp) {
        hider.holdShown(for: 20)
        AppModel.shared.folder.close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            if let item = Self.statusItems(app.pid).first, AXUIElementPerformAction(item, kAXPressAction as CFString) == .success { return }
            if !AXIsProcessTrusted() { Self.askForAccessibility() }
            NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    static func askForAccessibility() {
        let key = "menubar.askedAccessibility"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    // MARK: Folder

    func panel() -> AnyView { AnyView(MenuBarPanel(tool: self)) }
    func settings() -> AnyView { AnyView(MenuBarSettingsPage(tool: self)) }

    func menu() -> NSMenu? {
        NSMenu(items: [
            ClosureMenuItem(hider.isTucked ? "Show Tucked Icons" : "Tuck Icons Away", symbol: "chevron.left.2") { self.hider.toggle() },
            ClosureMenuItem("Menu Bar Settings…", symbol: "slider.horizontal.3") { AppModel.shared.settings.show(self.id) },
        ])
    }

    // MARK: Commands

    func perform(_ cmd: NookCommand) {
        switch cmd.action.lowercased() {
        case "open":
            refresh()
            let q = cmd.args.joined(separator: " ").lowercased()
            if let app = apps.first(where: { $0.name.lowercased() == q }) ?? apps.first(where: { $0.name.lowercased().hasPrefix(q) }) { open(app) }
        case "show": hider.show()
        case "hide": hider.hide()
        case "tuck":
            UserDefaults.standard.set(cmd.args.first != "off", forKey: Pref.menuBarHide)
            hider.sync()
        default: break
        }
    }

    func cli(_ cmd: NookCommand) -> CLIResult {
        let usage = "Usage: nook menubar [list|open <app>|tuck on|off|show|hide]"
        switch cmd.action.lowercased() {
        case "", "list":
            refresh()
            if cmd.json {
                let rows = apps.map { ["name": $0.name, "path": $0.url.path, "pid": "\($0.pid)"] }
                let data = (try? JSONEncoder.pretty.encode(rows)) ?? Data("[]".utf8)
                return .output(String(decoding: data, as: UTF8.self))
            }
            return .output(apps.isEmpty ? "No menu bar apps found." : apps.map(\.name).joined(separator: "\n"))
        case "open": return cmd.args.isEmpty ? .failure(usage) : .forward("Opening \(cmd.args.joined(separator: " "))…")
        case "tuck":
            guard ["on", "off"].contains(cmd.args.first ?? "") else { return .failure(usage) }
            return .forward(cmd.args.first == "on" ? "Icons left of the divider are tucked away." : "Divider removed; every icon shows.")
        case "show", "hide": return .forward(cmd.action == "show" ? "Showing tucked icons." : "Tucked icons away.")
        default: return .failure(usage)
        }
    }

    var cliUsage: [String] {
        [
            "nook menubar [list]                       other apps in the menu bar (--json)",
            "nook menubar open <app>                   open that app's menu bar menu",
            "nook menubar tuck on|off                  hide icons left of Nook's divider",
            "nook menubar show|hide                    reveal or tuck them now",
        ]
    }
}

struct MenuBarApp: Identifiable, Hashable {
    let pid: pid_t
    let name: String
    let url: URL
    var id: pid_t { pid }
}

// MARK: - Tucking icons away

/// A divider status item left of Nook's icon. Tucked, it grows thousands of points wide, so the
/// menu bar has no room for the icons to its left and macOS leaves them off. Shown, it shrinks
/// to a small chevron. Never tucks if Nook's own icon has been dragged left of it.
final class MenuBarHider {
    private var divider: NSStatusItem?
    private(set) var isTucked = false
    private var holdUntil = Date.distantPast
    private var retuck: DispatchWorkItem?

    func sync() {
        if Pref.bool(Pref.menuBarHide) {
            guard divider == nil else { return }
            let item = NSStatusBar.system.statusItem(withLength: 14)
            item.autosaveName = "Nook.divider"
            if let b = item.button {
                b.target = self
                b.action = #selector(clicked)
                b.setAccessibilityLabel("Show or tuck away menu bar icons")
                b.toolTip = "⌘-drag icons to the left of this to tuck them away. Click to show or tuck."
            }
            divider = item
            showGlyph()
            // After the menu bar has placed it.
            DispatchQueue.main.async { self.hide() }
        } else if let divider {
            NSStatusBar.system.removeStatusItem(divider)
            self.divider = nil
            isTucked = false
        }
    }

    @objc private func clicked() { toggle() }

    func toggle() { isTucked ? show() : hide() }

    /// Order matters: the divider must be left of Nook's own icon, or tucking would hide Nook.
    var isPlacedRight: Bool {
        guard let d = divider?.button?.window?.frame, let nook = AppModel.shared.status.buttonRect else { return false }
        return d.maxX <= nook.minX + 1
    }

    func hide() {
        guard let divider, !isTucked, Date() >= holdUntil, isPlacedRight else { return }
        divider.length = 10_000
        divider.button?.image = nil
        isTucked = true
    }

    func show() {
        guard let divider, isTucked else { return }
        divider.length = 14
        showGlyph()
        isTucked = false
    }

    /// Keeps icons shown a while (you just opened one's menu from the Menu Bar folder).
    func holdShown(for seconds: TimeInterval) {
        show()
        holdUntil = Date().addingTimeInterval(seconds)
        retuck?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        retuck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 0.1, execute: work)
    }

    private func showGlyph() {
        let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        let image = NSImage(systemSymbolName: "chevron.compact.left", accessibilityDescription: nil)?.withSymbolConfiguration(config)
        image?.isTemplate = true
        divider?.button?.image = image
    }

    // The folder opening shows tucked icons; closing it tucks them again.
    func folderOpened() {
        show()
        // The tile's preview shows what's running now. One read of the app list per open.
        (AppModel.shared.tool("menubar") as? MenuBarTool)?.refresh()
    }
    func folderClosed() { hide() }
}

// MARK: - Panel

private struct MenuBarPanel: View {
    let tool: MenuBarTool
    @AppStorage(Pref.menuBarHide) private var tuck = false
    private let columns = Array(repeating: GridItem(.fixed(64), spacing: 6), count: 5)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FolderTitle(text: "Menu Bar")
            if tool.apps.isEmpty {
                Text("No other menu bar apps are running.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                    ForEach(Array(tool.apps.enumerated()), id: \.element.id) { i, app in
                        Button { tool.open(app) } label: {
                            VStack(spacing: 4) {
                                Image(nsImage: IconCache.app(app.url.path))
                                    .resizable()
                                    .frame(width: 40, height: 40)
                                Text(app.name).font(.system(size: 10.5)).lineLimit(1).truncationMode(.middle)
                            }
                            .frame(width: 64)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableStyle(scale: 0.92))
                        .help("Open \(app.name)'s menu")
                        .modifier(PopOut(index: i))
                    }
                }
            }
            Toggle(isOn: $tuck) {
                Text("Tuck icons left of Nook's divider away").font(.callout)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .onChange(of: tuck) { tool.hider.sync() }
        }
        .padding(14)
    }
}

private struct MenuBarSettingsPage: View {
    let tool: MenuBarTool
    @AppStorage(Pref.menuBarHide) private var tuck = false
    @State private var trusted = AXIsProcessTrusted()

    var body: some View {
        Form {
            Section {
                Toggle("Show the Menu Bar tile in the folder", isOn: Binding(
                    get: { Pref.bool(Pref.menuBarTile) },
                    set: { UserDefaults.standard.set($0, forKey: Pref.menuBarTile) }))
                Note("A folder inside the folder: your other menu bar apps, one click from Nook.")
            }
            Section {
                Toggle("Tuck icons away behind Nook", isOn: $tuck)
                    .onChange(of: tuck) { tool.hider.sync() }
                Note("A small ‹ divider appears left of Nook's folder icon. ⌘-drag any menu bar icon to its left and it's tucked away. Opening the folder (or clicking the divider) shows them again; closing the folder tucks them back.")
                if tuck, !tool.hider.isPlacedRight {
                    Note("⌘-drag Nook's folder icon to the right of the divider, so Nook itself never gets tucked away.")
                }
            } header: {
                Text("Declutter")
            }
            Section {
                LabeledContent("Accessibility") {
                    if trusted {
                        Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Open Privacy Settings") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                        }
                    }
                }
                Note("Optional. With it, the Menu Bar folder lists exactly the apps with an icon and opens their real menu. Without it, Nook lists apps running in the background and opens the app instead.")
            } header: {
                Text("Permission")
            }
        }
        .onAppear { trusted = AXIsProcessTrusted() }
    }
}
