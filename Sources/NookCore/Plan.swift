import Foundation

// MARK: - Model

public struct PlanStep: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var text: String
    public var done: Bool
    public init(id: UUID = UUID(), text: String, done: Bool = false) { self.id = id; self.text = text; self.done = done }
}

/// What a to-do is about, so its reminder can take you back there.
public struct PlanAbout: Codable, Equatable, Sendable {
    /// What it was called: a page's title, a file's name, someone's name.
    public var title: String
    /// A web page, a file, or one of Nook's own links. Nil when only the app is known.
    public var url: String?
    /// The app it was in, by bundle id and name.
    public var bundle: String?
    public var app: String?
    public init(title: String, url: String? = nil, bundle: String? = nil, app: String? = nil) {
        (self.title, self.url, self.bundle, self.app) = (title, url, bundle, app)
    }
}

/// When to be reminded, without typing a time.
public enum RemindWhen: String, Sendable, CaseIterable {
    case hour, evening, tomorrow, monday

    /// Only the ones that still make sense now.
    public static func offered(at now: Date, calendar: Calendar = .current) -> [RemindWhen] {
        allCases.filter { $0 != .evening || calendar.component(.hour, from: now) < 17 }
    }
    public var label: String {
        switch self {
        case .hour: "In an hour"
        case .evening: "This evening"
        case .tomorrow: "Tomorrow morning"
        case .monday: "Next Monday"
        }
    }
    public func date(after now: Date, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        func at(_ days: Int, _ hour: Int) -> Date { calendar.date(bySettingHour: hour, minute: 0, second: 0, of: calendar.date(byAdding: .day, value: days, to: today)!)! }
        switch self {
        case .hour: return now.addingTimeInterval(3600)
        case .evening: return at(0, 18)
        case .tomorrow: return at(1, 9)
        case .monday: return at((9 - calendar.component(.weekday, from: now) - 1) % 7 + 1, 9)
        }
    }
}

/// A to-do or a note. Both can hold free text, steps and a reminder; they differ in how they
/// sort and what "finished" means (a to-do is ticked off, a note is revised).
public struct PlanItem: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case todo, note }

    public var id: UUID
    public var kind: Kind
    public var title: String
    public var body: String
    public var steps: [PlanStep]
    public var remindAt: Date?
    public var doneAt: Date?
    public var pinned: Bool
    /// Notes only: index into `Plan.rememberDays` of the gap now running; nil when not remembering.
    public var remember: Int?
    /// The `remindAt` that has already been announced, so a reminder fires once.
    public var notified: Date?
    public var created: Date
    public var edited: Date
    /// The linked reminder in Apple Reminders, when Reminders sync is on.
    public var reminderID: String?
    /// The linked event in Apple Calendar, when a timed to-do goes on the calendar.
    public var eventID: String?
    /// What it is about, and how to get back to it.
    public var about: PlanAbout?
    /// Remind when this app (bundle id) is next opened or returned to, rather than at a time.
    public var whenApp: String?

    public init(id: UUID = UUID(), kind: Kind, title: String, remindAt: Date? = nil, now: Date) {
        self.id = id
        self.kind = kind
        self.title = title
        self.body = ""
        self.steps = []
        self.remindAt = remindAt
        self.pinned = false
        self.created = now
        self.edited = now
    }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .todo
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
        steps = try c.decodeIfPresent([PlanStep].self, forKey: .steps) ?? []
        remindAt = try c.decodeIfPresent(Date.self, forKey: .remindAt)
        doneAt = try c.decodeIfPresent(Date.self, forKey: .doneAt)
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        remember = try c.decodeIfPresent(Int.self, forKey: .remember)
        notified = try c.decodeIfPresent(Date.self, forKey: .notified)
        let now = Date.now
        created = try c.decodeIfPresent(Date.self, forKey: .created) ?? now
        edited = try c.decodeIfPresent(Date.self, forKey: .edited) ?? created
        reminderID = try c.decodeIfPresent(String.self, forKey: .reminderID)
        eventID = try c.decodeIfPresent(String.self, forKey: .eventID)
        about = try? c.decodeIfPresent(PlanAbout.self, forKey: .about)
        whenApp = try c.decodeIfPresent(String.self, forKey: .whenApp)
    }

    public var isDone: Bool { doneAt != nil }

    /// A reminder that still means something: an open to-do, or a note being remembered.
    public var reminderLive: Bool { remindAt != nil && (kind == .todo ? doneAt == nil : remember != nil) }

    /// Live and its time has come, whether or not it was announced yet.
    public func isDue(at now: Date) -> Bool { reminderLive && remindAt! <= now }

    /// Live and not yet announced.
    public var pending: Bool { reminderLive && notified != remindAt }

    public mutating func setRemind(_ date: Date?) {
        remindAt = date
        notified = nil
    }

    public mutating func toggleDone(now: Date) {
        doneAt = doneAt == nil ? now : nil
        edited = now
    }

    public mutating func snooze(_ t: TimeInterval, now: Date) { setRemind(now.addingTimeInterval(t)) }

    /// Notes: start the 1, 3, 7, 14, 30-day rhythm.
    public mutating func startRemembering(now: Date, calendar: Calendar = .current) {
        remember = 0
        setRemind(Plan.reviseDate(afterDays: Plan.rememberDays[0], from: now, calendar: calendar))
    }

    public mutating func stopRemembering() {
        remember = nil
        setRemind(nil)
    }

    /// Notes: "Revised" moves to the next gap; after the last one it stops.
    public mutating func revised(now: Date, calendar: Calendar = .current) {
        let next = (remember ?? -1) + 1
        guard next < Plan.rememberDays.count else { return stopRemembering() }
        remember = next
        setRemind(Plan.reviseDate(afterDays: Plan.rememberDays[next], from: now, calendar: calendar))
    }
}

public struct PlanState: Codable, Equatable, Sendable {
    public var items: [PlanItem]
    public init(items: [PlanItem] = []) { self.items = items }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([PlanItem].self, forKey: .items) ?? []
    }
}

// MARK: - Ordering and counts

public enum Plan {
    /// Help me remember: gaps in days between revisions.
    public static let rememberDays = [1, 3, 7, 14, 30]

    /// Revisions land at 9:00, so a note made late at night doesn't come back at midnight.
    public static func reviseDate(afterDays days: Int, from now: Date, calendar: Calendar = .current) -> Date {
        let day = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: now))!
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day)!
    }

    /// Timed first (soonest first), then untimed (newest first), then finished ones
    /// (today's only, unless `keepDone`).
    public static func todos(_ items: [PlanItem], now: Date, keepDone: Bool, calendar: Calendar = .current) -> [PlanItem] {
        let todos = items.filter { $0.kind == .todo }
        let open = todos.filter { !$0.isDone }
        let timed = open.filter { $0.remindAt != nil }.sorted { $0.remindAt! < $1.remindAt! }
        let untimed = open.filter { $0.remindAt == nil }.sorted { $0.created > $1.created }
        let done = todos.filter { $0.isDone && (keepDone || calendar.isDate($0.doneAt!, inSameDayAs: now)) }
            .sorted { $0.doneAt! > $1.doneAt! }
        return timed + untimed + done
    }

    /// Pinned first, then most recently edited.
    public static func notes(_ items: [PlanItem]) -> [PlanItem] {
        items.filter { $0.kind == .note }.sorted {
            $0.pinned != $1.pinned ? $0.pinned : $0.edited > $1.edited
        }
    }

    /// To-dos due by the end of today, plus notes due for revising.
    public static func badgeCount(_ items: [PlanItem], now: Date, calendar: Calendar = .current) -> Int {
        let endOfDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        return items.count { $0.reminderLive && $0.remindAt! < endOfDay && ($0.kind == .todo || $0.remindAt! <= now) }
    }

    /// When the scheduler should next wake: the earliest unannounced reminder.
    public static func nextFire(_ items: [PlanItem]) -> Date? {
        items.filter(\.pending).compactMap(\.remindAt).min()
    }

    /// Finished to-dos from before today, for clearing.
    public static func stale(_ items: [PlanItem], now: Date, calendar: Calendar = .current) -> [UUID] {
        items.filter { $0.kind == .todo && $0.isDone && !calendar.isDate($0.doneAt!, inSameDayAs: now) }.map(\.id)
    }

    /// To-dos waiting for you to come back to an app. Made in that app a moment ago doesn't count as coming back.
    public static func waiting(_ items: [PlanItem], for app: String, now: Date) -> [PlanItem] {
        items.filter { $0.kind == .todo && !$0.isDone && $0.whenApp == app && now.timeIntervalSince($0.edited) >= 60 }
    }

    /// Today in order: what is late or due today, soonest first. Anything without a time is left to To-dos.
    public static func today(_ items: [PlanItem], now: Date, calendar: Calendar = .current) -> [PlanItem] {
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        return items.filter { $0.remindAt.map { $0 < end } ?? false && ($0.kind == .todo ? !$0.isDone : $0.remember != nil) }.sorted { $0.remindAt! < $1.remindAt! }
    }

    /// Find by id prefix (4+ characters) or case-insensitive title (exact, then prefix).
    public static func find(_ query: String, in items: [PlanItem]) -> PlanItem? {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return nil }
        if q.count >= 4, let hit = items.first(where: { $0.id.uuidString.lowercased().hasPrefix(q) }) { return hit }
        return items.first { $0.title.lowercased() == q } ?? items.first { $0.title.lowercased().hasPrefix(q) }
    }
}

// MARK: - The add line

/// Pulls a reminder out of a line like `call mum tomorrow 4pm` → ("call mum", tomorrow 16:00).
///
/// Recognised, anywhere in the line: `today`, `tonight`, `tomorrow`/`tmrw`, weekdays (`fri`,
/// `on friday`), clock times (`4pm`, `4:30`, `16:00`, or any hour after `at`/`by`), and
/// durations after `in` with a unit (`in 20m`, `in 2 hours`). A bare number is never a time,
/// so `read 20 pages` stays a title. A day alone means 9:00 (tonight: 20:00); if that has
/// passed, an hour from now.
public enum PlanInput {
    public static func parse(_ line: String, now: Date, calendar: Calendar = .current) -> (title: String, remindAt: Date?) {
        let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
        let keys = words.map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ",.;!?")) }
        for i in keys.indices {
            guard let m = match(keys, at: i), let date = resolve(m, now: now, calendar: calendar) else { continue }
            var rest = words
            rest.removeSubrange(i..<m.end)
            let title = rest.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,;-–—"))
            return (title.isEmpty ? line.trimmingCharacters(in: .whitespaces) : title, date)
        }
        return (line.trimmingCharacters(in: .whitespaces), nil)
    }

    enum Day: Equatable { case today, tonight, tomorrow, weekday(Int) }

    struct Match: Equatable {
        var end: Int
        var day: Day?
        var clock: (hour: Int, minute: Int, ambiguous: Bool)?
        var duration: TimeInterval?
        static func == (a: Match, b: Match) -> Bool { a.end == b.end && a.day == b.day && a.duration == b.duration }
    }

    static func match(_ w: [String], at i: Int) -> Match? {
        // in 20m, in 2 hours, in 1h30
        if w[i] == "in" {
            for k in stride(from: min(w.count, i + 4), to: i + 1, by: -1) {
                let text = w[(i + 1)..<k].joined(separator: " ")
                if text.contains(where: \.isLetter), case .duration(let t)? = TimeInput.parse(text) {
                    return Match(end: k, duration: t)
                }
            }
            return nil
        }
        if let (day, j, weak) = day(w, at: i) {
            var m = Match(end: j, day: day)
            if let (c, k) = clock(w, at: j) { m.clock = c; m.end = k }
            return weak && m.clock == nil ? nil : m
        }
        if let (c, j) = clock(w, at: i) {
            var m = Match(end: j, clock: c)
            if let (day, k, _) = day(w, at: j) { m.day = day; m.end = k }
            return m
        }
        return nil
    }

    private static let weekdays: [String: Int] = [
        "sun": 1, "sunday": 1, "mon": 2, "monday": 2, "tue": 3, "tues": 3, "tuesday": 3,
        "wed": 4, "weds": 4, "wednesday": 4, "thu": 5, "thur": 5, "thurs": 5, "thursday": 5,
        "fri": 6, "friday": 6, "sat": 7, "saturday": 7,
    ]

    /// `weak`: "sat" and "sun" are ordinary words too ("SAT prep", "sun cream"), so on their
    /// own they count only with "on" before them or a time after them.
    private static func day(_ w: [String], at i: Int) -> (Day, Int, weak: Bool)? {
        var j = i
        if j < w.count, ["on", "this", "by"].contains(w[j]) { j += 1 }
        guard j < w.count else { return nil }
        switch w[j] {
        case "today": return (.today, j + 1, false)
        case "tonight": return (.tonight, j + 1, false)
        case "tomorrow", "tmrw", "tmr", "tomorow": return (.tomorrow, j + 1, false)
        default:
            guard let d = weekdays[w[j]] else { return nil }
            return (.weekday(d), j + 1, j == i && ["sat", "sun"].contains(w[j]))
        }
    }

    private static func clock(_ w: [String], at i: Int) -> ((hour: Int, minute: Int, ambiguous: Bool), Int)? {
        var j = i
        let connector = j < w.count && ["at", "by", "@"].contains(w[j])
        if connector { j += 1 }
        guard j < w.count else { return nil }
        // `4 pm` as two words
        var text = w[j], end = j + 1
        if end < w.count, ["am", "pm", "a.m.", "p.m."].contains(w[end]) {
            text += w[end].replacingOccurrences(of: ".", with: "")
            end += 1
        }
        guard text.first?.isNumber == true,
              case let .clock(hour, minute, ambiguous)? = TimeInput.parse((connector ? "at " : "") + text)
        else { return nil }
        return ((hour, minute, ambiguous), end)
    }

    static func resolve(_ m: Match, now: Date, calendar: Calendar) -> Date? {
        if let t = m.duration { return now.addingTimeInterval(t) }
        let fallback = now.addingTimeInterval(3600)

        guard let day = m.day else {
            guard let c = m.clock else { return nil }
            return TimeInput.clock(hour: c.hour, minute: c.minute, ambiguous: c.ambiguous).endDate(after: now, calendar: calendar)
        }

        let today = calendar.startOfDay(for: now)
        func at(_ date: Date, _ h: Int, _ min: Int) -> Date {
            calendar.date(bySettingHour: h, minute: min, second: 0, of: date)!
        }
        // An ambiguous hour on a named day: evenings for "tonight", afternoons for 1–6.
        func hour(_ c: (hour: Int, minute: Int, ambiguous: Bool), evening: Bool) -> Int {
            guard c.ambiguous, c.hour < 12 else { return c.hour }
            return evening || (1...6).contains(c.hour) ? c.hour + 12 : c.hour
        }

        switch day {
        case .today, .tonight:
            let evening = day == .tonight
            if let c = m.clock {
                if c.ambiguous && !evening {
                    return TimeInput.clock(hour: c.hour, minute: c.minute, ambiguous: true).endDate(after: now, calendar: calendar)
                }
                let d = at(today, hour(c, evening: evening), c.minute)
                return d > now ? d : fallback
            }
            let d = at(today, evening ? 20 : 9, 0)
            return d > now ? d : fallback
        case .tomorrow:
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
            return m.clock.map { at(tomorrow, hour($0, evening: false), $0.minute) } ?? at(tomorrow, 9, 0)
        case .weekday(let wd):
            for offset in 0...7 {
                let date = calendar.date(byAdding: .day, value: offset, to: today)!
                guard calendar.component(.weekday, from: date) == wd else { continue }
                let d = m.clock.map { at(date, hour($0, evening: false), $0.minute) } ?? at(date, 9, 0)
                if d > now { return d }
            }
            return nil
        }
    }
}
