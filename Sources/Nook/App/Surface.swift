import SwiftUI

extension View {
    func nookSurface(radius: CGFloat = 22) -> some View {
        modifier(SurfaceModifier(radius: radius))
    }

    func nookTile(tint: Color, selected: Bool, radius: CGFloat = 22) -> some View {
        foregroundStyle(tint.mix(with: .white, by: 0.22).gradient)
            .background { NookKey(tint: tint, lit: selected, radius: radius) }
    }
}

/// The bevel follows each key independently, leaving the desktop visible in the gaps.
struct NookKey: View {
    let tint: Color
    let lit: Bool
    let radius: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let key = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let base = Color(white: 0.087)
        key.fill(LinearGradient(
            colors: [base.mix(with: tint, by: lit ? 0.38 : 0.22),
                     base.mix(with: tint, by: lit ? 0.22 : 0.095)],
            startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                key.strokeBorder(LinearGradient(
                    colors: [.white.opacity(lit ? 0.62 : 0.23), tint.opacity(lit ? 0.72 : 0.13),
                             .white.opacity(lit ? 0.32 : 0.06)],
                    startPoint: .top, endPoint: .bottom), lineWidth: lit ? 1.25 : 0.75)
            }
            .overlay {
                if contrast == .increased { key.strokeBorder(.white.opacity(lit ? 1 : 0.55), lineWidth: lit ? 2 : 1) }
            }
            .shadow(color: .black.opacity(0.32), radius: 2, y: 2)
            .allowsHitTesting(false)
    }
}

private struct SurfaceModifier: ViewModifier {
    @AppStorage(Pref.style) private var style = AppStyle.glass.rawValue
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var solid
    var radius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let look = AppStyle(rawValue: style) ?? .glass
        let dark = scheme == .dark
        let strong = solid || contrast == .increased
        let edge = contrast == .increased ? 0.62 : dark ? 0.24 : 0.53
        Group {
            if strong {
                content.background(Color(nsColor: .windowBackgroundColor), in: shape)
            } else {
                let base = dark ? Color(white: 0.022) : Color(white: 0.985)
                let density = look == .glass ? 0.55 : 0.73
                content
                    .background {
                        // Rasterize just the static tint. Leave the glass, symbols and text live
                        // so a spring never repaints the full radial gradient on the CPU.
                        LinearGradient(colors: [base.opacity(density + 0.13), base.opacity(density)],
                                       startPoint: .top, endPoint: .bottom)
                        .drawingGroup()
                    }
                    .glassEffect(.regular, in: shape)
            }
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(edge), .primary.opacity(strong ? 0.48 : 0.055),
                                                       .white.opacity(edge * 0.54)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: strong ? 1.4 : 0.75)
                .allowsHitTesting(false)
        }
    }
}
