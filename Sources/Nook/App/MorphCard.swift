import SwiftUI

/// A panel card that grows out of its tile and shrinks back into it (tools that set
/// `panelMorphs`): the card scales from the tile's square to its own size along the folder's
/// morph spring, clipped to a rounded rect that morphs with it; the contents arrive once the card
/// has nearly grown and leave first. One `Animatable` value drives it all, so it is interruptible.
struct MorphCard: ViewModifier {
    @Environment(\.panelMorph) private var morph
    @State private var size = CGSize(width: FolderView.panelWidth, height: 300)
    /// Set when the card keeps its own width; otherwise it fills whatever hosts it.
    var fixed: CGFloat?
    @Environment(\.panelWidth) private var room
    private var width: CGFloat { fixed ?? room }

    private let moves = Motion.moves

    func body(content: Content) -> some View {
        let final = CGRect(x: (morph.width - size.width) / 2, y: 0, width: size.width, height: size.height)
        let now = morph.width > 0 ? morph.rect(for: final) : final
        let scale = max(now.width / max(size.width, 1), now.height / max(size.height, 1), 0.01)
        let clip = MorphShape(rect: now.offsetBy(dx: -final.minX, dy: -final.minY), radius: morph.radius(to: 22))
        let inside = moves ? min(max((morph.progress - 0.6) / 0.34, 0), 1) : 1
        content
            .opacity(inside)
            .frame(width: width)
            // In the notch the glass is already there.
            .background { if room <= 400 { Color.clear.nookSurface(radius: 22) } }
            .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
            .scaleEffect(moves ? scale : 1)
            .offset(x: moves ? now.midX - final.midX : 0, y: moves ? now.midY - final.midY : 0)
            .clipShape(moves ? AnyShape(clip) : AnyShape(RoundedRectangle(cornerRadius: 22, style: .continuous)))
            .opacity(min(1, morph.progress / 0.15))
    }
}

extension View {
    func morphCard(width: CGFloat? = nil) -> some View { modifier(MorphCard(fixed: width)) }
}
