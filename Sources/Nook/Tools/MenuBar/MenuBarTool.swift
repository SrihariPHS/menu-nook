import AppKit
import ApplicationServices
import NookCore
import SwiftUI

/// Your other menu bar apps, two ways (either or both, in Settings):
/// - **A folder inside the folder**: the Menu Bar tile lists them; click one to open its menu.
/// - **Tucked away** (like Ice or Hidden Bar): a divider sits left of Nook's icon. Icons you
///   ⌘-drag to its left are pushed off the menu bar, and come back while the folder is open.
///
/// Battery: nothing is watched. The list is read when the folder opens; the divider is a plain
/// status item whose width changes when the folder opens and closes.
@Observable
final class MenuBarTool: NookTool {
    let id = "menubar"
    let name = "Menu Bar"
    let symbol = "menubar.rectangle"
    var tint: Color { .teal }
    var showsTile: Bool { Pref.bool(Pref.menuBarTile) }
    var isFolder: Bool { true }
    var tileIcon: AnyView? {
        let paths = apps.map(\.url.path)
        return paths.isEmpty ? nil : AnyView(FolderPreview(count: paths.count) { Image(nsImage: IconCache.app(paths[$0])).resizable().scaledToFit() })
    }

    private(set) var apps: [MenuBarApp] = []
    /// A tile per app, reused while the app keeps running so each one's identity is stable.
    private(set) var appTiles: [MenuBarAppTile] = []
    @ObservationIgnored private lazy var noneTile = NoMenuBarAppsTile()
    var contents: [any NookTool] { appTiles.isEmpty ? [noneTile] : appTiles }
    var folderAccessory: AnyView? { AnyView(TuckButton(tool: self)) }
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
        let old = appTiles
        appTiles = apps.map { app in old.first { $0.app == app } ?? MenuBarAppTile(app: app, owner: self) }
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

    /// For `nook://debug/status`: where each app's icon is (x < 0 or off the bar: tucked).
    var debugLines: [String] {
        ["trusted=\(AXIsProcessTrusted())"] + apps.flatMap { app in
            Self.statusItems(app.pid).map { item in
                var pos: CFTypeRef?
                AXUIElementCopyAttributeValue(item, kAXPositionAttribute as CFString, &pos)
                var p = CGPoint.zero
                if let pos { AXValueGetValue(pos as! AXValue, .cgPoint, &p) }
                return "\(app.name) at \(p)"
            }
        }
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

/// A divider status item left of Nook's icon. Tucked, it grows wide, so the menu bar has no room
/// for the icons to its left and macOS leaves them off (on macOS 27, in its own « overflow menu).
/// Shown, it shrinks to a small chevron. Never tucks if Nook's own icon has been dragged left of it.
///
/// macOS 27 drops a status item outright once it's half the display wide (older systems clamp it),
/// so the divider stays just under that, and a few spacers widen with it until together they
/// cover the widest display (the technique MenubarHide documents). Spacers exist only while
/// tucked: even at zero length macOS gives each a gap, so shown icons would have holes between.
final class MenuBarHider {
    private var divider: NSStatusItem?
    private var spacers: [NSStatusItem] = []
    private(set) var isTucked = false
    private var holdUntil = Date.distantPast
    private var retuck: DispatchWorkItem?

    /// Just under half the narrowest display.
    private var piece: CGFloat {
        let narrowest = NSScreen.screens.map(\.frame.width).min() ?? 1440
        return max(200, floor(narrowest / 2 - 64))
    }

    /// Spacers needed so divider plus spacers fill the room left of Nook's icon on every display:
    /// from the icon to the notch, or to the screen's edge where there's no notch. Usually none
    /// (a laptop screen's room is far less than the divider), which matters: with any spacer, a
    /// menu bar item appearing (the microphone dot while dictating) makes macOS 27 hide Nook's icon.
    private func spacerCount(piece: CGFloat) -> Int {
        guard let nook = AppModel.shared.status.buttonRect,
              let home = NSScreen.screens.first(where: { $0.frame.intersects(nook) }) else { return 0 }
        let fromRight = home.frame.maxX - nook.minX // the same on every display's menu bar
        let room = NSScreen.screens.map { s in s.frame.maxX - fromRight - (s.auxiliaryTopRightArea?.minX ?? s.frame.minX) }.max() ?? 0
        return min(6, max(0, Int(ceil(room / piece)) - 1))
    }

    private var nookHidden: NSObjectProtocol?

    func sync() {
        if Pref.bool(Pref.menuBarHide) {
            guard divider == nil else { return }
            // Backstop for wide displays that need spacers: should macOS hide Nook's own icon
            // anyway, drop the spacers (Nook's icon matters more than a fully tucked bar).
            let icon = AppModel.shared.status.buttonWindow
            nookHidden = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: icon, queue: .main
            ) { [weak self, weak icon] _ in
                MainActor.assumeIsolated {
                    guard let self, let icon, !icon.occlusionState.contains(.visible), !self.spacers.isEmpty else { return }
                    self.removeSpacers()
                }
            }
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
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.hide() }
        } else if let divider {
            nookHidden.map(NotificationCenter.default.removeObserver)
            nookHidden = nil
            removeSpacers()
            NSStatusBar.system.removeStatusItem(divider)
            self.divider = nil
            isTucked = false
        }
    }

    @objc private func clicked() { toggle() }

    private func removeSpacers() {
        spacers.forEach(NSStatusBar.system.removeStatusItem)
        spacers = []
    }

    func toggle() { isTucked ? show() : hide() }

    /// For `nook://debug/status`: where the divider and spacers are and whether macOS shows them.
    var debugLines: [String] {
        ([("divider", divider)] + spacers.map { ("spacer", $0) }).map { name, item in
            let w = item?.button?.window
            return "\(name) len=\(item?.length ?? -1) frame=\(w?.frame ?? .zero) visible=\(item?.isVisible ?? false) onscreen=\(w?.occlusionState.contains(.visible) ?? false)"
        } + ["tucked=\(isTucked)"]
    }

    /// Order matters: the divider must be left of Nook's own icon, or tucking would hide Nook.
    var isPlacedRight: Bool {
        guard let d = divider?.button?.window?.frame, let nook = AppModel.shared.status.buttonRect else { return false }
        return d.maxX <= nook.minX + 1
    }

    func hide() {
        guard let divider, !isTucked, Date() >= holdUntil, isPlacedRight else { return }
        // Only spacers left of the divider; one to its right would push Nook's own icon away.
        let edge = divider.button?.window?.frame.minX ?? 0
        let piece = piece
        divider.length = piece
        divider.button?.image = nil
        isTucked = true
        // Unnamed, so macOS doesn't remember them; placed once the menu bar has laid them out.
        let fresh = (0..<spacerCount(piece: piece)).map { _ in NSStatusBar.system.statusItem(withLength: 0) }
        spacers = fresh
        DispatchQueue.main.async { [self] in
            for s in fresh where spacers.contains(where: { $0 === s }) {
                if (s.button?.window?.frame.maxX ?? .infinity) <= edge + 1 {
                    s.length = piece
                } else {
                    NSStatusBar.system.removeStatusItem(s)
                    spacers.removeAll { $0 === s }
                }
            }
        }
    }

    func show() {
        guard let divider, isTucked else { return }
        removeSpacers()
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

    // Opening the folder leaves the bar as it is (its Menu Bar folder lists the tucked apps), so
    // the divider never flashes out. It only reads the app list for the tile's preview.
    func folderOpened() {
        (AppModel.shared.tool("menubar") as? MenuBarTool)?.refresh()
    }
}

// MARK: - The folder's tiles

/// One running menu bar app, as a tile in the Menu Bar folder.
final class MenuBarAppTile: NookTool {
    let app: MenuBarApp
    @ObservationIgnored private unowned let owner: MenuBarTool
    init(app: MenuBarApp, owner: MenuBarTool) { self.app = app; self.owner = owner }

    var id: String { "menubar.\(app.pid)" }
    var name: String { app.name }
    var symbol: String { "app" }
    var tint: Color { .teal }
    var tileIcon: AnyView? { AnyView(Image(nsImage: IconCache.app(app.url.path)).resizable().scaledToFit()) }

    func click(from origin: NSRect?) { owner.open(app) }
    func menu() -> NSMenu? {
        let url = app.url
        let added = AppModel.shared.apps.state.items.contains { $0.path == url.path }
        return NSMenu(items: [
            ClosureMenuItem("Open Its Menu", symbol: "menubar.arrow.down.rectangle") { self.owner.open(self.app) },
            ClosureMenuItem("Open \(app.name)", symbol: "arrow.up.forward.app") {
                AppModel.shared.folder.close()
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            },
            ClosureMenuItem(added ? "In Your Apps" : "Add to Apps", symbol: "square.grid.2x2") {
                if !added { AppModel.shared.apps.add([url]) }
            },
            ClosureMenuItem("Show in Finder", symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([url]) },
        ])
    }
    func settings() -> AnyView { owner.settings() }
    func cli(_ cmd: NookCommand) -> CLIResult { .failure("") }
    var cliUsage: [String] { [] }
}

/// Shown alone in the Menu Bar folder when no other menu bar app is running.
final class NoMenuBarAppsTile: NookTool {
    let id = "menubar.none"
    let name = "None open"
    let symbol = "moon.zzz"
    var tint: Color { .teal }
    func click(from origin: NSRect?) {}
    func settings() -> AnyView { AnyView(EmptyView()) }
    func cli(_ cmd: NookCommand) -> CLIResult { .failure("") }
    var cliUsage: [String] { [] }
}

/// Beside the open folder's back button: tuck icons away, on or off.
private struct TuckButton: View {
    let tool: MenuBarTool
    @AppStorage(Pref.menuBarHide) private var tuck = false

    var body: some View {
        FolderPill(title: tuck ? "Tucking" : "Tuck Icons", symbol: "chevron.left.2", on: tuck, tint: tool.tint) {
            tuck.toggle()
            tool.hider.sync()
        }
        .help(tuck ? "Icons left of the ‹ next to Nook are tucked away while the folder is closed. Click to stop."
                   : "Hide menu bar icons: ⌘-drag them left of the ‹ that appears next to Nook.")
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
