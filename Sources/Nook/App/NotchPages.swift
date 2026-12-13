import NookCore
import SwiftUI

/// The same controls stay above the content on every page, including while editing.
struct NotchTabs: View {
    let state: NotchController.Presentation
    let labeled: Bool
    let fileCount: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Namespace private var selection
    @State private var hovered: String?
    private var model: AppModel { .shared }

    private static func sectionWidth(_ labeled: Bool) -> CGFloat { labeled ? 90 : 40 }
    private static let sectionSpacing: CGFloat = 3
    private static let utilityWidth: CGFloat = 28
    private static let utilitySpacing: CGFloat = 2
    private static let separate: CGFloat = 8

    static func anchor(for page: NotchController.Page, width: CGFloat) -> UnitPoint {
        guard width > 0, let index = NotchController.Page.allCases.firstIndex(of: page) else { return .top }
        let count = CGFloat(NotchController.Page.allCases.count)
        let available = width - 2 * utilityWidth - utilitySpacing - separate - (count - 1) * sectionSpacing
        let slot = min(sectionWidth(width >= 530), max(0, available / count))
        let center = CGFloat(index) * (slot + sectionSpacing) + slot / 2
        return UnitPoint(x: min(1, center / width), y: 0)
    }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: Self.sectionSpacing) {
                ForEach(Array(NotchController.Page.allCases.enumerated()), id: \.element) { index, page in
                    let selected = page == state.page
                    let name = page == .more ? "Tools" : page.rawValue
                    let count = page == .tray ? fileCount : 0
                    Button {
                        model.notch.select(page, keyboard: NSApp.currentEvent?.type == .keyDown)
                    } label: {
                        control(name, icon: icon(for: page), width: Self.sectionWidth(labeled), selected: selected, count: count)
                    }
                    .background {
                        Color.clear
                            .matchedGeometryEffect(id: page, in: selection)
                            .padding(.horizontal, 2)
                            .padding(.vertical, 5)
                    }
                    .accessibilityLabel(name)
                    .accessibilityValue(page == .tray ? (count == 1 ? "1 file" : "\(count) files") : "")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .help("\(name)  ⌘\(index + 1)")
                }
            }
            .background {
                selectionPill
                    .matchedGeometryEffect(id: state.page, in: selection, isSource: false)
                    .transaction {
                        if reduceMotion || !Motion.moves { $0.animation = nil }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: Self.separate)
            HStack(spacing: Self.utilitySpacing) {
                utility("Notch & Island settings", icon: "gearshape", help: "Notch & Island settings  ⌘,") {
                    model.notch.hide()
                    model.settings.show("notch")
                }
                utility("Close Quick Actions", icon: "xmark", help: "Close Quick Actions  Esc") {
                    model.notch.hide()
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(PressableStyle(scale: 0.97))
    }

    private var selectionPill: some View {
        let solid = reduceTransparency || contrast == .increased
        return Capsule()
            .fill(LinearGradient(colors: solid ? [Color(white: 0.22), Color(white: 0.22)]
                                  : [.white.opacity(0.17), .white.opacity(0.08)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay {
                Capsule().strokeBorder(.white.opacity(solid ? 0.37 : 0.16), lineWidth: 0.75)
            }
    }

    private func icon(for page: NotchController.Page) -> String {
        switch page {
        case .home: "house"
        case .today: "calendar"
        case .media: "play.circle"
        case .tray: "tray"
        case .more: "square.grid.2x2"
        }
    }

    private func control(_ name: String, icon: String, width: CGFloat, selected: Bool = false, count: Int = 0) -> some View {
        let over = hovered == name
        return HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 13, weight: selected ? .semibold : .medium))
            if width > 40 {
                Text(name).font(.system(size: 12, weight: selected ? .semibold : .medium))
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
            if count > 0 {
                Text(count > 99 ? "99+" : "\(count)")
                    .font(.system(size: 9, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .foregroundStyle(.white.opacity(selected || over ? 1 : 0.73))
        .accessibilityHidden(true)
        .frame(maxWidth: width, maxHeight: .infinity)
        .background {
            Capsule()
                .fill(.white.opacity(over && !selected ? 0.09 : 0))
                .padding(.horizontal, 2)
                .padding(.vertical, 5)
        }
        .contentShape(.rect)
        .onHover { inside in
            if inside { hovered = name } else if hovered == name { hovered = nil }
        }
    }

    private func utility(_ name: String, icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            control(name, icon: icon, width: Self.utilityWidth)
                .frame(width: Self.utilityWidth)
        }
        .accessibilityLabel(name)
        .help(help)
    }
}

struct NotchHeading: View {
    let icon: String
    let tint: Color
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium)).foregroundStyle(tint.gradient)
                .frame(width: 36, height: 36)
                .shadow(color: tint.opacity(0.35), radius: 8)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 18, weight: .semibold))
                Text(detail).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.74))
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(.white)
        .accessibilityElement(children: .combine)
    }
}

struct NotchAction: View {
    let label: String
    let icon: String
    let tint: Color
    var hint: String = ""
    let action: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(tint.mix(with: .white, by: 0.2).gradient)
                    .shadow(color: tint.opacity(0.30), radius: 7, y: 1)
                    .frame(height: 25)
                    .scaleEffect(Motion.moves && over ? 1.1 : 1)
                Text(label).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(over ? 1 : 0.9))
                    .lineLimit(1).minimumScaleFactor(0.84)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(tint.opacity(over ? 0.13 : 0), in: .rect(cornerRadius: 15))
            .contentShape(.rect)
        }
        .onHover { inside in withAnimation(Motion.press) { over = inside } }
        .buttonStyle(PressableStyle(scale: 0.91))
        .accessibilityLabel(label).help(hint.isEmpty ? label : hint)
    }
}

struct NotchToolSearch: View {
    let state: NotchController.Presentation
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.orange)
            TextField("Find a tool", text: Binding(
                get: { state.search ?? "" },
                set: { if state.search != nil { AppModel.shared.notch.findTools($0) } }
            ))
            .focused($focused).textFieldStyle(.plain)
            .accessibilityHint("Use up and down arrows to choose a result. Return opens it.")
            Button { AppModel.shared.notch.select(.more, keyboard: true) } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.72))
                    .frame(width: 24, height: 26).contentShape(.rect)
            }
            .buttonStyle(PressableStyle()).help("End search  Esc").accessibilityLabel("End search")
        }
        .padding(.horizontal, 10).frame(height: 32)
        .background(.white.opacity(0.08), in: .capsule)
        .overlay { Capsule().strokeBorder(.orange.opacity(focused ? 0.52 : 0.13)) }
        .onAppear { focused = true }
    }
}

struct NotchDirectory<Cell: View>: View {
    let ids: [String]
    let columns: Int
    let height: CGFloat
    let focused: String?
    let searching: Bool
    @ViewBuilder let cell: (String) -> Cell

    // Fit whole rows at rest, keeping the last row clear of the tab divider.
    private var rowHeight: CGFloat {
        let rows = max(1, min(columns == 4 ? 4 : 3, Int((height - 4) / 40)))
        return max(36, floor((height - 4) / CGFloat(rows)) - 4)
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(stride(from: 0, to: ids.count, by: columns)), id: \.self) { start in
                        let row = ids[start..<min(start + columns, ids.count)]
                        HStack(spacing: 4) {
                            ForEach(row, id: \.self, content: cell)
                        }
                        .containerRelativeFrame(.horizontal, count: columns, span: row.count, spacing: 4)
                        .frame(height: rowHeight)
                        .id(start)
                    }
                    if !searching {
                        Button {
                            AppModel.shared.settings.show("notch")
                        } label: {
                            Label("Edit Home shortcuts", systemImage: "slider.horizontal.3")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white.opacity(0.88))
                                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                                .padding(.horizontal, 12)
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
                .padding(.vertical, 4)
            }
            .defaultScrollAnchor(.top)
            .scrollIndicators(.visible)
            .onChange(of: focused, initial: true) {
                if let focused, let index = ids.firstIndex(of: focused) {
                    scroll.scrollTo(index - index % columns)
                }
            }
        }
    }
}

struct NotchTodayHeader: View {
    private var plan: PlanTool? { AppModel.shared.tool("plan") as? PlanTool }
    @AppStorage(Pref.planAgenda) private var agenda = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let date = Date.now.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
        GeometryReader { geometry in
            let wide = geometry.size.width >= 450
            HStack(spacing: 12) {
                if wide {
                    NotchHeading(icon: "calendar", tint: .mint, title: "Today", detail: date)
                        .accessibilityAddTraits(.isHeader)
                }
                calendar(date, wide: wide)
                    .frame(maxWidth: wide ? min(geometry.size.width * 0.54, 288) : .infinity)
            }
            .frame(maxHeight: .infinity)
        }
        .transaction { if reduceMotion { $0.animation = nil } }
    }

    @ViewBuilder private func calendar(_ date: String, wide: Bool) -> some View {
        if let event = agenda ? plan?.links.agenda.first : nil {
            let time = event.start.formatted(date: .omitted, time: .shortened) + " – " +
                event.end.formatted(date: .omitted, time: .shortened)
            headerLink(title: event.title, detail: time, tint: event.color, wide: wide,
                       destination: "Open in Calendar", icon: "arrow.up.right") {
                AppModel.shared.notch.hide()
                PlanLinks.openInCalendar(event)
            }
        } else if wide && agenda {
            Label("No upcoming timed events", systemImage: "calendar.badge.checkmark")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.68))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 8)
        } else if agenda {
            NotchHeading(icon: "calendar", tint: .mint, title: date, detail: "No upcoming timed events")
        } else if wide {
            Button {
                openCalendarSettings()
            } label: {
                Label("Connect Calendar", systemImage: "calendar.badge.plus")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(.white.opacity(0.07), in: .rect(cornerRadius: 9))
            }
            .buttonStyle(PressableStyle(scale: reduceMotion ? 1 : 0.98))
            .foregroundStyle(.white.opacity(0.85))
            .help("Open Plan settings")
            .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            headerLink(title: date, detail: "Connect Calendar", tint: .mint, wide: false,
                       destination: "Open Plan settings", icon: "chevron.forward", action: openCalendarSettings)
        }
    }

    private func headerLink(title: String, detail: String, tint: Color, wide: Bool, destination: String,
                            icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if wide {
                    Capsule().fill(tint).frame(width: 3, height: 22).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.system(size: 13, weight: .semibold))
                        Text(detail)
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.72))
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    NotchHeading(icon: "calendar", tint: tint, title: title, detail: detail)
                }
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.72))
                    .frame(width: wide ? 20 : 28)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, wide ? 9 : 0)
            .frame(height: wide ? 42 : nil)
            .background(.white.opacity(wide ? 0.07 : 0), in: .rect(cornerRadius: 10))
        }
        .buttonStyle(PressableStyle(scale: reduceMotion ? 1 : 0.98))
        .accessibilityLabel("\(title), \(detail)")
        .accessibilityHint(destination)
        .help(destination)
    }

    private func openCalendarSettings() {
        AppModel.shared.notch.hide()
        AppModel.shared.settings.show("plan")
    }
}

struct NotchToday: View {
    private var model: AppModel { .shared }
    @AppStorage(Pref.planStartMinutes) private var startMinutes = 25
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startedID: UUID?
    @State private var completedID: UUID?

    var body: some View {
        let plan = model.tool("plan") as? PlanTool
        GeometryReader { geometry in
            let expanded = geometry.size.width >= 450 && geometry.size.height >= 148
            let rowHeight: CGFloat = expanded ? 42 : 34
            let toolbarHeight: CGFloat = expanded ? 34 : 32
            let gap: CGFloat = expanded ? 10 : 8
            VStack(spacing: gap) {
                Group {
                    if let plan {
                        if expanded {
                            agenda(plan, rowHeight: rowHeight)
                        } else if let item = compactTask(plan) {
                            taskRow(item, plan: plan, height: rowHeight, expanded: false)
                                .id(item.id)
                                .transition(.opacity)
                        } else {
                            emptyTasks(height: rowHeight)
                        }
                    } else {
                        emptyTasks(height: rowHeight)
                    }
                }
                .frame(height: expanded ? geometry.size.height - gap - toolbarHeight : rowHeight, alignment: .top)
                captureControls(height: toolbarHeight)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white)
        .buttonStyle(PressableStyle(scale: reduceMotion ? 1 : 0.98))
        .transaction { if reduceMotion { $0.animation = nil } }
    }

    @ViewBuilder private func agenda(_ plan: PlanTool, rowHeight: CGFloat) -> some View {
        let tasks = plan.todos.filter { !$0.isDone || plan.settling.contains($0.id) }
        if tasks.isEmpty {
            emptyTasks(height: rowHeight)
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(tasks) { task in
                        taskRow(task, plan: plan, height: rowHeight, expanded: true)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.visible)
            .contentMargins(.trailing, 8, for: .scrollContent)
            .accessibilityLabel("Open tasks")
        }
    }

    private func compactTask(_ plan: PlanTool) -> PlanItem? {
        if let completedID, plan.settling.contains(completedID), let item = plan.item(completedID) { return item }
        if let startedID, plan.timer?.linked(to: startedID) != nil, let item = plan.item(startedID) { return item }
        return plan.upNext ?? plan.todos.first { !$0.isDone }
    }

    private func emptyTasks(height: CGFloat) -> some View {
        Button { openPlan(.todo) } label: {
            HStack(spacing: 8) {
                Image(systemName: "checklist").foregroundStyle(.mint)
                Text("No open tasks").foregroundStyle(.white.opacity(0.8))
                Spacer(minLength: 4)
                Text("Open Plan")
                Image(systemName: "chevron.forward")
                    .font(.system(size: 9, weight: .semibold))
            }
            .padding(.horizontal, 9)
            .frame(height: height)
            .background(.white.opacity(0.07), in: .rect(cornerRadius: 11))
        }
        .accessibilityLabel("No open tasks. Open Plan")
        .help("Open Plan tasks")
    }

    private func taskRow(_ item: PlanItem, plan: PlanTool, height: CGFloat, expanded: Bool) -> some View {
        let title = item.title.isEmpty ? "Untitled task" : item.title
        let reminder = item.remindAt.map { reminderText($0) }
        let timer = plan.timer?.linked(to: item.id)
        return HStack(spacing: expanded ? 8 : 6) {
            Button {
                guard plan.item(item.id)?.isDone == false else { return }
                if !expanded { completedID = item.id }
                plan.toggleDone(item.id)
                AccessibilityNotification.Announcement("Completed \(title)").post()
            } label: {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(item.isDone ? .mint : .white.opacity(0.75))
                    .frame(width: expanded ? 34 : 28, height: height)
            }
            .disabled(item.isDone)
            .accessibilityLabel(item.isDone ? "Completed \(title)" : "Mark \(title) done")
            .help(item.isDone ? "Task completed" : "Mark done")

            Button { openPlan(.todo, itemID: item.id) } label: {
                HStack(spacing: 7) {
                    Text(title)
                        .font(.system(size: expanded ? 13 : 12, weight: .medium))
                        .strikethrough(item.isDone)
                        .foregroundStyle(.white.opacity(item.isDone ? 0.64 : 0.96))
                    if expanded, let reminder, !item.isDone {
                        Spacer(minLength: 8)
                        Text(reminder)
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.71))
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
            }
            .accessibilityLabel(title)
            .accessibilityValue(item.isDone ? "Completed" : reminder.map { "Reminder: \($0)" } ?? "")
            .accessibilityHint("Open task in Plan")
            .help(reminder.map { "\(title) · Reminder: \($0)" } ?? title)

            if plan.timer != nil {
                ZStack {
                    if let timer {
                        let paused = timer.state == .paused
                        Label(paused ? "Paused" : "Running", systemImage: paused ? "pause.fill" : "timer")
                            .accessibilityLabel(paused ? "Timer paused for \(title)" : "Timer running for \(title)")
                    } else if !item.isDone {
                        Button {
                            guard plan.item(item.id)?.isDone == false else { return }
                            plan.startTimer(item.id)
                            if plan.timer?.linked(to: item.id) != nil {
                                if !expanded { startedID = item.id }
                                AccessibilityNotification.Announcement("Timer started for \(title)").post()
                            }
                        } label: {
                            Label("Start", systemImage: "play.fill")
                                .frame(maxWidth: .infinity)
                                .frame(height: 30)
                                .background(.mint.opacity(0.12), in: .rect(cornerRadius: 8))
                        }
                        .accessibilityLabel("Start a \(max(1, startMinutes))-minute timer for \(title)")
                        .help("Start \(max(1, startMinutes)) min")
                    }
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.mint)
                .lineLimit(1)
                .frame(width: 76, height: height)
                .padding(.trailing, 4)
            }
        }
        .padding(.trailing, plan.timer == nil ? 8 : 0)
        .frame(height: height)
        .background(.white.opacity(0.07), in: .rect(cornerRadius: 11))
    }

    private func reminderText(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private func captureControls(height: CGFloat) -> some View {
        HStack(spacing: 6) {
            captureButton("New task", draft: model.notch.state.draftTask, icon: "plus",
                          tint: .mint, shortcut: "⌘T", destination: "task", height: height)
            captureButton("New note", draft: model.notch.state.draftNote, icon: "square.and.pencil",
                          tint: .yellow, shortcut: "⌘N", destination: "note", height: height)
            Button { openPlan(.note) } label: {
                Label("Notes", systemImage: "note.text")
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .frame(maxWidth: .infinity, minHeight: height)
                    .background(.white.opacity(0.07), in: .rect(cornerRadius: 11))
            }
            .help("Open Plan notes")
        }
    }

    private func captureButton(_ label: String, draft: String, icon: String, tint: Color,
                               shortcut: String, destination: String, height: CGFloat) -> some View {
        let title = draft.isEmpty ? label : (destination == "task" ? "Task draft" : "Note draft")
        return Button { model.notch.activate(destination) } label: {
            Label(title, systemImage: icon)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .foregroundStyle(tint)
                .frame(maxWidth: .infinity, minHeight: height)
                .background(tint.opacity(0.10), in: .rect(cornerRadius: 11))
        }
        .help("\(title)  \(shortcut)")
    }

    private func openPlan(_ kind: PlanItem.Kind, itemID: UUID? = nil) {
        if let plan = model.tool("plan") as? PlanTool {
            plan.tab = kind
            if let itemID { plan.expanded = itemID }
        }
        model.notch.activate("plan")
    }
}

/// Task and note drafts are independent and belong to the notch controller.
struct NotchComposer: View {
    @Bindable var state: NotchController.Presentation
    let note: Bool
    private let entryID: UUID
    @FocusState private var focused: Bool
    @State private var saveFailed = false

    init(state: NotchController.Presentation, note: Bool) {
        self.state = state
        self.note = note
        entryID = state.entryID
    }

    private var isCurrent: Bool { state.open && state.entryID == entryID && state.entry == (note ? .note : .task) }
    private var text: String { note ? state.draftNote : state.draftTask }
    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var tint: Color { note ? .yellow : .mint }
    private var saveLabel: String { note ? "Save note" : "Add task" }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 5) {
                Button {
                    if isCurrent { AppModel.shared.notch.back() }
                } label: {
                    Image(systemName: "chevron.backward")
                        .frame(width: 26, height: 28)
                }
                .accessibilityLabel("Back")
                .help("Back · Draft kept  Esc")

                modeButton("Task", isNote: false)
                modeButton("Note", isNote: true)

                Spacer(minLength: 0)
                if saveFailed {
                    Text("Couldn’t save. Draft kept.").foregroundStyle(.orange)
                } else if !note {
                    Text("Add a time for a reminder").foregroundStyle(.white.opacity(0.72))
                }
            }
            .font(.system(size: 11, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.8)

            HStack(spacing: 6) {
                TextField(note ? "Write a note" : "What needs doing?", text: note ? $state.draftNote : $state.draftTask)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .focused($focused)
                    .onSubmit(save)
                    .accessibilityLabel(note ? "Note draft" : "Task draft")
                    .accessibilityHint(note ? "Press Return to save." : "Add a time for a reminder. Press Return to add the task.")
                    .padding(.horizontal, 9)
                    .frame(height: 36)
                    .background(.white.opacity(0.09), in: .rect(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(tint.opacity(focused ? 0.65 : 0.22)) }

                Button(action: save) {
                    Text(saveLabel)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(hasText ? .black : .white.opacity(0.62))
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(height: 36)
                        .background(hasText ? tint : .white.opacity(0.09), in: .rect(cornerRadius: 12))
                }
                .disabled(!hasText)
                .help("\(saveLabel)  ↩")
            }
        }
        .buttonStyle(PressableStyle())
        .foregroundStyle(.white)
        .allowsHitTesting(isCurrent)
        .accessibilityHidden(!isCurrent)
        .task(id: entryID) {
            await Task.yield()
            guard !Task.isCancelled, isCurrent else { return }
            focused = true
        }
        .onChange(of: text) { saveFailed = false }
    }

    private func modeButton(_ title: String, isNote: Bool) -> some View {
        let selected = note == isNote
        let draft = isNote ? state.draftNote : state.draftTask
        let color: Color = isNote ? .yellow : .mint
        return Button {
            guard isCurrent, !selected else { return }
            AppModel.shared.notch.activate(isNote ? "note" : "task")
        } label: {
            HStack(spacing: 6) {
                Text(title)
                if !selected && !draft.isEmpty {
                    Circle().fill(color).frame(width: 4, height: 4)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .foregroundStyle(selected ? color : .white.opacity(0.82))
            .background(color.opacity(selected ? 0.16 : 0.06), in: .rect(cornerRadius: 10))
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(!selected && !draft.isEmpty ? "Draft kept" : "")
    }

    private func save() {
        guard isCurrent, hasText else { return }
        let model = AppModel.shared
        guard let plan = model.tool("plan") as? PlanTool,
              plan.add(text, kind: note ? .note : .todo, parse: !note) != nil else {
            saveFailed = true
            AccessibilityNotification.Announcement("Couldn’t save. Draft kept.").post()
            return
        }
        if note { state.draftNote = "" } else { state.draftTask = "" }
        model.notch.back()
        let message = note ? "Note saved" : "Task added"
        model.notch.confirm(message)
        AccessibilityNotification.Announcement(message).post()
    }
}
