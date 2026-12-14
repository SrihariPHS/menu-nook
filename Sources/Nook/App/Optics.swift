import SwiftUI

/// One optical stack for the dock, the transport keys and the open folder.
/// The highlight moves independently of the label and its hit target.
struct GlassLens: View {
    var tint: Color
    var lit: Bool = false
    var radius: CGFloat = 50
    var reflection: CGFloat = 0
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let shine = UnitPoint(x: 0.27 + reflection * 0.23, y: -0.09)
        ZStack {
            if opaque {
                shape.fill(Color(white: 0.135).mix(with: tint, by: lit ? 0.28 : 0.08))
            } else {
                shape.fill(.clear)
                    .glassEffect(.clear.tint(tint.opacity(lit ? 0.19 : 0.055)), in: shape)
                shape.fill(LinearGradient(stops: [
                    .init(color: .white.opacity(lit ? 0.31 : 0.17), location: 0),
                    .init(color: .white.opacity(0.035), location: 0.45),
                    .init(color: .black.opacity(0.14), location: 0.8),
                    .init(color: tint.opacity(lit ? 0.23 : 0.065), location: 1)
                ], startPoint: .top, endPoint: .bottom))
                shape.fill(RadialGradient(colors: [.white.opacity(lit ? 0.38 : 0.16), .clear],
                                          center: shine, startRadius: 0, endRadius: lit ? 32 : 17))
                shape.strokeBorder(.black.opacity(0.34), lineWidth: 2.5)
                    .blur(radius: 2).offset(y: -1.8).clipShape(shape)
                shape.strokeBorder(.white.opacity(lit ? 0.33 : 0.15), lineWidth: 1.5)
                    .blur(radius: 1.3).offset(y: 1.5).clipShape(shape)
            }
            shape.strokeBorder(LinearGradient(stops: [
                .init(color: .white.opacity(lit ? 0.94 : 0.62), location: 0),
                .init(color: .white.opacity(0.17), location: 0.26),
                .init(color: .white.opacity(0.045), location: 0.54),
                .init(color: tint.opacity(lit ? 0.66 : 0.26), location: 0.87),
                .init(color: .white.opacity(0.68), location: 1)
            ], startPoint: shine, endPoint: .bottomTrailing), lineWidth: lit ? 1 : 0.75)
            if contrast == .increased { shape.strokeBorder(.white.opacity(0.8), lineWidth: 1.4) }
        }
        .shadow(color: .black.opacity(0.46), radius: lit ? 6 : 3, y: lit ? 5 : 3)
        .shadow(color: tint.opacity(lit ? 0.24 : 0.045), radius: 8, y: 1)
        .allowsHitTesting(false)
    }
}

/// A single volume of light stretches into a narrow waist between slots.
/// Keep the geometry local to the rail so backing scale never changes its anchor.
struct DockLight: View {
    let index: Int?
    let count: Int
    let tint: Color
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        Group {
            if Motion.moves && !opaque, let index {
                Droplet(slot: CGFloat(index), count: max(1, count))
                    .fill(LinearGradient(colors: [tint, tint.opacity(0.46)], startPoint: .top, endPoint: .bottom))
                    .blur(radius: 4).opacity(0.76)
                    .animation(Motion.spring(0.34, bounce: 0.12), value: index)
                    .transition(.opacity)
            }
        }.allowsHitTesting(false)
    }

    nonisolated private struct Droplet: Shape {
        var slot: CGFloat
        let count: Int
        var animatableData: CGFloat {
            get { slot }
            set { slot = newValue }
        }

        func path(in rect: CGRect) -> Path {
            let pitch = rect.width / CGFloat(count)
            let x = rect.minX + pitch * (slot + 0.5)
            let y = rect.midY - rect.height * 0.06
            let stretch = pow(sin(slot * .pi), 2)
            let radius = min(rect.height * 0.34, pitch * 0.36)
            let reach = radius + stretch * pitch * 0.26
            var path = Path()
            for i in 0..<64 {
                let a = CGFloat(i) * .pi / 32
                let waist = 1 - stretch * (0.65 - 0.82 * pow(cos(a), 2))
                let p = CGPoint(x: x + reach * cos(a), y: y + radius * waist * sin(a))
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            path.closeSubpath()
            return path
        }
    }
}

/// A recessed track stays still when its controls lift.
struct GlassWell: View {
    var radius: CGFloat = 22
    @Environment(\.accessibilityReduceTransparency) private var opaque
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape.fill(.black.opacity(opaque ? 0.94 : 0.36))
            .overlay {
                shape.strokeBorder(.black.opacity(0.75), lineWidth: 4)
                    .blur(radius: 3).offset(y: 2).clipShape(shape)
            }
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.07), .white.opacity(0.04), .white.opacity(0.26)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 0.9)
            }
            .allowsHitTesting(false)
    }
}
