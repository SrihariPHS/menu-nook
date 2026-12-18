import NookCore
import SwiftUI

/// A clipped, wrapping shelf. Each face stays at its virtual slot as the strip moves underneath.
struct BookCarousel<Face: View>: View {
    let tool: BookTool
    var feather: CGFloat = 8
    @ViewBuilder let face: (BookRecord?) -> Face

    @State private var anchor = ShelfStrip()

    var body: some View {
        let current = tool.state.currentID
        let ids = tool.state.shelfIDs
        let strip = anchor.landing(on: current, in: ids, direction: tool.direction)
        GeometryReader { geo in
            let size = geo.size
            Group {
                if Motion.moves, ids.count > 1, let current, ids.contains(current) {
                    ShelfFaces(strip: strip, size: size, position: strip.position(drag: tool.drag, width: size.width)) { slot in
                        let id = strip.id(at: slot, in: ids)
                        face(tool.state.records.first { $0.id == id })
                    }
                    .transaction {
                        if tool.dragging { $0.animation = nil }
                    }
                } else {
                    face(tool.state.current)
                        .frame(width: size.width, height: size.height)
                        .id(current)
                        .transition(.opacity)
                        .opacity(Motion.moves ? 1 : 1 - min(abs(tool.drag) / 180, 0.22))
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .mask {
                if feather > 0 && ids.count > 1 && size.width > 0 {
                    let inset = min(feather / size.width, 0.2)
                    LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: inset),
                                           .init(color: .black, location: 1 - inset), .init(color: .clear, location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                } else {
                    Rectangle()
                }
            }
        }
        .onChange(of: strip, initial: true) { _, newValue in anchor = newValue }
    }
}

/// Sample the interpolated position so the window covers the visible faces even during a quick
/// run of steps. A face uses the same identity while it enters, sits at centre, and leaves.
private struct ShelfFaces<Face: View>: View, Animatable {
    let strip: ShelfStrip
    let size: CGSize
    var position: CGFloat
    @ViewBuilder let face: (Int) -> Face

    var animatableData: CGFloat {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        ZStack {
            ForEach(Array(strip.window(at: position)), id: \.self) { slot in
                face(slot)
                    .frame(width: size.width, height: size.height)
                    .offset(x: (CGFloat(slot) - position) * size.width)
                    .accessibilityHidden(slot != strip.slot)
            }
        }
        .frame(width: size.width, height: size.height)
        .transaction { $0.animation = nil }
    }
}
