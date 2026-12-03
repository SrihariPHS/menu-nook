import Foundation

public struct ClockTime: Codable, Equatable, Hashable, Sendable {
    public var hour: Int
    public var minute: Int
    public init(hour: Int, minute: Int) { self.hour = hour; self.minute = minute }
}

/// A timer stores its absolute end date (or what was left when paused), never a countdown,
/// so sleep, quitting and relaunching can't make it drift.
public struct NookTimer: Codable, Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable { case running, paused, finished }

    public var id: UUID
    public var name: String
    /// Full length of the current run; drives the progress ring and Restart.
    public var duration: TimeInterval
    public var endDate: Date?
    public var pausedRemaining: TimeInterval?
    public var repeatEvery: TimeInterval?
    public var daily: ClockTime?
    public var finishedAt: Date?
    /// The Plan to-do this timer is working on, if any.
    public var link: UUID?
    /// A tool that handles this timer's end itself (e.g. "speak" asks a question instead of ringing).
    public var owner: String?

    public init(id: UUID = UUID(), name: String = "", duration: TimeInterval, start: Date,
                repeatEvery: TimeInterval? = nil) {
        self.id = id
        self.name = name
        self.duration = duration
        self.endDate = start.addingTimeInterval(duration)
        self.repeatEvery = repeatEvery
    }

    /// A timer aimed at a clock time ("at 3:30pm", "daily at 9:00").
    public init(id: UUID = UUID(), name: String = "", endingAt end: Date, now: Date, daily: ClockTime? = nil) {
        self.init(id: id, name: name, duration: max(1, end.timeIntervalSince(now)), start: now)
        self.endDate = end
        self.daily = daily
    }

    public var state: State {
        if endDate != nil { return .running }
        return pausedRemaining != nil ? .paused : .finished
    }

    public var repeats: Bool { repeatEvery != nil || daily != nil }

    public func remaining(at now: Date) -> TimeInterval {
        if let endDate { return max(0, endDate.timeIntervalSince(now)) }
        return pausedRemaining ?? 0
    }

    /// 0 at start → 1 when done.
    public func progress(at now: Date) -> Double {
        guard duration > 0 else { return 1 }
        return min(1, max(0, 1 - remaining(at: now) / duration))
    }

    public mutating func pause(at now: Date) {
        guard let endDate else { return }
        pausedRemaining = max(0, endDate.timeIntervalSince(now))
        self.endDate = nil
    }

    public mutating func resume(at now: Date) {
        guard let left = pausedRemaining else { return }
        endDate = now.addingTimeInterval(left)
        pausedRemaining = nil
    }

    public mutating func restart(at now: Date) {
        endDate = now.addingTimeInterval(duration)
        pausedRemaining = nil
        finishedAt = nil
    }

    public mutating func extend(by t: TimeInterval, now: Date) {
        switch state {
        case .running: endDate = endDate!.addingTimeInterval(t); duration += t
        case .paused: pausedRemaining! += t; duration += t
        case .finished: duration = t; restart(at: now)
        }
    }

    /// Call when the end date passes. Returns `true` if the timer rescheduled itself.
    /// Repeats keep their rhythm from the original fire time and skip runs missed while the
    /// app wasn't running; daily timers keep their wall-clock time across DST.
    public mutating func finish(at now: Date, calendar: Calendar = .current) -> Bool {
        let firedAt = endDate ?? now
        finishedAt = firedAt
        pausedRemaining = nil
        if let every = repeatEvery, every > 0 {
            let missed = max(0, (now.timeIntervalSince(firedAt) / every).rounded(.down))
            endDate = firedAt.addingTimeInterval((missed + 1) * every)
            duration = every
            return true
        }
        if let daily {
            let next = TimeInput.next(hour: daily.hour, minute: daily.minute, after: now, calendar: calendar)
            endDate = next
            duration = next.timeIntervalSince(firedAt)
            return true
        }
        endDate = nil
        return false
    }
}
