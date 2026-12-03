import Foundation

public enum DragScaleMode: String, Codable, CaseIterable, Sendable {
    case progressive, sideways, linear
}

public struct DragValue: Equatable, Sendable {
    public var seconds: TimeInterval
    /// Changes exactly when the value changes: drive haptic ticks off it.
    public var stepIndex: Int
    /// Round numbers that get a stronger haptic and a bigger pill bump.
    public var isMajor: Bool
}

/// Turns drag distance (points below the tile) into a timer length. `nil` means "cancel".
public struct DragScale: Sendable {
    public static let deadZone = 8.0
    public static let majors: Set<TimeInterval> = [60, 300, 900, 1800, 3600, 7200, 10_800]

    /// Fine near the icon, coarse far away: 5 s → 3 h in 39 steps (spec §5).
    public static let progressiveSteps: [TimeInterval] =
        Array(stride(from: 5.0, through: 55, by: 5))
        + (1...10).map { Double($0) * 60 }
        + stride(from: 15.0, through: 60, by: 5).map { $0 * 60 }
        + stride(from: 75.0, through: 180, by: 15).map { $0 * 60 }

    public var mode: DragScaleMode
    public var pointsPerStep: Double
    public var linearMax: TimeInterval

    private var sidewaysSeconds = 0.0
    private var lastDy = 0.0

    public init(mode: DragScaleMode = .progressive, pointsPerStep: Double = 9, linearMax: TimeInterval = 3600) {
        self.mode = mode
        self.pointsPerStep = max(1, pointsPerStep)
        self.linearMax = max(60, linearMax)
    }

    /// `dy`: points dragged down from the start; `dx`: horizontal offset (used by `.sideways`).
    public mutating func value(dy: Double, dx: Double = 0) -> DragValue? {
        defer { lastDy = dy }
        guard dy >= Self.deadZone else {
            sidewaysSeconds = 0
            return nil
        }
        switch mode {
        case .progressive:
            let i = min(Self.progressiveSteps.count - 1, Int((dy - Self.deadZone) / pointsPerStep))
            return Self.make(Self.progressiveSteps[i], index: i)
        case .linear:
            let step: TimeInterval = linearMax <= 7200 ? 60 : 300
            let count = max(1, Int(linearMax / step))
            let span = pointsPerStep * Double(Self.progressiveSteps.count)
            let i = min(count - 1, Int((dy - Self.deadZone) / span * Double(count)))
            return Self.make(Double(i + 1) * step, index: i)
        case .sideways:
            // Like video scrubbing: down adds time, how far sideways you are picks the unit.
            let unit: TimeInterval = dx < -60 ? 5 : (dx > 60 ? 900 : 60)
            sidewaysSeconds = min(12 * 3600, max(0, sidewaysSeconds + (dy - lastDy) / pointsPerStep * unit))
            let q = (sidewaysSeconds / unit).rounded(.down) * unit
            guard q >= 5 else { return nil }
            return Self.make(q, index: Int(q / 5))
        }
    }

    private static func make(_ s: TimeInterval, index: Int) -> DragValue {
        DragValue(seconds: s, stepIndex: index, isMajor: majors.contains(s))
    }
}
