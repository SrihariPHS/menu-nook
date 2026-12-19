import NookCore
import SwiftUI

/// The tools, engraved in one clear tray, with a place to type anything at the end.
struct Dock: View {
    let state: NotchController.State
    /// How wide the last place in the strip is: where you type, or look for anything.
    static let finder: CGFloat = 148
    static let gap: CGFloat = 3
    @State private var slide = DockSlide()

    var body: some View {
        HStack(spacing: Self.gap) {
            let _ = (state.arranged, slide.id), places = NotchController.places
            ForEach(Array(places.enumerated()), id: \.element.id) { i, place in
                if place.id == "all" { divider; Finder(state: state, number: i + 1) }
                else { DockTile(state: state, slide: slide, place: place, number: i + 1, side: Strip.side, named: Strip.named).transition(.blurFade) }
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

/// A tool being moved along the strip. It stays under the pointer and the others make room; the order changes once it has
/// landed, so nothing is laid out again on the way.
@Observable
final class DockSlide: DragHandler {
    private(set) var id: String?
    private var was = 0
    private var to = 0
    @ObservationIgnored private var last = 0
    private var x: CGFloat = 0
    @ObservationIgnored private var start: CGFloat?
    @ObservationIgnored private var step: CGFloat = 1
    @ObservationIgnored private var scale: CGFloat = 1
    /// Which time it was taken hold of, so one that is still landing can't put down the next.
    @ObservationIgnored private var turn = 0

    /// Takes hold of one, if it is a tool in the strip and has somewhere to go.
    func hold(_ tool: String, scale: CGFloat) -> (any DragHandler)? {
        land()
        let row = Strip.shown
        guard row.count > 1, let at = row.firstIndex(of: tool) else { return nil }
        (was, to, last, x, start) = (at, at, row.count - 1, 0, nil)
        turn += 1
        (step, self.scale) = (Strip.place.width + Dock.gap, scale)
        Haptic.tick(major: true)
        withAnimation(Motion.hover) { id = tool }
        AppModel.shared.notch.sliding = true
        return self
    }
    /// How far a tool is from its own place.
    func shift(_ tool: String) -> CGFloat {
        guard let id else { return 0 }
        if tool == id { return x }
        guard was != to, let at = Strip.shown.firstIndex(of: tool) else { return 0 }
        return was < to ? (at > was && at <= to ? -step : 0) : (at >= to && at < was ? step : 0)
    }

    func update(to point: NSPoint) {
        guard id != nil else { return }
        if start == nil { start = point.x }
        let far = (point.x - start!) / scale, low = -CGFloat(was) * step, high = CGFloat(last - was) * step
        // It gives a little past either end.
        x = far < low ? low - 14 * tanh((low - far) / 40) : far > high ? high + 14 * tanh((far - high) / 40) : far
        let slot = min(last, max(0, was + Int((x / step).rounded())))
        if slot != to { to = slot; Haptic.tick(major: false) }
    }
    func end() {
        AppModel.shared.notch.sliding = false
        guard id != nil else { return }
        let mine = turn
        withAnimation(Motion.spring(0.3, bounce: 0.2), completionCriteria: .logicallyComplete) { x = CGFloat(to - was) * step } completion: { [self] in if mine == turn { land() } }
    }
    func cancel() { to = was; end() }

    private func land() {
        guard let moved = id else { return }
        let slot = to, changed = was != to
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            (id, x, was, to, start) = (nil, 0, 0, 0, nil)
            if changed { Strip.put(moved, at: slot) }
        }
    }
}

/// Says you can just type, and opens everything when you click it.
private struct Finder: View {
    let state: NotchController.State, number: Int
    @State private var over = false
    var body: some View {
        let here = state.page == "all"
        Press { AppModel.shared.notch.activate("all") } label: {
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
        .animation(Motion.fade, value: over).animation(Motion.fade, value: here)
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
    let slide: DockSlide
    let place: NotchController.Place
    let number: Int
    let side: CGFloat
    let named: Bool
    @State private var over = false
    @State private var pressed = false

    var body: some View {
        let here = state.at == place.id, held = slide.id == place.id, shift = slide.shift(place.id)
        let tool = AppModel.shared.tool(place.id)
        let size = Strip.place, shape = RoundedRectangle(cornerRadius: named ? 13 : side * 0.30, style: .continuous)
        ZStack {
            // In your hand it passes over the others, so their names mustn't show through.
            shape.fill(.black.opacity(held ? 0.86 : 0))
            shape.fill(.white.opacity(here ? 0.22 : over || held ? 0.14 : 0))
            VStack(spacing: 2) {
                Glyph(place.symbol).font(.system(size: side * (named ? 0.42 : 0.46), weight: .medium))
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
            if state.numbers && !named && number < 10 || over && !pressed && slide.id == nil && (!named || tool?.badge != nil && place.id != "book") {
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
                        dragEnded: { if place.id == "timer" { AppModel.shared.notch.endTimerDrag() } },
                        slide: { slide.hold(place.id, scale: state.scale) })
        }
        .scaleEffect(held && Motion.moves ? 1.08 : 1)
        .offset(x: shift)
        // What you hold follows your hand; the rest glide out of its way.
        .animation(held ? nil : Motion.layout, value: shift)
        .notchHover { over = $0; AppModel.shared.notch.pointed(at: $0 ? place.id : nil) }
        .animation(pressed ? .spring(duration: 0.1, bounce: 0) : Motion.rebound, value: pressed)
        .animation(named ? Motion.fade : Motion.hover, value: over)
        .animation(Motion.fade, value: here)
        .accessibilityElement()
        .accessibilityLabel(place.name)
        .accessibilityAddTraits(here ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { AppModel.shared.notch.activate(place.id) }
        .accessibilityAction(named: "Move left") { nudge(-1) }
        .accessibilityAction(named: "Move right") { nudge(1) }
        .zIndex(held ? 2 : over ? 1 : 0)
    }

    private func nudge(_ by: Int) {
        guard let at = Strip.shown.firstIndex(of: place.id), Strip.shown.indices.contains(at + by) else { return }
        withAnimation(Motion.layout) { Strip.put(place.id, at: at + by) }
    }
}

