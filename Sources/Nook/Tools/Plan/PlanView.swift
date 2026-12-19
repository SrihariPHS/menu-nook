import NookCore
import SwiftUI

// MARK: - Row

struct PlanRow: View {
    let tool: PlanTool
    let item: PlanItem
    /// The arrow keys are on it.
    var picked = false
    @State private var over = false

    private var expanded: Bool { tool.expanded == item.id }
    private var settling: Bool { tool.settling.contains(item.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                leading
                VStack(alignment: .leading, spacing: 2) {
                    StrikeText(text: item.title.isEmpty ? "Untitled" : item.title, struck: item.kind == .todo && item.isDone, full: expanded)
                    if !expanded { meta }
                }
                Spacer(minLength: 4)
                if !expanded || item.kind == .note && item.isDue(at: .now) { trailing }
            }
            .contentShape(.rect)
            .onTapGesture { tool.toggleExpanded(item.id) }

            if expanded {
                PlanDetail(tool: tool, item: item)
                    .transition(Motion.moves ? .opacity.combined(with: .offset(y: -6)) : .opacity)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, expanded ? 11 : 8)
        .background(.white.opacity(expanded || picked ? 0.12 : over ? 0.08 : 0), in: .rect(cornerRadius: expanded ? 18 : 12, style: .continuous))
        .opacity(item.kind == .todo && item.isDone && !settling && !expanded ? 0.6 : 1)
        .notchHover { over = $0 }
        .animation(Motion.pop, value: expanded)
        .animation(Motion.hover, value: over)
        .contextMenu {
            if let about = item.about, Remind.opens(about) { Button("Open what this is about") { Remind.open(about) } }
            if item.kind == .todo, !item.isDone {
                Menu("Remind me") {
                    ForEach(RemindWhen.offered(at: .now), id: \.self) { when in Button(when.label) { tool.remind(item.id, at: when.date(after: .now)) } }
                    if item.remindAt != nil { Divider(); Button("No reminder") { tool.remind(item.id, at: nil) } }
                }
                Button("Study this") { (AppModel.shared.tool("timer") as? TimerTool)?.study(subject: item.title, link: item.id) }
            }
            if item.kind == .note { Button(item.pinned ? "Unpin" : "Keep at the top") { tool.update(item.id) { $0.pinned.toggle() } } }
            Button("Copy") { PlanRow.copy(item) }
            if !item.body.isEmpty { Button("Copy text only") { PlanRow.copy(item, bodyOnly: true) } }
            Divider()
            Button("Delete") { tool.delete(item.id) }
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
        if item.kind == .todo { CheckCircle(done: item.isDone) { tool.toggleDone(item.id) } }
        else if item.pinned || item.remember != nil {
            Glyph(item.pinned ? "pin.fill" : "brain.head.profile").font(.system(size: 12, weight: .semibold)).frame(width: 16)
        }
    }

    /// A second line, only when there is something worth saying.
    @ViewBuilder private var meta: some View {
        let running = item.kind == .todo ? tool.timer?.linked(to: item.id) : nil, waits = item.whenApp != nil && !item.isDone
        let about = item.about.flatMap { Remind.opens($0) ? $0 : nil }
        if running != nil || waits || about != nil || !item.steps.isEmpty || !item.body.isEmpty {
            HStack(spacing: 8) {
                if let running { Countdown(timer: running) }
                if waits { Label("Next time in \(item.about?.app ?? "the app")", systemImage: "arrow.uturn.backward") }
                if let about { Button { Remind.open(about) } label: { Label(Self.source(about), systemImage: "arrow.up.right") }.buttonStyle(.plain).help("Open what this is about") }
                if !item.steps.isEmpty { Label("\(item.steps.count { $0.done }) of \(item.steps.count)", systemImage: "list.bullet").contentTransition(.numericText()) }
                // ponytail: only the first line's worth is laid out; long notes stay cheap to draw.
                if !item.body.isEmpty { Text(item.body.prefix(160).replacingOccurrences(of: "\n", with: " ")) }
            }
            .lineLimit(1)
            .foregroundStyle(.white.opacity(0.7))
            .font(.system(size: 11.5, weight: .medium))
            .labelStyle(TightLabel())
        }
    }

    @ViewBuilder private var trailing: some View {
        if item.kind == .note, item.isDue(at: .now) {
            Button("Revised") { tool.revised(item.id) }.buttonStyle(ChipStyle()).transition(.blurFade)
        } else if let at = item.remindAt, item.reminderLive {
            let late = at <= .now
            Text(PlanTool.when(at)).font(.system(size: 12, weight: .medium)).monospacedDigit().lineLimit(1).fixedSize()
                .foregroundStyle(late ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.white.opacity(0.74)))
        }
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
                        Glyph(step.done ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(step.done ? AnyShapeStyle(ToolInk(.green)) : AnyShapeStyle(.secondary))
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

    @ViewBuilder private var reminder: some View {
        if item.kind == .note, let step = item.remember {
            remembering(step)
        } else {
            reminderChips
        }
    }

    /// What remembering does, in one line: when the note comes back, and how many times are left.
    private func remembering(_ step: Int) -> some View {
        let later = Plan.rememberDays.dropFirst(step + 1).map(String.init)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Glyph("brain.head.profile").font(.system(size: 11, weight: .semibold))
                Text(item.remindAt.map { "Back \(PlanTool.when($0))" } ?? "Coming back soon").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 6)
                Button("Stop") { tool.setRemembering(item.id, false) }
                    .buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                    .help("Stop bringing this note back")
            }
            Text(later.isEmpty ? "The last time, then you know it." : "Then after \(Self.list(later)) days, so it sticks.")
                .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(.white.opacity(0.06), in: .rect(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private static func list(_ items: [String]) -> String {
        items.count < 2 ? items.joined() : items.dropLast().joined(separator: ", ") + " and " + items.last!
    }

    /// Side by side when they fit; one above the other in a narrow column, rather than words breaking.
    private var reminderChips: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { reminderChipViews }
            VStack(alignment: .leading, spacing: 6) { reminderChipViews }
        }
        .font(.system(size: 12))
    }

    @ViewBuilder private var reminderChipViews: some View {
        Group {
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

            if item.kind == .note, item.remindAt == nil {
                Button { tool.setRemembering(item.id, true) } label: { Label("Help me remember", systemImage: "brain.head.profile").fixedSize() }
                    .buttonStyle(ChipStyle())
                    .help("Brings this note back tomorrow, then after 3, 7, 14 and 30 days, so it sticks")
            }
        }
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
            Spacer()
            Button {
                PlanRow.copy(item)
                withAnimation(Motion.tick) { copied = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { withAnimation(Motion.tick) { copied = false } }
            } label: { Glyph(copied ? "checkmark" : "doc.on.doc").foregroundStyle(.secondary).frame(width: 22, height: 22).contentShape(.rect) }
                .buttonStyle(PressableStyle(scale: 0.85))
                .help("Copy the title and text")
                .accessibilityLabel(copied ? "Copied" : "Copy")
            Button(role: .destructive) { tool.delete(item.id) } label: {
                Image(systemName: "trash").foregroundStyle(.secondary).frame(width: 22, height: 22).contentShape(.rect)
            }
            .buttonStyle(PressableStyle(scale: 0.85))
            .help("Delete")
        }
        .labelStyle(TightLabel())
    }
}
