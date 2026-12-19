import SwiftUI

extension View {
    func nookSurface(radius: CGFloat = 22) -> some View {
        modifier(SurfaceModifier(radius: radius))
    }
}

private struct SurfaceModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var solid
    var radius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let dark = scheme == .dark
        let strong = solid || contrast == .increased
        let edge = contrast == .increased ? 0.62 : dark ? 0.24 : 0.53
        Group {
            if strong {
                content.background(Color(nsColor: .windowBackgroundColor), in: shape)
            } else {
                let base = dark ? Color(white: 0.022) : Color(white: 0.985)
                let density = 0.55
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
