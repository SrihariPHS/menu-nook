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

    /// Where among columns, some of them stacks, a point falls. `stacks`: it can join a stack.
    public static func slot(_ p: CGPoint, inColumns frames: [(rect: CGRect, small: Bool)], stacks: Bool) -> Int {
        frames.filter { f in
            if f.rect.maxX < p.x { return true }
            if f.rect.minX > p.x { return false }
            return stacks && f.small ? f.rect.midY < p.y : f.rect.midX < p.x
        }.count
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

/// Home's columns. Tall tiles stand alone; small ones next to each other share a column until it
/// is full.
public enum HomeGrid {
    public struct Item: Equatable, Sendable {
        public var id: String, tall: Bool, least: Double
        public init(_ id: String, tall: Bool, least: Double = 0) { (self.id, self.tall, self.least) = (id, tall, least) }
    }
    public static let gap = 10.0

    public static func columns(_ items: [Item], height: Double) -> [[Item]] {
        var out: [[Item]] = []
        for item in items {
            if !item.tall, let last = out.last, !last[0].tall,
               last.reduce(item.least) { $0 + $1.least + gap } <= height { out[out.count - 1].append(item) } else { out.append([item]) }
        }
        return out
    }

    /// Each gets what it needs, then they share what is left.
    public static func heights(_ column: [Item], height: Double) -> [Double] {
        let spare = height - gap * Double(column.count - 1) - column.reduce(0) { $0 + $1.least }
        return column.map { $0.least + max(0, spare) / Double(column.count) }
    }
}
