import Foundation

/// What Saver does to an app once it has been in the background a while.
public enum SaverRule: String, Codable, CaseIterable, Sendable {
    /// Nothing.
    case leave
    /// Freeze it and its helper processes (zero CPU) until you switch back to it.
    case pause
    /// Quit it politely (it can still ask to save) after a longer while unused.
    case quit
    /// Web apps (Safari): end the heaviest web page processes, freeing their memory. Each page
    /// reloads when you next look at it.
    case unload

    public var label: String {
        switch self {
        case .leave: "Leave it alone"
        case .pause: "Pause it in the background"
        case .quit: "Quit it when unused"
        case .unload: "Unload heavy pages in the background"
        }
    }
}

/// One process Saver froze: kept on disk so a crash or force quit never leaves it frozen (the
/// next launch thaws everything listed). `start` guards against the pid being reused since.
public struct SaverPaused: Codable, Equatable, Sendable {
    public var app: Int32
    public var pid: Int32
    public var start: UInt64
    public var bundle: String
    public init(app: Int32, pid: Int32, start: UInt64, bundle: String) {
        self.app = app
        self.pid = pid
        self.start = start
        self.bundle = bundle
    }
}

public struct SaverState: Codable, Equatable, Sendable {
    /// By bundle id.
    public var rules: [String: SaverRule] = [:]
    public var paused: [SaverPaused] = []
    public init(rules: [String: SaverRule] = [:], paused: [SaverPaused] = []) {
        self.rules = rules
        self.paused = paused
    }

    public func rule(_ bundle: String?) -> SaverRule { bundle.flatMap { rules[$0] } ?? .leave }
    public func isPaused(app pid: Int32) -> Bool { paused.contains { $0.app == pid } }
}

public enum SaverMath {
    /// CPU use over a sample, in percent of one core (Activity Monitor's figure: 200 = two cores).
    public static func cpuPercent(before: UInt64, after: UInt64, seconds: Double) -> Double {
        guard after > before, seconds > 0 else { return 0 }
        return Double(after - before) / 1e9 / seconds * 100
    }

    /// The soonest of the pending deadlines, if any.
    public static func next(_ deadlines: some Collection<Date>) -> Date? { deadlines.min() }
}
