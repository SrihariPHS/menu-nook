import CoreGraphics

public struct NotchGesture {
    public enum Direction { case down, up }
    public enum Phase { case began, changed, other }
    public enum HoverArrival { case upward, sideways }

    public static func hoverArrival(deltaX: CGFloat, deltaY: CGFloat) -> HoverArrival? {
        let horizontal = abs(deltaX)
        let vertical = abs(deltaY)
        if deltaY <= -2, vertical >= 1.5 * horizontal { return .upward }
        if horizontal >= 2, horizontal >= 1.5 * vertical { return .sideways }
        return nil
    }

    public static func hoverDelay(_ preference: Double, arrival: HoverArrival?) -> Double {
        let base = min(1, max(0, preference))
        guard base > 0 else { return 0 }
        switch arrival {
        case .upward: return base * 0.65
        case .sideways: return base + 0.18
        case nil: return base
        }
    }

    private var tracking = false
    private var horizontal: CGFloat = 0
    private var vertical: CGFloat = 0
    private var forward: CGFloat = 0

    public init() {}

    /// Positive device delta means fingers move up, regardless of scroll preference.
    /// An eligible gesture must start and stay in the launch or dismissal region.
    public mutating func update(phase: Phase, precise: Bool, momentum: Bool, eligible: Bool,
                                deltaX: CGFloat, deltaY: CGFloat, inverted: Bool,
                                toward direction: Direction) -> Bool {
        guard precise, !momentum, eligible, phase != .other else {
            self = Self()
            return false
        }
        if phase == .began {
            self = Self()
            tracking = true
        }
        guard tracking else { return false }
        let up = inverted ? -deltaY : deltaY
        let along = direction == .up ? up : -up
        horizontal += abs(deltaX)
        vertical += abs(along)
        forward += along

        if (horizontal >= 8 && horizontal >= vertical) || forward <= -8 {
            tracking = false
            return false
        }
        guard forward >= 34, forward >= 1.5 * horizontal else { return false }
        tracking = false
        return true
    }
}
