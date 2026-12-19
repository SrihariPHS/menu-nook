import Foundation

/// When Nook reminds you about something that isn't set up yet, in the first few days: a couple of
/// hours in, again that evening, then once a day. Never at night, and never for long.
public enum FirstDays {
    public static let most = 6
    public static let hours = 9..<21

    /// The next reminder once `shown` have come, or nil when that was the last.
    public static func next(shown: Int, from now: Date, calendar: Calendar = .current) -> Date? {
        guard (0..<most).contains(shown) else { return nil }
        let hours = shown == 0 ? 2.0 : shown == 1 ? 4 : 24
        return daytime(now.addingTimeInterval(hours * 3600), calendar: calendar)
    }

    /// The same time, or ten the next morning if that is late or early.
    public static func daytime(_ d: Date, calendar: Calendar = .current) -> Date {
        let hour = calendar.component(.hour, from: d)
        if hours.contains(hour) { return d }
        let day = hour >= hours.upperBound ? calendar.date(byAdding: .day, value: 1, to: d) ?? d : d
        return calendar.date(bySettingHour: 10, minute: 0, second: 0, of: day) ?? d
    }
}
