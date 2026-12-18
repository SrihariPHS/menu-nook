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
    /// How dark the glass stays at the foot: at its clearest, still enough for white text on white.
    static func foot(_ clearness: Double) -> Double { 0.72 - 0.56 * min(1, max(0, clearness)) }
}

/// Home's parts settle in one after another as the glass runs down past them. No blur: that is
/// drawn by the CPU at every step.
struct Arrive: ViewModifier {
    let order: Int
    @Environment(\.arrived) private var arrived

    func body(content: Content) -> some View {
        let here = arrived || !Motion.moves
        content
            .opacity(here ? 1 : 0)
            .offset(y: here ? 0 : -22)
            .animation(arrived ? Motion.spring(0.5, bounce: 0.12).delay(0.16 + 0.055 * Double(order)) : nil, value: arrived)
    }
}

extension EnvironmentValues {
    /// The notch has opened far enough for its parts to come in.
    @Entry var arrived = true
    /// Shown to be arranged, not used.
    @Entry var previewing = false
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
    func rounded(_ radius: CGFloat) -> some View { modifier(Rounded(radius: radius)) }
    func well(radius: CGFloat = 18, lit: Bool = false) -> some View { modifier(Well(radius: radius, lit: lit)) }
    func arrive(_ order: Int) -> some View { modifier(Arrive(order: order)) }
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

/// The small round and pill buttons used across the notch.
struct HoodButton: View {
    let title: String
    let symbol: String
    var filled = false
    var label = false
    let action: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                    .contentTransition(Motion.moves ? .symbolEffect(.replace) : .opacity)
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
        .notchHover { over = $0 }
        .animation(Motion.hover, value: over)
        .accessibilityLabel(title)
        .help(title)
    }
}
