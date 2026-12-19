import AppKit
import NookCore
import SwiftUI

/// Drag-to-set timers (spec §5).
///
/// Battery: exactly one wall-clock DispatchSourceTimer exists while any timer runs, set for the
/// soonest end date. Nothing ticks in between. A backup system notification is scheduled for each
/// running timer so a banner still appears if Nook isn't running.
@Observable
final class TimerTool: NookTool {
    let id = "timer"
    let name = "Timer"
    let symbol = "timer"
    var tint: Color { .orange }

    private(set) var timers: [NookTimer] = []
    /// Newest timer, so its row can offer the name field.
    var justAdded: UUID?
    /// What the panel's type box means right now.
    var inputMode: InputMode = .once

    enum InputMode: String, CaseIterable, Identifiable {
        case once, every, daily, study
        var id: String { rawValue }
        var label: String { ["Once", "Every", "Daily", "Study"][Self.allCases.firstIndex(of: self)!] }
        var placeholder: String { ["25m, 1h30, 3:30pm", "Repeat every… 45m", "Every day at… 9:00", "What are you studying?"][Self.allCases.firstIndex(of: self)!] }
    }

    var badge: String? {
        let n = timers.filter { $0.state != .finished }.count
        return n > 0 ? "\(n)" : nil
    }

    /// The timer the menu bar ring shows: soonest running, else most recent paused. Speak's and
    /// Wisdom's schedules are left out: they run all day, and showing them kept the ring redrawing.
    /// Everything of yours that hasn't finished: what is running, soonest first, then what is paused.
    var going: [NookTimer] {
        let mine = timers.filter { $0.owner == nil && $0.state != .finished }
        return mine.filter { $0.state == .running }.sorted { $0.endDate! < $1.endDate! } + mine.filter { $0.state == .paused }
    }
    var soonest: NookTimer? {
        let mine = timers.filter { $0.owner == nil }
        return mine.filter { $0.state == .running }.min { $0.endDate! < $1.endDate! }
            ?? mine.last { $0.state == .paused }
    }

    @ObservationIgnored private let store = JSONStore<[NookTimer]>.appSupport("timer")
    @ObservationIgnored private var fireSource: DispatchSourceTimer?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    @ObservationIgnored let alerts = TimerAlerts()
    private(set) var studyLog = StudyLog()
    @ObservationIgnored private let studyStore = JSONStore<StudyLog>.appSupport("study")

    // MARK: Lifecycle

    func start() {
        switch store.load() {
        case .loaded(let saved): timers = saved
        case .corrupt(let moved): alerts.notice("Nook couldn't read its timers file, so it started fresh. The old file is at \(moved.path).")
        case .missing: break
        }
        studyLog = studyStore.load().value ?? StudyLog()
        alerts.setUp(tool: self)
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.reschedule() } }
        reschedule()
        alerts.sync(timers)
    }

    func willTerminate() { save() }

    // MARK: Changes

    @discardableResult
    func add(seconds: TimeInterval, name: String = "", repeatEvery: TimeInterval? = nil, link: UUID? = nil) -> NookTimer {
        var t = NookTimer(name: name, duration: seconds, start: .now, repeatEvery: repeatEvery)
        t.link = link
        insert(t)
        if repeatEvery == nil && link == nil { remember(seconds) }
        return t
    }

    /// A repeating timer another tool runs on (Speak's schedule). Shown and controlled like any timer.
    @discardableResult
    func addOwned(by owner: String, every seconds: TimeInterval, name: String) -> NookTimer {
        var t = NookTimer(name: name, duration: seconds, start: .now, repeatEvery: seconds)
        t.owner = owner
        insert(t)
        return t
    }

    func owned(by owner: String) -> NookTimer? { timers.first { $0.owner == owner && $0.state != .finished } }

    /// The running or paused timer working on a Plan to-do.
    func linked(to id: UUID) -> NookTimer? { timers.first { $0.link == id && $0.state != .finished } }

    @discardableResult
    func add(endingAt end: Date, name: String = "", daily: ClockTime? = nil) -> NookTimer {
        let t = NookTimer(name: name, endingAt: end, now: .now, daily: daily)
        insert(t)
        return t
    }

    // MARK: Study

    /// "chemistry 25/5x4", or just "chemistry" with the lengths you used last.
    func study(_ words: String) {
        let d = UserDefaults.standard, last = (focus: d.double(forKey: Pref.studyFocus), rest: d.double(forKey: Pref.studyRest), rounds: d.integer(forKey: Pref.studyRounds))
        let (plan, subject) = StudyPlan.parse(words, focus: last.focus, rest: last.rest, rounds: last.rounds)
        study(subject: subject, plan: plan)
    }
    func study(subject: String, plan: StudyPlan? = nil, link: UUID? = nil) {
        let d = UserDefaults.standard
        let plan = plan ?? StudyPlan(focus: d.double(forKey: Pref.studyFocus), rest: d.double(forKey: Pref.studyRest), rounds: d.integer(forKey: Pref.studyRounds))
        d.set(plan.focus, forKey: Pref.studyFocus)
        d.set(plan.rest, forKey: Pref.studyRest)
        d.set(plan.rounds, forKey: Pref.studyRounds)
        // One session at a time: starting another ends the last and keeps what it counted.
        for old in timers where old.study != nil { stop(old.id) }
        var t = NookTimer(name: subject, duration: plan.focus, start: .now)
        (t.study, t.link) = (plan, link)
        insert(t)
        AppModel.shared.notch.confirm(subject.isEmpty ? "Study session started" : "Studying \(subject)", symbol: "graduationcap.fill")
    }
    /// On to the break or the next round without waiting.
    func skipStudy(_ id: UUID) {
        guard let t = timers.first(where: { $0.id == id }), t.study != nil else { return }
        count(t, t.focused(at: .now))
        update(id) { t in
            guard let next = t.study?.next else { t.endDate = nil; t.pausedRemaining = nil; t.finishedAt = .now; return }
            t.study = next
            t.duration = next.length
            t.restart(at: .now)
        }
    }
    /// Focusing right now, so quotes and questions wait.
    var focusing: Bool { timers.contains { $0.state == .running && $0.study?.resting == false } }
    private func count(_ t: NookTimer, _ seconds: TimeInterval) {
        guard t.study?.resting == false, seconds >= 60 else { return }
        studyLog.add(seconds, of: t.name, at: .now)
        try? studyStore.save(studyLog)
    }

    private func insert(_ t: NookTimer) {
        withAnimation(Motion.pop) {
            if !Pref.bool(Pref.timerMultiple) { timers.removeAll { $0.state != .finished && $0.owner == nil } }
            timers.removeAll { $0.state == .finished }
            timers.append(t)
            justAdded = t.id
        }
        changed()
    }

    func update(_ id: UUID, _ change: (inout NookTimer) -> Void) {
        guard let i = timers.firstIndex(where: { $0.id == id }) else { return }
        change(&timers[i])
        changed()
    }

    func pause(_ id: UUID) { update(id) { $0.pause(at: .now) } }
    func resume(_ id: UUID) { update(id) { $0.resume(at: .now) } }
    func restart(_ id: UUID) { update(id) { $0.restart(at: .now) } }
    func extend(_ id: UUID, by t: TimeInterval) { update(id) { $0.extend(by: t, now: .now) } }
    func rename(_ id: UUID, _ name: String) { update(id) { $0.name = name } }

    /// Stopping a tool's timer by hand tells that tool (Speak turns its schedule off).
    func stop(_ id: UUID, notifyOwner: Bool = true) {
        let was = timers.first { $0.id == id }, owner = was?.owner
        if let was { count(was, was.focused(at: .now)) }
        withAnimation(Motion.exit) { timers.removeAll { $0.id == id } }
        changed()
        // Its end is a time of day, so one put back is still right. Study time is already counted,
        // and a tool's own timer is switched back on where it was switched off.
        if let was, was.study == nil, owner == nil {
            AppModel.shared.notch.removed(was.name.isEmpty ? "Timer stopped" : "\(was.name) stopped") { [weak self] in
                guard let self, !timers.contains(where: { $0.id == was.id }) else { return }
                timers.append(was)
                changed()
            }
        }
        if notifyOwner, let owner { AppModel.shared.tool(owner)?.perform(NookCommand(tool: owner, action: "stopped")) }
    }

    func stopAll() {
        let owners = Set(timers.compactMap(\.owner))
        timers.forEach { count($0, $0.focused(at: .now)) }
        withAnimation(Motion.exit) { timers.removeAll() }
        changed()
        owners.forEach { AppModel.shared.tool($0)?.perform(NookCommand(tool: $0, action: "stopped")) }
    }

    /// Notification action / overlay button.
    func snooze(_ id: UUID) {
        let minutes = max(1, UserDefaults.standard.integer(forKey: Pref.timerSnooze))
        let base = timers.first { $0.id == id }
        if base?.repeats == true {
            add(seconds: Double(minutes) * 60, name: base?.name ?? "")
        } else if base != nil {
            update(id) { $0.duration = Double(minutes) * 60; $0.restart(at: .now) }
        } else {
            add(seconds: Double(minutes) * 60)
        }
    }

    private func changed() {
        save()
        reschedule()
        alerts.sync(timers)
        AppModel.shared.status.refresh()
    }

    private func save() {
        do { try store.save(timers) } catch { alerts.notice("Couldn't save timers: \(error.localizedDescription)") }
    }

    private func remember(_ seconds: TimeInterval) {
        var recent = (UserDefaults.standard.array(forKey: Pref.timerRecent) as? [Double]) ?? []
        recent.removeAll { $0 == seconds }
        recent.insert(seconds, at: 0)
        UserDefaults.standard.set(Array(recent.prefix(6)), forKey: Pref.timerRecent)
    }

    // MARK: Firing

    /// Fire anything due, then arm one timer for the next end date.
    private func reschedule() {
        fireSource?.cancel()
        fireSource = nil
        let now = Date()
        var fired: [NookTimer] = []
        for i in timers.indices {
            guard let end = timers[i].endDate, end <= now.addingTimeInterval(0.05) else { continue }
            fired.append(timers[i])
            count(timers[i], timers[i].duration)
            _ = timers[i].finish(at: now)
        }
        if !fired.isEmpty {
            save()
            alerts.sync(timers)
            AppModel.shared.status.refresh()
            for t in fired { alerts.fire(t, late: now.timeIntervalSince(t.endDate ?? now) > 5) }
        }
        guard let next = timers.compactMap(\.endDate).min() else { return }
        let src = DispatchSource.makeTimerSource(queue: .main)
        // Wall clock, so time asleep counts. Small leeway lets macOS batch the wakeup.
        src.schedule(wallDeadline: .now() + max(0, next.timeIntervalSince(now)), leeway: Precision.leeway(.milliseconds(150)))
        src.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.reschedule() } }
        src.resume()
        fireSource = src
    }

    // MARK: Typed input

    /// The panel's type box and the menu's "Custom…" entries. Returns an error hint, or nil on success.
    func submit(_ text: String, mode: InputMode) -> String? {
        if mode == .study { study(text); return nil }
        guard let (input, name) = TimeInput.parseLeading(text) else {
            return mode == .daily ? "Try 9:00, 7:30am or 18:15" : "Try 25m, 1h30, 90s or 3:30pm"
        }
        switch (mode, input) {
        case (.once, .duration(let s)): add(seconds: s, name: name)
        case (.once, .clock): add(endingAt: input.endDate(after: .now), name: name)
        case (.every, .duration(let s)): add(seconds: s, name: name, repeatEvery: s)
        case (.every, .clock): return "Repeat needs a length, like 45m or 2h"
        case (.daily, .clock):
            let end = input.endDate(after: .now)
            let c = Calendar.current.dateComponents([.hour, .minute], from: end)
            add(endingAt: end, name: name, daily: ClockTime(hour: c.hour!, minute: c.minute!))
        case (.daily, .duration): return "Daily needs a time of day, like 9:00 or 7:30am"
        case (.study, _): break
        }
        return nil
    }

    // MARK: Tool surface

    func click(from origin: NSRect?) {
        AppModel.shared.notch.flip(id)
    }

    func makeDrag(from origin: NSRect) -> (any DragHandler)? { PullDragSession.timer(self, origin: origin) }

    func menu() -> NSMenu? {
        func ask(_ mode: InputMode) -> @MainActor () -> Void {
            { self.inputMode = mode; AppModel.shared.notch.reveal(self.id, typing: true) }
        }
        let every = NSMenu(items: [(900.0, "15 minutes"), (1800, "30 minutes"), (3600, "1 hour"), (7200, "2 hours")].map { s, title in
            ClosureMenuItem(title) { self.add(seconds: s, repeatEvery: s) }
        } + [.separator(), ClosureMenuItem("Custom…", handler: ask(.every))])
        let everyItem = NSMenuItem(title: "Repeat every", action: nil, keyEquivalent: "")
        everyItem.image = NSImage(systemSymbolName: "repeat", accessibilityDescription: nil)
        everyItem.submenu = every

        var items: [NSMenuItem] = [
            everyItem,
            ClosureMenuItem("At a time…", symbol: "clock", handler: ask(.once)),
            ClosureMenuItem("Daily at…", symbol: "sun.max", handler: ask(.daily)),
            ClosureMenuItem("Study…", symbol: "graduationcap", handler: ask(.study)),
        ]
        let recent = (UserDefaults.standard.array(forKey: Pref.timerRecent) as? [Double]) ?? []
        if !recent.isEmpty {
            let r = NSMenuItem(title: "Recent", action: nil, keyEquivalent: "")
            r.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil)
            r.submenu = NSMenu(items: recent.map { s in ClosureMenuItem(Fmt.short(s)) { self.add(seconds: s) } })
            items.append(r)
        }
        items.append(.separator())
        items.append(ClosureMenuItem("Allow several at once", checked: Pref.bool(Pref.timerMultiple)) {
            UserDefaults.standard.set(!Pref.bool(Pref.timerMultiple), forKey: Pref.timerMultiple)
        })
        if !timers.isEmpty {
            items.append(ClosureMenuItem("Stop all timers", symbol: "stop.circle") { self.stopAll() })
        }
        return NSMenu(items: items)
    }

    func settings() -> AnyView { AnyView(TimerSettingsPage()) }

    // MARK: Commands

    enum Action {
        case list, open
        case start(TimeInput, name: String)
        case every(TimeInterval, name: String)
        case daily(TimeInput, name: String)
        case study(String), studied
        case control(String, target: String)
    }

    static func parse(_ cmd: NookCommand) -> Result<Action, CLIError> {
        let rest = cmd.args.joined(separator: " ")
        switch cmd.action.lowercased() {
        case "", "list", "ls": return .success(.list)
        case "open": return .success(.open)
        case "study": return .success(.study(rest))
        case "studied": return .success(.studied)
        case "pause", "resume", "stop", "restart", "skip":
            return .success(.control(cmd.action.lowercased(), target: cmd.args.first ?? "all"))
        case "repeat", "every":
            guard let (t, name) = TimeInput.parseLeading(rest), case .duration(let s) = t else {
                return .failure(CLIError("Repeat needs a length: nook timer repeat 45m [name]"))
            }
            return .success(.every(s, name: name))
        case "daily":
            guard let (t, name) = TimeInput.parseLeading("at " + rest), case .clock = t else {
                return .failure(CLIError("Daily needs a time: nook timer daily 9:00 [name]"))
            }
            return .success(.daily(t, name: name))
        case "start":
            guard let (t, name) = TimeInput.parseLeading(rest) else { return .failure(CLIError(Self.hint(rest))) }
            return .success(.start(t, name: name))
        default:
            let text = ([cmd.action] + cmd.args).joined(separator: " ")
            guard let (t, name) = TimeInput.parseLeading(text) else { return .failure(CLIError(Self.hint(cmd.action))) }
            return .success(.start(t, name: name))
        }
    }

    private static func hint(_ s: String) -> String { "Couldn't read '\(s)'. Try 25m, 1h30, 90s or 3:30pm." }

    func perform(_ cmd: NookCommand) {
        guard case .success(let action) = Self.parse(cmd) else { return }
        switch action {
        case .list, .studied: break
        case .study(let words): study(words)
        case .open: AppModel.shared.notch.reveal(id)
        case let .start(t, name):
            if case .duration(let s) = t { add(seconds: s, name: name) } else { add(endingAt: t.endDate(after: .now), name: name) }
        case let .every(s, name): add(seconds: s, name: name, repeatEvery: s)
        case let .daily(t, name):
            let end = t.endDate(after: .now)
            let c = Calendar.current.dateComponents([.hour, .minute], from: end)
            add(endingAt: end, name: name, daily: ClockTime(hour: c.hour!, minute: c.minute!))
        case let .control(verb, target):
            let ids = Self.match(target, in: timers).map(\.id)
            for id in ids {
                switch verb {
                case "pause": pause(id)
                case "resume": resume(id)
                case "restart": restart(id)
                case "skip": skipStudy(id)
                default: stop(id)
                }
            }
        }
    }

    static func match(_ target: String, in timers: [NookTimer]) -> [NookTimer] {
        if target.lowercased() == "all" { return timers }
        return timers.filter { $0.id.uuidString.lowercased().hasPrefix(target.lowercased()) || $0.name.lowercased() == target.lowercased() }
    }

    func cli(_ cmd: NookCommand) -> CLIResult {
        switch Self.parse(cmd) {
        case .failure(let e): return .failure(e.message)
        case .success(let action):
            let saved = store.load().value ?? []
            switch action {
            case .list: return .output(cmd.json ? Self.json(saved) : Self.table(saved))
            case .open: return .forward("")
            case .study(let words):
                let (plan, subject) = StudyPlan.parse(words)
                return .forward("Studying\(subject.isEmpty ? "" : " " + subject): \(plan.rounds) × \(Fmt.short(plan.focus))\(plan.rounds > 1 ? ", \(Fmt.short(plan.rest)) breaks" : "")")
            case .studied:
                let day = (studyStore.load().value ?? StudyLog()).day(.now)
                if cmd.json {
                    let rows = day.map { ["subject": $0.subject, "seconds": Int($0.seconds)] as [String: Any] }
                    return .output(String(decoding: (try? JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])) ?? Data("[]".utf8), as: UTF8.self))
                }
                return .output(day.isEmpty ? "No studying yet today." : day.map { "\(Fmt.short($0.seconds))  \($0.subject.isEmpty ? "Studying" : $0.subject)" }.joined(separator: "\n"))
            case let .start(t, name):
                let end = t.endDate(after: .now)
                let label = if case .duration(let s) = t { Fmt.short(s) } else { "until \(Fmt.time(end))" }
                return .forward("Timer set: \(label)\(name.isEmpty ? "" : " · \(name)") (ends \(Fmt.time(end)))")
            case let .every(s, name): return .forward("Repeating every \(Fmt.short(s))\(name.isEmpty ? "" : " · \(name)")")
            case let .daily(t, _): return .forward("Daily at \(Fmt.time(t.endDate(after: .now)))")
            case let .control(verb, target):
                let hits = Self.match(target, in: saved)
                if hits.isEmpty { return .failure("No timer matches '\(target)'. See: nook timer list") }
                return .forward("\(verb.capitalized): \(hits.count) timer\(hits.count == 1 ? "" : "s")")
            }
        }
    }

    var cliUsage: [String] {
        [
            "nook timer <25m|1h30|90s|3:30pm> [name]   start a timer",
            "nook timer list [--json]                  running timers",
            "nook timer pause|resume|restart|stop <id|name|all>",
            "nook timer repeat <45m> [name]            repeat forever",
            "nook timer daily <9:00> [name]            every day at a time",
            "nook timer study [25/5x4] [subject]       rounds of focus with breaks; skip <name> goes on early",
            "nook timer studied [--json]               what you studied today",
            "nook timer open                           show timers",
        ]
    }

    private static func table(_ timers: [NookTimer]) -> String {
        let live = timers.filter { $0.state != .finished }
        guard !live.isEmpty else { return "No timers running." }
        let now = Date()
        return live.map { t in
            let state = t.state == .paused ? "paused" : "ends \(Fmt.time(t.endDate!))"
            let rep = t.repeatEvery.map { " ↻ every \(Fmt.short($0))" } ?? (t.daily.map { " ↻ daily \(String(format: "%d:%02d", $0.hour, $0.minute))" } ?? "")
            let name = t.name.isEmpty ? "" : "  \(t.name)"
            return "\(t.id.uuidString.prefix(6).lowercased())  \(Fmt.clock(t.remaining(at: now))) left  \(state)\(rep)\(name)"
        }.joined(separator: "\n")
    }

    private static func json(_ timers: [NookTimer]) -> String {
        let now = Date()
        let rows: [[String: Any]] = timers.filter { $0.state != .finished }.map { t in
            var r: [String: Any] = ["id": t.id.uuidString, "name": t.name, "state": "\(t.state)",
                                    "remainingSeconds": Int(t.remaining(at: now).rounded()), "durationSeconds": Int(t.duration)]
            if let e = t.endDate { r["endsAt"] = e.formatted(.iso8601) }
            if let s = t.study { r["study"] = ["round": s.round, "rounds": s.rounds, "resting": s.resting] as [String: Any] }
            if let s = t.repeatEvery { r["repeatEverySeconds"] = Int(s) }
            if let d = t.daily { r["dailyAt"] = String(format: "%02d:%02d", d.hour, d.minute) }
            return r
        }
        let data = try! JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }
}

struct CLIError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

extension DragScaleMode: Choice {
    public var id: String { rawValue }
    var label: String { ["Progressive", "Sideways precision", "Linear"][Self.allCases.firstIndex(of: self)!] }
}
