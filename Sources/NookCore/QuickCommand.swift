import Foundation

/// What a line typed into the open notch means. Typing needs no mode: a length starts a timer, a
/// link floats, a tool's name opens it, and anything else is a to-do.
public enum QuickCommand: Equatable, Sendable {
    case timer(TimeInput, name: String)
    case link(URL)
    case tool(String)
    case note(String)
    /// A note that comes back until it sticks.
    case remember(String)
    case todo(title: String, at: Date?)
    /// Remind me about what is in front of me; the rest says when, if it does.
    case about(String)
    case study(String)
    case message(UUID, text: String)

    /// `tools`: names and aliases (lowercased) to ids, best match first.
    public static func parse(_ raw: String, tools: [(name: String, id: String)], people: [Person] = [], now: Date,
                             calendar: Calendar = .current) -> QuickCommand? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let url = FloatURL.pastedLink(text) { return .link(url) }
        let lower = text.lowercased()
        for prefix in ["note ", "note: "] where lower.hasPrefix(prefix) {
            let body = text.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            if !body.isEmpty { return .note(body) }
        }
        for prefix in ["remind me about this", "remind me of this", "remind this"] where lower == prefix || lower.hasPrefix(prefix + " ") {
            return .about(text.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces))
        }
        for prefix in ["study ", "study: "] where lower.hasPrefix(prefix) {
            let rest = text.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            // "study for the test tomorrow" is something to do, not something to start.
            if PlanInput.parse(rest, now: now, calendar: calendar).remindAt == nil { return .study(rest) }
        }
        for prefix in ["message ", "text ", "msg ", "tell "] where lower.hasPrefix(prefix) {
            if let hit = People.find(String(text.dropFirst(prefix.count)), in: people) { return .message(hit.person.id, text: hit.text) }
        }
        for prefix in ["remember ", "remember: "] where lower.hasPrefix(prefix) && !lower.hasPrefix("remember to ") {
            let body = text.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            if !body.isEmpty { return .remember(body) }
        }
        for prefix in ["todo ", "task ", "todo: ", "task: "] where lower.hasPrefix(prefix) {
            return todo(String(text.dropFirst(prefix.count)), now: now, calendar: calendar)
        }
        // "25m tea", "timer 25m", "3:30pm call". A bare number is a count in a sentence, not a length.
        let timed = lower.hasPrefix("timer ") ? String(text.dropFirst(6)) : text
        if let (input, name) = TimeInput.parseLeading(timed),
           lower.hasPrefix("timer ") || timed.first?.isNumber == true && !isBareNumber(timed, name: name) {
            return .timer(input, name: name)
        }
        if let exact = tools.first(where: { $0.name == lower }) { return .tool(exact.id) }
        if lower.count >= 2, !lower.contains(" "), let hit = tools.first(where: { $0.name.hasPrefix(lower) }) { return .tool(hit.id) }
        return todo(text, now: now, calendar: calendar)
    }

    private static func todo(_ text: String, now: Date, calendar: Calendar) -> QuickCommand? {
        let parsed = PlanInput.parse(text, now: now, calendar: calendar)
        guard !parsed.title.isEmpty else { return nil }
        return .todo(title: parsed.title, at: parsed.remindAt)
    }

    /// "3 eggs" is a to-do; "3" and "3m eggs" are timers.
    private static func isBareNumber(_ text: String, name: String) -> Bool {
        guard !name.isEmpty, let first = text.split(separator: " ").first else { return false }
        return first.allSatisfy(\.isNumber)
    }
}
