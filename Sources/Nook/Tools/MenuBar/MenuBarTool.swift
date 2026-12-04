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
        // After Nook's own icon exists (tools start first): a new menu bar item goes left of
        // the ones already there, so made second, the divider lands just left of Nook.
        DispatchQueue.main.async { self.hider.sync() }
        refresh()
    }

    // MARK: Listing

    /// With Accessibility allowed: every app that really has a menu bar icon. Without it: apps
    /// running in the background from your Applications folders, which is nearly always the same.
    func refresh() {
        let trusted = AXIsProcessTrusted()
        let me = ProcessInfo.processInfo.processIdentifier
        // A tucked icon is gone from Accessibility too, so apps seen with an icon are remembered.
        let known = Set(UserDefaults.standard.stringArray(forKey: Pref.menuBarKnown) ?? [])
        var seen = known
        apps = NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.processIdentifier != me, app.bundleIdentifier != Bundle.main.bundleIdentifier ?? "app.nook.Nook",
                  let url = app.bundleURL, Self.isUserApp(url) else { return nil }
            if trusted {
                let key = app.bundleIdentifier ?? url.path
                if !Self.statusItems(app.processIdentifier).isEmpty {
                    seen.insert(key)
                } else if !(hider.isTucked && known.contains(key)) {
                    return nil
                }
            } else if app.activationPolicy != .accessory {
                return nil
            }
            return MenuBarApp(pid: app.processIdentifier, name: app.localizedName ?? url.deletingPathExtension().lastPathComponent, url: url)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if seen != known { UserDefaults.standard.set(Array(seen).sorted(), forKey: Pref.menuBarKnown) }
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
        ["trusted=\(AXIsProcessTrusted())"] + NSWorkspace.shared.runningApplications.filter { $0.bundleURL.map(Self.isUserApp) == true }.map { app in
            let el = AXUIElementCreateApplication(app.processIdentifier)
            var bar: CFTypeRef?
            let err = AXUIElementCopyAttributeValue(el, kAXExtrasMenuBarAttribute as CFString, &bar)
            return "\(app.localizedName ?? "?") extras=\(err.rawValue)"
        } + apps.map { app in "listed \(app.name): \(Self.iconFrames(app.pid).map { "\($0.origin)" }.joined(separator: " ").ifEmpty("tucked"))" }
    }

    // MARK: Opening

    /// Opens the app's own menu, as if you'd clicked its icon. Without Accessibility, asks for it
    /// once and meanwhile opens the app (most menu bar apps show their window or menu then).
    func open(_ app: MenuBarApp) {
        hider.holdShown(for: 20)
        AppModel.shared.folder.close()
        // A tucked icon takes a moment to come back (and be reachable) once shown.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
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

    // MARK: Tucking

    /// Tucking on: the divider appears, then every app's icon is moved to its left and tucked.
    func setTucking(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Pref.menuBarHide)
        hider.sync()
        if on { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.tuckAll() } }
    }

    /// Shows the icons first: tucked ones can't be found, or moved.
    func tuckAll() {
        hider.holdShown(for: 30)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            self.refresh()
            IconMover.run(self.apps, tuck: true, hider: self.hider)
        }
    }

    /// Whether this app's icon is left of the divider, so tucked away.
    func isTucked(_ app: MenuBarApp) -> Bool {
        // Tucked icons aren't reported at all.
        guard let icon = Self.iconFrames(app.pid).first else { return hider.isTucked }
        guard let d = hider.dividerRect else { return false }
        return icon.midX < d.minX
    }

    /// Each of the app's menu bar icons, in screen points from the top left (as events use).
    static func iconFrames(_ pid: pid_t) -> [CGRect] {
        statusItems(pid).compactMap { item in
            var pos: CFTypeRef?, size: CFTypeRef?
            guard AXUIElementCopyAttributeValue(item, kAXPositionAttribute as CFString, &pos) == .success,
                  AXUIElementCopyAttributeValue(item, kAXSizeAttribute as CFString, &size) == .success,
                  let pos, let size else { return nil }
            var p = CGPoint.zero, z = CGSize.zero
            AXValueGetValue(pos as! AXValue, .cgPoint, &p)
            AXValueGetValue(size as! AXValue, .cgSize, &z)
            return CGRect(origin: p, size: z)
        }
    }

    // MARK: Folder

    func settings() -> AnyView { AnyView(MenuBarSettingsPage(tool: self)) }

    func menu() -> NSMenu? {
        NSMenu(items: [
            ClosureMenuItem(hider.isTucked ? "Show Tucked Icons" : "Tuck Icons Away", symbol: "chevron.left.2") { self.hider.toggle() },
            ClosureMenuItem("Tuck All Icons Now", symbol: "arrow.left.to.line") { self.tuckAll() },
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
            setTucking(cmd.args.first != "off")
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
            return .forward(cmd.args.first == "on" ? "Tucking your menu bar apps' icons away behind Nook." : "Divider removed; every icon shows.")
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
            item.autosaveName = "Nook.tuck"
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

    /// The divider and Nook's icon in screen points from the top left, as events and AX use.
    var dividerRect: CGRect? { (divider?.button?.window?.frame).map(Self.fromTop) }
    var nookRect: CGRect? { AppModel.shared.status.buttonRect.map(Self.fromTop) }
    private static func fromTop(_ f: CGRect) -> CGRect {
        CGRect(x: f.minX, y: (NSScreen.screens.first?.frame.height ?? 0) - f.maxY, width: f.width, height: f.height)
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

    func endHold() {
        retuck?.cancel()
        holdUntil = .distantPast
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

/// Moves menu bar icons across Nook's divider with a ⌘-drag, as you would by hand (macOS lets
/// no app place another's icon): left of the divider to tuck, right of Nook to always show. The
/// divider itself goes left of Nook first if it isn't. One at a time, re-reading where everything
/// is after each move; the pointer goes back where it was. Needs Accessibility.
final class IconMover {
    private static var current: IconMover?
    private var queue: [(app: MenuBarApp, tries: Int)]
    private let tuck: Bool
    private let hider: MenuBarHider
    private let back = CGEvent(source: nil)?.location
    private var dividerTries = 0

    private init(_ apps: [MenuBarApp], tuck: Bool, hider: MenuBarHider) {
        queue = apps.map { ($0, 0) }
        self.tuck = tuck
        self.hider = hider
    }

    static func run(_ apps: [MenuBarApp], tuck: Bool, hider: MenuBarHider) {
        guard current == nil else { return }
        guard AXIsProcessTrusted() else { return MenuBarTool.askForAccessibility() }
        let mover = IconMover(apps, tuck: tuck, hider: hider)
        current = mover
        AppModel.shared.folder.close()
        hider.holdShown(for: 30) // the divider at its small size, so icons land beside it
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { mover.next() }
    }

    private func next() {
        guard let d = hider.dividerRect, let nook = hider.nookRect else { return finish() }
        if d.midX > nook.midX, dividerTries < 2 {
            dividerTries += 1
            return drag(from: CGPoint(x: d.midX, y: d.midY), to: CGPoint(x: nook.minX - 3, y: d.midY))
        }
        guard let (app, tries) = queue.first else { return finish() }
        let wrongSide = { (icon: CGRect) in self.tuck ? icon.midX > d.maxX : icon.midX < d.minX }
        guard tries < 3, let icon = MenuBarTool.iconFrames(app.pid).first(where: wrongSide) else {
            queue.removeFirst()
            return next()
        }
        queue[0].tries += 1
        let to = tuck ? CGPoint(x: d.minX - 3, y: icon.midY) : CGPoint(x: nook.maxX + 3, y: icon.midY)
        drag(from: CGPoint(x: icon.midX, y: icon.midY), to: to)
    }

    /// Press, move in small steps and let go, all with ⌘ held: the menu bar's own rearranging.
    private func drag(from: CGPoint, to: CGPoint) {
        func post(_ type: CGEventType, _ p: CGPoint) {
            let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
            e?.flags = .maskCommand
            e?.post(tap: .cghidEventTap)
        }
        post(.mouseMoved, from)
        post(.leftMouseDown, from)
        let steps = 12
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06 + Double(i) * 0.016) {
                post(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06 + Double(steps + 2) * 0.016) {
            post(.leftMouseUp, to)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.next() }
        }
    }

    private func finish() {
        if let back { CGWarpMouseCursorPosition(back) }
        Self.current = nil
        // Tucked again now, not after the hold.
        hider.endHold()
        if Pref.bool(Pref.menuBarHide) { hider.hide() }
        (AppModel.shared.tool("menubar") as? MenuBarTool)?.refresh()
    }
}

private extension String {
    func ifEmpty(_ other: String) -> String { isEmpty ? other : self }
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
        ] + (Pref.bool(Pref.menuBarHide) && AXIsProcessTrusted() ? [owner.isTucked(app)
            ? ClosureMenuItem("Always Show", symbol: "eye") { IconMover.run([self.app], tuck: false, hider: self.owner.hider) }
            : ClosureMenuItem("Tuck Away", symbol: "eye.slash") { IconMover.run([self.app], tuck: true, hider: self.owner.hider) }] : []) + [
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
            tool.setTucking(!tuck)
        }
        .help(tuck ? "Your menu bar apps are tucked away behind Nook. Click to show them all."
                   : "Tuck your menu bar apps' icons away behind Nook.")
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
                Toggle("Tuck icons away behind Nook", isOn: Binding(get: { tuck }, set: { tool.setTucking($0) }))
                Note("Your menu bar apps' icons move behind a small divider left of Nook's icon and stay out of sight; they're all in the Menu Bar folder. Right-click one there to keep it showing. Moving them needs Accessibility (below): Nook ⌘-drags each icon for you, so the pointer jumps for a moment. Clicking the divider shows or tucks them.")
                if tuck {
                    Button("Tuck All Icons Now") { tool.tuckAll() }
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
