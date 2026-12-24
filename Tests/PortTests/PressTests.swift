import CoreGraphics
@testable import PortUI
import Testing

/// The closed island, as `IslandContent` builds it: a button all over it, and a pull that comes before the button.
private struct Island: View {
    let clicked: () -> Void, pulled: (CGSize) -> Void, let_go: () -> Void
    var body: some View {
        GeometryReader { space in
            HStack(spacing: 0) {
                Button { clicked() } label: {
                    HStack(spacing: 7) {}
                        .padding(.leading, 4)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
            }
            .frame(width: 120, height: space.size.height)
            .highPriorityGesture(DragGesture(minimumDistance: 6, coordinateSpace: .global).onChanged { pulled($0.translation) }.onEnded { _ in let_go() })
            .position(x: space.size.width / 2, y: space.size.height / 2)
        }
        .buttonStyle(.plain)
    }
}

@MainActor @Suite struct PressTests {
    var log = Log()
    final class Log { var clicks = 0, pulls: [CGSize] = [], ends = 0 }

    private func view() -> NSHostingView<Island> {
        let log = log
        let v = NSHostingView(rootView: Island(clicked: { log.clicks += 1 }, pulled: { log.pulls.append($0) }, let_go: { log.ends += 1 }))
        v.frame = NSRect(x: 0, y: 0, width: 200, height: 14)
        v.layoutSubtreeIfNeeded()
        return v
    }
    private func press(_ v: NSHostingView<Island>, _ way: [CGPoint]) {
        #expect(v._pointer.down(way[0], clicks: 1, mods: [], event: NSEvent(.leftMouseDown)))
        for p in way.dropFirst() { v._pointer.moved(p, event: NSEvent(.leftMouseDragged)) }
        v._pointer.up(way.last!, event: NSEvent(.leftMouseUp))
    }

    @Test func aClickReachesTheButton() {
        press(view(), [CGPoint(x: 100, y: 3)])
        #expect(log.clicks == 1 && log.pulls.isEmpty)
    }
    @Test func aPullComesBeforeTheButton() {
        press(view(), [CGPoint(x: 100, y: 3), CGPoint(x: 100, y: 8), CGPoint(x: 100, y: 40), CGPoint(x: 100, y: 90)])
        #expect(log.clicks == 0 && log.pulls.last?.height == 87 && log.ends == 1)
    }
    @Test func aPullThatComesBackIsNotAClick() {
        press(view(), [CGPoint(x: 100, y: 3), CGPoint(x: 100, y: 40), CGPoint(x: 100, y: 3)])
        #expect(log.clicks == 0 && log.ends == 1)
    }
}
