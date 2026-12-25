import NookCore
import SwiftUI

/// A page laid out at its own size, telling the stage what that is.
struct PageRoot: View {
    /// What it measured last, for when it is shown again without a new layout.
    final class Measured { var size: CGSize? }
    let state: NotchController.State
    let id: String
    let fit: @MainActor (CGSize) -> Void
    let measured = Measured()

    var body: some View {
        content
            .environment(\.pageID, id)
            .modifier(Scaled(scale: state.scale))
            .padding(.top, state.strip + 6)
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
            .fixedSize()
            .onGeometryChange(for: CGSize.self, of: \.size) { measured.size = $0; fit($0) }
    }

    @ViewBuilder private var content: some View {
        switch id {
        case "home": HomePage(state: state)
        case "sky": SkyPage()
        case "all": AllToolsPage(state: state)
        case "welcome": WelcomePage(state: state)
        case "drop": DropPage(state: state)
        case "tray": TrayPage(tray: AppModel.shared.notch.tray)
        case "media": MediaPage()
        case "options": QuickOptions(state: state)
        case "whisper": WhisperPage(state: state)
        case "tip": TipPage()
        case "allow": AllowPage()
        case "ask": AskPage()
        case "alert": AlertPage()
        case "remind": RemindPage()
        default: if let tool = AppModel.shared.tool(id) { tool.notchPage() }
        }
    }
}

extension EnvironmentValues {
    /// The page a view is on, which may not be the one showing.
    var pageID: String? { get { self[PageID.self] } set { self[PageID.self] = newValue } }
    private struct PageID: EnvironmentKey { static let defaultValue: String? = nil }
}

/// The dock with room under it for the names that appear on hover.
struct DockShelf: View {
    let state: NotchController.State
    var body: some View { Dock(state: state).modifier(Scaled(scale: state.scale)) }
}

// The menu bar's height either side of the camera: where you are on the left, the few things that
// apply everywhere on the right.

struct StripLead: View {
    static let width: CGFloat = 340
    let state: NotchController.State

    var body: some View {
        let notch = AppModel.shared.notch, place = NotchController.place(state.page) ?? NotchController.home
        let room = min(Self.width, max(90, (state.size.width - state.rest.width) / 2 - 16))
            HStack(spacing: 7) {
                if state.page != "home" {
                    Press { notch.back() } label: {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold)).frame(width: 22, height: 24)
                    }
                    .buttonStyle(SoftPress()).accessibilityLabel(state.page == "options" ? "Back" : "Back to Home").help(state.page == "options" ? "Back  Esc" : "Home  Esc")
                    .transition(.blurFade)
                }
                Text(state.page == "home" ? Self.greeting : place.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.86))
                    .lineLimit(1)
                    .contentTransition(.opacity)
                    .accessibilityAddTraits(.isHeader)
                // Their own words are enough while there is something to say.
                if let notice = state.notice {
                    Label(notice.text, systemImage: notice.symbol)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .transition(.blurFade)
                    if state.restore != nil {
                        Press { notch.undoRemoved() } label: { Text("Undo").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.black).padding(.horizontal, 9).frame(height: 20).background(.white.opacity(0.92), in: .capsule) }
                            .buttonStyle(SoftPress(scale: 0.92)).help("Put it back  ⌘Z").transition(.blurFade)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 8)
            .frame(width: room)
            .transaction(value: room) { $0.animation = nil }
            .frame(width: Self.width, alignment: .leading)
            .frame(maxHeight: .infinity)
            .animation(Motion.fade, value: state.page)
    }

    private static var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: "Good morning"
        case 12..<17: "Good afternoon"
        case 17..<22: "Good evening"
        default: "Good night"
        }
    }
}

struct StripTail: View {
    static let width: CGFloat = 80
    let state: NotchController.State

    var body: some View {
        let notch = AppModel.shared.notch
            HStack(spacing: 2) {
                Spacer(minLength: 0)
                strip("gearshape.fill", Strip.all.contains(state.page) ? "\(NotchController.place(state.page)?.name ?? "Nook") settings  ⌘," : "Settings  ⌘,", lit: state.page == "options") { notch.activate("settings") }
                strip(state.pinned ? "pin.fill" : "pin", state.pinned ? "Nook stays open until you click this" : "Keep Nook open while you use other apps", lit: state.pinned) {
                    state.pinned.toggle()
                    notch.confirm(state.pinned ? "Stays open" : "Closes by itself", symbol: state.pinned ? "pin.fill" : "pin.slash")
                }
            }
            .padding(.trailing, 4)
            .frame(width: Self.width)
            .frame(maxHeight: .infinity)
    }

    private func strip(_ symbol: String, _ help: String, lit: Bool, action: @escaping () -> Void) -> some View {
        StripButton(symbol: symbol, help: help, lit: lit, action: action)
    }
}

private struct StripButton: View {
    let symbol: String, help: String, lit: Bool
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Press(action: action) {
            Glyph(symbol).font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white.opacity(over || lit ? 1 : 0.66))
                .frame(width: 28, height: 24)
                .background(.white.opacity(over ? 0.14 : 0), in: .capsule)
        }
        .buttonStyle(SoftPress(scale: 0.86))
        .notchHover { over = $0 }
        .animation(Motion.hover, value: over)
        .accessibilityLabel(help).help(help)
    }
}

/// The camera itself: click to pin or close, pull to take a timer.
enum PullHandle {
    final class Handle: NSView {
        private var pull = CameraPull()
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { pull.down() }
        override func mouseDragged(with event: NSEvent) { pull.dragged() }
        override func mouseUp(with event: NSEvent) {
            if pull.up() { AppModel.shared.notch.clickTopEdge(on: window?.screen, modifiers: event.modifierFlags) }
        }
    }
}

/// Tells a click on the camera from a pull, for the closed camera and the open strip alike.
struct CameraPull {
    private var start: NSPoint?
    private var session: PullDragSession?

    mutating func down() { start = NSEvent.mouseLocation; session = nil }
    /// For a view that is told of the press only once it has moved this far.
    mutating func dragged(by moved: CGSize) {
        if start == nil { let p = NSEvent.mouseLocation; start = NSPoint(x: p.x - moved.width, y: p.y + moved.height) }
        dragged()
    }
    mutating func dragged() {
        let p = NSEvent.mouseLocation
        if let session { return session.update(to: p) }
        guard let start, start.y - p.y > 6, start.y - p.y > abs(p.x - start.x) else { return }
        session = AppModel.shared.notch.pullTimer(from: start)
        session?.update(to: p)
    }
    /// True when it was only a click.
    mutating func up() -> Bool {
        defer { start = nil; session = nil }
        guard let session else {
            let p = NSEvent.mouseLocation
            return start.map { hypot($0.x - p.x, $0.y - p.y) < 6 } ?? false
        }
        session.update(to: NSEvent.mouseLocation)
        session.end()
        AppModel.shared.notch.endTimerDrag()
        return false
    }
}

/// Where a drag can land. The one under the pointer lights up and grows a little.
private struct DropPage: View {
    let state: NotchController.State

    var body: some View {
        HStack(spacing: DropSpot.gap) {
            ForEach(DropSpot.spots(state.offers), id: \.spot) { spot, width in
                let here = state.spot == spot
                VStack(spacing: 9) {
                    Glyph(spot.symbol)
                        .font(.system(size: width > 200 ? 34 : 24, weight: .medium))
                        .foregroundStyle(.white.opacity(here ? 1 : 0.8))
                        .symbolEffect(.bounce, options: .speed(1.2), value: here && Motion.moves)
                        .frame(height: 40)
                    Text(spot.title).font(.system(size: 14, weight: .semibold))
                    if width > 150 { Text(spot.detail).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.78)) }
                }
                .frame(width: width, height: 136)
                .well(radius: 20, lit: here)
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(.white.opacity(here ? 0.8 : 0), style: .init(lineWidth: 1.5, dash: [6, 5]))
                        .padding(4)
                }
                .scaleEffect(here && Motion.moves ? 1.015 : 1)
            }
        }
        .frame(width: DropSpot.width, height: 136)
        .animation(Motion.hover, value: state.spot)
    }
}
