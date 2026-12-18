import CoreGraphics
import Foundation

/// Putting things in an order by hand: the notch's strip, Home's tiles and Quick View's sites.
/// Orders are kept as comma-separated ids.
public enum Arrange {
    public static func list(_ saved: String) -> [String] { saved.split(separator: ",").map(String.init) }

    /// The saved order, without anything that no longer exists. Whatever is new goes after the
    /// neighbour it has by default, so an update never shuffles what you arranged.
    public static func order(_ saved: String, all: [String]) -> [String] {
        var seen = Set<String>()
        var out = list(saved).filter { all.contains($0) && seen.insert($0).inserted }
        for (i, id) in all.enumerated() where !seen.contains(id) {
            let after = all[..<i].last { out.contains($0) }.flatMap { out.firstIndex(of: $0) }
            out.insert(id, at: after.map { $0 + 1 } ?? 0)
        }
        return out
    }

    /// `slot` counts the others, without `id`.
    public static func put(_ id: String, at slot: Int, in order: [String]) -> [String] {
        var out = order.filter { $0 != id }
        out.insert(id, at: min(max(0, slot), out.count))
        return out
    }

    /// Where in rows of things a point falls.
    public static func slot(_ p: CGPoint, in frames: [CGRect]) -> Int {
        frames.filter { $0.maxY < p.y || ($0.minY <= p.y && $0.midX < p.x) }.count
    }

    /// Sizes by name, "sky:200,timer:310".
    public static func sizes(_ saved: String) -> [String: Double] {
        Dictionary(list(saved).compactMap { part in
            let bits = part.split(separator: ":")
            guard bits.count == 2, let v = Double(bits[1]), v.isFinite else { return nil }
            return (String(bits[0]), v)
        }, uniquingKeysWith: { $1 })
    }
    public static func text(_ sizes: [String: Double]) -> String {
        sizes.sorted { $0.key < $1.key }.map { "\($0.key):\(Int($0.value.rounded()))" }.joined(separator: ",")
    }
}
