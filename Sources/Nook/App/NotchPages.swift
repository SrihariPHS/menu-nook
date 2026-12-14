import NookCore
import SwiftUI

struct NotchHeading: View {
    let icon: String
    let tint: Color
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                if icon == "calendar" {
                    VStack(spacing: 0) {
                        Text(Date.now.formatted(.dateTime.month(.abbreviated)).uppercased())
                            .font(.system(size: 9, weight: .heavy)).foregroundStyle(tint)
                        Text(Date.now.formatted(.dateTime.day())).font(.system(size: 18, weight: .bold, design: .rounded))
                    }
                } else {
                    Image(systemName: icon).font(.system(size: 20, weight: .medium)).foregroundStyle(tint.gradient)
                }
            }
            .frame(width: 43, height: 43)
            .background(tint.opacity(0.12), in: .rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(tint.opacity(0.26)) }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 19, weight: .semibold, design: .rounded))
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
    var selected = false
    var hint: String = ""
    let action: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint.mix(with: .white, by: 0.2).gradient)
                    .shadow(color: tint.opacity(0.30), radius: 7, y: 1)
                    .frame(height: 25)
                    .scaleEffect(Motion.moves && over ? 1.1 : 1)
                Text(label).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(over ? 1 : 0.9))
                    .lineLimit(1).minimumScaleFactor(0.84)
            }
            .frame(maxWidth: .infinity, minHeight: 36)
            .background { GlassLens(tint: tint, lit: selected || over) }
            .overlay { Capsule().strokeBorder(tint.opacity(selected ? 0.48 : 0)) }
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
            TextField("Find a tool, calculate, or type “task …”", text: Binding(
                get: { state.search ?? "" },
                set: { if state.search != nil { AppModel.shared.notch.findTools($0) } }
            ))
            .focused($focused).textFieldStyle(.plain)
            .accessibilityHint("Use arrows to choose a tool. Return opens it or copies a calculation.")
            Button { AppModel.shared.notch.select(.more, keyboard: true) } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.72))
                    .frame(width: 24, height: 26).contentShape(.rect)
            }
            .buttonStyle(SoftPress()).help("End search  Esc").accessibilityLabel("End search")
        }
        .padding(.horizontal, 10).frame(height: 32)
        .background { GlassWell(radius: 18) }
        .overlay { Capsule().strokeBorder(.orange.opacity(focused ? 0.52 : 0.13)) }
        .task {
            await Task.yield()
            guard !Task.isCancelled, state.open, state.search != nil else { return }
            focused = true
        }
    }
}

struct NotchTodayHeader: View {
    private var plan: PlanTool? { AppModel.shared.tool("plan") as? PlanTool }
    @AppStorage(Pref.planAgenda) private var agenda = false

    var body: some View {
        let open = plan?.todos.filter { !$0.isDone }.count ?? 0
        let date = open == 0 ? "Today" : open == 1 ? "One task left" : "\(open) tasks left"
        if let event = agenda ? plan?.links.agenda.first : nil {
            let time = event.start.formatted(date: .omitted, time: .shortened) + " – " +
                event.end.formatted(date: .omitted, time: .shortened)
            headerLink(title: event.title, detail: time, tint: event.color,
                       destination: "Open in Calendar", icon: "arrow.up.right") {
                AppModel.shared.notch.hide()
                PlanLinks.openInCalendar(event)
            }
        } else if agenda {
            NotchHeading(icon: "calendar", tint: .mint, title: date, detail: "No more events today")
        } else {
            headerLink(title: date, detail: "Connect Calendar", tint: .mint,
                       destination: "Open Plan settings", icon: "chevron.forward") {
                AppModel.shared.notch.hide()
                AppModel.shared.settings.show("plan")
            }
        }
    }

    private func headerLink(title: String, detail: String, tint: Color, destination: String,
                            icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                NotchHeading(icon: "calendar", tint: tint, title: title, detail: detail)
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.72))
                    .frame(width: 28)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(SoftPress())
        .accessibilityLabel("\(title), \(detail)")
        .accessibilityHint(destination)
        .help(destination)
    }
}

struct NotchToday: View {
    private var model: AppModel { .shared }
    @AppStorage(Pref.planStartMinutes) private var startMinutes = 25
    @State private var selected: UUID?
    @State private var completedID: UUID?

    var body: some View {
        let plan = model.tool("plan") as? PlanTool
        let tasks = plan?.todos.filter { !$0.isDone } ?? []
        let pending = tasks.first { $0.id == selected } ?? plan?.upNext ?? tasks.first
        let completing = completedID.flatMap { id in
            plan?.settling.contains(id) == true ? plan?.item(id) : nil
        }

        VStack(spacing: 8) {
            if let plan, let item = completing ?? pending {
                HStack(spacing: 4) {
                    taskRow(item, plan: plan).id(item.id)
                        .transition(Motion.moves ? .push(from: .trailing) : .opacity)
                    if tasks.count > 1 {
                        Menu {
                            ForEach(tasks) { candidate in
                                Button(candidate.title) { withAnimation(Motion.layout) { selected = candidate.id } }
                            }
                        } label: {
                            Text("\((tasks.firstIndex { $0.id == item.id } ?? 0) + 1)/\(tasks.count)")
                                .monospacedDigit().font(.caption)
                        }
                        .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Choose a task")
                    }
                }
                .padding(.horizontal, 7).frame(height: 37)
                .background(.white.opacity(0.08), in: .rect(cornerRadius: 14))
                .clipped()
            } else {
                Button { openPlan(.todo) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "checklist").foregroundStyle(.mint)
                        Text("No open tasks").foregroundStyle(.white.opacity(0.8))
                        Spacer(minLength: 4)
                        Text("Plan")
                        Image(systemName: "chevron.forward")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                }
                .help("Open Plan tasks")
                .background(.white.opacity(0.08), in: .rect(cornerRadius: 8))
                .transition(.opacity)
            }

            HStack(spacing: 4) {
                captureButton("New task", draft: model.notch.state.draftTask, icon: "plus",
                              tint: .mint, shortcut: "⌘T", destination: "task")
                captureButton("New note", draft: model.notch.state.draftNote, icon: "square.and.pencil",
                              tint: .yellow, shortcut: "⌘N", destination: "note")
                Button { openPlan(.note) } label: {
                    Label("Notes", systemImage: "note.text")
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                        .frame(maxWidth: .infinity, minHeight: 29)
                        .background(.white.opacity(0.07), in: .capsule)
                }
                .help("Open Plan notes")
            }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white)
        .buttonStyle(SoftPress())
    }

    private func taskRow(_ item: PlanItem, plan: PlanTool) -> some View {
        let hasTimer = plan.timer?.linked(to: item.id) != nil
        return HStack(spacing: 4) {
            Button {
                guard plan.item(item.id)?.isDone == false else { return }
                completedID = item.id
                plan.toggleDone(item.id)
                AccessibilityNotification.Announcement("Completed \(item.title)").post()
            } label: {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15, weight: .medium)).foregroundStyle(.mint)
                    .frame(width: 28, height: 26)
            }
            .disabled(item.isDone)
            .accessibilityLabel(item.isDone ? "Completed \(item.title)" : "Mark \(item.title) done")
            .help(item.isDone ? "Task completed" : "Mark done")

            Button { openPlan(.todo) } label: {
                HStack(spacing: 5) {
                    Text(item.title).lineLimit(1).strikethrough(item.isDone)
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.72))
                }
                .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
            }
            .accessibilityLabel(item.title)
            .accessibilityHint("Open Plan tasks")
            .help("\(item.title) · Open Plan tasks")

            if hasTimer {
                Button { model.notch.select(.focus) } label: {
                    Label("Timer", systemImage: "timer").foregroundStyle(.mint).padding(.trailing, 8)
                }.help("Manage timers")
            } else if !item.isDone, plan.timer != nil {
                Button {
                    guard plan.item(item.id)?.isDone == false else { return }
                    plan.startTimer(item.id)
                    if plan.timer?.linked(to: item.id) != nil {
                        selected = item.id
                        AccessibilityNotification.Announcement("Timer started for \(item.title)").post()
                    }
                } label: {
                    Label("Start", systemImage: "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.mint)
                        .padding(.horizontal, 8)
                        .frame(height: 26)
                        .background(.mint.opacity(0.11), in: .capsule)
                }
                .accessibilityLabel("Start a \(max(1, startMinutes))-minute timer for \(item.title)")
                .help("Start \(max(1, startMinutes)) min")
            }
        }
        .frame(height: 26)
    }

    private func captureButton(_ label: String, draft: String, icon: String, tint: Color,
                               shortcut: String, destination: String) -> some View {
        let title = draft.isEmpty ? label : (destination == "task" ? "Task draft" : "Note draft")
        return Button { model.notch.activate(destination) } label: {
            Label(title, systemImage: icon)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .foregroundStyle(tint)
                .frame(maxWidth: .infinity, minHeight: 29)
                .background(tint.opacity(0.10), in: .capsule)
        }
        .help("\(title)  \(shortcut)")
    }

    private func openPlan(_ kind: PlanItem.Kind) {
        (model.tool("plan") as? PlanTool)?.tab = kind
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
        VStack(spacing: 4) {
            HStack(spacing: 5) {
                Button {
                    if isCurrent { AppModel.shared.notch.back() }
                } label: {
                    Image(systemName: "chevron.backward")
                        .frame(width: 26, height: 22)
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
                    .frame(height: 28)
                    .background(.white.opacity(0.09), in: .rect(cornerRadius: 8))
                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(tint.opacity(focused ? 0.65 : 0.22)) }

                Button(action: save) {
                    Text(saveLabel)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(hasText ? .black : .white.opacity(0.62))
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(hasText ? tint : .white.opacity(0.09), in: .rect(cornerRadius: 8))
                }
                .disabled(!hasText)
                .help("\(saveLabel)  ↩")
            }
        }
        .buttonStyle(SoftPress())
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
            HStack(spacing: 4) {
                Text(title)
                if !selected && !draft.isEmpty {
                    Circle().fill(color).frame(width: 4, height: 4)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 22)
            .foregroundStyle(selected ? color : .white.opacity(0.82))
            .background(color.opacity(selected ? 0.16 : 0.06), in: .rect(cornerRadius: 6))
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
