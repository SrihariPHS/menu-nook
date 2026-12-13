/// Shared geometry for the tile rows, keyboard focus and animation origins.
public enum FolderGrid {
    public enum Direction { case left, right, up, down }

    public static func columns(count: Int, limit: Int) -> Int {
        guard count > 0, limit > 0 else { return 1 }
        let rows = (count + limit - 1) / limit
        return (count + rows - 1) / rows
    }

    public static func column(of index: Int, count: Int, columns: Int) -> Double {
        let rowStart = index / columns * columns
        let inset = Double(max(0, columns - (count - rowStart))) / 2
        return inset + Double(index % columns)
    }

    public static func next(from index: Int?, direction: Direction, count: Int, columns: Int) -> Int? {
        guard count > 0, columns > 0 else { return nil }
        guard let index, (0..<count).contains(index) else { return direction == .left ? count - 1 : 0 }
        switch direction {
        case .left: return (index + count - 1) % count
        case .right: return (index + 1) % count
        case .up, .down:
            let start = (index / columns + (direction == .up ? -1 : 1)) * columns
            guard (0..<count).contains(start) else { return index }
            let x = column(of: index, count: count, columns: columns)
            let offset = x - column(of: start, count: count, columns: columns)
            return min(count - 1, start + min(columns - 1, max(0, Int(offset.rounded(.toNearestOrEven)))))
        }
    }
}
