import Foundation

/// Keeping the Mac awake, like Amphetamine: a session you start (for a while, until a time, or
/// until you stop it) and triggers that start one on their own (an app running, a schedule, the
/// charger, an external display, a download).
public struct AwakeState: Codable, Equatable, Sendable {
    /// A session you started by hand. Nil: none.
    public var manual: AwakeSession?
    /// Apps that keep the Mac awake while they run (bundle ids).
    public var apps: [String] = []
    public var schedule: AwakeSchedule = AwakeSchedule()

    public init(manual: AwakeSession? = nil, apps: [String] = [], schedule: AwakeSchedule = AwakeSchedule()) {
        self.manual = manual
        self.apps = apps
        self.schedule = schedule
    }
}

public struct AwakeSession: Codable, Equatable, Sendable {
    public var started: Date
    /// Nil: until you stop it.
    public var until: Date?

    public init(started: Date, until: Date?) {
        self.started = started
        self.until = until
    }

    public func isActive(at now: Date) -> Bool { until.map { now < $0 } ?? true }
}

/// Days and hours the Mac stays awake on its own (a working day, say).
public struct AwakeSchedule: Codable, Equatable, Sendable {
    public var on = false
    /// 1 = Sunday … 7 = Saturday, as `Calendar` counts.
    public var days: Set<Int> = [2, 3, 4, 5, 6]
    /// Minutes after midnight. `to` before `from` runs past midnight.
    public var from = 9 * 60
    public var to = 17 * 60

    public init(on: Bool = false, days: Set<Int> = [2, 3, 4, 5, 6], from: Int = 9 * 60, to: Int = 17 * 60) {
        self.on = on
        self.days = days
        self.from = from
        self.to = to
    }

    public func isActive(at now: Date, calendar: Calendar = .current) -> Bool {
        guard on, from != to else { return false }
        let c = calendar.dateComponents([.weekday, .hour, .minute], from: now)
        let minute = c.hour! * 60 + c.minute!
        if from < to { return days.contains(c.weekday!) && minute >= from && minute < to }
        // Overnight: the evening part belongs to today, the early hours to yesterday.
        if minute >= from { return days.contains(c.weekday!) }
        let yesterday = c.weekday! == 1 ? 7 : c.weekday! - 1
        return minute < to && days.contains(yesterday)
    }

    /// The next scheduled boundary or daylight-saving change that can affect the active window.
    public func nextChange(after now: Date, calendar: Calendar = .current) -> Date? {
        guard on, from != to, (0..<1440).contains(from), (0..<1440).contains(to) else { return nil }
        let overnight = to < from
        let boundary = days.filter { (1...7).contains($0) }.flatMap { day in
            let endDay = overnight ? day % 7 + 1 : day
            return [(day, from), (endDay, to)].compactMap { weekday, minute in
                calendar.nextDate(after: now,
                                  matching: DateComponents(hour: minute / 60, minute: minute % 60, second: 0, weekday: weekday),
                                  matchingPolicy: .nextTime)
            }
        }.min()
        // The clock can enter or leave the active interval without crossing its displayed start or end.
        if let boundary, let transition = calendar.timeZone.nextDaylightSavingTimeTransition(after: now),
           transition < boundary,
           isActive(at: transition.addingTimeInterval(-1), calendar: calendar) != isActive(at: transition, calendar: calendar) {
            return transition
        }
        return boundary
    }
}

/// Why the Mac is being kept awake right now, strongest first (shown in the folder).
public enum AwakeReason: Equatable, Sendable {
    case manual(until: Date?)
    case app(String)
    case schedule
    case charging
    case display
    case download
}

public enum AwakeRules {
    /// Whether to stop for the battery: on battery and at or under `floor` percent (0 = never).
    public static func batteryTooLow(percent: Int?, onBattery: Bool, floor: Int) -> Bool {
        guard onBattery, floor > 0, let percent else { return false }
        return percent <= floor
    }

    /// The first reason that applies, if any.
    public static func reason(state: AwakeState, now: Date, runningApps: Set<String>, appNames: [String: String],
                              charging: Bool, whileCharging: Bool, externalDisplay: Bool, whileDisplay: Bool,
                              downloading: Bool, whileDownloading: Bool) -> AwakeReason? {
        if let m = state.manual, m.isActive(at: now) { return .manual(until: m.until) }
        if let app = state.apps.first(where: runningApps.contains) { return .app(appNames[app] ?? app) }
        if state.schedule.isActive(at: now) { return .schedule }
        if whileCharging, charging { return .charging }
        if whileDisplay, externalDisplay { return .display }
        if whileDownloading, downloading { return .download }
        return nil
    }

    /// A file that's still arriving, by the names browsers and tools give them.
    public static func isPartialDownload(_ name: String) -> Bool {
        let lower = name.lowercased()
        return [".download", ".crdownload", ".part", ".partial", ".opdownload"].contains { lower.hasSuffix($0) }
    }

    /// Short text for a tile badge: "∞", "45m", "2h", "→17:30".
    public static func badge(until: Date?, now: Date) -> String {
        guard let until else { return "∞" }
        let left = until.timeIntervalSince(now)
        if left <= 0 { return "" }
        if left < 3600 { return "\(max(1, Int((left / 60).rounded(.up))))m" }
        if left < 6 * 3600 { return "\(Int((left / 3600).rounded()))h" }
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return "→" + f.string(from: until)
    }
}

/// Pulling down from the Awake tile, like the Timer: short lengths near the tile, longer ones
/// further down, and "until I stop it" at the end.
public enum AwakePull {
    /// Seconds; `.infinity` is until you stop it.
    public static let steps: [TimeInterval] = minutes.map { $0 * 60 } + hours.map { $0 * 3600 } + [.infinity]
    // Named with their types: older compilers give up on the whole list in one go.
    private static let minutes: [TimeInterval] = [5, 10, 15, 20, 30, 45]
    private static let hours: [TimeInterval] = [1, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10, 12, 16, 24]
    static let majors: Set<TimeInterval> = [1800, 3600, 7200, 4 * 3600, 8 * 3600, 24 * 3600, .infinity]

    public static func value(dy: Double, pointsPerStep: Double) -> DragValue? {
        guard dy >= DragScale.deadZone else { return nil }
        let i = min(steps.count - 1, Int((dy - DragScale.deadZone) / max(1, pointsPerStep)))
        return DragValue(seconds: steps[i], stepIndex: i, isMajor: majors.contains(steps[i]))
    }

    public static func label(_ seconds: TimeInterval) -> String {
        if seconds.isInfinite { return "∞" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min" }
        let h = seconds / 3600
        return h == h.rounded() ? "\(Int(h)) h" : String(format: "%.1f h", h)
    }
}
