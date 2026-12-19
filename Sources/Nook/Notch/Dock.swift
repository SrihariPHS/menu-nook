import NookCore
import SwiftUI

/// The tools, engraved in one clear tray, with a place to type anything at the end.
struct Dock: View {
    let state: NotchController.State
    /// How wide the last place in the strip is: where you type, or look for anything.
    static let finder: CGFloat = 148

    var body: some View {
        HStack(spacing: 3) {
            let _ = state.arranged, places = NotchController.places
            ForEach(Array(places.enumerated()), id: \.element.id) { i, place in
                if place.id == "all" { divider; Finder(state: state, number: i + 1) }
                else { DockTile(state: state, place: place, number: i + 1, side: Strip.side, named: Strip.named).transition(.blurFade) }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: NotchController.dockHeight)
        .fixedSize()
        .background { DockGlass() }
        .animation(Motion.layout, value: state.arranged)
    }

    private var divider: some View {
        Capsule().fill(.white.opacity(0.16)).frame(width: 1, height: 18).padding(.horizontal, 4).accessibilityHidden(true)
    }
}

/// Says you can just type, and opens everything when you click it.
private struct Finder: View {
    let state: NotchController.State, number: Int
    @State private var over = false
    var body: some View {
        let here = state.page == "all"
        Button { AppModel.shared.notch.activate("all") } label: {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .semibold))
                Text(state.numbers && number < 10 ? "All tools  ⌘\(number)" : "Type anything").font(.system(size: 12.5, weight: .semibold)).lineLimit(1).contentTransition(.opacity)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white.opacity(here || over ? 1 : 0.82))
            .padding(.horizontal, 13).frame(width: Dock.finder, height: min(40, Strip.place.height))
            .background(.white.opacity(here ? 0.22 : over ? 0.16 : 0.09), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(SoftPress(scale: 0.96))
        .notchHover { over = $0; AppModel.shared.notch.pointed(at: $0 ? "all" : nil) }
        .contextMenu { MenuLines(menu: ToolMenus.strip("all")) }
        .animation(Motion.hover, value: over).animation(Motion.page, value: here)
        .help("Every tool, and whatever you type  ⌘F")
        .accessibilityLabel("All tools").accessibilityHint("Type an app, a timer, a to-do or a question")
        .accessibilityAddTraits(here ? .isSelected : [])
    }
}

private struct DockGlass: View {
    @AppStorage(Pref.notchGlass) private var clearness = 0.7
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let solid = opaque || contrast == .increased
        ZStack {
            if !solid { Color.clear.glassEffect(.clear, in: shape) }
            shape.fill(.black.opacity(solid ? 1 : HoodSurface.foot(clearness)))
            if contrast == .increased { shape.strokeBorder(.white.opacity(0.78), lineWidth: 1) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct DockTile: View {
    let state: NotchController.State
    let place: NotchController.Place
    let number: Int
    let side: CGFloat
    let named: Bool
    @State private var over = false
    @State private var pressed = false

    var body: some View {
        let here = state.at == place.id
        let tool = AppModel.shared.tool(place.id)
        let size = Strip.place, shape = RoundedRectangle(cornerRadius: named ? 13 : side * 0.30, style: .continuous)
        ZStack {
            shape.fill(.white.opacity(here ? 0.22 : over ? 0.14 : 0))
            VStack(spacing: 2) {
                Image(systemName: place.symbol).font(.system(size: side * (named ? 0.42 : 0.46), weight: .medium)).contentTransition(Motion.moves ? .symbolEffect(.replace) : .opacity)
                    .frame(height: named ? side * 0.62 : nil)
                if named {
                    Text(state.numbers && number < 10 ? "⌘\(number)" : place.name).font(.system(size: 10.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8).contentTransition(.opacity)
                }
            }
            .foregroundStyle(.white.opacity(here || over ? 1 : 0.82))
        }
        .frame(width: size.width - (named ? 0 : 4), height: size.height - (named ? 0 : 4))
        .overlay(alignment: .topTrailing) {
            // Something is running or waiting there. Home and the tooltip say what.
            if place.id != "book", tool?.badge != nil {
                Circle().fill(.white).frame(width: 5, height: 5).offset(x: named ? -size.width / 2 + 16 : -3, y: named ? 6 : 3).transition(.blurFade)
            }
        }
        // Grows where it is, so the target never slides out from under the pointer.
        .scaleEffect(Motion.moves ? (pressed ? (named ? 0.93 : 0.86) : over && !named ? 1.13 : 1) : 1)
        .frame(width: size.width, height: size.height)
        .overlay(alignment: .bottom) {
            // With names showing there is only something to add when there is a badge to explain.
            if state.numbers && !named && number < 10 || over && !pressed && (!named || tool?.badge != nil && place.id != "book") {
                HStack(spacing: 5) {
                    if !named, !state.numbers || over { Text(place.name) }
                    if let badge = tool?.badge { Text(badge).monospacedDigit().foregroundStyle(.white.opacity(0.78)) }
                    if number < 10, !named { Text("⌘\(number)").foregroundStyle(.white.opacity(state.numbers ? 1 : 0.55)) }
                }
                .font(.system(size: 11, weight: .semibold))
                .fixedSize()
                .padding(.horizontal, 9).frame(height: 22)
                .background(.black.opacity(0.82), in: .capsule)
                .offset(y: size.height - 11 + 14)
                .transition(.blurFade)
                .allowsHitTesting(false)
            }
        }
        .overlay {
            TileCatcher(id: place.id, onPress: { pressed = $0 }, onClick: { _ in AppModel.shared.notch.activate(place.id) },
                        menu: { ToolMenus.strip(place.id) }, drag: { rect in
                            if place.id == "timer", let timer = tool as? TimerTool { return AppModel.shared.notch.startTimerDrag(timer, from: rect) }
                            return tool?.makeDrag(from: rect)
                        }, acceptsDrop: { _ in false }, drop: { _ in }, receivesDrops: false,
                        dragEnded: { if place.id == "timer" { AppModel.shared.notch.endTimerDrag() } })
        }
        .notchHover { over = $0; AppModel.shared.notch.pointed(at: $0 ? place.id : nil) }
        .animation(pressed ? .spring(duration: 0.1, bounce: 0) : Motion.rebound, value: pressed)
        .animation(Motion.hover, value: over)
        .animation(Motion.page, value: here)
        .accessibilityElement()
        .accessibilityLabel(place.name)
        .accessibilityAddTraits(here ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { AppModel.shared.notch.activate(place.id) }
        .zIndex(over ? 1 : 0)
    }
}

