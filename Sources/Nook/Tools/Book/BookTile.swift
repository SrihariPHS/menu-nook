import NookCore
import SwiftUI

/// The Book tile: the book you're reading. Swipe two fingers across it and the book follows,
/// tipping like a page; let go past a third (or flick) and the next one on the shelf slides in
/// from that side with a springy blur-and-scale, while dots show where you are on the shelf.
struct BookTileFace: View {
    let tool: BookTool
    @AppStorage(Pref.bookTileTitle) private var showTitle = true

    var body: some View {
        GeometryReader { geo in
            let side = geo.size.width
            let pull = Motion.moves ? tanh(tool.drag / 110) : 0
            ZStack {
                face(side)
                    .id(tool.state.currentID)
                    .transition(push(side))
            }
            .frame(width: side, height: side)
            // A carousel inside the tile: books slide past its edge, never over the next tile.
            .clipShape(.rect(cornerRadius: side * 0.3, style: .continuous))
            // Follows the fingers with resistance, and tips like a page being turned.
            .offset(x: pull * side * 0.16)
            .rotation3DEffect(.degrees(pull * 18), axis: (x: 0, y: 1, z: 0), perspective: 0.55)
            .animation(tool.dragging ? .interactiveSpring(response: 0.18, dampingFraction: 0.86) : Motion.pop, value: tool.drag)
            .overlay(alignment: .bottom) { dots.padding(.bottom, side * 0.085) }
        }
    }

    private func face(_ side: CGFloat) -> some View {
        let title = tool.state.current.flatMap { showTitle && tool.shelf.count > 1 ? $0.title : nil } ?? tool.name
        return VStack(spacing: 5) {
            Image(systemName: tool.symbol)
                .font(.system(size: side * 0.32, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .frame(height: side * 0.4)
                .contentTransition(Motion.moves ? .symbolEffect(.replace) : .opacity)
            Text(title)
                .font(.system(size: side < 70 ? 10 : 11.5, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 6)
        }
        .frame(width: side, height: side)
    }

    /// In from the side the fingers pushed toward, out the other: one book replacing another.
    private func push(_ side: CGFloat) -> AnyTransition {
        guard Motion.moves else { return .opacity }
        let d = CGFloat(tool.direction)
        return .asymmetric(
            insertion: .modifier(active: Swap(x: d * side * 0.42, scale: 0.78, blur: 5, opacity: 0), identity: .rest),
            removal: .modifier(active: Swap(x: -d * side * 0.42, scale: 0.78, blur: 5, opacity: 0), identity: .rest))
    }

    @ViewBuilder private var dots: some View {
        let ids = tool.state.shelfIDs
        if tool.dotsShown, ids.count > 1 {
            HStack(spacing: 3) {
                ForEach(ids, id: \.self) { id in
                    Capsule()
                        .fill(.primary.opacity(id == tool.state.currentID ? 0.85 : 0.3))
                        .frame(width: id == tool.state.currentID ? 10 : 4, height: 4)
                }
            }
            .animation(Motion.tick, value: tool.state.currentID)
            .transition(Motion.moves ? .opacity.combined(with: .scale(scale: 0.6)) : .opacity)
        }
    }
}

private struct Swap: ViewModifier {
    var x: CGFloat
    var scale: CGFloat
    var blur: CGFloat
    var opacity: Double
    static let rest = Swap(x: 0, scale: 1, blur: 0, opacity: 1)

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale)
            .blur(radius: blur)
            .offset(x: x)
            .opacity(opacity)
    }
}
