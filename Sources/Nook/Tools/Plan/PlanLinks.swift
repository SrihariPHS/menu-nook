import AppKit
import EventKit
import NookCore
import SwiftUI

/// One of today's events, for the agenda above Plan's list.
struct AgendaEvent: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let color: Color
    /// Its call, if it has one.
    var join: URL? = nil
    /// From a little before it starts until it ends.
    var joinsNow: URL? { start.timeIntervalSinceNow < 15 * 60 && end > .now ? join : nil }
}

/// Plan's connections to Apple Reminders and Calendar. All opt-in (Settings › Plan, or the tour).
///
/// Battery: with every connection off, none of this exists: no EventKit store, no observers, no
/// permission prompts. With one on, Nook does nothing until EventKit says something changed (or
/// Plan does). The agenda keeps one wall-clock timer, for when its first shown event ends.
/// The rules for who wins live in `PlanSync` (NookCore), where they're tested.
@Observable
final class PlanLinks {
    private(set) var agenda: [AgendaEvent] = []
    /// Why a connection was turned back off (macOS said no), shown in Settings.
    private(set) var problem: String?

    @ObservationIgnored private weak var plan: PlanTool?
    @ObservationIgnored private var store: EKEventStore?
    @ObservationIgnored private var storeObserver: NSObjectProtocol?
    @ObservationIgnored private var prefsObserver: NSObjectProtocol?
    @ObservationIgnored private var applied: [Bool] = [false, false, false]
    @ObservationIgnored private var syncWork: DispatchWorkItem?
    @ObservationIgnored private var agendaTimer: DispatchSourceTimer?
    /// Set while Plan takes in changes from Reminders or Calendar, so that save doesn't sync back.
    @ObservationIgnored private(set) var applying = false

    private var reminders: Bool { Pref.bool(Pref.planReminders) }
    private var calendar: Bool { Pref.bool(Pref.planCalendar) }
    private var showAgenda: Bool { Pref.bool(Pref.planAgenda) }

    func start(_ plan: PlanTool) {
        self.plan = plan
        prefsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.prefsChanged() }
        }
        prefsChanged()
    }

    // MARK: Turning on and off

    private func prefsChanged() {
        let want = [reminders, calendar, showAgenda]
        guard want != applied else { return }
        let was = applied
        applied = want
        guard want.contains(true) else { return tearDown() }
        let store = self.store ?? EKEventStore()
        self.store = store
        if storeObserver == nil {
            storeObserver = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncSoon() }
            }
        }
        problem = nil
        if want[0], !was[0] { ask(.reminder, pref: Pref.planReminders) }
        if (want[1] && !was[1]) || (want[2] && !was[2]) { ask(.event, pref: want[1] && !was[1] ? Pref.planCalendar : Pref.planAgenda) }
        if !want[2] { setAgenda([]) }
        syncSoon(0)
    }

    /// macOS asks once; after that it answers at once. A no turns the connection back off.
    private func ask(_ type: EKEntityType, pref: String) {
        guard let store else { return }
        if Self.allowed(type) { return }
        let done: @Sendable (Bool, (any Error)?) -> Void = { [weak self] granted, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if granted { return self.syncSoon(0) }
                    self.problem = type == .reminder
                        ? "Nook isn't allowed to use Reminders. Allow it in System Settings › Privacy & Security › Reminders, then turn this on again."
                        : "Nook isn't allowed to use Calendar. Allow it in System Settings › Privacy & Security › Calendars, then turn this on again."
                    UserDefaults.standard.set(false, forKey: pref)
                    if type == .event { UserDefaults.standard.set(false, forKey: pref == Pref.planCalendar ? Pref.planAgenda : Pref.planCalendar) }
                }
            }
        }
        if type == .reminder { store.requestFullAccessToReminders(completion: done) } else { store.requestFullAccessToEvents(completion: done) }
    }

    static func allowed(_ type: EKEntityType) -> Bool { EKEventStore.authorizationStatus(for: type) == .fullAccess }

    private func tearDown() {
        if let storeObserver { NotificationCenter.default.removeObserver(storeObserver) }
        storeObserver = nil
        syncWork?.cancel()
        syncWork = nil
        store = nil
        setAgenda([])
    }

    // MARK: Syncing

    /// Plan changed, or EventKit did: catch up once things settle. No-op with everything off.
    func syncSoon(_ delay: Double = 0.8) {
        guard store != nil, !applying else { return }
        syncWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.sync() }
        syncWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func sync() {
        guard let store else { return }
        if reminders, Self.allowed(.reminder), let list = nookCalendar(.reminder, in: store) {
            let listID = list.calendarIdentifier
            store.fetchReminders(matching: store.predicateForReminders(in: [list])) { [weak self] found in
                // Nil means the fetch failed: never read that as "everything was deleted".
                guard let found else { return }
                let remote = found.map {
                    LinkedReminder(id: $0.calendarItemIdentifier, title: $0.title ?? "", due: Self.due($0),
                                   done: $0.isCompleted ? ($0.completionDate ?? .now) : nil, notes: $0.notes ?? "",
                                   modified: $0.lastModifiedDate)
                }
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.takeReminders(remote, listID: listID) } }
            }
        }
        if calendar, Self.allowed(.event), let cal = nookCalendar(.event, in: store) { syncEvents(cal, store) }
        if showAgenda, Self.allowed(.event) { loadAgenda(store) }
    }

    private func takeReminders(_ remote: [LinkedReminder], listID: String) {
        guard let plan, let store, reminders, let list = store.calendar(withIdentifier: listID) else { return }
        let result = PlanSync.reminders(plan.items, remote: remote)
        if result.changed { taking { plan.takeSynced(result.items) } }
        let alarm = Pref.bool(Pref.planRemindersAlarm)
        for id in result.push {
            guard let item = plan.item(id) else { continue }
            let r = item.reminderID.flatMap { store.calendarItem(withIdentifier: $0) as? EKReminder } ?? EKReminder(eventStore: store)
            if r.calendar == nil { r.calendar = list }
            r.title = item.title
            r.notes = item.body.isEmpty ? nil : item.body
            r.dueDateComponents = item.remindAt.map { Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: $0) }
            // Nook alerts on this Mac itself; Reminders' own alert is for your other devices.
            r.alarms = alarm ? item.remindAt.map { [EKAlarm(absoluteDate: $0)] } : nil
            if r.isCompleted != item.isDone { r.isCompleted = item.isDone }
            r.url = Self.link(item.id)
            do {
                try store.save(r, commit: true)
                if item.reminderID != r.calendarItemIdentifier { taking { plan.setLink(id) { $0.reminderID = r.calendarItemIdentifier } } }
            } catch {
                problem = "Couldn't save “\(item.title)” to Reminders: \(error.localizedDescription)"
            }
        }
    }

    private func syncEvents(_ cal: EKCalendar, _ store: EKEventStore) {
        guard let plan else { return }
        let minutes = max(5, UserDefaults.standard.integer(forKey: Pref.planStartMinutes))
        var wrote = false
        for item in plan.items where item.kind == .todo && (item.remindAt != nil || item.eventID != nil) {
            let event = item.eventID.flatMap { store.event(withIdentifier: $0) }
            switch PlanSync.event(for: item, remote: event.map { LinkedEvent(start: $0.startDate, modified: $0.lastModifiedDate) }) {
            case .none: break
            case .write:
                guard let start = item.remindAt else { continue }
                let e = event ?? EKEvent(eventStore: store)
                if e.calendar == nil { e.calendar = cal }
                e.title = item.title
                e.notes = item.body.isEmpty ? nil : item.body
                e.startDate = start
                e.endDate = start.addingTimeInterval(Double(minutes) * 60)
                e.url = Self.link(item.id)
                if (try? store.save(e, span: .thisEvent, commit: false)) != nil {
                    wrote = true
                    if item.eventID != e.eventIdentifier { taking { plan.setLink(item.id) { $0.eventID = e.eventIdentifier } } }
                }
            case .remove:
                if let event { try? store.remove(event, span: .thisEvent, commit: false); wrote = true }
                taking { plan.setLink(item.id) { $0.eventID = nil } }
            case .takeTime(let date):
                taking { plan.update(item.id) { $0.setRemind(date) } }
            case .dropTime:
                taking { plan.update(item.id) { $0.setRemind(nil); $0.eventID = nil } }
            }
        }
        if wrote { try? store.commit() }
    }

    /// A to-do deleted in Nook goes from Reminders and Calendar too.
    func removed(_ item: PlanItem) {
        guard let store else { return }
        if reminders, let id = item.reminderID, let r = store.calendarItem(withIdentifier: id) as? EKReminder {
            try? store.remove(r, commit: true)
        }
        if calendar, let id = item.eventID, let e = store.event(withIdentifier: id) {
            try? store.remove(e, span: .thisEvent, commit: true)
        }
    }

    private func taking(_ change: () -> Void) {
        applying = true
        change()
        applying = false
    }

    // MARK: Nook's own list and calendar

    /// The "Nook" list in Reminders, or "Nook" calendar, made on first use. Remembered by id, so
    /// renaming it is fine. If it had to be made again, old links point nowhere: forget them
    /// (otherwise they'd read as "deleted there" and take the to-dos with them).
    private func nookCalendar(_ type: EKEntityType, in store: EKEventStore) -> EKCalendar? {
        let key = type == .reminder ? Pref.planRemindersList : Pref.planCalendarID
        if let id = UserDefaults.standard.string(forKey: key), let found = store.calendar(withIdentifier: id) { return found }
        let cal = EKCalendar(for: type, eventStore: store)
        cal.title = "Nook"
        cal.cgColor = NSColor.systemGreen.cgColor
        let source = type == .reminder ? store.defaultCalendarForNewReminders()?.source : store.defaultCalendarForNewEvents?.source
        guard let source else { return nil }
        cal.source = source
        do { try store.saveCalendar(cal, commit: true) } catch {
            problem = "Couldn't make a Nook \(type == .reminder ? "list in Reminders" : "calendar"): \(error.localizedDescription)"
            return nil
        }
        UserDefaults.standard.set(cal.calendarIdentifier, forKey: key)
        taking { plan?.forgetLinks(type == .reminder ? \.reminderID : \.eventID) }
        return cal
    }

    // MARK: Agenda

    /// What's left of today on your other calendars (Nook's own holds your to-dos already).
    private func loadAgenda(_ store: EKEventStore) {
        let now = Date.now
        let end = Calendar.current.startOfDay(for: now).addingTimeInterval(86_400)
        let skip = UserDefaults.standard.string(forKey: Pref.planCalendarID)
        let events = store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil))
            .filter { !$0.isAllDay && $0.endDate > now && $0.calendar.calendarIdentifier != skip && $0.status != .canceled }
            .sorted { $0.startDate < $1.startDate }
            .prefix(3)
            .map { AgendaEvent(id: $0.eventIdentifier ?? UUID().uuidString, title: $0.title ?? "Event", start: $0.startDate, end: $0.endDate,
                               color: Color(cgColor: $0.calendar.cgColor ?? NSColor.systemBlue.cgColor), join: MeetingLink.find(in: [$0.url?.absoluteString, $0.location, $0.notes])) }
        setAgenda(Array(events))
    }

    private func setAgenda(_ events: [AgendaEvent]) {
        if events != agenda { withAnimation(Motion.layout) { agenda = events } }
        agendaTimer?.cancel()
        agendaTimer = nil
        // Wake once: when the first event shown ends (or at midnight), to move the list on.
        guard showAgenda, store != nil else { return }
        let midnight = Calendar.current.startOfDay(for: .now).addingTimeInterval(86_400)
        let next = min(events.first?.end ?? midnight, midnight)
        let src = DispatchSource.makeTimerSource(queue: .main)
        src.schedule(wallDeadline: .now() + max(1, next.timeIntervalSinceNow), leeway: .seconds(30))
        src.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.syncSoon(0) } }
        src.resume()
        agendaTimer = src
    }

    static func join(_ url: URL) {
        AppModel.shared.notch.hide()
        NSWorkspace.shared.open(url)
    }

    static func openInCalendar(_ event: AgendaEvent) {
        let id = event.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        if let url = URL(string: "ical://ekevent/\(id)?method=show&options=more") { NSWorkspace.shared.open(url) }
    }

    // MARK: Helpers

    static func link(_ id: UUID) -> URL? { URL(string: "nook://plan/open?arg=\(id.uuidString)") }

    /// A date-only reminder lands at 9:00, like Plan's own day-only times.
    nonisolated static func due(_ r: EKReminder) -> Date? {
        guard var c = r.dueDateComponents else { return nil }
        if c.hour == nil { c.hour = 9; c.minute = 0 }
        return Calendar.current.date(from: c)
    }

    var debugLines: [String] {
        ["links reminders=\(reminders) calendar=\(calendar) agenda=\(showAgenda) store=\(store != nil)",
         "access reminders=\(EKEventStore.authorizationStatus(for: .reminder).rawValue) events=\(EKEventStore.authorizationStatus(for: .event).rawValue)",
         "agenda \(agenda.map(\.title))", "problem \(problem ?? "-")"]
    }
}
