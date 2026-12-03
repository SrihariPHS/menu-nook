import AppKit
import NookCore
import SwiftUI
import UserNotifications

/// What happens when a timer ends. Each piece is a setting (spec §5).
final class TimerAlerts: NSObject, UNUserNotificationCenterDelegate {
    private weak var tool: TimerTool?
    private var glowWindows: [NSWindow] = []
    private var overlay: FloatingPanel?
    private var askedPermission = false

    /// UserNotifications needs a real app bundle; `swift run` has none.
    private var canNotify: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    func setUp(tool: TimerTool) {
        self.tool = tool
        guard canNotify else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let snooze = UNNotificationAction(identifier: "snooze", title: "Snooze", options: [])
        let restart = UNNotificationAction(identifier: "restart", title: "Restart", options: [])
        let done = UNNotificationAction(identifier: "done", title: "Done", options: [])
        center.setNotificationCategories([UNNotificationCategory(identifier: "timer", actions: [snooze, restart, done],
                                                                 intentIdentifiers: [], options: [])])
    }

    /// Mirror running timers as scheduled notifications: the system delivers them on time even
    /// if Nook isn't running. Cheap: a handful of requests, replaced on each change.
    func sync(_ timers: [NookTimer]) {
        guard canNotify else { return }
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        let running = timers.filter { $0.state == .running }
        guard Pref.bool(Pref.timerBanner), !running.isEmpty else { return }
        if !askedPermission {
            askedPermission = true
            center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
        for t in running {
            let content = UNMutableNotificationContent()
            content.title = t.name.isEmpty ? "Timer done" : t.name
            content.body = t.repeatEvery.map { "Every \(Fmt.short($0)) · next one starts now" }
                ?? (t.daily != nil ? "Daily reminder" : "\(Fmt.short(t.duration)) timer · \(Fmt.time(t.endDate!))")
            content.categoryIdentifier = "timer"
            content.userInfo = ["id": t.id.uuidString]
            content.interruptionLevel = .active
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, t.remaining(at: .now)), repeats: false)
            center.add(UNNotificationRequest(identifier: t.id.uuidString, content: content, trigger: trigger))
        }
    }

    /// In-app parts of the alert. The banner comes from the request scheduled in `sync`.
    func fire(_ t: NookTimer, late: Bool) {
        if Pref.bool(Pref.timerSound), !late { NSSound(named: Pref.string(Pref.timerSoundName))?.play() }
        if Pref.bool(Pref.timerGlow) { glow() }
        if Pref.bool(Pref.timerOverlay) { showOverlay(t) }
    }

    /// Settings → "Test alert".
    func preview() {
        if Pref.bool(Pref.timerSound) { NSSound(named: Pref.string(Pref.timerSoundName))?.play() }
        if Pref.bool(Pref.timerGlow) { glow() }
        if Pref.bool(Pref.timerOverlay) { showOverlay(NookTimer(name: "Test", duration: 300, start: .now)) }
    }

    func notice(_ message: String) {
        guard canNotify else { return }
        let content = UNMutableNotificationContent()
        content.title = "Nook"
        content.body = message
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    // MARK: Screen-edge glow

    private func glow() {
        glowWindows.forEach { $0.orderOut(nil) }
        glowWindows = NSScreen.screens.map { screen in
            let w = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.level = .screenSaver
            w.backgroundColor = .clear
            w.isOpaque = false
            w.hasShadow = false
            w.ignoresMouseEvents = true
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            w.contentView = NSHostingView(rootView: GlowView(color: Accent.current(Pref.timerGlowColor).color))
            w.orderFrontRegardless()
            return w
        }
        let windows = glowWindows
        DispatchQueue.main.asyncAfter(deadline: .now() + GlowView.duration + 0.1) { [weak self] in
            windows.forEach { $0.orderOut(nil) }
            self?.glowWindows.removeAll { w in windows.contains { $0 === w } }
        }
    }

    // MARK: Overlay card

    private func showOverlay(_ t: NookTimer) {
        overlay?.orderOut(nil)
        let panel = FloatingPanel()
        panel.level = .modalPanel
        let model = OverlayModel()
        let dismiss: () -> Void = { [weak panel] in
            withAnimation(Motion.exit) { model.visible = false }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { panel?.orderOut(nil) }
        }
        panel.onEscape = dismiss
        panel.contentView = NSHostingView(rootView: OverlayCard(timer: t, model: model, dismiss: dismiss) { [weak self] action in
            self?.handle(action: action, id: t.id)
            dismiss()
        })
        let size = NSSize(width: 360, height: 260)
        let screen = NSScreen.main?.visibleFrame ?? .zero
        panel.setFrame(NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2 + 80,
                              width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        panel.makeKey()
        overlay = panel
        DispatchQueue.main.async { withAnimation(Motion.pop) { model.visible = true } }
    }

    fileprivate func handle(action: String, id: UUID) {
        guard let tool else { return }
        switch action {
        case "snooze": tool.snooze(id)
        case "restart": tool.restart(id)
        case "open": AppModel.shared.folder.open(select: tool.id)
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
        let id = (response.notification.request.content.userInfo["id"] as? String).flatMap(UUID.init)
        DispatchQueue.main.async {
            if let id { self.handle(action: action, id: id) }
        }
        completionHandler()
    }
}

/// Soft coloured glow that pulses three times around the screen edge, then the window goes away.
struct GlowView: View {
    static let duration = 2.6
    let color: Color
    @State private var fired = false

    var body: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(color, lineWidth: 8)
            .blur(radius: 14)
            .padding(-4)
            .keyframeAnimator(initialValue: 0.0, trigger: fired) { content, opacity in
                content.opacity(opacity)
            } keyframes: { _ in
                KeyframeTrack {
                    CubicKeyframe(0.95, duration: 0.3)
                    CubicKeyframe(0.25, duration: 0.4)
                    CubicKeyframe(0.95, duration: 0.35)
                    CubicKeyframe(0.25, duration: 0.4)
                    CubicKeyframe(0.95, duration: 0.35)
                    CubicKeyframe(0, duration: 0.8)
                }
            }
            .onAppear { fired = true }
            .ignoresSafeArea()
    }
}

@Observable
final class OverlayModel {
    var visible = false
}

private struct OverlayCard: View {
    let timer: NookTimer
    let model: OverlayModel
    let dismiss: () -> Void
    let act: (String) -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "timer")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.orange)
                .symbolEffect(.bounce, value: model.visible)
            VStack(spacing: 4) {
                Text(timer.name.isEmpty ? "Time's up" : timer.name)
                    .font(.title2.weight(.semibold))
                Text("\(Fmt.short(timer.duration)) timer finished")
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Button("Snooze \(max(1, UserDefaults.standard.integer(forKey: Pref.timerSnooze)))m") { act("snooze") }
                Button("Restart") { act("restart") }
                Button("Done") { act("done") }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.glassProminent)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
        }
        .padding(26)
        .frame(width: 330)
        .nookSurface(radius: 28)
        // A modal isn't anchored to a trigger, so it scales from its centre (Emil).
        .scaleEffect(model.visible || !Motion.moves ? 1 : 0.94)
        .opacity(model.visible ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
