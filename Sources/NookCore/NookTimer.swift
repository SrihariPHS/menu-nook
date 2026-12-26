import Foundation

public struct ClockTime: Codable, Equatable, Hashable, Sendable {
    public var hour: Int
    public var minute: Int
    public init(hour: Int, minute: Int) { self.hour = hour; self.minute = minute }
}

/// Rounds of focus with breaks between them, carried by one timer that moves itself along.
public struct StudyPlan: Codable, Equatable, Sendable {
    public var focus: TimeInterval
    public var rest: TimeInterval
    public var rounds: Int
    /// The round you are on, from 1.
    public var round = 1
    public var resting = false
    public init(focus: TimeInterval, rest: TimeInterval, rounds: Int) {
        (self.focus, self.rest, self.rounds) = (max(60, focus), max(0, rest), min(12, max(1, rounds)))
    }

    /// What follows: a break, the next round, or nothing after the last one.
    public var next: StudyPlan? {
        var n = self
        if resting { n.resting = false; n.round += 1; return n }
        guard round < rounds else { return nil }
        if rest > 0 { n.resting = true } else { n.round += 1 }
        return n
    }
    public var length: TimeInterval { resting ? rest : focus }
    public var total: TimeInterval { Double(rounds) * focus + Double(rounds - 1) * rest }
    public var label: String { resting ? "Break" : rounds == 1 ? "Studying" : "Round \(round) of \(rounds)" }

    /// "25/5x4 chemistry", "45m maths", "50/10 x3", "chemistry". A number on its own is part of the name.
    public static func parse(_ raw: String, focus: TimeInterval = 1500, rest: TimeInterval = 300, rounds: Int = 4) -> (plan: StudyPlan, subject: String) {
        var plan = StudyPlan(focus: focus, rest: rest, rounds: rounds), subject: [Substring] = []
        func round(_ s: Substring?) { if let n = s.flatMap({ Int($0) }) { plan.rounds = min(12, max(1, n)) } }
        for word in raw.split(whereSeparator: \.isWhitespace) {
            let w = word.lowercased().replacingOccurrences(of: "×", with: "x")
            if let m = w.wholeMatch(of: #/(\d{1,3})/(\d{1,2})m?(?:x(\d{1,2}))?/#) {
                (plan.focus, plan.rest) = (max(60, Double(m.1)! * 60), Double(m.2)! * 60)
                round(m.3)
            } else if let m = w.wholeMatch(of: #/(\d.*[mhn])(?:x(\d{1,2}))?/#), case .duration(let length)? = TimeInput.parse(String(m.1)) {
                plan.focus = max(60, length)
                round(m.2)
            } else if let m = w.wholeMatch(of: #/x(\d{1,2})/#) { round(m.1) }
            else if let m = w.wholeMatch(of: #/(\d{1,2})x/#) { round(m.1) }
            else { subject.append(word) }
        }
        return (plan, subject.joined(separator: " "))
    }
}

/// What you studied, kept by day.
public struct StudyLog: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var at: Date
        public var subject: String
        public var seconds: TimeInterval
    }
    public var entries: [Entry] = []
    public init() {}
    public mutating func add(_ seconds: TimeInterval, of subject: String, at now: Date) {
        guard seconds >= 60 else { return }
        entries.append(Entry(at: now, subject: subject, seconds: seconds))
        entries.removeAll { now.timeIntervalSince($0.at) > 400 * 86_400 }
    }
    /// Seconds per subject on one day, most first.
    public func day(_ date: Date, calendar: Calendar = .current) -> [(subject: String, seconds: TimeInterval)] {
        Dictionary(grouping: entries.filter { calendar.isDate($0.at, inSameDayAs: date) }, by: \.subject)
            .map { ($0.key, $0.value.reduce(0) { $0 + $1.seconds }) }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
    }
    public func total(on date: Date, calendar: Calendar = .current) -> TimeInterval { day(date, calendar: calendar).reduce(0) { $0 + $1.seconds } }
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
    /// Rounds of study: when one ends, this timer becomes the break or the next round.
    public var study: StudyPlan?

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
        // Nothing shorter than a second can be typed; from a damaged file it would ring without end.
        if let every = repeatEvery, every >= 1 {
            let missed = max(0, (now.timeIntervalSince(firedAt) / every).rounded(.down))
            endDate = firedAt.addingTimeInterval((missed + 1) * every)
            duration = every
            return true
        }
        if let daily {
            // It can be dealt with a moment early, along with another timer. That mustn't make it ring twice.
            let from = (0..<1).contains(firedAt.timeIntervalSince(now)) ? firedAt : now
            let next = TimeInput.next(hour: daily.hour, minute: daily.minute, after: from, calendar: calendar)
            endDate = next
            duration = next.timeIntervalSince(firedAt)
            return true
        }
        if let next = study?.next {
            study = next
            duration = next.length
            // Asleep or away through all of it: wait at the next part instead of running on without you.
            if now.timeIntervalSince(firedAt) > 120 { endDate = nil; pausedRemaining = duration } else { endDate = now.addingTimeInterval(duration) }
            return true
        }
        endDate = nil
        return false
    }

    /// Focus time so far in the part that is running, for when you stop early.
    public func focused(at now: Date) -> TimeInterval { study.map { $0.resting || state == .finished ? 0 : max(0, duration - remaining(at: now)) } ?? 0 }
}
