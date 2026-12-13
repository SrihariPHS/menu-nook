import NookCore
import SwiftUI

/// The idle Home dashboard. Its preview uses the calendar and skips live app data.
struct NotchGlance: View {
    let state: NotchController.Presentation
    let compact: Bool
    let preview: Bool

    @AppStorage(Pref.notchTaskTitle) private var showsTitles = false
    @AppStorage(Pref.planStartMinutes) private var startMinutes = 25
    @State private var date = Date.now

    private let warm = Color(red: 1, green: 0.64, blue: 0.44)
    private var isCurrent: Bool { !preview && state.open && state.page == .home && state.entry == nil }

    var body: some View {
        let model = preview ? nil : AppModel.shared
        let plan = model?.tool("plan") as? PlanTool
        let timer = model?.tool("timer") as? TimerTool
        let files = model?.notch.tray.items.files.count ?? 0
        let minutes = preview ? 25 : max(1, startMinutes)
        let today = plan.map { TodaySummary(items: $0.items, date: date, showsTitles: showsTitles, timer: timer) }

        GeometryReader { geometry in
            let narrow = geometry.size.width < 315
            HStack(spacing: narrow ? 6 : 12) {
                Button {
                    if isCurrent { AppModel.shared.notch.select(.today) }
                } label: {
                    HStack(spacing: narrow ? 9 : 15) {
                        calendarFace(narrow: narrow)
                        planSummary(today, narrow: narrow)
                    }
                    .padding(.horizontal, narrow ? 4 : 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .modifier(NotchGlanceHover())
                }
                .accessibilityLabel(todayLabel(today))
                .accessibilityHint("Opens Today")
                .help("Open Today")

                actions(timer: timer, minutes: minutes, files: files, narrow: narrow)
            }
            .padding(.vertical, compact ? 2 : 5)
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
        HStack(spacing: narrow ? 5 : 7) {
            Text(date, format: .dateTime.day())
                .font(.system(size: narrow ? 30 : compact ? 34 : 40, weight: .light))
                .monospacedDigit()
                .tracking(-1.5)
                .fixedSize()

            VStack(alignment: .leading, spacing: 2) {
                Text(date, format: .dateTime.weekday(narrow || compact ? .abbreviated : .wide))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(warm)
                Text(date, format: .dateTime.month(.abbreviated))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .frame(width: narrow ? 68 : compact ? 80 : 105, alignment: .leading)
    }

    private func planSummary(_ today: TodaySummary?, narrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(today?.headline ?? "Today")
                .font(.system(size: compact ? 13 : 15, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(today?.nextTitle == nil ? 0.8 : 1)
                .privacySensitive(today?.nextTitle != nil)

            if let today, today.total > 0 {
                if !narrow {
                    Text(today.progressLabel)
                        .font(.system(size: 10, weight: .medium))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(.white.opacity(0.67))
                }
                GeometryReader { geometry in
                    Capsule().fill(.white.opacity(0.16))
                        .overlay(alignment: .leading) {
                            Capsule().fill(.mint)
                                .frame(width: geometry.size.width * today.fraction)
                        }
                }
                .frame(maxWidth: 108)
                .frame(height: 3)
                .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func todayLabel(_ today: TodaySummary?) -> String {
        let fullDate = date.formatted(.dateTime.weekday(.wide).day().month(.wide))
        guard let today else { return fullDate }
        if today.total == 0 { return "\(fullDate), \(today.headline)" }
        return "\(fullDate), \(today.headline), \(today.progressLabel)"
    }

    private func actions(timer: TimerTool?, minutes: Int, files: Int, narrow: Bool) -> some View {
        VStack(spacing: 2) {
            Button {
                guard isCurrent, let timer, timer.soonest == nil else { return }
                timer.add(seconds: Double(minutes) * 60, name: "Focus")
                AccessibilityNotification.Announcement("Started a \(minutes)-minute focus timer").post()
            } label: {
                Label("Focus \(minutes)m", systemImage: "play.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .foregroundStyle(warm)
                    .frame(maxWidth: .infinity, minHeight: compact ? 23 : 25)
                    .background(warm.opacity(0.12), in: .rect(cornerRadius: 7))
                    .modifier(NotchGlanceHover())
            }
            .disabled(!preview && timer == nil)
            .accessibilityLabel("Start a \(minutes)-minute focus timer")
            .help("Start a \(minutes)-minute focus timer")

            HStack(spacing: 2) {
                Button {
                    if isCurrent { AppModel.shared.notch.activate("task") }
                } label: {
                    Label(narrow && files > 0 ? "Task" : "New task", systemImage: "plus")
                        .foregroundStyle(.white.opacity(0.86))
                        .frame(maxWidth: .infinity, minHeight: 22)
                        .modifier(NotchGlanceHover())
                }
                .accessibilityLabel("New task")
                .help("New task  ⌘T")

                if files > 0 {
                    let filesLabel = files == 1 ? "1 parked file" : "\(files) parked files"
                    Button {
                        if isCurrent { AppModel.shared.notch.select(.tray) }
                    } label: {
                        Label(files > 99 ? "99+" : files.formatted(), systemImage: "tray")
                            .monospacedDigit()
                            .foregroundStyle(.cyan)
                            .padding(.horizontal, 3)
                            .frame(minWidth: 28, minHeight: 22)
                            .modifier(NotchGlanceHover())
                    }
                    .accessibilityLabel(filesLabel)
                    .accessibilityHint("Opens Tray")
                    .help("Open Tray · \(filesLabel)")
                }
            }
            .font(.system(size: 10, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.82)
        }
        .frame(width: narrow ? 96 : 118)
    }
}

private struct TodaySummary {
    let open: Int
    let done: Int
    let upcoming: Int
    let nextTitle: String?

    var total: Int { open + done }
    var fraction: Double { total == 0 ? 0 : Double(done) / Double(total) }
    var progressLabel: String { "\(done) of \(total) done today" }

    var headline: String {
        if let nextTitle { return nextTitle }
        if open > 0 { return open == 1 ? "1 task" : "\(open.formatted(.number.notation(.compactName))) tasks" }
        if upcoming > 0 { return "\(upcoming.formatted(.number.notation(.compactName))) upcoming" }
        return done > 0 ? "All done today" : "No open tasks"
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
    @State private var hovered = false

    func body(content: Content) -> some View {
        content
            .background(.white.opacity(hovered ? 0.07 : 0), in: .rect(cornerRadius: 7))
            .contentShape(.rect)
            .onHover { inside in withAnimation(Motion.press) { hovered = inside } }
    }
}
