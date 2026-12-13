import SwiftUI

extension View {
    func nookSurface(radius: CGFloat = 22) -> some View {
        modifier(SurfaceModifier(radius: radius))
    }

    func nookTile(tint: Color, selected: Bool) -> some View {
        foregroundStyle(tint.mix(with: .white, by: 0.23).gradient)
            .overlay(alignment: .bottom) {
                if selected {
                    Capsule().fill(tint.mix(with: .white, by: 0.27))
                        .frame(width: 15, height: 3).padding(.bottom, 3)
                        .transition(.opacity)
                }
            }
    }

    /// One lens behind the group keeps colour in the symbols, independent of the desktop.
    func nookTray(side: CGFloat, hasSharedSurface: Bool = false) -> some View {
        background {
            if !hasSharedSurface {
                Color.clear.modifier(SurfaceModifier(radius: side * 0.3 + 9, tray: true))
                    .padding(-8)
                    .allowsHitTesting(false)
            }
        }
        .environment(\.colorScheme, .dark)
    }
}

private struct SurfaceModifier: ViewModifier {
    @AppStorage(Pref.style) private var style = AppStyle.glass.rawValue
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var solid
    var radius: CGFloat
    var tray = false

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
                        ZStack {
                            LinearGradient(colors: [base.opacity(density + 0.13), base.opacity(density)],
                                           startPoint: .top, endPoint: .bottom)
                            if tray {
                                RadialGradient(colors: [.indigo.opacity(look == .animated ? 0.17 : 0.09), .clear],
                                               center: .bottomLeading, startRadius: 0, endRadius: 245)
                            }
                        }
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
