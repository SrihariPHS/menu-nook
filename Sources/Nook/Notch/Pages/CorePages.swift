import NookCore
import SwiftUI

// Timer and Plan, laid out for the notch. They drive the same tools as the old folder.

/// What a page shows first takes the typing, when the notch was opened for typing.
private struct TakesTyping: ViewModifier {
    let focus: FocusState<Bool>.Binding
    func body(content: Content) -> some View { content.modifier(Types(focus: focus, always: false)) }
}

/// Takes the typing. A page can be asked before it is in the window, when asking does nothing, so it looks again.
struct Types: ViewModifier {
    let focus: FocusState<Bool>.Binding
    var always = true
    /// What is already typed there. Taking focus selects it, and the next key would wipe it.
    var draft: (@MainActor () -> String)?
    /// Whether it is the field this page types into, when it has more than one.
    var here = true
    /// The page it is on. Pages are kept while you are on another, and must leave the keyboard there.
    @Environment(\.pageID) private var page
    private struct Turn: Equatable { let focus: Int, here: Bool }
    func body(content: Content) -> some View {
        let state = AppModel.shared.notch.state, turn = Turn(focus: state.focus, here: here && page.map { $0 == state.page } ?? true)
        content.task(id: turn) {
            guard turn.here else { focus.wrappedValue = false; return }
            guard always || turn.focus > 0 else { return }
            focus.wrappedValue = true
            await settle()
            guard !Task.isCancelled, !AppModel.shared.notch.typing else { return }
            focus.wrappedValue = false
            await Task.yield()
            focus.wrappedValue = true
            await settle()
        }
    }
    /// Focus can go and come back without SwiftUI reporting a change, so look at the caret itself.
    private func settle() async {
        for _ in 0..<5 { try? await Task.sleep(for: .milliseconds(16)); if let draft { NotchController.caretToEnd(of: draft()) } }
    }
}

// MARK: Timer

/// The dial sets one; the line beside it takes words. Everything running sits underneath.
struct TimerPage: View {
    @Bindable var tool: TimerTool
    @State private var text = ""
    @State private var hint: String?
    @State private var shakes: CGFloat = 0
    /// The timer that was just started, lit for a moment.
    @State private var fresh: UUID?
    @FocusState private var focused: Bool

    private var recent: [Double] { (UserDefaults.standard.array(forKey: Pref.timerRecent) as? [Double]) ?? [] }
    private var mode: Binding<TimerTool.InputMode?> { Binding(get: { tool.inputMode }, set: { tool.inputMode = $0 ?? .once; focused = true }) }

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                TimerZone(tool: tool, sets: true, begin: tool.inputMode == .study ? { focusFor = $0; study() } : nil, length: $focusFor)
                    .padding(14).frame(width: 300, height: 176).well(radius: 22)
                VStack(alignment: .leading, spacing: 10) {
                    LensPicker(options: TimerTool.InputMode.allCases.map { ($0, $0.label) }, selection: mode)
                    WellField(prompt: tool.inputMode.placeholder, symbol: "timer", text: $text, focus: $focused, submit: submit)
                        .modifier(Shake(amount: shakes))
                    if tool.inputMode == .study { rounds.transition(.blurFade) } else {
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
                }
                .frame(width: 320, height: 176)
            }
            if !tool.timers.isEmpty {
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(tool.timers) { RunningTimer(tool: tool, timer: $0, fresh: fresh == $0.id).transition(.blurFade) }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize).scrollIndicators(.never).rounded(18)
                    .frame(maxHeight: 250).fixedSize(horizontal: false, vertical: true)
                    // A new timer can land below the ones in view: bring it into sight and say it started.
                    .onChange(of: tool.timers.map(\.id)) { old, new in
                        guard let added = new.first(where: { !old.contains($0) }), let timer = tool.timers.first(where: { $0.id == added }) else { return }
                        withAnimation(Motion.page) { reader.scrollTo(added, anchor: .bottom); fresh = added }
                        if timer.study == nil, let end = timer.endDate {
                            hint = "Started \(timer.name.isEmpty ? Fmt.short(timer.duration) : timer.name). It ends at \(Fmt.time(end))."
                        }
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(2.4))
                            if fresh == added { withAnimation(Motion.page) { fresh = nil } }
                            if hint?.hasPrefix("Started") == true { hint = nil }
                        }
                    }
                }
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
        .animation(Motion.page, value: tool.inputMode)
        .onChange(of: text) { hint = nil }
        .modifier(TakesTyping(focus: $focused))
    }

    @State private var focusFor = max(1, Int(Pref.double(Pref.studyFocus) / 60))
    @AppStorage(Pref.studyRest) private var rest = 300.0
    @AppStorage(Pref.studyRounds) private var count = 4

    /// The dial sets how long to focus; here is how many times, and the break between.
    private var rounds: some View {
        let today = tool.studyLog.total(on: .now)
        return VStack(alignment: .leading, spacing: 8) {
            row("Rounds", [1, 2, 3, 4, 6].map { ($0, "\($0)") }, Binding(get: { count }, set: { count = $0 ?? 4 }))
            row("Break", [3, 5, 10, 15].map { ($0, "\($0) min") }, Binding(get: { Int(rest / 60) }, set: { rest = Double($0 ?? 5) * 60 }))
                .opacity(count == 1 ? 0.4 : 1).disabled(count == 1)
            if today >= 60 { Text("\(Fmt.short(today)) studied today").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.78)).padding(.horizontal, 4) }
        }
    }
    private func row(_ title: String, _ options: [(value: Int, label: String)], _ choice: Binding<Int?>) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12, weight: .semibold)).frame(width: 50, alignment: .leading)
            LensPicker(options: options, selection: choice)
        }
        .padding(.leading, 4)
    }
    private func study() {
        // Lengths typed with the subject win over the dial.
        let (plan, subject) = StudyPlan.parse(text, focus: Double(focusFor) * 60, rest: rest, rounds: count)
        tool.study(subject: subject, plan: plan)
        text = ""
    }

    private func submit() {
        if tool.inputMode == .study { return study() }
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
    var fresh = false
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
                        if let study = timer.study { HoodButton(title: study.resting ? "Skip the break" : "Finish this round now", symbol: "forward.end.fill") { tool.skipStudy(timer.id) } }
                        else { HoodButton(title: "Add a minute", symbol: "plus") { tool.extend(timer.id, by: 60) } }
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
            .padding(.leading, 16).padding(.trailing, 12).frame(height: 60).well(radius: 18, lit: fresh)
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
        case .running: parts.append("\(timer.study == nil ? "Ends" : "ends") \(Fmt.time(timer.endDate!))")
        case .paused: parts.append("Paused")
        case .finished: if let f = timer.finishedAt { parts.append("Finished \(Fmt.time(f))") }
        }
        if let s = timer.study { parts.insert(s.label, at: 0) }
        if let s = timer.repeatEvery { parts.append("every \(Fmt.short(s))") }
        if let d = timer.daily { parts.append("daily at \(String(format: "%d:%02d", d.hour, d.minute))") }
        return parts.joined(separator: ", ")
    }
}

// MARK: Plan

/// What to do on the left, what to keep on the right. Both can be typed into at once: nothing to choose first.
struct PlanPage: View {
    @Bindable var tool: PlanTool
    @AppStorage(Pref.planDraft) private var text = ""
    @AppStorage(Pref.planNoteDraft) private var note = ""
    @AppStorage(Pref.planAgenda) private var calendar = false
    @FocusState private var doing: Bool
    @FocusState private var noting: Bool
    /// The row the arrows are on.
    @State private var picked: UUID?
    @State private var showsDone = false

    private static let left: CGFloat = 384, right: CGFloat = 268, tall: CGFloat = 330

    private var open: [PlanItem] { tool.todos.filter { !$0.isDone || tool.settling.contains($0.id) } }
    private var done: [PlanItem] { tool.todos.filter { $0.isDone && !tool.settling.contains($0.id) } }

    var body: some View {
        let todos = open, notes = tool.notes
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                let at = text.isEmpty ? nil : PlanInput.parse(text, now: .now).remindAt
                WellField(prompt: "Add a to-do, like “call mum 4pm”", symbol: "plus", text: $text, focus: $doing, tag: at.map(PlanTool.when)) {
                    if tool.add(text, kind: .todo) != nil { text = ""; Haptic.tick(major: false) }
                }
                .modifier(Types(focus: $doing, always: false, here: tool.tab == .todo))
                column(todos.isEmpty && tool.links.agenda.isEmpty && !showsDone ? "Nothing to do" : nil) { todoRows(todos) }
            }
            .frame(width: Self.left)
            VStack(alignment: .leading, spacing: 10) {
                WellField(prompt: "Write a note", symbol: "square.and.pencil", text: $note, focus: $noting) {
                    if tool.add(note, kind: .note) != nil { note = ""; Haptic.tick(major: false) }
                }
                .modifier(Types(focus: $noting, always: false, here: tool.tab == .note))
                column(notes.isEmpty ? "No notes yet" : nil) { ForEach(notes) { row($0) } }
            }
            .frame(width: Self.right)
        }
        .environment(\.panelWidth, 500)
        .overlay(alignment: .bottom) { undo }
        .animation(Motion.page, value: tool.undo?.id)
        .animation(Motion.hover, value: picked)
        .pageKeys("plan", move: { by in
            let rows = todos + notes
            guard !rows.isEmpty else { return }
            let now = rows.firstIndex { $0.id == picked }
            picked = rows[min(max(now.map { $0 + by } ?? 0, 0), rows.count - 1)].id
        }, enter: {
            guard let item = tool.items.first(where: { $0.id == picked }) else { return false }
            if item.kind == .todo { tool.toggleDone(item.id); Haptic.tick(major: true) } else { tool.toggleExpanded(item.id) }
            return true
        })
    }

    private func column<Rows: View>(_ empty: String?, @ViewBuilder _ rows: () -> Rows) -> some View {
        let rows = rows()
        return ScrollViewReader { reader in
            ScrollView {
                // Only the rows in sight are made: hundreds at once took a third of a second and 120 MB.
                LazyVStack(alignment: .leading, spacing: 2) {
                    if let empty { Text(empty).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.7)).padding(.horizontal, 10).padding(.vertical, 8) }
                    rows
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(Motion.layout, value: tool.items.map(\.id) + Array(tool.settling))
                .animation(Motion.layout, value: showsDone)
            }
            .scrollBounceBehavior(.basedOnSize).scrollIndicators(.never)
            // At once, as in Clipboard: animated, a list this lazy stops a row short of the one you're on.
            .onChange(of: picked) { if let picked { reader.scrollTo(picked) } }
            .onAppear { if let id = tool.expanded { reader.scrollTo(id, anchor: .top) } }
        }
        .frame(minHeight: 150, maxHeight: Self.tall, alignment: .top).fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ item: PlanItem) -> some View {
        PlanRow(tool: tool, item: item, picked: picked == item.id).transition(.blurFade)
    }

    @ViewBuilder private func todoRows(_ todos: [PlanItem]) -> some View {
        let end = Calendar.current.startOfDay(for: .now).addingTimeInterval(86_400)
        let isToday = { (item: PlanItem) in item.remindAt.map { $0 < end } ?? false }
        let today = todos.filter(isToday), rest = todos.filter { !isToday($0) }
        let events = tool.links.agenda
        if !today.isEmpty || !events.isEmpty {
            heading("Today")
            ForEach(events) { EventRow(event: $0).transition(.blurFade) }
            ForEach(today) { row($0) }
            if !rest.isEmpty { heading("To do").padding(.top, 8) }
        }
        ForEach(rest) { row($0) }
        let finished = done
        #if PORT
        // Windows shares no calendar to show.
        let offers = false
        #else
        let offers = !calendar
        #endif
        if !finished.isEmpty || offers {
            HStack(spacing: 16) {
                if !finished.isEmpty {
                    quiet(showsDone ? "Hide finished" : "\(finished.count) finished") { showsDone.toggle() }
                    if showsDone { quiet("Clear") { tool.clearFinished(); showsDone = false } }
                }
                if offers { quiet("Show my calendar") { calendar = true } }
            }
            .padding(.horizontal, 10).padding(.top, 8)
            if showsDone { ForEach(finished) { row($0) } }
        }
    }
    private func heading(_ words: String) -> some View {
        Text(words).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(0.7)).padding(.horizontal, 10).padding(.vertical, 3)
    }
    private func quiet(_ words: String, _ act: @escaping () -> Void) -> some View {
        Press(action: act) { Text(words).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.7)).frame(height: 24).contentShape(.rect) }.buttonStyle(SoftPress(scale: 0.96))
    }

    @ViewBuilder private var undo: some View {
        if let gone = tool.undo {
            HStack(spacing: 10) {
                Text("Deleted “\(gone.title)”").lineLimit(1).truncationMode(.middle)
                Press("Undo") { tool.restoreUndo() }.buttonStyle(SoftPress()).fontWeight(.bold)
            }
            .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.black)
            .padding(.horizontal, 15).frame(height: 32).background(.white.opacity(0.94), in: .capsule)
            .transition(.blurFade)
        }
    }
}

/// Something in your calendar today. A press opens it, and calls can be joined from here.
private struct EventRow: View {
    let event: AgendaEvent
    @State private var over = false
    var body: some View {
        HStack(spacing: 8) {
            Press { PlanLinks.openInCalendar(event) } label: {
                HStack(spacing: 10) {
                    Capsule().fill(event.color).frame(width: 4, height: 18).frame(width: 20)
                    Text(event.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(event.start <= .now ? "Now" : Fmt.time(event.start)).font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.74))
                }
                .contentShape(.rect)
            }
            .buttonStyle(SoftPress(scale: 0.98)).privacySensitive()
            if let join = event.join { HoodButton(title: "Join", symbol: "video.fill", filled: event.joinsNow != nil, label: true) { PlanLinks.join(join) } }
        }
        .padding(.leading, 10).padding(.trailing, event.join == nil ? 10 : 4).frame(height: 36)
        .background(.white.opacity(over ? 0.08 : 0), in: .rect(cornerRadius: 12, style: .continuous))
        .notchHover { over = $0 }
        .contextMenu {
            Button("Open in Calendar") { PlanLinks.openInCalendar(event) }
            if let join = event.join { Button("Join the call") { PlanLinks.join(join) } }
        }
    }
}

// MARK: Alerts

/// A timer that finished or a reminder that is due, with what you can do about it.
struct AlertPage: View {
    private var notch: NotchController { AppModel.shared.notch }
    @State private var last: NotchController.Ringing.Item?

    var body: some View {
        let waiting = notch.ringing.items
        ZStack {
            if let item = waiting.first ?? last {
                let card = item.card
                HStack(spacing: 14) {
                    Glyph(card.symbol).font(.system(size: 25, weight: .semibold)).foregroundStyle(card.tint)
                        .frame(width: 46, height: 46).background(.white.opacity(0.1), in: .circle)
                        .symbolEffect(.bounce, value: item.id)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(card.title).font(.system(size: 17, weight: .semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        Text(card.subtitle + (waiting.count > 1 ? ", \(waiting.count - 1) more after this" : ""))
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.78)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 7) {
                        ForEach(card.actions) { action in
                            HoodButton(title: action.title, symbol: Self.symbol(action), filled: action.prominent, label: true) { notch.answer(action.id) }
                        }
                    }
                    .fixedSize()
                }
                .id(item.id).transition(.blurFade)
                .onAppear { last = item }
            }
        }
        .frame(width: 560).fixedSize(horizontal: false, vertical: true)
        .privacySensitive()
        .pageKeys("alert", move: { _ in }, enter: {
            // Return may have been on its way to whatever you were typing when this arrived.
            guard let item = notch.ringing.items.first, item.at < .now - 1, let main = item.card.actions.first(where: \.prominent) else { return false }
            notch.answer(main.id)
            return true
        })
    }

    private static func symbol(_ action: Alerts.Action) -> String {
        switch action.id {
        case "snooze", "later": "clock"
        case "restart": "arrow.counterclockwise"
        case "start": "play.fill"
        case "allow": "checkmark"
        case "open": "arrow.up.right"
        default: action.prominent ? "checkmark" : "xmark"
        }
    }
}
