import CoreGraphics
import Foundation

/// Home's tiles on a grid of small squares. A tile has a size and the row it starts on; it slides as
/// far left as whatever comes before it allows, so any mix of sizes packs without holes to mend.
public enum HomeGrid {
    public struct Tile: Equatable, Sendable {
        public var id: String, row: Int, wide: Int, tall: Int
        public init(_ id: String, row: Int = 0, wide: Int, tall: Int) { (self.id, self.row, self.wide, self.tall) = (id, row, wide, tall) }
    }
    public struct Place: Equatable, Sendable { public var tile: Tile, column: Int }

    public static let step = 32.0, gap = 10.0
    public static let least = 2, widest = 14, rows = 2...9

    public static func length(_ steps: Int) -> Double { Double(steps) * step - gap }
    public static func steps(_ length: Double) -> Int { Int(((length + gap) / step).rounded()) }

    private static func fitted(_ t: Tile, rows: Int) -> Tile {
        let tall = min(rows, max(least, t.tall))
        return Tile(t.id, row: min(rows - tall, max(0, t.row)), wide: min(widest, max(least, t.wide)), tall: tall)
    }

    public static func place(_ tiles: [Tile], rows: Int) -> [Place] {
        var edge = Array(repeating: 0, count: max(least, rows))
        return tiles.map { tile in
            let t = fitted(tile, rows: edge.count), across = t.row..<(t.row + t.tall), column = edge[across].max() ?? 0
            for r in across { edge[r] = column + t.wide }
            return Place(tile: t, column: column)
        }
    }
    public static func width(_ tiles: [Tile], rows: Int) -> Int { place(tiles, rows: rows).map { $0.column + $0.tile.wide }.max() ?? 0 }
    public static func rect(_ p: Place) -> CGRect {
        CGRect(x: Double(p.column) * step, y: Double(p.tile.row) * step, width: length(p.tile.wide), height: length(p.tile.tall))
    }

    /// Puts a tile where its corner was let go, as near as the others allow. `column` and `row` are in
    /// squares and may fall between two.
    public static func put(_ tile: Tile, column: Double, row: Double, in tiles: [Tile], rows: Int) -> [Tile] {
        var held = tile
        held.row = Int(row.rounded())
        held = fitted(held, rows: rows)
        let others = tiles.filter { $0.id != tile.id }
        func off(_ order: [Tile]) -> Double { place(order, rows: rows).first { $0.tile.id == tile.id }.map { abs(Double($0.column) - column) } ?? .infinity }
        func at(_ slot: Int) -> [Tile] { var o = others; o.insert(held, at: slot); return o }
        let best = (0...others.count).map { ($0, off(at($0))) }.min { $0.1 < $1.1 }!
        // Where it is now keeps it unless somewhere else is clearly nearer, so it never flickers between two.
        if let now = tiles.firstIndex(where: { $0.id == tile.id }), tiles[now].row == held.row, off(at(now)) < best.1 + 0.75 { return at(now) }
        return at(best.0)
    }

    /// Finds room for a new tile: inside the width there already is if it can, otherwise at the end.
    public static func add(_ tile: Tile, to tiles: [Tile], rows: Int) -> [Tile] {
        let t = fitted(tile, rows: rows), columns = place(tiles, rows: rows).map(\.column)
        var best = tiles + [t], least = width(best, rows: rows)
        for row in 0...(rows - t.tall) {
            var order = tiles, new = t
            new.row = row
            order.append(new)
            let wide = width(order, rows: rows)
            if wide < least, Array(place(order, rows: rows).map(\.column).dropLast()) == columns { (best, least) = (order, wide) }
        }
        return best
    }

    // MARK: Keeping it

    /// "sky:0.6.6,timer:0.9.6": each tile's row, width and height, in order.
    public static func text(_ tiles: [Tile]) -> String { tiles.map { "\($0.id):\($0.row).\($0.wide).\($0.tall)" }.joined(separator: ",") }
    public static func tiles(_ saved: String) -> [Tile] {
        var seen = Set<String>()
        return Arrange.list(saved).compactMap { part in
            let bits = part.split(separator: ":"), n = bits.last?.split(separator: ".").compactMap { Int($0) } ?? []
            guard bits.count == 2, n.count == 3, seen.insert(String(bits[0])).inserted else { return nil }
            return Tile(String(bits[0]), row: n[0], wide: n[1], tall: n[2])
        }
    }

    /// Home as it was kept before: columns of one width, small tiles sharing one.
    public static func carried(_ order: [String], widths: [String: Double], rows: Int, usual: (String) -> Tile?) -> [Tile] {
        var out: [Tile] = [], under: Tile?
        for id in order {
            guard var t = usual(id) else { continue }
            if let w = widths[id] { t.wide = steps(w) }
            if t.tall < 6 {
                if let above = under, above.row + above.tall + t.tall <= rows {
                    t.row = above.row + above.tall
                    t.wide = above.wide
                } else { t.row = 0 }
                under = t
            } else { t.tall = rows; under = nil }
            out.append(t)
        }
        // A column's last tile takes what is left of it.
        for i in out.indices where out[i].tall < 6 && (i + 1 == out.count || out[i + 1].row == 0) { out[i].tall = rows - out[i].row }
        return out
    }
}
