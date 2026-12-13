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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.redactionReasons) private var redaction
    @State private var date = Date.now
    @State private var todayHovered = false

    private let coral = Color(red: 1, green: 0.66, blue: 0.54)
    private let apricot = Color(red: 1, green: 0.73, blue: 0.56)
    private var isCurrent: Bool { !preview && state.open && state.page == .home && state.entry == nil }
    private var keyboard: Bool { NSApp.currentEvent?.type == .keyDown }
    private var moves: Bool { !reduceMotion && Motion.moves }

    var body: some View {
        let model = preview ? nil : AppModel.shared
        let plan = model?.tool("plan") as? PlanTool
        let timer = model?.tool("timer") as? TimerTool
        let files = model?.notch.tray.items.files.count ?? 0
        let minutes = preview ? 25 : max(1, startMinutes)
        let titlesVisible = !hasWorkspace && showsTitles && !redaction.contains(.privacy)
        let today = plan.map { TodaySummary(items: $0.items, date: date, showsTitles: titlesVisible, timer: timer) }

        GeometryReader { geometry in
            let narrow = geometry.size.width < 330
            HStack(spacing: narrow ? 8 : compact ? 14 : 22) {
                Button {
                    if isCurrent { AppModel.shared.notch.select(.today, keyboard: keyboard) }
                } label: {
                    HStack(spacing: narrow ? 8 : compact ? 13 : 20) {
                        calendarFace(narrow: narrow)
                        planSummary(today, narrow: narrow)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .onHover { todayHovered = $0 }
                .accessibilityLabel(todayLabel(today))
                .accessibilityHint("Opens Today")
                .help("Open Today")

                actions(timer: timer, minutes: minutes, files: hasWorkspace ? 0 : files, narrow: narrow)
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

    private func calendarFace(narrow: Bool) -> some View {
        HStack(spacing: narrow ? 5 : compact ? 8 : 10) {
            Text(date, format: .dateTime.day())
                .font(.system(size: narrow ? 36 : compact ? 43 : 52, weight: .light))
                .monospacedDigit()
                .tracking(narrow ? -1.8 : -2.7)
                .fixedSize()

            VStack(alignment: .leading, spacing: 3) {
                Text(date, format: .dateTime.weekday(narrow || compact ? .abbreviated : .wide))
                    .font(.system(size: compact || narrow ? 11 : 13, weight: .semibold))
                    .foregroundStyle(coral)
                Text(date, format: .dateTime.month(narrow || compact ? .abbreviated : .wide))
                    .font(.system(size: compact || narrow ? 11 : 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.67))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        }
        .frame(width: narrow ? 80 : compact ? 106 : 143, alignment: .leading)
    }

    private func planSummary(_ today: TodaySummary?, narrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 5) {
            Text(today?.headline ?? "Today")
                .font(.system(size: narrow ? 13 : compact ? 15 : 17, weight: .semibold))
                .foregroundStyle(todayHovered ? Color.white : Color.white.opacity(0.93))
                .lineLimit(today?.nextTitle == nil ? 1 : 2)
                .minimumScaleFactor(today?.nextTitle == nil ? 0.82 : 1)
                .privacySensitive(today?.nextTitle != nil)
                .layoutPriority(1)

            Text(today?.detail ?? "Tasks and reminders")
                .font(.system(size: compact || narrow ? 11 : 12, weight: .medium))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(.white.opacity(todayHovered ? 0.84 : 0.67))

            if let today, today.total > 0 {
                GeometryReader { geometry in
                    Capsule().fill(.white.opacity(0.17))
                        .overlay(alignment: .leading) {
                            Capsule().fill(apricot)
                                .frame(width: geometry.size.width * today.fraction)
                                .animation(moves ? Motion.layout : nil, value: today.fraction)
                        }
                }
                .frame(maxWidth: compact ? 114 : 144)
                .frame(height: 3)
                .padding(.top, 2)
                .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func todayLabel(_ today: TodaySummary?) -> String {
        let fullDate = date.formatted(.dateTime.weekday(.wide).day().month(.wide))
        guard let today else { return fullDate }
        let detail = today.total > 0 ? "\(today.done.formatted()) of \(today.total.formatted()) complete" : today.detail
        return "\(fullDate), \(today.headline), \(detail)"
    }

    private func actions(timer: TimerTool?, minutes: Int, files: Int, narrow: Bool) -> some View {
        VStack(spacing: compact ? 3 : 5) {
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

            HStack(spacing: 3) {
                Button {
                    if isCurrent { AppModel.shared.notch.activate("task", keyboard: keyboard) }
                } label: {
                    Label("New task", systemImage: "plus")
                        .labelStyle(.titleAndIcon)
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .modifier(NotchGlanceHover())
                }
                .accessibilityLabel("New task")
                .help("New task  ⌘T")

                if files > 0 {
                    let filesLabel = files == 1 ? "1 parked file" : "\(files) parked files"
                    Button {
                        if isCurrent { AppModel.shared.notch.select(.tray, keyboard: keyboard) }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "tray")
                            Text(files > 99 ? "99+" : files.formatted()).monospacedDigit()
                        }
                        .padding(.horizontal, 3)
                        .frame(minWidth: 25, minHeight: 24)
                        .fixedSize(horizontal: true, vertical: false)
                        .modifier(NotchGlanceHover())
                    }
                    .accessibilityLabel(filesLabel)
                    .accessibilityHint("Opens Tray")
                    .help("Open Tray · \(filesLabel)")
                }
            }
            .font(.system(size: narrow ? 10 : 11, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.78)
        }
        .frame(width: files > 0 ? (narrow ? 109 : compact ? 121 : 130) : (narrow ? 97 : compact ? 105 : 114))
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
        .frame(maxWidth: .infinity, minHeight: compact ? 28 : 32)
        .contentShape(.capsule)

        if reduceTransparency || contrast == .increased {
            label
                .background(Color(red: 0.24, green: 0.15, blue: 0.11), in: .capsule)
                .overlay { Capsule().strokeBorder(apricot.opacity(0.5), lineWidth: 1).allowsHitTesting(false) }
                .modifier(NotchGlanceHover(foreground: nil))
        } else {
            label.glassEffect(.regular.tint(.orange.opacity(0.16)).interactive(moves), in: .capsule)
        }
    }
}

private struct TodaySummary {
    let open: Int
    let done: Int
    let upcoming: Int
    let nextTitle: String?

    var total: Int { open + done }
    var fraction: Double { total == 0 ? 0 : Double(done) / Double(total) }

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
