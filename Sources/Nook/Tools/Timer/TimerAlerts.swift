import AppKit
import NookCore
import SwiftUI
#if !PORT
import UserNotifications
#endif

/// What happens when a timer ends. Each piece is a setting (spec §5).
/// Also the app's one notification delegate: banners carry a `tool` key, and their buttons are
/// routed to that tool as commands.
final class TimerAlerts: NSObject, UNUserNotificationCenterDelegate {
    private weak var tool: TimerTool?
    private var askedPermission = false
    /// Requests this class scheduled, so it clears only its own (Plan schedules others).
    private var scheduled: Set<String> = []

    /// UserNotifications needs a real app bundle; `swift run` has none.
    private var canNotify: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    func setUp(tool: TimerTool) {
        self.tool = tool
        guard canNotify else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        func action(_ id: String, _ title: String) -> UNNotificationAction { UNNotificationAction(identifier: id, title: title, options: []) }
        func category(_ id: String, _ actions: [UNNotificationAction]) -> UNNotificationCategory {
            UNNotificationCategory(identifier: id, actions: actions, intentIdentifiers: [], options: [])
        }
        center.setNotificationCategories([
            category("timer", [action("snooze", "Snooze"), action("restart", "Restart"), action("done", "Done")]),
            category("timer-linked", [action("markdone", "Mark done"), action("snooze", "Snooze"), action("done", "Dismiss")]),
            category("plan-todo", [action("done", "Done"), action("snooze", "Snooze"), action("start", "Start")]),
            category("plan-note", [action("revised", "Revised"), action("later", "Later")]),
        ])
    }

    /// Notification permission, asked once, the first time anything is scheduled.
    func askPermission() {
        guard canNotify, !askedPermission else { return }
        askedPermission = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Mirror running timers as scheduled notifications: the system delivers them on time even
    /// if Nook isn't running. Cheap: a handful of requests, replaced on each change.
    func sync(_ timers: [NookTimer]) {
        guard canNotify else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: Array(scheduled.union(timers.map(\.id.uuidString))))
        scheduled = []
        let running = timers.filter { $0.state == .running }
        guard Pref.bool(Pref.timerBanner), !running.isEmpty else { return }
        askPermission()
        for t in running where t.owner == nil {
            let content = UNMutableNotificationContent()
            content.title = t.study != nil ? (t.study!.next.map { $0.resting ? "Time for a break" : "Back to \(t.name.isEmpty ? "studying" : t.name)" } ?? "Study session finished") : t.name.isEmpty ? "Timer done" : t.name
            content.body = t.study.map(\.label) ?? t.repeatEvery.map { "Every \(Fmt.short($0)) · next one starts now" }
                ?? (t.daily != nil ? "Daily reminder" : "\(Fmt.short(t.duration)) timer · \(Fmt.time(t.endDate!))")
            content.categoryIdentifier = t.link == nil ? "timer" : "timer-linked"
            content.userInfo = ["tool": "timer", "id": t.id.uuidString]
            content.interruptionLevel = .active
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, t.remaining(at: .now)), repeats: false)
            center.add(UNNotificationRequest(identifier: t.id.uuidString, content: content, trigger: trigger))
            scheduled.insert(t.id.uuidString)
        }
    }

    /// In-app parts of the alert. The banner comes from the request scheduled in `sync`.
    /// A timer started from a Plan to-do always gets its card (Plan's setting), to offer Mark done.
    func fire(_ t: NookTimer, late: Bool) {
        if let owner = t.owner {
            return AppModel.shared.tool(owner)?.perform(NookCommand(tool: owner, action: "fire", args: late ? ["late"] : [])) ?? ()
        }
        if Pref.bool(Pref.timerSound), !late { NSSound(named: Pref.string(Pref.timerSoundName))?.play() }
        if Pref.bool(Pref.timerGlow) { Alerts.glow(Accent.current(Pref.timerGlowColor).color) }
        // `t` is the part that just ended; the timer itself has already moved on.
        if t.study != nil { return studied(t, now: tool?.timers.first { $0.id == t.id }) }
        if Pref.bool(Pref.timerOverlay) || (t.link != nil && Pref.bool(Pref.planCard)) { showOverlay(t) }
    }

    private func studied(_ t: NookTimer, now: NookTimer?) {
        guard let study = t.study else { return }
        let name = t.name.isEmpty ? "studying" : t.name, card: Alerts.Card
        if let next = now?.study, now?.state != .finished {
            card = next.resting
                ? .init(symbol: "cup.and.saucer.fill", tint: .orange, title: "Time for a break", subtitle: "\(Fmt.short(next.rest)), then round \(next.round + 1) of \(next.rounds)",
                        actions: [.init(id: "skip", title: "Skip the break"), .init(id: "done", title: "OK", prominent: true)])
                : .init(symbol: "graduationcap.fill", tint: .orange, title: "Back to \(name)", subtitle: "Round \(next.round) of \(next.rounds), \(Fmt.short(next.focus))",
                        actions: [.init(id: "end", title: "Stop here"), .init(id: "done", title: "OK", prominent: true)])
        } else {
            let total = Fmt.short(Double(study.rounds) * study.focus)
            card = .init(symbol: "checkmark.seal.fill", tint: .orange, title: "Finished: \(total) of \(name)", subtitle: "Every round done",
                         actions: [.init(id: "again", title: "Go again")] + (t.link == nil ? [.init(id: "done", title: "Done", prominent: true)] : [.init(id: "done", title: "Not yet"), .init(id: "markdone", title: "Mark done", prominent: true)]))
        }
        Alerts.card(card) { [weak self] action in
            guard let self, let tool else { return }
            switch action {
            case "skip": tool.skipStudy(t.id)
            case "end": tool.stop(t.id)
            case "again": tool.stop(t.id); tool.study(subject: t.name, plan: StudyPlan(focus: study.focus, rest: study.rest, rounds: study.rounds), link: t.link)
            case "markdone": handle(action: "markdone", id: t.id, link: t.link)
            default: if tool.timers.first(where: { $0.id == t.id })?.state == .finished { tool.stop(t.id) }
            }
        }
    }

    /// Settings → "Test alert".
    func preview() {
        if Pref.bool(Pref.timerSound) { NSSound(named: Pref.string(Pref.timerSoundName))?.play() }
        if Pref.bool(Pref.timerGlow) { Alerts.glow(Accent.current(Pref.timerGlowColor).color) }
        if Pref.bool(Pref.timerOverlay) { showOverlay(NookTimer(name: "Test", duration: 300, start: .now)) }
    }

    func notice(_ message: String) {
        guard canNotify else { return }
        let content = UNMutableNotificationContent()
        content.title = "Nook"
        content.body = message
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    private func showOverlay(_ t: NookTimer) {
        let snooze = "Snooze \(max(1, UserDefaults.standard.integer(forKey: Pref.timerSnooze)))m"
        let actions: [Alerts.Action] = t.link == nil
            ? [.init(id: "snooze", title: snooze), .init(id: "restart", title: "Restart"), .init(id: "done", title: "Done", prominent: true)]
            : [.init(id: "snooze", title: snooze), .init(id: "done", title: "Not yet"), .init(id: "markdone", title: "Mark done", prominent: true)]
        Alerts.card(.init(symbol: "timer", tint: .orange, title: t.name.isEmpty ? "Time's up" : t.name,
                          subtitle: "\(Fmt.short(t.duration)) timer finished", actions: actions)) { [weak self] action in
            self?.handle(action: action, id: t.id, link: t.link)
        }
    }

    fileprivate func handle(action: String, id: UUID, link: UUID? = nil) {
        guard let tool else { return }
        let link = link ?? tool.timers.first { $0.id == id }?.link
        switch action {
        case "snooze": tool.snooze(id)
        case "restart": tool.restart(id)
        case "open":
            // To the to-do itself, not just the page it is on.
            if let link { AppModel.shared.tool("plan")?.perform(NookCommand(tool: "plan", action: "open", args: [link.uuidString])) } else { AppModel.shared.notch.reveal(tool.id) }
        case "markdone":
            if let link { AppModel.shared.tool("plan")?.perform(NookCommand(tool: "plan", action: "done", args: [link.uuidString])) }
            if tool.timers.first(where: { $0.id == id })?.state == .finished { tool.stop(id) }
        default: if tool.timers.first(where: { $0.id == id })?.state == .finished { tool.stop(id) }
        }
    }

    // MARK: UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let action = response.actionIdentifier == UNNotificationDefaultActionIdentifier ? "open" : response.actionIdentifier
        let info = response.notification.request.content.userInfo
        let owner = info["tool"] as? String ?? "timer"
        let raw = info["id"] as? String
        DispatchQueue.main.async {
            if owner == "timer" {
                if let id = raw.flatMap(UUID.init) { self.handle(action: action, id: id) }
            } else if let raw {
                AppModel.shared.tool(owner)?.perform(NookCommand(tool: owner, action: action, args: [raw]))
            }
        }
        completionHandler()
    }
}
