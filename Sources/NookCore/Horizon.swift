import Foundation

/// A shorter reach selects common durations with extra precision.
public enum Horizon {
    public static let stops = [1, 5, 10, 15, 20, 25, 30, 40, 50, 60, 75, 90, 120]

    public static func minutes(at fraction: Double) -> Int {
        guard fraction.isFinite else { return 25 }
        return stops[Int((max(0, min(1, fraction)) * Double(stops.count - 1)).rounded())]
    }

    public static func scrub(from start: Int, translation: Double, width: Double) -> Int {
        guard width > 0, translation.isFinite else { return start }
        let delta = max(-120, min(120, translation / width * 52))
        return min(120, max(1, start - Int(delta.rounded())))
    }

    public static func position(_ minutes: Int) -> Double {
        let index = stops.firstIndex { $0 >= minutes } ?? stops.count - 1
        return Double(index) / Double(stops.count - 1)
    }
}

/// A search can become a draft, never an implicit write.
public enum QuickDraft: Equatable, Sendable {
    case task(String), note(String), timer(String)

    public init?(_ text: String) {
        guard text.utf8.count < 512 else { return nil }
        let parts = text.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        guard parts.count == 2 else { return nil }
        let body = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return nil }
        switch parts[0].lowercased() {
        case "note": self = .note(body)
        case "task": self = .task(body)
        case "timer" where TimeInput.parseLeading(body) != nil: self = .timer(body)
        default: return nil
        }
    }

    public var text: String {
        switch self { case .task(let s), .note(let s), .timer(let s): s }
    }
}
