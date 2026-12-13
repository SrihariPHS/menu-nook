import NookCore
import SwiftUI

/// The five destinations share one baseline and a selection indicator.
struct NotchTabs: View {
    let state: NotchController.Presentation
    let hasFiles: Bool
    @State private var hover: NotchController.Page?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(NotchController.Page.allCases) { page in
                let active = page == state.page
                let tint = page.tint.mix(with: .white, by: 0.2)
                Button { AppModel.shared.notch.select(page) } label: {
                    Text(page.rawValue)
                        .font(.system(size: 12, weight: active ? .semibold : .medium))
                        .lineLimit(1).minimumScaleFactor(0.72)
                        .foregroundStyle(active ? tint : .white.opacity(page == hover ? 1 : 0.65))
                        .overlay(alignment: .topTrailing) {
                            if hasFiles && page == .tray && !active {
                                Circle().fill(.cyan).frame(width: 4, height: 4).offset(x: 6, y: 2)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .bottom) {
                            if active {
                                Capsule().fill(tint).frame(width: 16, height: 2)
                                    .shadow(color: tint.opacity(0.55), radius: 4)
                                    .padding(.bottom, 1)
                                    .transition(.opacity)
                            }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(PressableStyle(scale: 0.94))
                .accessibilityAddTraits(active ? .isSelected : [])
                .help(page.rawValue + "  ⌘" + String((NotchController.Page.allCases.firstIndex(of: page) ?? 0) + 1))
                .onHover { hover = $0 ? page : (hover == page ? nil : hover) }
            }
        }
        .overlay(alignment: .top) {
            Rectangle().fill(.white.opacity(0.11)).frame(height: 1).allowsHitTesting(false)
        }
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
        let rows = max(1, min(3, Int((height - 4) / 40)))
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
    var body: some View {
        let event = agenda ? plan?.links.agenda.first : nil
        let date = Date.now.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
        Button {
            let model = AppModel.shared
            if let event {
                model.notch.hide()
                PlanLinks.openInCalendar(event)
            } else if !agenda {
                model.settings.show("plan")
            } else {
                model.folder.openFromNotch(select: "plan")
            }
        } label: {
            NotchHeading(icon: "calendar", tint: event?.color ?? .mint, title: event?.title ?? date,
                         detail: event.map { $0.start.formatted(date: .omitted, time: .shortened) + " – " +
                            $0.end.formatted(date: .omitted, time: .shortened) } ??
                            (agenda ? "No more events today" : "Connect Calendar  ›"))
        }
        .buttonStyle(PressableStyle())
        .help(event == nil ? "Calendar and Plan" : "Show event in Calendar")
    }
}

struct NotchToday: View {
    private var model: AppModel { .shared }
    var body: some View {
        let plan = model.tool("plan") as? PlanTool
        let next = plan?.upNext ?? plan?.todos.first { !$0.isDone }
        HStack(spacing: 3) {
            if let item = next, let plan {
                HStack(spacing: 4) {
                    Button { plan.toggleDone(item.id) } label: {
                        Image(systemName: "circle").font(.system(size: 16)).foregroundStyle(.mint)
                            .frame(width: 27, height: 40).contentShape(.rect)
                    }
                    .accessibilityLabel("Complete \(item.title)")
                    .help("Mark done")
                    Button {
                        plan.tab = .todo
                        model.notch.activate("plan")
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Up next").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.mint)
                            Text(item.title).font(.system(size: 12, weight: .medium)).lineLimit(2)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .buttonStyle(PressableStyle())
                .frame(minWidth: 80, idealWidth: 145, maxWidth: 145)
            } else {
                NotchAction(label: "Plan", icon: "checklist", tint: .mint) { model.notch.activate("plan") }
            }
            NotchAction(label: "New task", icon: "plus.circle", tint: .mint, hint: "New task  ⌘T") { model.notch.activate("task") }
            NotchAction(label: "New note", icon: "square.and.pencil", tint: .yellow, hint: "New note  ⌘N") { model.notch.activate("note") }
            NotchAction(label: "Notes", icon: "note.text", tint: .yellow) {
                plan?.tab = .note
                model.notch.activate("plan")
            }
        }
        .foregroundStyle(.white)
        .animation(Motion.layout, value: next?.id)
    }
}

/// Drafts survive an accidental dismissal but are never persisted until Return.
struct NotchComposer: View {
    @Bindable var state: NotchController.Presentation
    let note: Bool
    @FocusState private var focused: Bool
    private var text: String { note ? state.draftNote : state.draftTask }
    private var tint: Color { note ? .yellow : .mint }

    var body: some View {
        HStack(spacing: 8) {
            Button { AppModel.shared.notch.back() } label: {
                Image(systemName: "chevron.backward").frame(width: 26, height: 32)
            }
            .accessibilityLabel("Back to Today")
            TextField(note ? "Write a note" : "What needs doing?", text: note ? $state.draftNote : $state.draftTask)
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .focused($focused)
                .onSubmit(save)
                .padding(.horizontal, 12).frame(height: 34)
                .background(.white.opacity(0.09), in: .capsule)
                .overlay(Capsule().strokeBorder(tint.opacity(focused ? 0.65 : 0.2)))
                .onAppear { focused = true }
            Button(action: save) {
                Image(systemName: "checkmark").font(.system(size: 14, weight: .bold))
                    .frame(width: 32, height: 32).foregroundStyle(.black).background(tint.gradient, in: .circle)
            }
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel(note ? "Save note" : "Add task")
        }
        .buttonStyle(PressableStyle())
        .foregroundStyle(.white)
    }

    private func save() {
        let model = AppModel.shared
        guard let plan = model.tool("plan") as? PlanTool,
              plan.add(text, kind: note ? .note : .todo, parse: !note) != nil else { return }
        if note { state.draftNote = "" } else { state.draftTask = "" }
        model.notch.back()
        model.notch.confirm(note ? "Note saved" : "Task added")
    }
}
