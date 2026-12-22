import NookCore
import SwiftUI

/// The notch's outline. Attached to a camera it flares into the screen edge like the housing
/// does; on a display without one it is a floating rounded slab.
nonisolated struct HoodShape: Shape {
    var hood: Hood
    var floating = false

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>>> {
        get { .init(.init(hood.width, hood.height), .init(hood.flare, .init(hood.radius, hood.sag))) }
        set { hood = Hood(width: newValue.first.first, height: newValue.first.second, flare: newValue.second.first, radius: newValue.second.second.first, sag: newValue.second.second.second) }
    }

    func path(in rect: CGRect) -> Path {
        let w = min(hood.width, rect.width), h = min(hood.height, rect.height)
        let left = rect.midX - w / 2, right = rect.midX + w / 2, top = rect.minY, bottom = top + h
        if floating {
            return Path(roundedRect: CGRect(x: left, y: top, width: w, height: h), cornerRadius: min(hood.radius, h / 2), style: .continuous)
        }
        let f = min(hood.flare, h * 0.45), r = min(hood.radius, h - f, w / 2)
        // Handles past a circle's 0.552 give the softer, continuous corner the hardware has.
        let k: CGFloat = 0.64
        var p = Path()
        p.move(to: CGPoint(x: left - f, y: top))
        p.addLine(to: CGPoint(x: right + f, y: top))
        p.addCurve(to: CGPoint(x: right, y: top + f), control1: CGPoint(x: right + f * (1 - k), y: top), control2: CGPoint(x: right, y: top + f * (1 - k)))
        p.addLine(to: CGPoint(x: right, y: bottom - r))
        p.addCurve(to: CGPoint(x: right - r, y: bottom), control1: CGPoint(x: right, y: bottom - r * (1 - k)), control2: CGPoint(x: right - r * (1 - k), y: bottom))
        // Always two curves, flat when there is no sag: Core Animation can only blend like with like.
        let mid = rect.midX, reach = (w - 2 * r) * 0.22, low = bottom + hood.sag
        p.addCurve(to: CGPoint(x: mid, y: low), control1: CGPoint(x: right - r - reach, y: bottom), control2: CGPoint(x: mid + reach, y: low))
        p.addCurve(to: CGPoint(x: left + r, y: bottom), control1: CGPoint(x: mid - reach, y: low), control2: CGPoint(x: left + r + reach, y: bottom))
        p.addCurve(to: CGPoint(x: left, y: bottom - r), control1: CGPoint(x: left + r * (1 - k), y: bottom), control2: CGPoint(x: left, y: bottom - r * (1 - k)))
        p.addLine(to: CGPoint(x: left, y: top + f))
        p.addCurve(to: CGPoint(x: left - f, y: top), control1: CGPoint(x: left, y: top + f * (1 - k)), control2: CGPoint(x: left - f * (1 - k), y: top))
        p.closeSubpath()
        return p
    }
}

enum HoodSurface {
    /// Keep the same dark blur when a nonactivating panel gains or loses key status.
    /// The parent already clips this view to the animated outline.
    @MainActor static func backdrop() -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .hudWindow
        view.appearance = NSAppearance(named: .darkAqua)
        view.state = .active
        return view
    }

    /// Retain a dark base under secondary labels even at maximum transparency.
    static func foot(_ clearness: Double) -> Double { 0.78 - 0.34 * min(1, max(0, clearness)) }
}

extension EnvironmentValues {
    private struct Previewing: EnvironmentKey { static let defaultValue = false }
    /// Shown to be arranged, not used.
    var previewing: Bool { get { self[Previewing.self] } set { self[Previewing.self] = newValue } }
}

/// A lighter part of the same glass, evenly lit, so its edge looks the same on every side.
struct Well: ViewModifier {
    var radius: CGFloat = 18
    var lit = false
    @AppStorage(Pref.notchTiles) private var light = 0.10
    @AppStorage(Pref.notchCorners) private var corners = 1.0
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius * corners, style: .continuous)
        content
            .background(.white.opacity(light + (lit ? 0.07 : 0)), in: shape)
            .overlay { if contrast == .increased { shape.strokeBorder(.white.opacity(0.6), lineWidth: 1).allowsHitTesting(false) } }
            .animation(Motion.hover, value: lit)
    }
}

/// Clips to a tile's corners, as round as you like them.
private struct Rounded: ViewModifier {
    let radius: CGFloat
    @AppStorage(Pref.notchCorners) private var corners = 1.0
    func body(content: Content) -> some View { content.clipShape(.rect(cornerRadius: radius * corners, style: .continuous)) }
}

extension View {
    /// A list in a well of its own: rows go under its round corners, and no bar is drawn across them.
    func scrollWell(_ radius: CGFloat = 20) -> some View { scrollBounceBehavior(.basedOnSize).scrollIndicators(.never).rounded(radius).well(radius: radius) }
    func rounded(_ radius: CGFloat) -> some View { modifier(Rounded(radius: radius)) }
    func well(radius: CGFloat = 18, lit: Bool = false) -> some View { modifier(Well(radius: radius, lit: lit)) }
}

/// Compresses on press and springs back past its size before settling.
struct SoftPress: ButtonStyle {
    var scale: CGFloat = 0.93
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(.rect)
            .scaleEffect(configuration.isPressed && Motion.moves ? scale : 1)
            .animation(configuration.isPressed ? .spring(duration: 0.12, bounce: 0) : Motion.rebound, value: configuration.isPressed)
    }
}

/// A button, for anything there are many of. The system's own costs a hundred kilobytes each, a page has dozens, and
/// this does the same for next to nothing: it presses, lets go if you slide off it, repeats where asked, and is a
/// button to VoiceOver. With Keyboard Navigation on in System Settings it is the system's, so Tab still finds it.
struct Press<Label: View>: View {
    private let action: @MainActor () -> Void, label: Label
    private var scale: CGFloat = 0.93
    @GestureState private var down = false
    @State private var size = CGSize.zero
    @State private var again: Task<Void, Never>?
    @State private var repeated = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.buttonRepeatBehavior) private var repeats

    init(action: @escaping @MainActor () -> Void, @ViewBuilder label: () -> Label) { (self.action, self.label) = (action, label()) }
    init(_ title: String, action: @escaping @MainActor () -> Void) where Label == Text { (self.action, self.label) = (action, Text(title)) }

    func buttonStyle(_ style: SoftPress) -> Press { var copy = self; copy.scale = style.scale; return copy }

    var body: some View {
        if NSApp.isFullKeyboardAccessEnabled { Button(action: action) { label }.buttonStyle(SoftPress(scale: scale)) } else { light }
    }

    private var light: some View {
        label
            .contentShape(.rect)
            .scaleEffect(down && Motion.moves ? scale : 1)
            .animation(down ? .spring(duration: 0.12, bounce: 0) : Motion.rebound, value: down)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .gesture(DragGesture(minimumDistance: 0).updating($down) { v, down, _ in down = on(v) }.onEnded { v in
                if on(v), !repeated { action() }
                repeated = false
            }, isEnabled: enabled)
            // The first click counts when another app is in front, as it does on a system button.
            .allowsWindowActivationEvents(true)
            .onChange(of: down) { if repeats == .enabled { hold() } }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if enabled { action() } }
    }

    /// Still on it, with a little room to spare, and not being dragged somewhere.
    private func on(_ v: DragGesture.Value) -> Bool {
        CGRect(origin: .zero, size: size).insetBy(dx: -8, dy: -8).contains(v.location)
    }

    private func hold() {
        again?.cancel()
        guard down else { return }
        again = Task {
            try? await Task.sleep(for: .seconds(0.4))
            while !Task.isCancelled, enabled { repeated = true; action(); try? await Task.sleep(for: .seconds(0.08)) }
        }
    }
}

/// A symbol that can change. The new one comes in as the old one goes, as two pictures: changed in place, even without an
/// animation of its own, a symbol is drawn on the GPU from inside the app, which costs forty megabytes the first time.
struct Glyph: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View {
        ZStack { Image(systemName: name).id(name).transition(Motion.moves ? .modifier(active: Gone(on: true), identity: Gone(on: false)) : .opacity) }
    }
    private struct Gone: ViewModifier {
        let on: Bool
        func body(content: Content) -> some View { content.scaleEffect(on ? 0.55 : 1).blur(radius: on ? 4 : 0).opacity(on ? 0 : 1) }
    }
}

/// The small round and pill buttons used across the notch.
struct HoodButton: View {
    let title: String
    let symbol: String
    var filled = false
    var label = false
    /// A key that presses it, which only the system's button can have.
    var key: KeyboardShortcut?
    let action: () -> Void
    @State private var over = false

    var body: some View {
        face
            .background { if let key { Button("", action: action).keyboardShortcut(key).opacity(0).accessibilityHidden(true) } }
            .notchHover { over = $0 }
            .animation(Motion.hover, value: over)
            .accessibilityLabel(title)
            .help(title)
    }

    private var face: some View {
        Press(action: action) {
            HStack(spacing: 6) {
                Glyph(symbol).font(.system(size: 12, weight: .semibold))
                if label { Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1) }
            }
            .foregroundStyle(filled ? .black : .white)
            .padding(.horizontal, label ? 12 : 0)
            .frame(width: label ? nil : 30, height: 30)
            .background {
                Capsule().fill(.white.opacity(filled ? (over ? 1 : 0.92) : (over ? 0.22 : 0.12)))
            }
            .contentShape(.capsule)
        }
        .buttonStyle(SoftPress(scale: 0.88))
    }
}
