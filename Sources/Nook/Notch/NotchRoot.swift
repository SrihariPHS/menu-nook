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
            .environment(\.arrived, state.arrived)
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
        case "look": LookPage(state: state)
        case "drop": DropPage(state: state)
        case "tray": TrayPage(tray: AppModel.shared.notch.tray)
        case "media": MediaPage()
        case "whisper": WhisperPage(state: state)
        default: if let tool = AppModel.shared.tool(id) { tool.notchPage() }
        }
    }
}

/// The dock with room under it for the names that appear on hover.
struct DockShelf: View {
    let state: NotchController.State
    @AppStorage(Pref.notchCompact) private var compact = false
    var body: some View { Dock(state: state, compact: compact).modifier(Scaled(scale: state.scale)) }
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
                    Button { notch.back() } label: {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold)).frame(width: 22, height: 24)
                    }
                    .buttonStyle(SoftPress()).accessibilityLabel("Back to Home").help("Home  Esc")
                    .transition(.blurFade)
                }
                Text(state.page == "home" ? Self.greeting : place.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.86))
                    .lineLimit(1)
                    .contentTransition(.opacity)
                    .accessibilityAddTraits(.isHeader)
                if let notice = state.notice {
                    Label(notice.text, systemImage: notice.symbol)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .transition(.blurFade)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 8)
            .frame(width: room)
            .transaction(value: room) { $0.animation = nil }
            .frame(width: Self.width, alignment: .leading)
            .frame(maxHeight: .infinity)
            .animation(Motion.page, value: state.page)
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
    static let width: CGFloat = 140
    let state: NotchController.State

    var body: some View {
        let notch = AppModel.shared.notch
            HStack(spacing: 2) {
                Spacer(minLength: 0)
                strip("magnifyingglass", "Type a timer, to-do, link or tool  ⌘F") { notch.beginLine("") }
                strip("slider.horizontal.3", "Customise the notch") { notch.select(state.page == "look" ? "home" : "look") }
                strip("gearshape.fill", "Settings  ⌘,") { notch.activate("settings") }
                strip(state.pinned ? "pin.fill" : "pin", state.pinned ? "Stays open. Click to let it close by itself" : "Keep open") {
                    state.pinned.toggle()
                }
            }
            .padding(.trailing, 4)
            .frame(width: Self.width)
            .frame(maxHeight: .infinity)
    }

    private func strip(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        StripButton(symbol: symbol, help: help, action: action)
    }
}

private struct StripButton: View {
    let symbol: String, help: String
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold))
                .contentTransition(Motion.moves ? .symbolEffect(.replace) : .opacity)
                .foregroundStyle(.white.opacity(over ? 1 : 0.66))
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
        HStack(spacing: 10) {
            ForEach(DropSpot.allCases) { spot in
                let offered = state.offers.contains(spot), here = state.spot == spot && offered
                VStack(spacing: 9) {
                    Image(systemName: spot.symbol)
                        .font(.system(size: 28, weight: .medium))
                        .foregroundStyle(.white.opacity(here ? 1 : 0.8))
                        .symbolEffect(.bounce, options: .speed(1.2), value: here && Motion.moves)
                        .frame(height: 36)
                    Text(spot.title).font(.system(size: 14, weight: .semibold))
                    Text(offered ? spot.detail : (spot == .float ? "Videos and links only" : "Files only"))
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.78))
                }
                .frame(width: 184, height: 128)
                .well(radius: 20, lit: here)
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(.white.opacity(here ? 0.8 : 0), style: .init(lineWidth: 1.5, dash: [6, 5]))
                        .padding(4)
                }
                .scaleEffect(here && Motion.moves ? 1.025 : 1)
                .opacity(offered ? 1 : 0.38)
            }
        }
        .animation(Motion.hover, value: state.spot)
    }
}
