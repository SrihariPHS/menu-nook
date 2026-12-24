import AppKit
import NookCore
import SwiftUI

/// The contract every Nook tool follows. To add a tool: copy `Tools/_Template`, rename it,
/// and add it to `Registry.makeTools()`. It then shows up in the notch, Settings and `nook help`.
///
/// Only `id`, `name`, `symbol`, `settings()`, `cli(_:)` and `cliUsage` are required;
/// everything else has a sensible default below.
protocol NookTool: AnyObject {
    /// Stable lowercase id: used for the CLI (`nook <id> …`), URLs, prefs and the state file.
    var id: String { get }
    var name: String { get }
    /// SF Symbol name for the tile.
    var symbol: String { get }
    /// Tile colour in the Hybrid and Animated styles.
    var tint: Color { get }
    /// Small text on the tile's corner ("2", "38%"). Read through Observation, so keep it on an @Observable.
    var badge: String? { get }
    /// Drawn on the tile instead of `symbol` (an app's own icon, say).
    var tileIcon: AnyView? { get }
    /// False hides the tile (an opt-in tool that is off). It keeps its Settings page and commands.
    var showsTile: Bool { get }
    /// A two-finger sideways swipe that starts on this tile is the tile's, and doesn't change page.
    var swipesOnTile: Bool { get }
    /// While the fingers move: how far, in points (positive is rightward).
    func tileSwipe(drag: CGFloat)
    /// Fingers up: `flick` is the last movement, so a quick flick counts too.
    func tileSwipeEnded(drag: CGFloat, flick: CGFloat)

    /// App launch: load state, schedule work. Not called in CLI mode, so keep `init` cheap.
    func start()
    /// Its tile was clicked. `origin` is its rect on screen.
    func click(from origin: NSRect?)
    /// Press-and-drag began on the tile. Return nil to ignore drags.
    func makeDrag(from origin: NSRect) -> (any DragHandler)?
    /// Right-click menu.
    func menu() -> NSMenu?
    func acceptsDrop(_ urls: [URL]) -> Bool
    func drop(_ urls: [URL])
    /// Its page in the notch, for a tool without one of its own in `notchPage()`.
    func panel() -> AnyView
    /// This tool's page in the Settings window.
    func settings() -> AnyView

    /// A `nook://<id>/<action>` command arriving at the running app.
    func perform(_ cmd: NookCommand)
    /// The same command typed in a terminal, handled in the short-lived CLI process:
    /// answer reads from the state file, validate writes and forward them.
    func cli(_ cmd: NookCommand) -> CLIResult
    var cliUsage: [String] { get }

    /// Save anything pending; the app is quitting.
    func willTerminate()
}

struct ToolGlyph: View {
    let tool: any NookTool
    let size: CGFloat

    var body: some View {
        Glyph(tool.symbol).font(.system(size: size, weight: .medium))
    }
}

extension NookTool {
    var shortcutKey: String { id == "feeds" ? Pref.shortcutX : "shortcut." + id }

    var menuImage: NSImage? {
        NSImage(systemSymbolName: symbol, accessibilityDescription: name)
    }

    func glyph(size: CGFloat) -> ToolGlyph {
        ToolGlyph(tool: self, size: size)
    }

    var tileHint: String {
        let shortcut = Shortcut(stored: Pref.string(shortcutKey)).map { "  " + $0.label } ?? ""
        let detail = switch id {
        case "feeds": "Option-click to open \(FeedsTool.sites().first?.name ?? "a site")"
        case "book": "Drop PDFs here. Drag or swipe sideways with two fingers to choose a book. Option-←/→ when selected."
        case "timer": "Drag down to set a timer"
        case "float": "Drop a link or video here. Option-click to float a copied link."
        default: ""
        }
        return name + shortcut + (detail.isEmpty ? "" : "\n" + detail)
    }

    var tint: Color { Accent.current }
    var badge: String? { nil }
    var tileIcon: AnyView? { nil }
    var showsTile: Bool { true }
    var swipesOnTile: Bool { false }
    func tileSwipe(drag: CGFloat) {}
    func tileSwipeEnded(drag: CGFloat, flick: CGFloat) {}
    func start() {}
    func click(from origin: NSRect?) { AppModel.shared.notch.flip(id) }
    func makeDrag(from origin: NSRect) -> (any DragHandler)? { nil }
    func menu() -> NSMenu? { nil }
    func acceptsDrop(_ urls: [URL]) -> Bool { false }
    func drop(_ urls: [URL]) {}
    func panel() -> AnyView { AnyView(EmptyView()) }
    func perform(_ cmd: NookCommand) {}
    func willTerminate() {}
}

/// Receives a drag that started on a tile. Points are in screen space.
protocol DragHandler: AnyObject {
    func update(to screenPoint: NSPoint)
    func end()
    func cancel()
}

enum CLIResult {
    /// Printed; nothing is sent to the app (reads).
    case output(String)
    /// Printed, then the command (or a corrected copy, e.g. with an absolute path) is sent to
    /// the running app as a `nook://` URL.
    case forward(String, NookCommand? = nil)
    /// Printed to stderr, exit code 2.
    case failure(String)
}

/// NSMenuItem that runs a closure. Keeps menus declarative.
/// AppKit declares NSMenuItem's initialisers nonisolated, so this subclass is too; the
/// handler itself is main-actor and menus only fire on the main thread.
#if PORT
final class ClosureMenuItem: NSMenuItem {
    init(_ title: String, symbol: String? = nil, key: String = "", checked: Bool = false, handler: @escaping @MainActor () -> Void) {
        super.init(title: title, action: nil, keyEquivalent: key)
        _run = handler
        state = checked ? .on : .off
        _symbol = symbol
    }
}
#else
nonisolated final class ClosureMenuItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    init(_ title: String, symbol: String? = nil, key: String = "", checked: Bool = false, handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
        state = checked ? .on : .off
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }

    @objc private func fire() {
        let handler = handler
        MainActor.assumeIsolated { handler() }
    }
}
#endif

extension NSMenu {
    convenience init(_ title: String = "", items: [NSMenuItem]) {
        self.init(title: title)
        items.forEach(addItem)
    }
}
