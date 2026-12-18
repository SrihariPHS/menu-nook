import AppKit
import NookCore

/// A swipe belongs to the control under the first touch, even if its content moves.
final class NotchSwipe {
    private var gesture: SectionSwipe?
    private var target: (any NookTool)?
    private var momentum = false

    var hasTileTarget: Bool { target != nil }

    func cancel() {
        if gesture?.horizontal == true { target?.tileSwipeEnded(drag: 0, flick: 0) }
        gesture = nil
        target = nil
        momentum = false
    }

    func handle(_ event: NSEvent, tile: @autoclosure () -> (any NookTool)?,
                changePage: ((Int) -> Void)? = nil) -> Bool {
        guard event.hasPreciseScrollingDeltas else { return false }
        if !event.momentumPhase.isEmpty { return momentum }
        if event.phase == .began {
            cancel()
            target = tile()
            if target != nil || changePage != nil { gesture = SectionSwipe() }
        }
        guard var movement = gesture else { return false }
        switch event.phase {
        case .began, .changed:
            let dx = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
            movement.move(x: dx, y: event.scrollingDeltaY)
            gesture = movement
            if movement.horizontal { target?.tileSwipe(drag: movement.distance) }
        case .ended, .cancelled:
            let tool = target
            gesture = nil
            target = nil
            momentum = movement.horizontal
            if movement.horizontal {
                let step = event.phase == .cancelled ? 0 : movement.step
                if let tool { tool.tileSwipeEnded(drag: step == 0 ? 0 : movement.distance, flick: CGFloat(-step * 6)) }
                else if step != 0 { changePage?(step) }
            }
        default: return false
        }
        return movement.horizontal
    }
}

final class ShelfDrag: DragHandler {
    private let book: BookTool
    private let start: NSPoint
    private var distance: CGFloat = 0
    private var horizontal: Bool?

    init(_ book: BookTool, start: NSPoint) {
        self.book = book
        self.start = start
    }

    func update(to point: NSPoint) {
        let dx = point.x - start.x
        if horizontal == nil { horizontal = abs(dx) > abs(point.y - start.y) }
        guard horizontal == true else { return }
        distance = dx
        book.tileSwipe(drag: dx)
    }

    func end() {
        if horizontal == true { book.tileSwipeEnded(drag: distance, flick: 0) }
    }

    func cancel() {
        if horizontal == true { book.tileSwipeEnded(drag: 0, flick: 0) }
    }
}
