import NookCore
import SwiftUI

/// The idle Home dashboard. Its preview uses the calendar and skips live app data.
struct NotchGlance: View {
    let state: NotchController.Presentation
    let compact: Bool
    let preview: Bool
    let hasWorkspace: Bool

    @AppStorage(Pref.notchTaskTitle) private var showsTitles = false
    @AppStorage(Pref.planStartMinutes) private var startMinutes = 25
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.redactionReasons) private var redaction
    @State private var date = Date.now
    @State private var todayHovered = false

    private let apricot = Color(red: 1, green: 0.73, blue: 0.56)
    private var isCurrent: Bool { !preview && state.open && state.page == .home && state.entry == nil }
    private var keyboard: Bool { NSApp.currentEvent?.type == .keyDown }

    var body: some View {
        let model = preview ? nil : AppModel.shared
        let plan = model?.tool("plan") as? PlanTool
        let timer = model?.tool("timer") as? TimerTool
        let minutes = preview ? 25 : max(1, startMinutes)
        let titlesVisible = !hasWorkspace && showsTitles && !redaction.contains(.privacy)
        let today = plan.map { TodaySummary(items: $0.items, date: date, showsTitles: titlesVisible, timer: timer) }

        GeometryReader { geometry in
            let narrow = geometry.size.width < 330
            HStack(spacing: narrow ? 8 : compact ? 14 : 22) {
                Button {
                    if isCurrent { AppModel.shared.notch.select(.today, keyboard: keyboard) }
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(date, format: .dateTime.weekday(compact || narrow ? .abbreviated : .wide).month(.abbreviated).day())
                            .font(.system(size: narrow ? 15 : compact ? 17 : 23, weight: .semibold))
                            .lineLimit(1).minimumScaleFactor(0.82)
                        Text((hasWorkspace ? today?.detail : today?.headline) ?? "Tasks and reminders")
                            .font(.system(size: compact ? 11 : 12, weight: .medium))
                            .foregroundStyle(.white.opacity(todayHovered ? 0.86 : 0.68))
                            .privacySensitive(today?.nextTitle != nil)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .onHover { todayHovered = $0 }
                .accessibilityLabel(todayLabel(today))
                .accessibilityHint("Opens Today")
                .help("Open Today")

                actions(timer: timer, minutes: minutes, narrow: narrow)
            }
            .padding(.horizontal, narrow ? 3 : compact ? 6 : 9)
            .padding(.vertical, 3)
        }
        .foregroundStyle(.white)
        .buttonStyle(PressableStyle(scale: 0.98))
        .allowsHitTesting(!preview)
        .accessibilityHidden(preview)
        .onAppear { date = .now }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in date = .now }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in date = .now }
    }

    private func todayLabel(_ today: TodaySummary?) -> String {
        let fullDate = date.formatted(.dateTime.weekday(.wide).day().month(.wide))
        guard let today else { return fullDate }
        let detail = today.total > 0 ? "\(today.done.formatted()) of \(today.total.formatted()) complete" : today.detail
        return "\(fullDate), \(today.headline), \(detail)"
    }

    private func actions(timer: TimerTool?, minutes: Int, narrow: Bool) -> some View {
        let layout = narrow ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: compact ? 6 : 12))
        return layout {
            Button {
                guard isCurrent, let timer, timer.soonest == nil else { return }
                timer.add(seconds: Double(minutes) * 60, name: "Focus")
                AccessibilityNotification.Announcement("Started a \(minutes)-minute focus timer").post()
            } label: {
                focusLabel(minutes: minutes, narrow: narrow)
            }
            .disabled(!preview && timer == nil)
            .accessibilityLabel("Start a \(minutes)-minute focus timer")
            .help("Start a \(minutes)-minute focus timer")

            Button {
                if isCurrent { AppModel.shared.notch.activate("task", keyboard: keyboard) }
            } label: {
                Label("New task", systemImage: "plus")
                    .labelStyle(.titleAndIcon)
                    .font(.system(size: compact || narrow ? 11 : 12, weight: .medium))
                    .lineLimit(1).minimumScaleFactor(0.82)
                    .frame(maxWidth: .infinity, minHeight: compact || narrow ? 30 : 34)
                    .background(.white.opacity(0.085), in: .capsule)
                    .modifier(NotchGlanceHover())
            }
            .accessibilityLabel("New task")
            .help("New task  ⌘T")
        }
        .frame(width: narrow ? 100 : compact ? 196 : 236)
    }

    @ViewBuilder private func focusLabel(minutes: Int, narrow: Bool) -> some View {
        let label = HStack(spacing: 6) {
            Image(systemName: "play.fill").font(.system(size: 9, weight: .semibold))
                .foregroundStyle(apricot)
            Text("Focus \(minutes)m")
                .font(.system(size: compact || narrow ? 12 : 13, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .foregroundStyle(Color(red: 1, green: 0.91, blue: 0.83))
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: compact ? 28 : 34)
        .contentShape(.capsule)

        label
            .background(Color(red: 0.24, green: 0.15, blue: 0.11), in: .capsule)
            .overlay { Capsule().strokeBorder(apricot.opacity(contrast == .increased ? 0.65 : 0.34), lineWidth: 1).allowsHitTesting(false) }
            .modifier(NotchGlanceHover(foreground: nil))
    }
}

private struct TodaySummary {
    let open: Int
    let done: Int
    let upcoming: Int
    let nextTitle: String?

    var total: Int { open + done }

    var headline: String {
        if let nextTitle { return nextTitle }
        if open > 0 { return open == 1 ? "1 open task" : "\(open.formatted(.number.notation(.compactName))) open tasks" }
        return done > 0 ? "All done today" : "No tasks today"
    }

    var detail: String {
        if total > 0 {
            return "\(done.formatted(.number.notation(.compactName))) of \(total.formatted(.number.notation(.compactName))) complete"
        }
        if upcoming > 0 { return "\(upcoming.formatted(.number.notation(.compactName))) scheduled later" }
        return "Open Today to plan"
    }

    init(items: [PlanItem], date: Date, showsTitles: Bool, timer: TimerTool?) {
        let calendar = Calendar.autoupdatingCurrent
        let day = calendar.dateInterval(of: .day, for: date)
        let end = day?.end ?? date
        var actionable: [PlanItem] = []
        var completed = 0
        var scheduledLater = 0

        for item in items where item.kind == .todo {
            if let finished = item.doneAt {
                if calendar.isDate(finished, inSameDayAs: date) { completed += 1 }
            } else if let reminder = item.remindAt, reminder >= end {
                scheduledLater += 1
            } else {
                actionable.append(item)
            }
        }

        open = actionable.count
        done = completed
        upcoming = scheduledLater
        nextTitle = showsTitles ? Plan.todos(actionable, now: date, keepDone: false).first {
            !($0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) && timer?.linked(to: $0.id) == nil
        }?.title : nil
    }
}

private struct NotchGlanceHover: ViewModifier {
    var foreground: Color? = .white
    @State private var hovered = false

    func body(content: Content) -> some View {
        content
            .foregroundStyle(foreground?.opacity(hovered ? 1 : 0.77) ?? .white)
            .overlay {
                Capsule().fill(.white.opacity(hovered ? 0.07 : 0))
                    .allowsHitTesting(false)
            }
            .contentShape(.capsule)
            .onHover { hovered = $0 }
    }
}
