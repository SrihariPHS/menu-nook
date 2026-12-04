import SwiftUI

/// The three looks (Settings → Appearance). Liquid Glass is the default.
extension View {
    /// A panel/card surface.
    func nookSurface(radius: CGFloat = 22) -> some View { modifier(SurfaceModifier(radius: radius, tint: nil, isTile: false)) }

    /// A tool tile surface. `tint` is the tool's colour for Hybrid and Animated.
    func nookTile(radius: CGFloat, tint: Color, selected: Bool) -> some View {
        modifier(SurfaceModifier(radius: radius, tint: tint, isTile: true, selected: selected))
    }
}

private struct SurfaceModifier: ViewModifier {
    @AppStorage(Pref.style) private var style = AppStyle.glass.rawValue
    @Environment(\.colorScheme) private var scheme
    var radius: CGFloat
    var tint: Color?
    var isTile: Bool
    var selected = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        switch AppStyle(rawValue: style) ?? .glass {
        case .glass:
            content
                .glassEffect(isTile ? .regular.interactive() : .regular, in: shape)
                .overlay { if selected { shape.strokeBorder(.primary.opacity(0.35), lineWidth: 1.5) } }
        case .hybrid:
            content
                .foregroundStyle(isTile ? AnyShapeStyle(tint ?? .accentColor) : AnyShapeStyle(.primary))
                .glassEffect(isTile ? .regular.tint((tint ?? .clear).opacity(selected ? 0.45 : 0.22)).interactive() : .regular,
                             in: shape)
        case .animated:
            let fill = isTile ? (tint ?? .accentColor).opacity(selected ? 0.34 : 0.18)
                              : Color(nsColor: .windowBackgroundColor)
            content
                .foregroundStyle(isTile ? AnyShapeStyle(tint ?? .accentColor) : AnyShapeStyle(.primary))
                .background(fill, in: shape)
                // A solid base under the tonal tint, so tiles read the same on any wallpaper.
                .background(Color(nsColor: .windowBackgroundColor), in: shape)
                .overlay { shape.strokeBorder(.primary.opacity(scheme == .dark ? 0.12 : 0.08), lineWidth: 0.5) }
                .shadow(color: .black.opacity(isTile ? 0 : 0.18), radius: 18, y: 8)
        }
    }
}
