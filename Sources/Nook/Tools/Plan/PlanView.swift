import NookCore
import SwiftUI

/// The Plan panel inside the folder: tabs, the add line, and the list. Exists only while the
/// folder is open, so row countdowns never tick in the background.
struct PlanView: View {
    @Bindable var tool: PlanTool
    let folder: FolderModel

    /// Kept across quits and updates, so a half-typed to-do is still there.
    @AppStorage(Pref.planDraft) private var text = ""
    /// +1 moving right (to Notes), -1 moving left: the list slides in from that side.
    @State private var direction: CGFloat = 1
    @FocusState private var inputFocused: Bool
    @Namespace private var tabs
    @AppStorage(Pref.wisdomInPlan) private var wisdomInPlan = true

    private var rows: [PlanItem] { tool.tab == .todo ? tool.todos : tool.notes }
    private var parsed: Date? { text.isEmpty ? nil : PlanInput.parse(text, now: .now).remindAt }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if wisdomInPlan, let wisdom = AppModel.shared.tool("wisdom") as? WisdomTool, let line = wisdom.today {
                lineOfTheDay(line, wisdom)
            }
            if !tool.links.agenda.isEmpty { agenda }
            tabBar
            input
            // A ZStack, so the outgoing and incoming lists overlap rather than stack while they
            // cross: switching tabs fast never makes the folder grow and shrink.
            ZStack(alignment: .topLeading) {
                Group {
                    if rows.isEmpty { empty } else { list }
                }
                .id(tool.tab)
                .transition(Motion.moves
                            ? .asymmetric(insertion: .modifier(active: Slide(x: 22 * direction), identity: Slide(x: 0)),
                                          removal: .modifier(active: Slide(x: -22 * direction), identity: Slide(x: 0)))
                            : .opacity)
            }
        }
        .padding(14)
        .panelFrame()
        .overlay(alignment: .bottom) { undoPill }
        .animation(Motion.pop, value: parsed)
        .onChange(of: folder.focusRequest, initial: true) { inputFocused = folder.focusRequest > 0 }
    }

    /// Today's line of wisdom, set quietly above the list. Right-click to keep or hide it.
    private func lineOfTheDay(_ line: WisdomLine, _ wisdom: WisdomTool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(line.text)
                .font(.system(size: 13, design: .serif).italic())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("— \(line.attribution)")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, 4)
        .contextMenu {
            Button("Keep as a note") { wisdom.keep(line) }
            Button("Hide the line of the day") { wisdomInPlan = false }
        }
        .help("Line of the day. Right-click to keep it.")
    }

    // MARK: Tabs

    /// What's left of today on your calendars. Click one to see it in Calendar.
    private var agenda: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(tool.links.agenda) { event in
                Button { PlanLinks.openInCalendar(event) } label: {
                    HStack(spacing: 8) {
                        Capsule().fill(event.color).frame(width: 3, height: 14)
                        Text(event.start <= .now ? "Now" : Fmt.time(event.start))
                            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 58, alignment: .leading)
                        Text(event.title).font(.system(size: 12.5)).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .contentShape(.rect)
                }
                .buttonStyle(PressableStyle())
                .transition(Motion.moves ? .opacity.combined(with: .offset(y: -4)) : .opacity)
            }
        }
        .help("Today, from your calendars")
    }

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(PlanItem.Kind.allCases, id: \.self) { kind in
                let selected = tool.tab == kind
                let count = kind == .todo ? tool.items.count { $0.kind == .todo && !$0.isDone } : tool.items.count { $0.kind == .note }
                Button {
                    guard !selected else { return }
                    direction = kind == .note ? 1 : -1
                    withAnimation(Motion.pop) { tool.tab = kind }
                    inputFocused = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: kind == .todo ? "checklist" : "note.text")
                        Text(kind == .todo ? "To-dos" : "Notes")
                        if count > 0 {
                            Text("\(count)")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .contentTransition(.numericText())
                        }
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity)
                    .background {
                        if selected {
                            Capsule()
                                .fill(ToolInk(Color(nsColor: .windowBackgroundColor).opacity(0.85), notch: .white.opacity(0.16)))
                                .matchedGeometryEffect(id: "pill", in: tabs)
                        }
                    }
                    .contentShape(.capsule)
                }
                .buttonStyle(PressableStyle(scale: 0.96))
            }
        }
        .padding(3)
        .background(.primary.opacity(0.085), in: .capsule)
    }

    // MARK: Add line

    private var input: some View {
        HStack(spacing: 8) {
            Image(systemName: tool.tab == .todo ? "plus.circle.fill" : "square.and.pencil")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(text.isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(ToolInk(.green)))
                .contentTransition(.symbolEffect(.replace))
            TextField(tool.tab == .todo ? "Add a to-do… “call mum tomorrow 4pm”" : "Jot a note…", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .focused($inputFocused)
                .onSubmit(add)
            if let parsed {
                Label(PlanTool.when(parsed), systemImage: "bell.fill")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(ToolInk(.white, notch: .black))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(ToolInk(.green), in: .capsule)
                    .fixedSize()
                    .transition(Motion.moves ? .scale(scale: 0.7, anchor: .trailing).combined(with: .opacity) : .opacity)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.primary.opacity(0.102), in: .capsule)
    }

    private func add() {
        guard tool.add(text, kind: tool.tab) != nil else { return }
        text = ""
    }

    // MARK: List

    private var list: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(rows) { item in
                        PlanRow(tool: tool, item: item)
                            .transition(Motion.moves
                                        ? .asymmetric(insertion: .scale(scale: 0.94, anchor: .top).combined(with: .opacity).combined(with: .offset(y: -6)),
                                                      removal: .scale(scale: 0.9).combined(with: .opacity))
                                        : .opacity)
                    }
                    if tool.tab == .todo, FinishedTodos.current(Pref.planFinished) == .keep, tool.items.contains(where: { $0.kind == .todo && $0.isDone }) {
                        Button("Clear finished") { tool.clearFinished() }
                            .buttonStyle(ChipStyle())
                            .padding(.top, 4)
                    }
                }
                .animation(Motion.layout, value: rows.map(\.id))
            }
            .scrollBounceBehavior(.basedOnSize)
            .onAppear {
                // A task opened from the notch may be several screens down the list.
                if let id = tool.expanded, rows.contains(where: { $0.id == id }) {
                    reader.scrollTo(id, anchor: .top)
                }
            }
        }
        // As tall as its rows, up to 420 pt, then it scrolls.
        .frame(maxHeight: 420)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var empty: some View {
        HStack(spacing: 10) {
            Image(systemName: tool.tab == .todo ? "checkmark.circle" : "note.text")
                .font(.title3)
                .foregroundStyle(.secondary)
                .symbolEffect(.bounce, value: tool.tab)
            VStack(alignment: .leading, spacing: 2) {
                Text(tool.tab == .todo ? "Nothing to do" : "No notes yet").font(.callout.weight(.medium))
                Text(tool.tab == .todo
                     ? "Type above. Times like “tomorrow 4pm” or “in 20m” become a reminder."
                     : "Jot anything. Open a note to write more, or have Nook bring it back so it sticks.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 6)
    }

    // MARK: Undo

    @ViewBuilder private var undoPill: some View {
        if let gone = tool.undo {
            HStack(spacing: 10) {
                Text("Deleted “\(gone.title)”").lineLimit(1).truncationMode(.middle)
                Button("Undo") { tool.restoreUndo() }
                    .buttonStyle(.plain)
                    .fontWeight(.semibold)
                    .foregroundStyle(ToolInk(.green))
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .glassEffect(.regular, in: .capsule)
            .padding(.bottom, 8)
            .transition(Motion.moves ? .offset(y: 12).combined(with: .opacity) : .opacity)
        }
    }
}

/// Small sideways offset with a fade: the list follows the tab you moved to.
private struct Slide: ViewModifier {
    var x: CGFloat
    func body(content: Content) -> some View {
        content.offset(x: x).opacity(x == 0 ? 1 : 0)
    }
}

// MARK: - Row

struct PlanRow: View {
    let tool: PlanTool
    let item: PlanItem
    @Environment(\.panelWidth) private var width
    private var notch: Bool { width > 400 }

    private var expanded: Bool { tool.expanded == item.id }
    private var settling: Bool { tool.settling.contains(item.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                leading
                VStack(alignment: .leading, spacing: 3) {
                    StrikeText(text: item.title.isEmpty ? "Untitled" : item.title, struck: item.kind == .todo && item.isDone, full: expanded)
                    meta
                }
                Spacer(minLength: 4)
                trailing
            }
            .contentShape(.rect)
            .onTapGesture { tool.toggleExpanded(item.id) }

            if expanded {
                PlanDetail(tool: tool, item: item)
                    .transition(Motion.moves ? .opacity.combined(with: .offset(y: -6)) : .opacity)
            }
        }
        .padding(.horizontal, notch ? 14 : 10)
        .padding(.vertical, notch ? 12 : 8)
        .background(.primary.opacity(notch ? (expanded ? 0.14 : 0.10) : (expanded ? 0.65 : 0.3) * 0.17), in: .rect(cornerRadius: notch ? 18 : 12, style: .continuous))
        .opacity(item.kind == .todo && item.isDone && !settling && !expanded ? 0.6 : 1)
        .animation(Motion.pop, value: expanded)
        .contextMenu {
            if let about = item.about, Remind.opens(about) { Button("Open what this is about") { Remind.open(about) } }
            if item.kind == .todo, !item.isDone {
                Menu("Remind me") {
                    ForEach(RemindWhen.offered(at: .now), id: \.self) { when in Button(when.label) { tool.remind(item.id, at: when.date(after: .now)) } }
                    if item.remindAt != nil { Divider(); Button("No reminder") { tool.remind(item.id, at: nil) } }
                }
                Button("Study this") { (AppModel.shared.tool("timer") as? TimerTool)?.study(subject: item.title, link: item.id) }
            }
            Button("Copy") { PlanRow.copy(item) }
            if !item.body.isEmpty { Button("Copy text only") { PlanRow.copy(item, bodyOnly: true) } }
        }
    }

    private static func source(_ about: PlanAbout) -> String {
        guard let url = about.url.flatMap(URL.init(string:)) else { return "Open \(about.app ?? "it")" }
        return url.isFileURL ? url.lastPathComponent : url.scheme == "nook" || url.scheme == "message" ? "Open" : url.host()?.replacingOccurrences(of: "www.", with: "") ?? "Open"
    }

    static func copy(_ item: PlanItem, bodyOnly: Bool = false) {
        let text = bodyOnly || item.title.isEmpty ? item.body
            : item.body.isEmpty ? item.title : item.title + "\n\n" + item.body
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @ViewBuilder private var leading: some View {
        if item.kind == .todo {
            CheckCircle(done: item.isDone) { tool.toggleDone(item.id) }
        } else {
            Image(systemName: item.remember != nil ? "brain.head.profile" : (item.pinned ? "pin.fill" : "note.text"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(item.pinned || item.remember != nil ? AnyShapeStyle(ToolInk(.green)) : AnyShapeStyle(.secondary))
                .frame(width: 20, height: 20)
                .contentTransition(.symbolEffect(.replace))
        }
    }

    @ViewBuilder private var meta: some View {
        let running = item.kind == .todo ? tool.timer?.linked(to: item.id) : nil
        let bits = item.whenApp != nil || item.about.map(Remind.opens) == true || !item.steps.isEmpty || item.remindAt != nil || !item.body.isEmpty || running != nil
        if bits {
            HStack(spacing: 8) {
                if let running { Countdown(timer: running) }
                if let at = item.remindAt, item.reminderLive {
                    let late = at <= .now
                    Label(item.kind == .note && late ? "Due to revise" : PlanTool.when(at), systemImage: late ? "bell.badge.fill" : "bell")
                        .foregroundStyle(late ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
                }
                if item.whenApp != nil, !item.isDone { Label("Next time in \(item.about?.app ?? "the app")", systemImage: "arrow.uturn.backward").foregroundStyle(.secondary) }
                if let about = item.about, Remind.opens(about) {
                    Button { Remind.open(about) } label: { Label(Self.source(about), systemImage: "arrow.up.right") }.buttonStyle(.plain).foregroundStyle(.secondary).help("Open what this is about")
                }
                if !item.steps.isEmpty {
                    Label("\(item.steps.count { $0.done })/\(item.steps.count)", systemImage: "list.bullet")
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
                if !item.body.isEmpty, !expanded {
                    // ponytail: only the first line's worth is laid out; long notes stay cheap to draw.
                    Text(item.body.prefix(160).replacingOccurrences(of: "\n", with: " "))
                        .lineLimit(1)
                        .foregroundStyle(ToolInk(.secondary.opacity(0.6), notch: .white.opacity(0.7)))
                }
            }
            .font(.system(size: notch ? 11.5 : 11, weight: .medium, design: notch ? .default : .rounded))
            .labelStyle(TightLabel())
        }
    }

    @ViewBuilder private var trailing: some View {
        if item.kind == .note, item.isDue(at: .now) {
            Button("Revised") { tool.revised(item.id) }
                .buttonStyle(ChipStyle())
                .transition(.scale(scale: 0.8).combined(with: .opacity))
        }
        Image(systemName: "chevron.down")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.tertiary)
            .rotationEffect(.degrees(expanded ? 180 : 0))
    }
}

/// The circle fills with a bounce, the check draws itself.
struct CheckCircle: View {
    let done: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            ZStack {
                Circle()
                    .strokeBorder(done ? AnyShapeStyle(ToolInk(.green)) : AnyShapeStyle(Color.secondary.opacity(0.6)), lineWidth: 1.6)
                Circle()
                    .fill(ToolInk(.green))
                    .scaleEffect(done || !Motion.moves ? 1 : 0.5)
                    .opacity(done ? 1 : 0)
                CheckShape()
                    .trim(from: 0, to: done ? 1 : 0)
                    .stroke(ToolInk(.white, notch: .black), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .padding(5.5)
                    .animation(Motion.pop.delay(Motion.moves ? 0.06 : 0), value: done)
            }
            .frame(width: 20, height: 20)
            .animation(Motion.pop, value: done)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(done ? "Mark not done" : "Mark done")
    }
}

nonisolated struct CheckShape: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.minX, y: r.midY + r.height * 0.05))
            p.addLine(to: CGPoint(x: r.minX + r.width * 0.36, y: r.maxY - r.height * 0.08))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY + r.height * 0.1))
        }
    }
}

/// A line draws through the title from the left when it's done.
private struct StrikeText: View {
    let text: String
    let struck: Bool
    var full = false
    @Environment(\.panelWidth) private var width

    var body: some View {
        Text(text)
            .font(.system(size: width > 400 ? 14 : 13, weight: width > 400 ? .semibold : .medium))
            .lineLimit(full ? nil : 1)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(struck ? .secondary : .primary)
            .overlay(alignment: .leading) {
                Rectangle()
                    .frame(height: 1.3)
                    .foregroundStyle(.secondary)
                    .scaleEffect(x: struck ? 1 : 0, anchor: .leading)
                    .animation(Motion.pop.delay(Motion.moves ? 0.1 : 0), value: struck)
            }
            .animation(.easeOut(duration: 0.2), value: struck)
    }
}

/// Live countdown for a to-do's timer. Only exists while the folder is open.
private struct Countdown: View {
    let timer: NookTimer
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            Label(Fmt.clock(timer.remaining(at: ctx.date)), systemImage: timer.state == .paused ? "pause.fill" : "timer")
                .monospacedDigit()
                .foregroundStyle(.orange)
                .contentTransition(.numericText(countsDown: true))
        }
    }
}

struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

// MARK: - Opened up

/// Free text, steps, reminder and actions, grown in place under the row.
struct PlanDetail: View {
    let tool: PlanTool
    let item: PlanItem
    var roomy = false

    @State private var newStep = ""
    @State private var customWhen = ""
    @State private var askingWhen = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if roomy {
                TextField("Title", text: tool.binding(item.id, \.title, fallback: ""), axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 20, weight: .semibold))
                    .lineLimit(1...4)
            }
            body(roomy: roomy)
            steps
            reminder
            actions
        }
    }

    @ViewBuilder private func body(roomy: Bool) -> some View {
        if roomy {
            TextEditor(text: tool.binding(item.id, \.body, fallback: ""))
                .font(.system(size: 14))
                .scrollContentBackground(.hidden)
                .frame(minHeight: 160)
                .overlay(alignment: .topLeading) {
                    if item.body.isEmpty {
                        Text(item.kind == .todo ? "Details, links, anything…" : "Write it out…")
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
        } else {
            TextField(item.kind == .todo ? "Add details…" : "Write more…", text: tool.binding(item.id, \.body, fallback: ""), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1...8)
        }
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(item.steps) { step in
                HStack(spacing: 8) {
                    Button { tool.toggleStep(item.id, step.id) } label: {
                        Image(systemName: step.done ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(step.done ? AnyShapeStyle(ToolInk(.green)) : AnyShapeStyle(.secondary))
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(PressableStyle(scale: 0.85))
                    Text(step.text)
                        .strikethrough(step.done, color: .secondary)
                        .foregroundStyle(step.done ? .secondary : .primary)
                    Spacer()
                    Button { tool.removeStep(item.id, step.id) } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .help("Remove step")
                }
                .font(.system(size: 12))
                .transition(.opacity.combined(with: .offset(y: -4)))
            }
            HStack(spacing: 8) {
                Image(systemName: "plus").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary).frame(width: 14)
                TextField("Add a step", text: $newStep)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .onSubmit {
                        tool.addStep(item.id, newStep)
                        newStep = ""
                    }
            }
        }
    }

    private var reminder: some View {
        HStack(spacing: 6) {
            Menu {
                Button("In 1 hour") { tool.remind(item.id, at: .now.addingTimeInterval(3600)) }
                Button("This evening") { set("tonight") }
                Button("Tomorrow morning") { set("tomorrow 9am") }
                Button("Next week") { set("mon 9am") }
                Button("Other time…") { withAnimation(Motion.pop) { askingWhen = true } }
                if item.remindAt != nil {
                    Divider()
                    Button("No reminder", role: .destructive) { tool.remind(item.id, at: nil) }
                }
            } label: {
                Label(item.remindAt.map(PlanTool.when) ?? "Remind me", systemImage: item.remindAt == nil ? "bell" : "bell.fill")
            }
            .menuStyle(.button)
            .buttonStyle(ChipStyle())
            .menuIndicator(.hidden)
            .fixedSize()

            if askingWhen {
                TextField("fri 3pm, in 2h…", text: $customWhen)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, design: .rounded))
                    .onSubmit {
                        set(customWhen)
                        customWhen = ""
                        withAnimation(Motion.exit) { askingWhen = false }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .leading)))
            }

            if item.kind == .note {
                Button {
                    tool.setRemembering(item.id, item.remember == nil)
                } label: {
                    Label(item.remember == nil ? "Help me remember" : "Remembering · \(item.remember! + 1) of \(Plan.rememberDays.count)",
                          systemImage: "brain.head.profile")
                }
                .buttonStyle(ChipStyle())
                .help("Brings this note back after 1, 3, 7, 14 and 30 days. Tap Revised each time.")
            }
        }
        .font(.system(size: 12))
    }

    private func set(_ words: String) {
        if let date = PlanInput.parse("x " + words, now: .now).remindAt { tool.remind(item.id, at: date) }
    }

    private var actions: some View {
        HStack(spacing: 6) {
            if item.kind == .todo, !item.isDone {
                if let t = tool.timer?.linked(to: item.id) {
                    Button { tool.timer?.stop(t.id) } label: { Label("Stop timer", systemImage: "stop.fill") }
                        .buttonStyle(ChipStyle())
                } else {
                    Button { tool.startTimer(item.id) } label: {
                        Label("Start \(max(1, UserDefaults.standard.integer(forKey: Pref.planStartMinutes)))m", systemImage: "play.fill")
                    }
                    .buttonStyle(ChipStyle())
                    .help("Run a timer named after this to-do")
                }
            }
            if item.kind == .note {
                Button { tool.update(item.id) { $0.pinned.toggle() } } label: {
                    Label(item.pinned ? "Unpin" : "Pin", systemImage: item.pinned ? "pin.slash" : "pin")
                }
                .buttonStyle(ChipStyle())
            }
            if !roomy {
                Button { tool.windows.open(item.id, tool: tool) } label: { Label("Open", systemImage: "arrow.up.forward.app") }
                    .buttonStyle(ChipStyle())
                    .help("Open in its own window for longer writing")
            }
            Button {
                PlanRow.copy(item)
                withAnimation(Motion.tick) { copied = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { withAnimation(Motion.tick) { copied = false } }
            } label: { Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") }
                .buttonStyle(ChipStyle())
                .contentTransition(.symbolEffect(.replace))
                .help("Copy the title and text")
            Spacer()
            Button(role: .destructive) { tool.delete(item.id) } label: {
                Image(systemName: "trash").foregroundStyle(.secondary)
            }
            .buttonStyle(PressableStyle(scale: 0.85))
            .help("Delete")
        }
        .labelStyle(TightLabel())
    }
}
