import NookCore
import SwiftUI

/// Everything in the notch's window: the hood, the page inside it, and the dock floating below.
struct NotchRoot: View {
    let state: NotchController.State
    @AppStorage(Pref.notchCompact) private var compact = false

    private var place: NotchController.Place { NotchController.place(state.page) ?? NotchController.home }

    var body: some View {
        HoodDriver(progress: state.progress, size: state.size, rest: state.rest) { hood, progress in
            let presence = min(1, max(0, progress * 1.5))
            let shape = HoodShape(hood: hood, floating: state.floating)
            ZStack(alignment: .top) {
                HoodSurface(hood: hood, floating: state.floating, strip: state.strip, presence: presence)
                ZStack(alignment: .top) {
                    page.modifier(Carried(progress: progress, rest: state.rest, size: state.size))
                    StripBar(state: state, place: place)
                        .frame(width: max(0, hood.width - 24), height: state.strip)
                        .opacity(Hood.contentOpacity(progress))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .clipShape(shape)
                .contentShape(shape)
                .allowsHitTesting(state.open)
                CornerPull(state: state)
                    .frame(width: hood.width, height: max(24, hood.height), alignment: .bottom)
                    .allowsHitTesting(state.open && progress > 0.9)
                Dock(state: state, compact: compact)
                    .modifier(Scaled(scale: state.scale))
                    .modifier(DockArrival(progress: progress))
                    .offset(y: hood.height + NotchController.dockGap)
                    .allowsHitTesting(state.open && state.page != "drop")
                    .opacity(state.page == "drop" || state.page == "whisper" ? 0 : 1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Shared panels' secondary text is tuned for frosted cards; clear glass needs more.
        .foregroundStyle(.white, .white.opacity(0.78), .white.opacity(0.6))
        .environment(\.colorScheme, .dark)
    }

    private var page: some View {
        ZStack(alignment: .top) {
            PageHost(state: state, id: state.page) { content(state.page) }
                .id(state.page)
                .transition(.page(state.direction))
        }
        .offset(x: state.pull)
    }

    @ViewBuilder private func content(_ id: String) -> some View {
        switch id {
        case "home": HomePage(state: state, compact: compact)
        case "sky": SkyPage()
        case "look": LookPage(state: state)
        case "drop": DropPage(state: state)
        case "tray": TrayPage(tray: AppModel.shared.notch.tray)
        case "media": MediaPage()
        case "whisper": WhisperPage(state: state)
        default: ToolPage(state: state, id: id)
        }
    }
}

/// While it opens, the page travels with the glass: run down with Pour, grown with Bloom. Its edge
/// never cuts across something that has arrived early.
private struct Carried: ViewModifier {
    let progress: CGFloat
    let rest: CGSize, size: CGSize

    func body(content: Content) -> some View {
        let way = NotchOpening.now, hood = Hood.at(min(1, progress), rest: rest, open: size, opening: way), moves = Motion.moves
        content
            .scaleEffect(moves && way == .bloom ? max(0.1, hood.width / max(size.width, 1)) : 1, anchor: .top)
            .offset(y: moves && way == .pour ? min(0, hood.height - size.height) : 0)
    }
}

/// Lays a page out at its own size and tells the hood what that is.
private struct PageHost<Content: View>: View {
    let state: NotchController.State
    let id: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .modifier(Scaled(scale: state.scale))
            .padding(.top, state.strip + 6)
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
            .fixedSize()
            .onGeometryChange(for: CGSize.self, of: \.size) { AppModel.shared.notch.fit(id, $0) }
            .modifier(PageArrival(staggers: id == "home"))
    }
}

/// Home staggers its own parts; other pages arrive whole.
private struct PageArrival: ViewModifier {
    let staggers: Bool
    func body(content: Content) -> some View {
        if staggers { content } else { content.arrive(0) }
    }
}

private struct DockArrival: ViewModifier {
    let progress: CGFloat
    func body(content: Content) -> some View {
        let shown = Hood.contentOpacity(progress - 0.07)
        content
            .opacity(shown)
            .blur(radius: Motion.moves ? 6 * (1 - shown) : 0)
            .scaleEffect(Motion.moves ? 0.86 + 0.14 * shown : 1, anchor: .top)
            .offset(y: Motion.moves ? -26 * (1 - shown) : 0)
    }
}

/// The menu bar's height either side of the camera: where you are on the left, the few things
/// that apply everywhere on the right. Pressing the camera and pulling down sets a timer.
private struct StripBar: View {
    let state: NotchController.State
    let place: NotchController.Place

    var body: some View {
        let notch = AppModel.shared.notch
        HStack(spacing: 0) {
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
            .frame(maxWidth: .infinity)
            PullHandle().frame(width: state.floating ? 60 : max(60, state.rest.width))
                .accessibilityHidden(true)
            HStack(spacing: 2) {
                Spacer(minLength: 0)
                strip("magnifyingglass", "Type anything  ⌘F") { notch.beginLine("") }
                strip("slider.horizontal.3", "Change how it looks") { notch.select(state.page == "look" ? "home" : "look") }
                strip("gearshape.fill", "Settings  ⌘,") { notch.activate("settings") }
                strip(state.pinned ? "pin.fill" : "pin", state.pinned ? "Stays open. Click to let it close by itself" : "Keep open") {
                    state.pinned.toggle()
                }
            }
            .padding(.trailing, 4)
            .frame(maxWidth: .infinity)
        }
        .animation(Motion.page, value: state.page)
    }

    private func strip(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        StripButton(symbol: symbol, help: help, action: action)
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
struct PullHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}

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

/// A tool's own panel, in place.
private struct ToolPage: View {
    let state: NotchController.State
    let id: String

    var body: some View {
        if let tool = AppModel.shared.tool(id) { tool.notchPage() }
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
