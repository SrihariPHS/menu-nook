import Foundation

/// A reminder in Apple Reminders, as Plan sees it.
public struct LinkedReminder: Equatable, Sendable {
    public var id: String
    public var title: String
    public var due: Date?
    public var done: Date?
    public var notes: String
    public var modified: Date?

    public init(id: String, title: String, due: Date? = nil, done: Date? = nil, notes: String = "", modified: Date? = nil) {
        self.id = id; self.title = title; self.due = due; self.done = done; self.notes = notes; self.modified = modified
    }
}

/// An event in Apple Calendar that a timed to-do put there.
public struct LinkedEvent: Equatable, Sendable {
    public var start: Date
    public var modified: Date?
    public init(start: Date, modified: Date? = nil) { self.start = start; self.modified = modified }
}

/// How Plan's to-dos and Apple's Reminders and Calendar agree. Pure, so it's tested; the app's
/// EventKit bridge only reads, applies and writes. Whichever side changed last wins.
public enum PlanSync {
    /// To-dos to write to Reminders: new ones (no link yet) and ones changed in Nook since.
    public struct RemindersPlan: Equatable, Sendable {
        public var items: [PlanItem]
        public var push: [UUID]
        public var changed: Bool
    }

    /// Takes in what Reminders holds for Nook's list. A linked to-do whose reminder is gone was
    /// deleted there, so it goes here too. Unlinked open reminders arrive as new to-dos.
    public static func reminders(_ items: [PlanItem], remote: [LinkedReminder]) -> RemindersPlan {
        let byID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [PlanItem] = []
        var push: [UUID] = []
        var changed = false
        for var item in items {
            guard item.kind == .todo else { out.append(item); continue }
            guard let link = item.reminderID else { push.append(item.id); out.append(item); continue }
            guard let r = byID[link] else { changed = true; continue }
            if !same(item, r) {
                if let m = r.modified, m > item.edited {
                    apply(r, to: &item)
                    changed = true
                } else {
                    push.append(item.id)
                }
            }
            out.append(item)
        }
        let linked = Set(items.compactMap(\.reminderID))
        for r in remote where r.done == nil && !linked.contains(r.id) {
            var item = PlanItem(kind: .todo, title: r.title, remindAt: r.due, now: r.modified ?? .now)
            item.body = r.notes
            item.reminderID = r.id
            out.append(item)
            changed = true
        }
        return RemindersPlan(items: out, push: push, changed: changed)
    }

    /// Whether a to-do and its reminder say the same thing (times to the minute).
    public static func same(_ item: PlanItem, _ r: LinkedReminder) -> Bool {
        item.title == r.title && item.body == r.notes && (item.doneAt != nil) == (r.done != nil) && sameMinute(item.remindAt, r.due)
    }

    static func apply(_ r: LinkedReminder, to item: inout PlanItem) {
        item.title = r.title
        item.body = r.notes
        if (item.doneAt != nil) != (r.done != nil) { item.doneAt = r.done }
        if !sameMinute(item.remindAt, r.due) { item.setRemind(r.due) }
    }

    public static func sameMinute(_ a: Date?, _ b: Date?) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case let (a?, b?): abs(a.timeIntervalSince(b)) < 60
        default: false
        }
    }

    /// What to do about one to-do and the calendar.
    public enum EventStep: Equatable, Sendable {
        case none
        /// Write (create or move) the event to match the to-do.
        case write
        /// Its event is no longer wanted: delete it and forget the link.
        case remove
        /// The event was moved in Calendar: take its time.
        case takeTime(Date)
        /// The event was deleted in Calendar: the to-do loses its time too.
        case dropTime
    }

    /// Timed to-dos go on the calendar; `remote` is the linked event as it is now (nil: gone).
    public static func event(for item: PlanItem, remote: LinkedEvent?) -> EventStep {
        let wanted = item.kind == .todo && item.remindAt != nil
        guard item.eventID != nil else { return wanted ? .write : .none }
        guard wanted else { return .remove }
        guard let remote else { return .dropTime }
        if sameMinute(item.remindAt, remote.start) { return .none }
        if let m = remote.modified, m > item.edited { return .takeTime(remote.start) }
        return .write
    }
}
