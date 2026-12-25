import AppKit
import NookCore
import SwiftUI
#if !PORT
import UserNotifications
#endif

/// Quick notes and to-dos that can grow into longer ones (docs/superpowers/specs/2026-12-04-plan-tool-design.md).
///
/// Battery: one wall-clock DispatchSourceTimer for the next reminder, nothing else. Each
/// reminder is also a scheduled system notification, so it arrives if Nook isn't running.
@Observable
final class PlanTool: NookTool {
    let id = "plan"
    let name = "Plan"
    let symbol = "checklist"
    var tint: Color { .green }

    private(set) var items: [PlanItem] = []
    /// Which of the page's two boxes typing goes to.
    private(set) var tab: PlanItem.Kind = .todo
    func show(_ kind: PlanItem.Kind) { tab = kind }
    /// The row that's open in place.
    var expanded: UUID?
    /// Just ticked: kept in place for a moment so you see the tick before it moves.
    private(set) var settling: Set<UUID> = []
    /// Last deletion, offered back for a few seconds.
    private(set) var undo: PlanItem?

    var badge: String? {
        let n = Plan.badgeCount(items, now: .now)
        return n > 0 ? "\(n)" : nil
    }

    @ObservationIgnored private let store = JSONStore<PlanState>.appSupport("plan")
    @ObservationIgnored private var fireSource: DispatchSourceTimer?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    @ObservationIgnored private var appObserver: NSObjectProtocol?
    @ObservationIgnored private var saveWork: DispatchWorkItem?
    @ObservationIgnored private var undoWork: DispatchWorkItem?
    @ObservationIgnored private var scheduled: Set<String> = []
    /// Latest tick per row, so only the last of several quick ticks lets it move.
    @ObservationIgnored private var settleTokens: [UUID: UUID] = [:]
    @ObservationIgnored let windows = PlanWindows()
    /// Reminders and Calendar (opt-in; nothing runs while they're off).
    @ObservationIgnored let links = PlanLinks()

    var timer: TimerTool? { AppModel.shared.tool("timer") as? TimerTool }
    private var keepDone: Bool { FinishedTodos.current(Pref.planFinished) == .keep }

    // MARK: Lifecycle

    func start() {
        switch store.load() {
        case .loaded(let saved): items = saved.items
        case .corrupt(let moved): timer?.alerts.notice("Nook couldn't read its Plan file, so it started fresh. The old file is at \(moved.path).")
        case .missing: break
        }
        if !keepDone { items.removeAll { Plan.stale([$0], now: .now).contains($0.id) } }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.reschedule() } }
        reschedule()
        syncNotifications()
        watchApps()
        links.start(self)
    }

    func willTerminate() { saveNow() }

    // MARK: Lists

    var todos: [PlanItem] {
        // A just-ticked row keeps its place for half a second.
        let view = items.map { item in
            var copy = item
            if settling.contains(item.id) { copy.doneAt = nil }
            return copy
        }
        let order = Plan.todos(view, now: .now, keepDone: keepDone)
        guard !settling.isEmpty else { return order }
        // As it is, finished or not: only its place is kept.
        return order.map { item in settling.contains(item.id) ? self.item(item.id) ?? item : item }
    }

    var notes: [PlanItem] { Plan.notes(items) }

    /// The next to-do due today that isn't already being worked on (Timer panel's Up next).
    var upNext: PlanItem? {
        let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: .now))!
        return todos.first { !$0.isDone && ($0.remindAt.map { $0 < end } ?? false) && timer?.linked(to: $0.id) == nil }
    }

    func item(_ id: UUID) -> PlanItem? { items.first { $0.id == id } }

    // MARK: Changes

    /// The add line. Time words become a reminder. Returns the new item.
    @discardableResult
    func add(_ line: String, kind: PlanItem.Kind, parse: Bool = true) -> PlanItem? {
        let parsed = parse ? PlanInput.parse(line, now: .now) : (title: line.trimmingCharacters(in: .whitespacesAndNewlines), remindAt: nil)
        guard !parsed.title.isEmpty else { return nil }
        let item = PlanItem(kind: kind, title: parsed.title, remindAt: parsed.remindAt, now: .now)
        withAnimation(Motion.pop) { items.append(item) }
        changed(reminders: item.remindAt != nil)
        return item
    }

    /// Text edits save after a short pause; everything else saves at once.
    func update(_ id: UUID, typing: Bool = false, _ change: (inout PlanItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        let before = items[i].remindAt
        change(&items[i])
        items[i].edited = .now
        if typing { saveSoon() } else { changed(reminders: items[i].remindAt != before) }
    }

    func binding<V>(_ id: UUID, _ path: WritableKeyPath<PlanItem, V>, fallback: V) -> Binding<V> {
        Binding(get: { self.item(id)?[keyPath: path] ?? fallback },
                set: { v in self.update(id, typing: true) { $0[keyPath: path] = v } })
    }

    func toggleDone(_ id: UUID) {
        guard let current = item(id) else { return }
        let finishing = !current.isDone
        settling.insert(id)
        update(id) { $0.toggleDone(now: .now) }
        if finishing {
            Haptic.tick(major: true)
            if let t = timer?.linked(to: id) { timer?.stop(t.id) }
        }
        let token = UUID()
        settleTokens[id] = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, settleTokens[id] == token else { return }
            settleTokens[id] = nil
            withAnimation(Motion.layout) { _ = self.settling.remove(id) }
        }
    }

    func delete(_ id: UUID) {
        guard let gone = item(id) else { return }
        withAnimation(Motion.exit) {
            items.removeAll { $0.id == id }
            if expanded == id { expanded = nil }
            undo = gone
        }
        windows.close(id)
        if let t = timer?.linked(to: id) { timer?.stop(t.id) }
        links.removed(gone)
        changed(reminders: true)
        undoWork?.cancel()
        let work = DispatchWorkItem { [weak self] in withAnimation(Motion.exit) { self?.undo = nil } }
        undoWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    func restoreUndo() {
        guard let back = undo else { return }
        undoWork?.cancel()
        withAnimation(Motion.pop) {
            items.append(back)
            undo = nil
        }
        changed(reminders: true)
    }

    func toggleExpanded(_ id: UUID) {
        withAnimation(Motion.pop) { expanded = expanded == id ? nil : id }
    }

    func remind(_ id: UUID, at date: Date?) { update(id) { $0.setRemind(date) } }

    func snooze(_ id: UUID) {
        let minutes = max(1, UserDefaults.standard.integer(forKey: Pref.planSnooze))
        update(id) { $0.snooze(Double(minutes) * 60, now: .now) }
    }

    func revised(_ id: UUID) {
        Haptic.tick(major: true)
        update(id) { $0.revised(now: .now) }
    }

    func setRemembering(_ id: UUID, _ on: Bool) {
        update(id) { on ? $0.startRemembering(now: .now) : $0.stopRemembering() }
    }

    /// Start a timer on this to-do, named after it.
    func startTimer(_ id: UUID) {
        guard let item = item(id), let timer, timer.linked(to: id) == nil else { return }
        let minutes = max(1, UserDefaults.standard.integer(forKey: Pref.planStartMinutes))
        timer.add(seconds: Double(minutes) * 60, name: item.title, link: id)
    }

    func clearFinished() {
        let gone = items.filter { $0.kind == .todo && $0.isDone }
        guard !gone.isEmpty else { return }
        withAnimation(Motion.exit) { items.removeAll { $0.kind == .todo && $0.isDone } }
        changed(reminders: false)
        AppModel.shared.notch.removed("Cleared") { [weak self] in
            guard let self else { return }
            items += gone.filter { item in !self.items.contains { $0.id == item.id } }
            changed(reminders: false)
        }
    }

    // MARK: Steps

    func addStep(_ id: UUID, _ text: String) {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        withAnimation(Motion.pop) { update(id) { $0.steps.append(PlanStep(text: t)) } }
    }

    func toggleStep(_ id: UUID, _ step: UUID) {
        update(id) { item in
            if let i = item.steps.firstIndex(where: { $0.id == step }) { item.steps[i].done.toggle() }
        }
    }

    func removeStep(_ id: UUID, _ step: UUID) {
        withAnimation(Motion.exit) { update(id) { $0.steps.removeAll { $0.id == step } } }
    }

    // MARK: Reminders and Calendar

    /// Plan as it now stands after taking in changes made in Reminders.
    func takeSynced(_ new: [PlanItem]) {
        withAnimation(Motion.layout) { items = new }
        changed(reminders: true)
    }

    /// Records a link to a reminder or event. Not an edit, so `edited` stays.
    func setLink(_ id: UUID, _ change: (inout PlanItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
        saveNow()
    }

    func forgetLinks(_ path: WritableKeyPath<PlanItem, String?>) {
        for i in items.indices { items[i][keyPath: path] = nil }
        saveNow()
    }

    // MARK: Saving

    private func changed(reminders: Bool) {
        saveNow()
        if reminders {
            reschedule()
            syncNotifications()
        }
        watchApps()
        AppModel.shared.status.refresh()
    }

    private func saveSoon() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        do { try store.save(PlanState(items: items)) } catch { timer?.alerts.notice("Couldn't save Plan: \(error.localizedDescription)") }
        links.syncSoon()
    }

    // MARK: Reminders

    /// Announce anything due, then arm one timer for the next reminder.
    private func reschedule() {
        fireSource?.cancel()
        fireSource = nil
        let now = Date()
        var due: [PlanItem] = []
        for i in items.indices where items[i].pending && items[i].remindAt! <= now.addingTimeInterval(0.05) {
            items[i].notified = items[i].remindAt
            due.append(items[i])
        }
        if !due.isEmpty {
            saveNow()
            AppModel.shared.status.refresh()
            for (n, item) in due.enumerated() where n < 3 { alert(item, late: now.timeIntervalSince(item.remindAt!) > 60) }
        }
        guard let next = Plan.nextFire(items) else { return }
        let src = DispatchSource.makeTimerSource(queue: .main)
        src.schedule(wallDeadline: .now() + max(0, next.timeIntervalSince(now)), leeway: Precision.leeway(.seconds(1)))
        src.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.reschedule() } }
        src.resume()
        fireSource = src
    }

    private func alert(_ item: PlanItem, late: Bool) {
        if Pref.bool(Pref.planSound), !late { NSSound(named: Pref.string(Pref.timerSoundName))?.play() }
        if Pref.bool(Pref.planGlow) { Alerts.glow(.green) }
        guard Pref.bool(Pref.planCard) else { return }
        let card: Alerts.Card
        if item.kind == .todo {
            let snooze = max(1, UserDefaults.standard.integer(forKey: Pref.planSnooze))
            let start = max(1, UserDefaults.standard.integer(forKey: Pref.planStartMinutes))
            card = .init(symbol: "checklist", tint: .green, title: item.title,
                         subtitle: late ? "Was due at \(Fmt.time(item.remindAt!))" : "Reminder · \(Fmt.time(item.remindAt!))",
                         actions: [.init(id: "snooze", title: "Snooze \(snooze)m"), item.about.map(Remind.opens) == true ? .init(id: "back", title: "Open") : .init(id: "start", title: "Start \(start)m"),
                                   .init(id: "done", title: "Done", prominent: true)])
        } else {
            let round = (item.remember ?? 0) + 1
            card = .init(symbol: "brain.head.profile", tint: .green, title: item.title,
                         subtitle: "Time to go over this again · \(round) of \(Plan.rememberDays.count)",
                         actions: [.init(id: "open", title: "Open"), .init(id: "later", title: "Later"),
                                   .init(id: "revised", title: "Revised", prominent: true)])
        }
        Alerts.card(card) { [weak self] action in
            self?.perform(NookCommand(tool: "plan", action: action, args: [item.id.uuidString]))
        }
    }

    // MARK: When you're back in an app

    /// Listens for apps coming forward only while a to-do is waiting for one.
    private func watchApps() {
        let space = NSWorkspace.shared.notificationCenter, wanted = items.contains { $0.whenApp != nil && !$0.isDone }
        if !wanted, let appObserver { space.removeObserver(appObserver); self.appObserver = nil }
        guard wanted, appObserver == nil else { return }
        appObserver = space.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated { if let id { self?.back(in: id) } }
        }
    }
    func back(in app: String, now: Date = .now) {
        for item in Plan.waiting(items, for: app, now: now).prefix(3) {
            // From here it is an ordinary reminder that is due, so it can be snoozed or ticked off like any other.
            update(item.id) { $0.whenApp = nil; $0.remindAt = now; $0.notified = now }
            if let due = self.item(item.id) { alert(due, late: false) }
        }
    }

    /// Scheduled system notifications for upcoming reminders (the 40 soonest; macOS keeps 64 per app).
    private func syncNotifications() {
        guard Bundle.main.isApp else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: Array(scheduled.union(items.map { "plan-\($0.id.uuidString)" })))
        scheduled = []
        guard Pref.bool(Pref.planBanner) else { return }
        let now = Date()
        let upcoming = items.filter { $0.pending && $0.remindAt! > now }.sorted { $0.remindAt! < $1.remindAt! }.prefix(40)
        guard !upcoming.isEmpty else { return }
        timer?.alerts.askPermission()
        for item in upcoming {
            let content = UNMutableNotificationContent()
            content.title = item.title
            content.body = item.kind == .todo
                ? (item.steps.isEmpty ? "Reminder" : "\(item.steps.count { $0.done }) of \(item.steps.count) steps done")
                : "Time to go over this again"
            content.categoryIdentifier = item.kind == .todo ? "plan-todo" : "plan-note"
            content.userInfo = ["tool": "plan", "id": item.id.uuidString]
            content.interruptionLevel = .timeSensitive
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, item.remindAt!.timeIntervalSince(now)), repeats: false)
            let rid = "plan-\(item.id.uuidString)"
            center.add(UNNotificationRequest(identifier: rid, content: content, trigger: trigger))
            scheduled.insert(rid)
        }
    }

    // MARK: Tool surface

    func click(from origin: NSRect?) {
        AppModel.shared.notch.flip(id)
    }

    func menu() -> NSMenu? {
        let notch = AppModel.shared.notch
        var items: [NSMenuItem] = [
            ClosureMenuItem("New to-do", symbol: "plus.circle") { self.show(.todo); notch.reveal(self.id, typing: true) },
            ClosureMenuItem("New note", symbol: "note.text.badge.plus") { self.show(.note); notch.reveal(self.id, typing: true) },
        ]
        if self.items.contains(where: { $0.kind == .todo && $0.isDone }) {
            items.append(.separator())
            items.append(ClosureMenuItem("Clear finished to-dos", symbol: "checkmark.circle") { self.clearFinished() })
        }
        return NSMenu(items: items)
    }

    func settings() -> AnyView { AnyView(PlanSettingsPage()) }

    // MARK: Commands

    func perform(_ cmd: NookCommand) {
        let action = cmd.action.lowercased()
        let notch = AppModel.shared.notch
        switch action {
        case "", "open":
            if let target = cmd.args.first.flatMap({ Plan.find($0, in: items) }) {
                show(target.kind)
                expanded = target.id
            }
            notch.reveal(id, typing: cmd.args.isEmpty)
            return
        case "today": notch.reveal(id); show(.todo); return
        case "about": Remind.about(Remind.inFront(), when: cmd.args.joined(separator: " ")); return
        case "add", "todo": add(cmd.args.joined(separator: " "), kind: .todo); return
        case "note": add(cmd.args.joined(separator: " "), kind: .note); return
        case "clear": clearFinished(); return
        case "reminders", "calendar", "agenda":
            let key = action == "reminders" ? Pref.planReminders : action == "calendar" ? Pref.planCalendar : Pref.planAgenda
            UserDefaults.standard.set(cmd.args.first == "on", forKey: key)
            return
        case "sync": links.syncSoon(0); return
        default: break
        }
        guard let query = cmd.args.first, let target = Plan.find(query, in: items) else { return }
        switch action {
        case "done": if !target.isDone { toggleDone(target.id) }
        case "undone": if target.isDone { toggleDone(target.id) }
        case "start": startTimer(target.id)
        case "back": if let about = target.about { Remind.open(about) }
        case "snooze", "later": snooze(target.id)
        case "revised": revised(target.id)
        case "remove", "delete": delete(target.id)
        case "pin": update(target.id) { $0.pinned.toggle() }
        case "remember": setRemembering(target.id, target.remember == nil)
        case "remind":
            let when = cmd.args.dropFirst().joined(separator: " ")
            remind(target.id, at: when == "off" ? nil : PlanInput.parse("x " + when, now: .now).remindAt)
        default: break
        }
    }

    func cli(_ cmd: NookCommand) -> CLIResult {
        let saved = store.load().value?.items ?? []
        let action = cmd.action.lowercased()
        #if PORT
        if ["reminders", "calendar", "agenda", "sync"].contains(action) { return .failure("Windows has no Reminders or Calendar for Nook to join. Plan keeps everything itself.") }
        #endif
        switch action {
        case "", "list", "ls", "todos", "notes":
            let kind: PlanItem.Kind = action == "notes" || cmd.args.first == "notes" ? .note : .todo
            let rows = kind == .todo ? Plan.todos(saved, now: .now, keepDone: true) : Plan.notes(saved)
            return .output(cmd.json ? Self.json(rows) : Self.table(rows, kind: kind))
        case "open": return .forward("")
        case "about": return .forward("Remind me about what’s in front.")
        case "today":
            let rows = Plan.today(saved, now: .now)
            return .output(cmd.json ? Self.json(rows) : rows.isEmpty ? "Nothing due today." : Self.table(rows, kind: .todo))
        case "clear": return .forward("Cleared finished to-dos")
        case "sync": return .forward("Syncing with Reminders and Calendar")
        case "reminders", "calendar", "agenda":
            guard let on = cmd.args.first, ["on", "off"].contains(on) else { return .failure("Usage: nook plan \(action) on|off") }
            let what = ["reminders": "Sync with Reminders", "calendar": "Timed to-dos on the calendar", "agenda": "Today's calendar in Plan"][action]!
            return .forward("\(what): \(on)", NookCommand(tool: id, action: action, args: [on]))
        case "add", "todo", "note":
            let text = cmd.args.joined(separator: " ")
            let parsed = PlanInput.parse(text, now: .now)
            guard !parsed.title.isEmpty else { return .failure("Nothing to add. Try: nook plan add call mum tomorrow 4pm") }
            let when = parsed.remindAt.map { " · \(Self.when($0))" } ?? ""
            return .forward("Added \(action == "note" ? "note" : "to-do"): \(parsed.title)\(when)",
                            NookCommand(tool: id, action: action == "note" ? "note" : "add", args: [text]))
        case "remind":
            // The title can be several words: take the longest start that names an item and
            // leaves a readable time.
            for k in stride(from: cmd.args.count - 1, through: 1, by: -1) {
                let query = cmd.args[..<k].joined(separator: " ")
                let when = cmd.args[k...].joined(separator: " ")
                guard let hit = Plan.find(query, in: saved) else { continue }
                if when == "off" { return .forward("Reminder removed: \(hit.title)", NookCommand(tool: id, action: "remind", args: [hit.id.uuidString, "off"])) }
                guard let date = PlanInput.parse("x " + when, now: .now).remindAt else { continue }
                return .forward("Reminder: \(hit.title) · \(Self.when(date))", NookCommand(tool: id, action: "remind", args: [hit.id.uuidString, when]))
            }
            return .failure("Usage: nook plan remind <id or title> <tomorrow 4pm|in 20m|off>")
        case "done", "undone", "start", "snooze", "later", "revised", "remove", "delete", "pin", "remember":
            let query = cmd.args.joined(separator: " ")
            guard let hit = Plan.find(query, in: saved) else { return .failure("Nothing matches '\(query)'. See: nook plan list") }
            return .forward("\(action.capitalized): \(hit.title)", NookCommand(tool: id, action: action, args: [hit.id.uuidString]))
        default:
            return .failure("Unknown: nook plan \(cmd.action). See: nook help")
        }
    }

    var cliUsage: [String] {
        [
            "nook plan [todos|notes] [--json]          list",
            "nook plan add <text>                      add a to-do; 'tomorrow 4pm', 'in 20m' become a reminder",
            "nook plan note <text>                     add a note",
            "nook plan done|start|revised|remove <id or title>",
            "nook plan today [--json]                  what is late or due today",
            "nook plan about [tomorrow 4pm]            remind me about the page, file or app in front",
            "nook plan remind <id or title> <when|off> set or clear a reminder",
            "nook plan remember|pin <id or title>      notes: bring back at 1, 3, 7, 14, 30 days; pin to top",
            "nook plan reminders on|off                to-dos in a Nook list in Apple Reminders, both ways",
            "nook plan calendar on|off                 timed to-dos on a Nook calendar in Apple Calendar",
            "nook plan agenda on|off                   what's left of today's calendar, above Plan's list",
            "nook plan sync                            catch up with Reminders and Calendar now",
        ]
    }

    static func when(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return Fmt.time(d) }
        if cal.isDateInTomorrow(d) { return "tomorrow \(Fmt.time(d))" }
        if d.timeIntervalSinceNow < 6 * 86_400 { return d.formatted(.dateTime.weekday(.abbreviated).hour().minute()) }
        return d.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }

    private static func table(_ rows: [PlanItem], kind: PlanItem.Kind) -> String {
        guard !rows.isEmpty else { return kind == .todo ? "No to-dos." : "No notes." }
        return rows.map { i in
            let mark = kind == .todo ? (i.isDone ? "✓" : "○") : (i.pinned ? "★" : "·")
            let when = i.remindAt.map { "  ⏰ \(Self.when($0))" } ?? ""
            let steps = i.steps.isEmpty ? "" : "  \(i.steps.count { $0.done })/\(i.steps.count)"
            return "\(i.id.uuidString.prefix(6).lowercased())  \(mark) \(i.title)\(when)\(steps)"
        }.joined(separator: "\n")
    }

    private static func json(_ rows: [PlanItem]) -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return String(decoding: (try? encoder.encode(rows)) ?? Data("[]".utf8), as: UTF8.self)
    }
}
