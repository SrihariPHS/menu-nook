import Foundation

/// Choose an axis once, even on trackpads that start with an empty event.
/// The owner commits only on lift, so a cancelled gesture never changes selection.
public struct SectionSwipe {
    public private(set) var distance: CGFloat = 0
    public private(set) var horizontal = false
    private var vertical: CGFloat = 0
    private var rejected = false

    public init() {}

    public mutating func move(x: CGFloat, y: CGFloat) {
        guard !rejected else { return }
        distance += x
        if horizontal { return }
        vertical += abs(y)
        if vertical >= 7, vertical >= abs(distance) * 1.2 { rejected = true }
        if abs(distance) >= 6, abs(distance) > vertical * 1.2 { horizontal = true }
    }

    public var step: Int {
        guard horizontal, abs(distance) >= 18 else { return 0 }
        return distance < 0 ? 1 : -1
    }
}
