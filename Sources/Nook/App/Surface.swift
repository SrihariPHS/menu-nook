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

/// A light well behind the glyph leaves the landscape continuous between shortcuts.
struct NookKey: View {
    let tint: Color
    let lit: Bool
    let radius: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            let key = RoundedRectangle(cornerRadius: radius, style: .continuous)
            if lit || contrast == .increased {
                key.fill(tint.opacity(lit ? 0.23 : 0.11))
                    .overlay(key.strokeBorder(tint.opacity(0.76), lineWidth: 1.25))
            }
            GlassLens(tint: tint, lit: lit)
                .frame(width: radius * 1.82, height: radius * 1.82)
                .offset(y: -radius * 0.4)
        }.allowsHitTesting(false)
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
