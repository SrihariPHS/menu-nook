import NookCore
import SwiftUI

/// The Book tile: the book you're reading. Swipe two fingers across it and the shelf follows
/// them as a clipped strip, the next book already peeking in; let go past a third (or flick) and
/// it slides home, otherwise it springs back. Dots show where you are on the shelf.
struct BookTileFace: View {
    let tool: BookTool
    @AppStorage(Pref.bookTileTitle) private var showTitle = true

    var body: some View {
        GeometryReader { geo in
            let side = geo.size.width
            BookCarousel(tool: tool, feather: side * 0.1) { face(side, record: $0) }
                .frame(width: side, height: side)
                // Books slide past the tile's own edge, never over the next tile.
                .clipShape(.rect(cornerRadius: side * 0.3, style: .continuous))
                .overlay(alignment: .bottom) { dots.padding(.bottom, side * 0.085) }
        }
    }

    private func face(_ side: CGFloat, record: BookRecord?) -> some View {
        let title = record.flatMap { showTitle && tool.shelf.count > 1 ? $0.title : nil } ?? tool.name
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
                .privacySensitive()
                .padding(.horizontal, 6)
        }
        .frame(width: side, height: side)
    }

    @ViewBuilder private var dots: some View {
        let ids = tool.state.shelfIDs
        if ids.count > 1 {
            HStack(spacing: 3) {
                ForEach(ids, id: \.self) { id in
                    Capsule()
                        .fill(.primary.opacity(id == tool.state.currentID ? 0.85 : 0.3))
                        .frame(width: id == tool.state.currentID ? 10 : 4, height: 4)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
