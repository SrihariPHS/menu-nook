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
        if hood.sag > 0.01 {
            let mid = rect.midX, reach = (w - 2 * r) * 0.22, low = bottom + hood.sag
            p.addCurve(to: CGPoint(x: mid, y: low), control1: CGPoint(x: right - r - reach, y: bottom), control2: CGPoint(x: mid + reach, y: low))
            p.addCurve(to: CGPoint(x: left + r, y: bottom), control1: CGPoint(x: mid - reach, y: low), control2: CGPoint(x: left + r + reach, y: bottom))
        } else {
            p.addLine(to: CGPoint(x: left + r, y: bottom))
        }
        p.addCurve(to: CGPoint(x: left, y: bottom - r), control1: CGPoint(x: left + r * (1 - k), y: bottom), control2: CGPoint(x: left, y: bottom - r * (1 - k)))
        p.addLine(to: CGPoint(x: left, y: top + f))
        p.addCurve(to: CGPoint(x: left - f, y: top), control1: CGPoint(x: left, y: top + f * (1 - k)), control2: CGPoint(x: left - f * (1 - k), y: top))
        p.closeSubpath()
        return p
    }
}

/// Solid black at the camera, so the seam with the housing never shows, easing into clear glass.
/// No colour, shadow or drawn edge of its own: the glass already bends light at its rim, and
/// anything added there reads as a fringe.
struct HoodSurface: View {
    let hood: Hood
    let floating: Bool
    let strip: CGFloat
    /// 0 while it is only the camera, 1 open: the glass arrives with the size.
    let presence: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque

    @AppStorage(Pref.notchGlass) private var clearness = 0.7
    /// How dark the glass stays at the foot: at its clearest, still enough for white text on white.
    static func foot(_ clearness: Double) -> Double { 0.72 - 0.56 * min(1, max(0, clearness)) }

    var body: some View {
        let shape = HoodShape(hood: hood, floating: floating)
        let solid = opaque || contrast == .increased
        let clear = solid ? 0 : (1 - Self.foot(clearness)) * presence
        let start = min(0.9, strip / max(hood.height, 1))
        ZStack(alignment: .top) {
            if !solid, presence > 0.02 { Color.clear.glassEffect(.clear, in: shape) }
            LinearGradient(stops: [
                .init(color: .black, location: 0), .init(color: .black, location: start),
                // Eased by hand: a straight ramp shows a band where it begins.
                .init(color: .black.opacity(1 - clear * 0.10), location: start + (1 - start) * 0.12),
                .init(color: .black.opacity(1 - clear * 0.45), location: start + (1 - start) * 0.34),
                .init(color: .black.opacity(1 - clear * 0.85), location: start + (1 - start) * 0.62),
                .init(color: .black.opacity(1 - clear), location: 1)
            ], startPoint: .top, endPoint: .bottom)
            .frame(height: hood.height + hood.sag)
            .clipShape(shape)
            if contrast == .increased { shape.stroke(.white.opacity(0.7 * presence), lineWidth: 1.5) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension EnvironmentValues {
    /// How far the hood has opened, 0…1 (a little past 1 as it lands).
    @Entry var hoodProgress: CGFloat = 1
}

/// Drives the hood from one animated progress and one animated size, frame by frame.
struct HoodDriver<Content: View>: View, Animatable {
    var progress: CGFloat
    var size: CGSize
    let rest: CGSize
    @ViewBuilder let content: (Hood, CGFloat) -> Content

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(progress, .init(size.width, size.height)) }
        set { progress = newValue.first; size = CGSize(width: newValue.second.first, height: newValue.second.second) }
    }

    var body: some View {
        if FrameProbe.isRecording { FrameProbe.values["notch"] = progress }
        return content(Hood.at(progress, rest: rest, open: size, opening: NotchOpening.now), progress).environment(\.hoodProgress, progress)
    }
}

/// Home's parts settle in one after another, each sharpening as it drops into place.
struct Arrive: ViewModifier {
    let order: Int
    @Environment(\.hoodProgress) private var progress

    func body(content: Content) -> some View {
        let shown = Hood.contentOpacity(progress, order: order, opening: NotchOpening.now)
        content
            .opacity(shown)
            .blur(radius: Motion.moves ? 10 * (1 - shown) : 0)
            .scaleEffect(Motion.moves ? 0.94 + 0.06 * shown : 1, anchor: .top)
            .offset(y: Motion.moves ? -22 * (1 - shown) : 0)
    }
}

/// Pages trade places with a short slide and a blur, so the swap reads as one surface refocusing.
struct PageShift: ViewModifier {
    let amount: CGFloat
    let travel: CGFloat
    func body(content: Content) -> some View {
        content.opacity(1 - abs(amount)).blur(radius: Motion.moves ? 9 * abs(amount) : 0).offset(x: Motion.moves ? travel * amount : 0)
    }
}

extension AnyTransition {
    static func page(_ direction: CGFloat) -> AnyTransition {
        .asymmetric(
            insertion: .modifier(active: PageShift(amount: 1, travel: 26 * direction), identity: PageShift(amount: 0, travel: 0))
                .animation(Motion.page.delay(Motion.moves ? 0.07 : 0)),
            removal: .modifier(active: PageShift(amount: 1, travel: -18 * direction), identity: PageShift(amount: 0, travel: 0))
                .animation(.easeOut(duration: 0.15)))
    }
}

/// A lighter part of the same glass, evenly lit, so its edge looks the same on every side.
struct Well: ViewModifier {
    var radius: CGFloat = 18
    var lit = false
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(.white.opacity(lit ? 0.17 : 0.10), in: shape)
            .overlay { if contrast == .increased { shape.strokeBorder(.white.opacity(0.6), lineWidth: 1).allowsHitTesting(false) } }
            .animation(Motion.hover, value: lit)
    }
}

extension View {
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
                if label { Text(title).font(.system(size: 12, weight: .semibold)) }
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
