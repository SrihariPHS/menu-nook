import CoreGraphics
import Foundation

/// Where each shelf book sits in a sliding strip. Slots are virtual: they keep counting past the
/// shelf's ends, so a run of quick switches keeps travelling the same way instead of snapping back
/// round the loop. The strip moves by `slot`; the book shown there is `shown`.
public struct ShelfStrip: Equatable, Sendable {
    /// The virtual slot the shown book sits in.
    public private(set) var slot = 0
    /// The book the strip is centred on.
    public private(set) var shown: UUID?

    public init() {}

    /// Centre on `id`. Travelling `direction` (+1 on, -1 back) along the wrapping shelf; 0 takes
    /// the shorter way (forwards on a tie). A book that isn't on the shelf, or the first one shown,
    /// replaces the old one in place. Returns how many slots the strip moved.
    @discardableResult
    public mutating func land(on id: UUID?, in ids: [UUID], direction: Int = 0) -> Int {
        guard id != shown else { return 0 }
        guard let id, let shown, let from = ids.firstIndex(of: shown), let to = ids.firstIndex(of: id) else {
            self.shown = id
            return 0
        }
        let n = ids.count
        let forward = Self.wrap(to - from, n)
        let move = switch direction {
        case 1...: forward
        case ...(-1): forward - n
        default: forward * 2 <= n ? forward : forward - n
        }
        slot += move
        self.shown = id
        return move
    }

    /// The book in `slot`, or nil when the shown book has left the shelf.
    public func id(at slot: Int, in ids: [UUID]) -> UUID? {
        guard let shown, let i = ids.firstIndex(of: shown) else { return nil }
        return ids[Self.wrap(i + slot - self.slot, ids.count)]
    }

    public func landing(on id: UUID?, in ids: [UUID], direction: Int) -> Self {
        var next = self
        next.land(on: id, in: ids, direction: direction)
        return next
    }

    /// The faces touching the viewport are within one slot of its centre.
    public func window(at position: CGFloat) -> ClosedRange<Int> {
        let centre = Int(position.rounded())
        return (centre - 1)...(centre + 1)
    }

    public func position(drag: CGFloat, width: CGFloat) -> CGFloat {
        guard width > 0 else { return CGFloat(slot) }
        return CGFloat(slot) - Self.follow(drag, width: width) / width
    }

    /// Follow the input point for half a tile, then add resistance towards the next book.
    public static func follow(_ drag: CGFloat, width: CGFloat) -> CGFloat {
        guard width > 0 else { return 0 }
        let start = width / 2
        let excess = abs(drag) - start
        guard excess > 0 else { return drag }
        let limit = width * 0.38
        let resisted = start + limit * tanh(excess / limit)
        return drag < 0 ? -resisted : resisted
    }

    private static func wrap(_ i: Int, _ n: Int) -> Int { (i % n + n) % n }
}
