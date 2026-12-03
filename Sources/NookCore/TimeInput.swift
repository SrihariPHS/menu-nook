import Foundation

/// What someone typed into a timer box: a length (`25m`, `1h30`) or a clock time (`3:30pm`).
///
/// Grammar (spec §5):
/// - durations: number + unit, units descending and combinable (`2h5m10s`); a trailing bare
///   number takes the next smaller unit (`1h30` = 1h 30m); a lone number means minutes.
/// - clock times: `3pm`, `3:30pm`, `15:30`, `09:30`, or any bare hour after `at `.
///   `h:mm` with hour 1–12 and no am/pm is ambiguous: the sooner of morning/afternoon wins.
/// - prefixes `at `, `in `, `every ` are accepted (`at ` forces a clock time).
public enum TimeInput: Equatable, Sendable {
    case duration(TimeInterval)
    case clock(hour: Int, minute: Int, ambiguous: Bool)

    public static let maxDuration: TimeInterval = 7 * 86_400

    public static func parse(_ raw: String) -> TimeInput? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var forceClock = false
        for prefix in ["at ", "in ", "every "] where s.hasPrefix(prefix) {
            forceClock = prefix == "at "
            s = String(s.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        guard !s.isEmpty else { return nil }
        if let clock = parseClock(s, force: forceClock) { return clock }
        if forceClock { return nil }
        return parseDuration(s).map(TimeInput.duration)
    }

    /// `25m tea` → (25m, "tea"); `3:30 pm call mum` → (15:30, "call mum"). Takes the longest
    /// leading run of words that parses as a time; the rest is the name.
    public static func parseLeading(_ raw: String) -> (TimeInput, name: String)? {
        let words = raw.split(whereSeparator: \.isWhitespace).map(String.init)
        for k in stride(from: words.count, to: 0, by: -1) {
            if let t = parse(words[..<k].joined(separator: " ")) {
                return (t, words[k...].joined(separator: " "))
            }
        }
        return nil
    }

    /// The moment this input points at, seen from `now`.
    public func endDate(after now: Date, calendar: Calendar = .current) -> Date {
        switch self {
        case .duration(let t):
            return now.addingTimeInterval(t)
        case let .clock(hour, minute, ambiguous):
            let hours = ambiguous ? [hour % 12, hour % 12 + 12] : [hour]
            return hours.map { Self.next(hour: $0, minute: minute, after: now, calendar: calendar) }.min()!
        }
    }

    static func next(hour: Int, minute: Int, after now: Date, calendar: Calendar) -> Date {
        calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: minute, second: 0),
                          matchingPolicy: .nextTime)!
    }

    private static func parseClock(_ s: String, force: Bool) -> TimeInput? {
        guard let m = s.wholeMatch(of: #/(\d{1,2})(?::(\d{2}))?\s*(am|pm|a|p)?/#) else { return nil }
        let hasColon = m.2 != nil, meridiem = m.3.map(String.init)
        guard hasColon || meridiem != nil || force else { return nil }
        guard let hour = Int(m.1), let minute = m.2.map({ Int($0)! }) ?? Optional(0), (0...59).contains(minute)
        else { return nil }
        if let meridiem {
            guard (1...12).contains(hour) else { return nil }
            return .clock(hour: hour % 12 + (meridiem.hasPrefix("p") ? 12 : 0), minute: minute, ambiguous: false)
        }
        guard (0...23).contains(hour) else { return nil }
        let explicit24h = hour == 0 || hour >= 13 || m.1.hasPrefix("0")
        return .clock(hour: hour, minute: minute, ambiguous: !explicit24h)
    }

    private static let units: [String: Double] = [
        "h": 3600, "hr": 3600, "hrs": 3600, "hour": 3600, "hours": 3600,
        "m": 60, "min": 60, "mins": 60, "minute": 60, "minutes": 60,
        "s": 1, "sec": 1, "secs": 1, "second": 1, "seconds": 1,
    ]

    private static func parseDuration(_ s: String) -> TimeInterval? {
        let compact = s.filter { !$0.isWhitespace }
        if let n = Double(compact) { return valid(n * 60) }
        var total = 0.0
        var lastUnit: Double?
        var i = compact.startIndex
        while i < compact.endIndex {
            let numStart = i
            while i < compact.endIndex, compact[i].isNumber || compact[i] == "." { i = compact.index(after: i) }
            guard numStart < i, let n = Double(compact[numStart..<i]) else { return nil }
            let unitStart = i
            while i < compact.endIndex, compact[i].isLetter { i = compact.index(after: i) }
            let unit: Double
            if unitStart == i {
                // `1h30`: a trailing bare number takes the next smaller unit.
                guard i == compact.endIndex, let last = lastUnit, last > 1 else { return nil }
                unit = last / 60
            } else {
                guard let u = units[String(compact[unitStart..<i])] else { return nil }
                unit = u
            }
            if let last = lastUnit, unit >= last { return nil }
            total += n * unit
            lastUnit = unit
        }
        return valid(total)
    }

    private static func valid(_ t: TimeInterval) -> TimeInterval? {
        (1...maxDuration).contains(t) ? t.rounded() : nil
    }
}
