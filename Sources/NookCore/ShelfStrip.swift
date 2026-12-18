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

    /// Where the strip is, `drag` books across: 1:1 with the fingers from the first point to the last.
    public func position(drag: CGFloat) -> CGFloat { CGFloat(slot) - drag }

    /// Which way to move on while still swiping, once the next book is clearly the one in view. The
    /// strip stays where it is: the book under it changes and the drag is counted from the new one.
    public static func passing(_ drag: CGFloat) -> Int { drag <= -0.6 ? 1 : drag >= 0.6 ? -1 : 0 }

    private static func wrap(_ i: Int, _ n: Int) -> Int { (i % n + n) % n }
}
