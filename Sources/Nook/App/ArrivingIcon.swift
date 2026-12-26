import SwiftUI

/// An app's icon while it is on its way: a light runs round its edge, and when it is here the light closes, swells once and
/// is gone. With Reduced Motion the edge is lit while it comes, and fades. Nothing runs when it isn't coming.
struct ArrivingIcon: View {
    let image: NSImage?, symbol: String, size: CGFloat
    let coming: Bool, here: Bool
    @State private var turn = 0.0
    @State private var landed = false

    var body: some View {
        Group {
            if let image { ArtIcon(image: image, size: size) } else { Glyph(symbol).font(.system(size: size * 0.62, weight: .medium)).frame(width: size, height: size) }
        }
        .overlay {
            if coming { light.transition(.opacity) }
            edge.stroke(Color.primary, lineWidth: line).scaleEffect(landed && Motion.moves ? 1.22 : 1).opacity(landed ? 0 : 1)
                .opacity(closing ? 0.9 : 0).allowsHitTesting(false)
        }
        .animation(Motion.page, value: coming)
        .onChange(of: here) { _, now in if now { land() } else { landed = false; closing = false } }
        .accessibilityElement(children: .ignore).accessibilityHidden(true)
    }
    @State private var closing = false

    private var line: CGFloat { max(1.5, size / 22) }
    /// Just outside the icon's own shape, which stops short of its picture's edge.
    private var edge: some Shape { RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).inset(by: size * 0.035) }
    @ViewBuilder private var light: some View {
        #if PORT
        edge.stroke(Color.primary.opacity(0.7), lineWidth: line)
        #else
        if Motion.moves {
            edge.stroke(Color.primary.opacity(0.14), lineWidth: line)
            edge.stroke(Color.primary, lineWidth: line).mask {
                AngularGradient(stops: [.init(color: .clear, location: 0), .init(color: .clear, location: 0.45), .init(color: .white, location: 0.96), .init(color: .clear, location: 1)], center: .center)
                    .frame(width: size * 1.6, height: size * 1.6).rotationEffect(.degrees(turn))
            }
            .onAppear { turn = 0; withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) { turn = 360 } }
        } else { edge.stroke(Color.primary.opacity(0.7), lineWidth: line) }
        #endif
    }
    private func land() {
        closing = true
        landed = false
        withAnimation(Motion.moves ? Motion.spring(0.55, bounce: 0) : .easeOut(duration: 0.3)) { landed = true }
    }
}
