import AppKit
import ApplicationServices
import NookCore

/// One icon in the menu bar (another app's, or one of macOS's own).
nonisolated struct BarItem: Identifiable, Hashable, Sendable {
    /// Stable across launches: `com.if.Amphetamine`, `com.apple.menuextra.wifi`, `x.y#2`.
    let key: String
    let name: String
    let pid: pid_t
    let appURL: URL?
    /// Where it really is, in screen points from the top left. Nil: not on the bar right now
    /// (tucked behind Nook's divider, or in macOS's own « overflow).
    var frame: CGRect?
    /// macOS's clock and Control Centre can't be moved.
    var movable: Bool
    var id: String { key }
    var slot: BarSlot? { frame.map { BarSlot(key: key, minX: $0.minX, width: $0.width) } }
    /// A symbol for macOS's own icons (apps show their app icon instead).
    var systemSymbol: String {
        let part = key.split(separator: ".").last.map(String.init) ?? ""
        return ["wifi": "wifi", "bluetooth": "antenna.radiowaves.left.and.right", "audiovideo": "play.circle",
                "battery": "battery.75percent", "volume": "speaker.wave.2", "sound": "speaker.wave.2",
                "focusmodes": "moon", "display": "sun.max", "airplay": "airplayvideo", "screenmirroring": "rectangle.on.rectangle",
                "textinput": "keyboard", "siri": "mic", "spotlight": "magnifyingglass", "timemachine": "clock.arrow.circlepath",
                "clock": "clock", "controlcenter": "switch.2", "vpn": "lock.shield", "user": "person.crop.circle"][part] ?? "menubar.rectangle"
    }
    static func == (a: BarItem, b: BarItem) -> Bool { a.key == b.key && a.frame == b.frame && a.pid == b.pid }
    func hash(into h: inout Hasher) { h.combine(key) }
}

/// Reads the menu bar as it really is. Needs Accessibility; without it, returns nothing.
///
/// macOS 27 draws every menu bar icon in one process, MenuBarAgent. Its window lists each icon
/// that's on the bar, left to right, with its true position and the app that owns it. An app's
/// own accessibility tree still lists its icons, but their positions can be stale (an icon in
/// the « overflow keeps its last place), which is what made Nook's old hiding misjudge icons.
/// So: positions from MenuBarAgent, and an app's own list only to learn what's off the bar.
/// On macOS 26 and earlier (no MenuBarAgent), each app's own positions are right.
///
/// Battery: runs only when asked (its page opens, icons are shown, an app launches).
enum BarScanner {
    nonisolated private static let fixed: Set<String> = ["com.apple.menuextra.clock", "com.apple.menuextra.controlcenter"]
    /// The live element to press for each key, from the latest scan.
    private(set) static var elements: [String: AXUIElement] = [:]
    /// Where Nook's own icons really are (its icon, dividers, pinned tools), from the latest scan
    /// on macOS 27. A stretched divider's own window reports the length asked for, not what the
    /// bar draws, so its true frame comes from here.
    private(set) static var ownFrames: [CGRect] = []

    // Capture AppKit geometry once. Passive scans can wait for slow apps off the UI thread.
    nonisolated struct Input: Sendable {
        let known: [String: String]
        /// Apps to ask about icons off the bar even though Nook hasn't seen one of theirs yet (one that just opened).
        let ask: Set<String>
        /// Icons you chose to hide, and their names. Since macOS 27.2 a tucked icon leaves its app's own list too, so
        /// these are listed from memory while their app runs.
        let tucked: [String: String]
        let apps: [NSRunningApplication]
        let screens: [CGRect]
        let nook: CGRect?

        @MainActor init(known: [String: String], ask: Set<String> = [], tucked: [String: String] = [:]) {
            self.known = known
            self.ask = ask
            self.tucked = tucked
            apps = NSWorkspace.shared.runningApplications
            screens = NSScreen.screens.map {
                let frame = MenuBarSections.fromTop($0.frame)
                return CGRect(x: frame.minX, y: frame.minY, width: frame.width,
                              height: max(NSStatusBar.system.thickness, $0.safeAreaInsets.top))
            }
            nook = AppModel.shared.status.buttonRect.map(MenuBarSections.fromTop)
        }
    }

    nonisolated struct Snapshot {
        var items: [BarItem] = []
        var elements: [String: AXUIElement] = [:]
        var ownFrames: [CGRect] = []
    }

    static func apply(_ snapshot: Snapshot) {
        elements = snapshot.elements
        ownFrames = snapshot.ownFrames
    }

    @concurrent static func readInBackground(_ input: Input) async -> sending Snapshot { scan(input) }

    nonisolated static func scan(_ input: Input) -> Snapshot {
        var result = Snapshot()
        guard AXIsProcessTrusted() else { return result }
        let me = ProcessInfo.processInfo.processIdentifier
        let running = Dictionary(input.apps.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        var onBar: [pid_t: Int] = [:]

        if let agent = input.apps.first(where: { $0.bundleIdentifier == "com.apple.MenuBarAgent" }) {
            for group in agentGroups(agent.processIdentifier, nook: input.nook) {
                if Task.isCancelled { return result }
                guard let frame = frame(of: group), let child = children(group).first else { continue }
                var pid: pid_t = 0
                AXUIElementGetPid(child, &pid)
                // What another app put there still belongs to that app. Up to macOS 27.1 it was listed as the app
                // itself, since 27.2 as its button, so go by whose it is rather than by what it is called.
                if pid != agent.processIdentifier {
                    if pid == me { result.ownFrames.append(frame); continue }
                    guard let app = running[pid] else { continue }
                    let bundle = app.bundleIdentifier ?? app.bundleURL?.path ?? "pid\(pid)"
                    let index = onBar[pid, default: 0]
                    onBar[pid] = index + 1
                    let key = MenuBarLayout.key(bundleID: bundle, index: index)
                    result.elements[key] = role(child) == kAXApplicationRole as String ? group : child
                    result.items.append(BarItem(key: key, name: app.localizedName ?? bundle, pid: pid, appURL: app.bundleURL, frame: frame, movable: true))
                } else if let extra = firstExtra(in: child), let ident = string(extra, kAXIdentifierAttribute) {
                    result.elements[ident] = extra
                    let label = string(extra, kAXDescriptionAttribute)?.split(separator: ",").first.map(String.init) ?? ident
                    result.items.append(BarItem(key: ident, name: label, pid: agent.processIdentifier, appURL: nil, frame: frame, movable: !fixed.contains(ident)))
                }
            }
            // Apps with more icons of their own than are on the bar: the rest are off it (behind Nook's arrow). Only apps
            // known to have an icon, and any that just opened, are asked (asking every running app is slow). MenuBarAgent's
            // own list is macOS's icons again, already read above.
            let knownBundles = Set(input.known.keys.map(MenuBarLayout.bundleID(ofKey:))).union(input.ask)
            for app in input.apps where app.processIdentifier != me && app.processIdentifier != agent.processIdentifier {
                if Task.isCancelled { return result }
                guard let bundle = app.bundleIdentifier, knownBundles.contains(bundle) || onBar[app.processIdentifier] != nil else { continue }
                let own = extras(app.processIdentifier)
                let shown = onBar[app.processIdentifier, default: 0]
                guard own.count > shown else { continue }
                for index in shown..<own.count {
                    let key = MenuBarLayout.key(bundleID: bundle, index: index)
                    result.elements[key] = own[index]
                    result.items.append(BarItem(key: key, name: app.localizedName ?? bundle, pid: app.processIdentifier, appURL: app.bundleURL, frame: nil, movable: true))
                }
            }
            // What you hid and its app no longer lists: still there, behind the arrow, while its app runs.
            let listed = Set(result.items.map(\.key))
            let byBundle = Dictionary(input.apps.compactMap { app in app.bundleIdentifier.map { ($0, app) } }, uniquingKeysWith: { a, _ in a })
            for (key, name) in input.tucked.sorted(by: { $0.key < $1.key }) where !listed.contains(key) {
                guard let app = byBundle[MenuBarLayout.bundleID(ofKey: key)], app.processIdentifier != me else { continue }
                result.items.append(BarItem(key: key, name: app.localizedName ?? name, pid: app.processIdentifier, appURL: app.bundleURL, frame: nil, movable: true))
            }
        } else {
            // macOS 26: each app's own list, with real positions (tucked icons sit off screen).
            for app in input.apps where app.processIdentifier != me && app.bundleURL != nil {
                if Task.isCancelled { return result }
                let bundle = app.bundleIdentifier ?? app.bundleURL!.path
                for (index, extra) in extras(app.processIdentifier, timeout: 0.1).enumerated() {
                    let key = MenuBarLayout.key(bundleID: bundle, index: index)
                    result.elements[key] = extra
                    let f = frame(of: extra)
                    let visible = f.map { r in input.screens.contains { $0.contains(CGPoint(x: r.midX, y: r.midY)) } } ?? false
                    result.items.append(BarItem(key: key, name: app.localizedName ?? bundle, pid: app.processIdentifier, appURL: app.bundleURL,
                                         frame: visible ? f : nil, movable: true))
                }
            }
        }
        return result
    }

    /// Presses an icon as a click would (opens its menu). False if it couldn't be reached.
    @discardableResult
    static func press(_ key: String) -> Bool {
        guard let el = elements[key] else { return false }
        return AXUIElementPerformAction(el, kAXPressAction as CFString) == .success
    }

    // MARK: Accessibility helpers

    /// The icon groups in MenuBarAgent's bar window on the display with Nook's icon.
    nonisolated private static func agentGroups(_ pid: pid_t, nook: CGRect?) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        let windows = (copy(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        let window = windows.first { w in nook.map { n in frame(of: w)?.intersects(n.insetBy(dx: 0, dy: -4)) == true } ?? false } ?? windows.first
        guard let window else { return [] }
        return children(window).filter { role($0) == kAXGroupRole as String }
    }

    nonisolated private static func extras(_ pid: pid_t, timeout: Float = 0.25) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        guard let bar = copy(app, kAXExtrasMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return [] }
        return children(bar as! AXUIElement)
    }

    nonisolated private static func firstExtra(in el: AXUIElement, depth: Int = 0) -> AXUIElement? {
        if role(el) == kAXMenuBarItemRole as String { return el }
        guard depth < 3 else { return nil }
        for c in children(el) { if let found = firstExtra(in: c, depth: depth + 1) { return found } }
        return nil
    }

    nonisolated static func frame(of el: AXUIElement) -> CGRect? {
        guard let pos = copy(el, kAXPositionAttribute), let size = copy(el, kAXSizeAttribute) else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        guard CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID(),
              AXValueGetValue(pos as! AXValue, .cgPoint, &p),
              AXValueGetValue(size as! AXValue, .cgSize, &s) else { return nil }
        return s.width > 0 ? CGRect(origin: p, size: s) : nil
    }

    nonisolated private static func children(_ el: AXUIElement) -> [AXUIElement] { (copy(el, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
    nonisolated private static func role(_ el: AXUIElement) -> String? { copy(el, kAXRoleAttribute) as? String }
    nonisolated private static func string(_ el: AXUIElement, _ attr: String) -> String? { (copy(el, attr) as? String).flatMap { $0.isEmpty ? nil : $0 } }
    nonisolated private static func copy(_ el: AXUIElement, _ attr: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success ? v : nil
    }

    /// Whether any menu is open on screen (another app's included): shown icons must not vanish
    /// from under it. Window layers need no permission to read.
    static var menuOpen: Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        let menuLevel = Int(CGWindowLevelForKey(.popUpMenuWindow))
        return list.contains { ($0[kCGWindowLayer as String] as? Int) == menuLevel && ($0[kCGWindowAlpha as String] as? Double ?? 1) > 0 }
    }
}
