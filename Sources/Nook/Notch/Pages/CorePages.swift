import NookCore
import SwiftUI

// Timer, Plan and Speak, laid out for the notch. They drive the same tools as the old folder.

/// What a page shows first takes the typing, when the notch was opened for typing.
private struct TakesTyping: ViewModifier {
    let focus: FocusState<Bool>.Binding
    func body(content: Content) -> some View {
        content.onChange(of: AppModel.shared.folder.model.focusRequest, initial: true) { _, asked in focus.wrappedValue = asked > 0 }
    }
}

// MARK: Timer

/// The dial sets one; the line beside it takes words. Everything running sits underneath.
struct TimerPage: View {
    @Bindable var tool: TimerTool
    @State private var text = ""
    @State private var hint: String?
    @State private var shakes: CGFloat = 0
    @FocusState private var focused: Bool

    private var recent: [Double] { (UserDefaults.standard.array(forKey: Pref.timerRecent) as? [Double]) ?? [] }
    private var mode: Binding<TimerTool.InputMode?> { Binding(get: { tool.inputMode }, set: { tool.inputMode = $0 ?? .once; focused = true }) }

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                TimerZone(tool: tool, sets: true)
                    .padding(14).frame(width: 300, height: 176).well(radius: 22)
                VStack(alignment: .leading, spacing: 10) {
                    LensPicker(options: TimerTool.InputMode.allCases.map { ($0, $0.label) }, selection: mode)
                    WellField(prompt: tool.inputMode.placeholder, symbol: "timer", text: $text, focus: $focused, submit: submit)
                        .modifier(Shake(amount: shakes))
                    Text(hint ?? "Type a time, and a name if you like: “45m stretch”.")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(hint == nil ? 0.7 : 1))
                        .contentTransition(.opacity).padding(.horizontal, 4)
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        ForEach(recent.prefix(4), id: \.self) { s in
                            HoodButton(title: Fmt.short(s), symbol: "arrow.counterclockwise", label: true) { tool.add(seconds: s) }
                        }
                    }
                }
                .frame(width: 320, height: 176)
            }
            if !tool.timers.isEmpty {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(tool.timers) { RunningTimer(tool: tool, timer: $0).transition(.blurFade) }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 250).fixedSize(horizontal: false, vertical: true)
            }
            if Pref.bool(Pref.planUpNext), let plan = AppModel.shared.tool("plan") as? PlanTool, let next = plan.upNext {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Next to-do, \(PlanTool.when(next.remindAt!))").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.78))
                        Text(next.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).privacySensitive()
                    }
                    Spacer(minLength: 4)
                    HoodButton(title: "Start", symbol: "play.fill", label: true) { plan.startTimer(next.id) }
                }
                .padding(.leading, 16).padding(.trailing, 12).frame(height: 56).well(radius: 18)
            }
        }
        .frame(width: 630)
        .animation(Motion.page, value: tool.timers.map(\.id))
        .animation(Motion.hover, value: hint)
        .onChange(of: text) { hint = nil }
        .modifier(TakesTyping(focus: $focused))
    }

    private func submit() {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        if let error = tool.submit(text, mode: tool.inputMode) {
            hint = error
            withAnimation(.linear(duration: 0.32)) { shakes += 1 }
        } else {
            text = ""
            tool.inputMode = .once
        }
    }
}

private struct RunningTimer: View {
    let tool: TimerTool
    let timer: NookTimer
    @State private var name = ""
    @FocusState private var naming: Bool

    var body: some View {
        let paused = timer.state == .paused, done = timer.state == .finished
        TimelineView(.periodic(from: .now, by: done || paused ? 3600 : 1)) { context in
            let left = timer.remaining(at: context.date)
            HStack(spacing: 14) {
                Text(done ? "Done" : Fmt.clock(left))
                    .lettered(28).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    .opacity(paused ? 0.6 : 1)
                    .frame(width: 122, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    TextField("Add a name", text: $name).textFieldStyle(.plain).font(.system(size: 13.5, weight: .semibold))
                        .focused($naming).onSubmit(rename)
                    Text(detail).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.78)).lineLimit(1)
                }
                LevelLines(value: done ? 1 : timer.progress(at: context.date), count: 13, tall: 24).frame(width: 110)
                HStack(spacing: 6) {
                    if done {
                        HoodButton(title: "Start again", symbol: "arrow.counterclockwise", filled: true) { tool.restart(timer.id) }
                    } else {
                        HoodButton(title: "Add a minute", symbol: "plus") { tool.extend(timer.id, by: 60) }
                        HoodButton(title: paused ? "Resume" : "Pause", symbol: paused ? "play.fill" : "pause.fill", filled: true) {
                            paused ? tool.resume(timer.id) : tool.pause(timer.id)
                        }
                    }
                    if !done, timer.owner == nil, Pref.bool(Pref.notchActivity) {
                        let on = LiveCenter.shows(timer)
                        HoodButton(title: on ? "Hide when the notch is closed" : "Show when the notch is closed", symbol: on ? "eye.fill" : "eye.slash") { LiveCenter.pick(timer, !on) }
                    }
                    HoodButton(title: done ? "Dismiss" : "Stop", symbol: "xmark") { tool.stop(timer.id) }
                }
            }
            .padding(.leading, 16).padding(.trailing, 12).frame(height: 60).well(radius: 18)
        }
        .onAppear { name = timer.name }
        .onChange(of: timer.name) { if !naming { name = timer.name } }
        .onChange(of: naming) { if !naming { rename() } }
    }

    private func rename() {
        if name != timer.name { tool.rename(timer.id, name) }
        if tool.justAdded == timer.id { tool.justAdded = nil }
    }

    private var detail: String {
        var parts: [String] = []
        switch timer.state {
        case .running: parts.append("Ends \(Fmt.time(timer.endDate!))")
        case .paused: parts.append("Paused")
        case .finished: if let f = timer.finishedAt { parts.append("Finished \(Fmt.time(f))") }
        }
        if let s = timer.repeatEvery { parts.append("every \(Fmt.short(s))") }
        if let d = timer.daily { parts.append("daily at \(String(format: "%d:%02d", d.hour, d.minute))") }
        return parts.joined(separator: ", ")
    }
}

// MARK: Plan

struct PlanPage: View {
    @Bindable var tool: PlanTool
    @AppStorage(Pref.planDraft) private var text = ""
    @FocusState private var focused: Bool
    @AppStorage(Pref.wisdomInPlan) private var wisdomInPlan = true
    /// The row the arrows are on.
    @State private var picked: UUID?

    private var rows: [PlanItem] { tool.tab == .todo ? tool.todos : tool.notes }
    private var tab: Binding<PlanItem.Kind?> {
        Binding(get: { tool.tab }, set: { new in withAnimation(Motion.page) { tool.tab = new ?? .todo }; focused = true })
    }

    var body: some View {
        let at = text.isEmpty ? nil : PlanInput.parse(text, now: .now).remindAt
        let open = tool.items.count { $0.kind == .todo && !$0.isDone }, notes = tool.items.count { $0.kind == .note }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                LensPicker(options: [(.todo, open > 0 ? "To-dos  \(open)" : "To-dos"), (.note, notes > 0 ? "Notes  \(notes)" : "Notes")], selection: tab)
                    .frame(width: 216)
                WellField(prompt: tool.tab == .todo ? "Call mum tomorrow 4pm" : "Write a note", symbol: tool.tab == .todo ? "plus" : "square.and.pencil", text: $text, focus: $focused) {
                    if tool.add(text, kind: tool.tab) != nil { text = ""; Haptic.tick(major: false) }
                }
                if let at {
                    Label(PlanTool.when(at), systemImage: "bell.fill").labelStyle(TightLabel())
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(.black).fixedSize()
                        .padding(.horizontal, 11).frame(height: 30).background(.white.opacity(0.92), in: .capsule)
                        .transition(.blurFade)
                }
            }
            if !tool.links.agenda.isEmpty { agenda }
            Group {
                if rows.isEmpty { empty } else { list }
            }
            .id(tool.tab)
            .transition(.blurFade)
            if wisdomInPlan, let wisdom = AppModel.shared.tool("wisdom") as? WisdomTool, let line = wisdom.today {
                (Text(line.text).font(.system(size: 13, weight: .medium, design: .serif)) + Text("   \(line.attribution)").font(.system(size: 11.5, weight: .medium)))
                    .foregroundStyle(.white.opacity(0.78)).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6).padding(.top, 4)
                    .contextMenu {
                        Button("Keep as a note") { wisdom.keep(line) }
                        Button("Hide the quote of the day") { wisdomInPlan = false }
                    }
            }
        }
        .frame(width: 600)
        .environment(\.panelWidth, 600)
        .overlay(alignment: .bottom) { undo }
        .animation(Motion.page, value: at)
        .animation(Motion.page, value: tool.undo?.id)
        .animation(Motion.hover, value: picked)
        .onChange(of: tool.tab) { picked = nil }
        .pageKeys("plan", move: { by in
            guard !rows.isEmpty else { return }
            let now = rows.firstIndex { $0.id == picked }
            picked = rows[min(max(now.map { $0 + by } ?? 0, 0), rows.count - 1)].id
        }, enter: {
            guard let item = rows.first(where: { $0.id == picked }) else { return false }
            if item.kind == .todo { tool.toggleDone(item.id); Haptic.tick(major: true) } else { tool.toggleExpanded(item.id) }
            return true
        })
        .modifier(TakesTyping(focus: $focused))
    }

    private var agenda: some View {
        VStack(spacing: 0) {
            ForEach(tool.links.agenda) { event in
                Button { PlanLinks.openInCalendar(event) } label: {
                    HStack(spacing: 10) {
                        Capsule().fill(event.color).frame(width: 4, height: 16)
                        Text(event.start <= .now ? "Now" : Fmt.time(event.start)).monospacedDigit().foregroundStyle(.white.opacity(0.78)).frame(width: 66, alignment: .leading)
                        Text(event.title).lineLimit(1).privacySensitive()
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 14).frame(height: 30)
                }
                .buttonStyle(SoftPress(scale: 0.98))
            }
        }
        .padding(.vertical, 6).well(radius: 18)
    }

    private var list: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(rows) { item in
                        PlanRow(tool: tool, item: item)
                            .background(.white.opacity(picked == item.id ? 0.12 : 0), in: .rect(cornerRadius: 18, style: .continuous))
                            .transition(.blurFade)
                    }
                    if tool.tab == .todo, FinishedTodos.current(Pref.planFinished) == .keep, tool.items.contains(where: { $0.kind == .todo && $0.isDone }) {
                        HoodButton(title: "Clear finished", symbol: "checkmark", label: true) { tool.clearFinished() }
                    }
                }
                .animation(Motion.layout, value: rows.map(\.id))
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: picked) { if let picked { withAnimation(Motion.page) { reader.scrollTo(picked) } } }
            .onAppear { if let id = tool.expanded, rows.contains(where: { $0.id == id }) { reader.scrollTo(id, anchor: .top) } }
        }
        .frame(maxHeight: 360).fixedSize(horizontal: false, vertical: true)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(tool.tab == .todo ? "No to-dos" : "No notes yet").titled(18)
            Text(tool.tab == .todo ? "Type one above. Add a time to get a reminder." : "Write one above. Nook can remind you of it later.")
                .font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.78))
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).well(radius: 18)
    }

    @ViewBuilder private var undo: some View {
        if let gone = tool.undo {
            HStack(spacing: 10) {
                Text("Deleted “\(gone.title)”").lineLimit(1).truncationMode(.middle)
                Button("Undo") { tool.restoreUndo() }.buttonStyle(SoftPress()).fontWeight(.bold)
            }
            .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.black)
            .padding(.horizontal, 15).frame(height: 32).background(.white.opacity(0.94), in: .capsule)
            .transition(.blurFade)
        }
    }
}

// MARK: Speak

/// A question, already asked. Answer it, or turn it over for another.
struct SpeakPage: View {
    let tool: SpeakTool
    @State private var prompt: SpeakPrompt?
    @AppStorage(Pref.speakSchedule) private var on = true
    @AppStorage(Pref.speakEvery) private var every = 60

    var body: some View {
        VStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                if let prompt {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(prompt.topic.label).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(0.78))
                        Text(prompt.text).titled(22).fixedSize(horizontal: false, vertical: true)
                    }
                    .id(prompt.id).transition(.blurFade)
                }
                Spacer(minLength: 16)
                HStack(spacing: 8) {
                    HoodButton(title: "Answer", symbol: "mic.fill", filled: true, label: true) { if let prompt { tool.ask(prompt, focus: true) } }
                    HoodButton(title: "Another question", symbol: "arrow.trianglehead.clockwise", label: true) { withAnimation(Motion.page) { prompt = tool.question(not: prompt) } }
                    Spacer()
                    HoodButton(title: on ? "Asks every \(Fmt.short(Double(every) * 60))" : "Reminders off", symbol: on ? "bell.fill" : "bell.slash", label: true) { tool.setSchedule(!on) }
                }
            }
            .padding(16).frame(maxWidth: .infinity, minHeight: 148, alignment: .leading).well(radius: 22)
            let past = Array(tool.state.history.prefix(4))
            if !past.isEmpty {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                    ForEach(past) { PastAnswer(answer: $0, tool: tool) }
                }
            }
        }
        .frame(width: 580)
        .onAppear { if prompt == nil { prompt = tool.question() } }
        .pageKeys("speak", move: { _ in withAnimation(Motion.page) { prompt = tool.question(not: prompt) } },
                  enter: { if let prompt { tool.ask(prompt, focus: true) }; return prompt != nil })
    }
}

private struct PastAnswer: View {
    let answer: SpeakAnswer
    let tool: SpeakTool
    @State private var over = false
    var body: some View {
        Button { tool.review(answer) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(answer.question).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.78)).lineLimit(1)
                Text(answer.polished ?? answer.answer).font(.system(size: 13, weight: .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(13).frame(maxWidth: .infinity, alignment: .leading).frame(height: 78).well(radius: 18, lit: over)
        }
        .buttonStyle(SoftPress(scale: 0.97))
        .notchHover { over = $0 }
        .privacySensitive()
    }
}
