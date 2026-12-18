import AppKit
import FoundationModels
import NookCore
import SwiftUI

/// One question, from arrival to feedback. Lives only while its card is on screen.
@Observable
final class SpeakSession {
    enum Phase { case pill, asking, thinking, clarify, feedback }

    var phase: Phase
    let prompt: SpeakPrompt
    var answer = ""
    var polished = ""
    var phrases: [SpeakPhrase] = []
    var tip = ""
    /// What the coach asks before rewriting, and what you picked or typed for each.
    var questions: [(question: String, choices: [String])] = []
    var meant: [String] = []
    /// Which question is showing: they come one at a time.
    var step = 0
    var error: String?
    var visible = false
    /// The saved answer this session is filling in.
    var record: SpeakAnswer?

    init(prompt: SpeakPrompt, phase: Phase) {
        self.prompt = prompt
        self.phase = phase
    }

    init(review a: SpeakAnswer) {
        prompt = Speak.prompt(a.promptID) ?? SpeakPrompt(id: a.promptID, topic: a.topic, text: a.question, phrases: [])
        phase = .feedback
        answer = a.answer
        polished = a.polished ?? ""
        phrases = a.phrases
        tip = a.tip ?? ""
        record = a
    }
}

/// Runs a question from being asked to its feedback. It is answered on the notch's Speak page; on a
/// Mac where the notch can't open, a card under the menu bar icon takes its place, in a panel that
/// exists only while a question is up.
@Observable
final class SpeakCardController {
    @ObservationIgnored private var panel: FloatingPanel?
    @ObservationIgnored private var task: Task<Void, Never>?
    private(set) var session: SpeakSession?
    @ObservationIgnored private weak var tool: SpeakTool?

    /// A question is being answered. One opened and left without a word is free to make way.
    var isShowing: Bool {
        guard let session else { return false }
        return panel != nil || !(session.phase == .asking && session.answer.isEmpty)
    }

    /// Answered on the notch's page, which draws whatever `session` holds. It stays there until it
    /// is finished or put away, so closing the notch halfway loses nothing.
    func begin(_ session: SpeakSession, tool: SpeakTool) {
        panel?.orderOut(nil)
        panel = nil
        task?.cancel()
        coachSession = nil
        self.tool = tool
        withAnimation(Motion.page) { self.session = session }
        if session.phase == .asking { prewarm() }
    }

    func show(_ session: SpeakSession, tool: SpeakTool) {
        if let old = panel { old.orderOut(nil) }
        task?.cancel()
        self.tool = tool
        self.session = session
        let panel = FloatingPanel()
        panel.level = .statusBar
        panel.onEscape = { [weak self] in self?.dismiss() }
        // Set before hosting: the view reports its size to resize(), which needs the panel.
        self.panel = panel
        place(panel, CGSize(width: 320, height: 70))
        panel.host(SpeakCardView(session: session, controller: self))
        panel.orderFrontRegardless()
        // A pill waits politely: it doesn't take the keyboard from what you're doing.
        if session.phase != .pill { panel.makeKey() }
        DispatchQueue.main.async { withAnimation(Motion.pop) { session.visible = true } }
    }

    /// The window hugs the card, so nothing invisible blocks clicks. Grows at once; shrinks
    /// after the morph so nothing is clipped mid-flight.
    func resize(_ size: CGSize) {
        guard let panel else { return }
        shrinkWork?.cancel()
        if size.width * size.height >= panel.frame.width * panel.frame.height {
            place(panel, size)
        } else {
            let work = DispatchWorkItem { [weak self, weak panel] in if let panel { self?.place(panel, size) } }
            shrinkWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
        }
    }

    @ObservationIgnored private var shrinkWork: DispatchWorkItem?

    private func place(_ panel: NSPanel, _ size: CGSize) {
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let anchor = AppModel.shared.status.buttonRect
            ?? NSRect(x: screen.frame.midX, y: screen.visibleFrame.maxY, width: 0, height: 0)
        let visible = (NSScreen.screens.first { $0.frame.intersects(anchor) } ?? screen).visibleFrame
        let x = min(max(anchor.midX - size.width / 2, visible.minX + 4), visible.maxX - size.width - 4)
        panel.setFrame(NSRect(x: x, y: min(anchor.minY, visible.maxY) - size.height, width: size.width, height: size.height), display: true)
    }

    /// Pill clicked: grow into the question and take the keyboard for typing or dictation.
    func expand() {
        guard let session, session.phase == .pill else { return }
        panel?.makeKey()
        withAnimation(Motion.pop) { session.phase = .asking }
        prewarm()
    }

    /// Load the model while you think, so feedback starts sooner. Only while a card is open.
    func prewarm() {
        guard coachSession == nil, Pref.bool(Pref.speakCoach), SpeakCoach.available else { return }
        coachSession = SpeakCoach.session()
        coachSession?.prewarm()
    }

    @ObservationIgnored private var coachSession: LanguageModelSession?

    func dismiss() {
        guard let session else { return }
        task?.cancel()
        tool?.saveNow()
        coachSession = nil
        guard let panel else { return withAnimation(Motion.page) { self.session = nil } }
        self.panel = nil
        self.session = nil
        withAnimation(Motion.exit) { session.visible = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { panel.orderOut(nil) }
    }

    func later() {
        tool?.snooze()
        dismiss()
    }

    func tryAgain() {
        guard let session else { return }
        task?.cancel()
        withAnimation(Motion.pop) {
            session.phase = .asking
            session.polished = ""
            session.phrases = []
            session.tip = ""
            session.questions = []
            session.meant = []
            session.step = 0
            session.error = nil
        }
    }

    func submit() {
        guard let session, let tool else { return }
        let answer = session.answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else { return }
        let record = SpeakAnswer(prompt: session.prompt, answer: answer, date: .now)
        tool.record(record)
        session.record = record
        guard Pref.bool(Pref.speakCoach), SpeakCoach.available else {
            session.error = Pref.bool(Pref.speakCoach) ? SpeakCoach.unavailableReason : nil
            withAnimation(Motion.pop) { session.phase = .feedback }
            return
        }
        withAnimation(Motion.pop) { session.phase = .thinking }
        let coach = coachSession ?? SpeakCoach.session()
        coachSession = coach
        guard Pref.bool(Pref.speakAskFirst) else { return polish() }
        task = Task {
            // Ask what they meant first; if that fails, rewrite anyway rather than stall.
            let check = try? await coach.respond(to: SpeakCoach.checkPrompt(question: session.prompt.text, answer: answer),
                                                 generating: SpeakCheck.self).content
            guard !Task.isCancelled else { return }
            let questions = (check?.questions ?? []).map { ($0.question, $0.choices) }.filter { !$0.1.isEmpty }
            if questions.isEmpty { return polish() }
            session.meant = Array(repeating: "", count: questions.count)
            session.step = 0
            withAnimation(Motion.pop) {
                session.questions = questions
                session.phase = .clarify
            }
        }
    }

    /// Rewrite the answer, with what you said you meant (skipped questions are left out).
    func polish(skip: Bool = false) {
        guard let session, let tool, let record = session.record, let coach = coachSession else { return }
        task?.cancel()
        let meant = skip ? [] : zip(session.questions, session.meant).compactMap { q, m in
            m.trimmingCharacters(in: .whitespaces).isEmpty ? nil : (q.question, m)
        }
        if session.phase != .thinking { withAnimation(Motion.pop) { session.phase = .thinking } }
        task = Task {
            do {
                let stream = coach.streamResponse(to: SpeakCoach.prompt(question: session.prompt.text, answer: record.answer, meant: meant),
                                                  generating: SpeakFeedback.self)
                for try await snapshot in stream {
                    let p = snapshot.content
                    if let text = p.polished { session.polished = text }
                    if let tip = p.tip { session.tip = tip }
                    if let list = p.phrases {
                        session.phrases = list.compactMap { x in x.term.map { SpeakPhrase(term: $0, why: x.why ?? "") } }
                    }
                    if session.phase == .thinking, !session.polished.isEmpty {
                        withAnimation(Motion.pop) { session.phase = .feedback }
                    }
                }
                var done = record
                done.polished = session.polished
                done.phrases = session.phrases
                done.tip = session.tip
                tool.record(done)
            } catch is CancellationError {
            } catch {
                session.error = SpeakCoach.describe(error)
            }
            if session.phase == .thinking { withAnimation(Motion.pop) { session.phase = .feedback } }
        }
    }
}

// MARK: - Views

private struct SpeakCardView: View {
    @Bindable var session: SpeakSession
    let controller: SpeakCardController
    @Namespace private var glass
    @FocusState private var answerFocused: Bool
    @AppStorage(Pref.style) private var style = AppStyle.glass.rawValue
    @AppStorage(Pref.speakHints) private var hints = true

    private var isGlass: Bool { AppStyle(rawValue: style) == .glass }

    var body: some View {
        VStack {
            GlassEffectContainer(spacing: 20) {
                if session.phase == .pill { pill } else { card }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 24)
        .fixedSize()
        .onGeometryChange(for: CGSize.self, of: \.size) { controller.resize($0) }
        .offset(y: session.visible || !Motion.moves ? 0 : -14)
        .opacity(session.visible ? 1 : 0)
    }

    // MARK: Pill

    private var pill: some View {
        HStack(spacing: 10) {
            Image(systemName: "text.bubble.fill")
                .foregroundStyle(.purple)
                .symbolEffect(.bounce, value: session.visible)
            VStack(alignment: .leading, spacing: 0) {
                Text("Quick question").font(.system(size: 13, weight: .semibold))
                Text(session.prompt.topic.label).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Button("Answer") { controller.expand() }
                .buttonStyle(.glassProminent)
                .tint(.purple)
                .controlSize(.small)
            Button { controller.dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
            }
            .buttonStyle(PressableStyle(scale: 0.85))
            .help("Skip this one")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .contentShape(.capsule)
        .onTapGesture { controller.expand() }
        .surface(isGlass, id: "speak", in: glass, shape: .capsule)
    }

    // MARK: Card

    private var card: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            Text(session.prompt.text)
                .font(.system(size: session.phase == .asking ? 19 : 14, weight: .semibold, design: .serif))
                .foregroundStyle(session.phase == .asking ? .primary : .secondary)
                .fixedSize(horizontal: false, vertical: true)
            switch session.phase {
            case .pill, .asking: asking
            case .clarify: clarify
            case .thinking, .feedback: feedback
            }
        }
        .padding(20)
        .frame(width: 420, alignment: .leading)
        .surface(isGlass, id: "speak", in: glass, shape: .rect(cornerRadius: 28))
    }

    private var header: some View {
        HStack(spacing: 8) {
            Label(session.prompt.topic.label, systemImage: session.prompt.topic.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.purple)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(.purple.opacity(0.14), in: .capsule)
            Spacer()
            if session.phase == .asking {
                Button { controller.later() } label: { Image(systemName: "clock.arrow.circlepath") }
                    .buttonStyle(PressableStyle(scale: 0.85))
                    .help("Ask me again later")
            }
            Button { controller.dismiss() } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)) }
                .buttonStyle(PressableStyle(scale: 0.85))
                .help("Close (Esc)")
        }
        .foregroundStyle(.secondary)
    }

    // MARK: Asking

    private var words: Int { session.answer.split(whereSeparator: \.isWhitespace).count }

    private var asking: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextEditor(text: $session.answer)
                .font(.system(size: 15))
                .scrollContentBackground(.hidden)
                .focused($answerFocused)
                .frame(minHeight: 96, maxHeight: 220)
                .padding(10)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 16, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if session.answer.isEmpty {
                        Text("Type or dictate your answer…")
                            .font(.system(size: 15))
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 15)
                            .padding(.top, 10)
                            .allowsHitTesting(false)
                    }
                }
                .onAppear { answerFocused = true }
            if hints, !session.prompt.phrases.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Phrases that fit").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    FlowLayout(spacing: 6) {
                        ForEach(session.prompt.phrases, id: \.self) { p in
                            Button(p) { insert(p) }.buttonStyle(ChipStyle())
                        }
                    }
                }
            }
            HStack {
                Text(words == 0 ? "Take a breath, then answer." : "\(words) words · about \(max(1, Int((Double(words) / 140 * 60).rounded()))) s spoken")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .animation(Motion.tick, value: words)
                Spacer()
                Button(Pref.bool(Pref.speakCoach) ? "Coach me" : "Done") { controller.submit() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.glassProminent)
                    .tint(.purple)
                    .disabled(words == 0)
                    .help("⌘Return")
            }
        }
        .transition(.opacity)
    }

    private func insert(_ phrase: String) {
        let trimmed = phrase.replacingOccurrences(of: "…", with: "")
        let gap = session.answer.isEmpty || session.answer.hasSuffix(" ") ? "" : " "
        session.answer += gap + trimmed.trimmingCharacters(in: .whitespaces) + " "
        answerFocused = true
    }

    // MARK: Clarify

    private var clarify: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(session.answer)
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
                .lineLimit(3)
            let i = min(session.step, session.questions.count - 1)
            section("So I get it right · \(i + 1) of \(session.questions.count)", symbol: "questionmark.bubble") {
                VStack(alignment: .leading, spacing: 7) {
                    Text(session.questions[i].question)
                        .font(.system(size: 14, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(session.questions[i].choices, id: \.self) { c in
                            Button(c) { pick(c, at: i) }
                                .buttonStyle(PickStyle(on: session.meant[i] == c))
                        }
                    }
                    TextField("Or say it your way…", text: Binding(
                        get: { session.questions[i].choices.contains(session.meant[i]) ? "" : session.meant[i] },
                        set: { session.meant[i] = $0 }))
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.quaternary.opacity(0.5), in: .capsule)
                        .onSubmit { advance(from: i) }
                }
                .id(i)
                .transition(Motion.moves
                    ? .asymmetric(insertion: .opacity.combined(with: .offset(x: 28)), removal: .opacity.combined(with: .offset(x: -28)))
                    : .opacity)
            }
            HStack {
                if i > 0 {
                    Button("Back") { withAnimation(Motion.pop) { session.step = i - 1 } }.buttonStyle(.glass)
                }
                Button("Skip") { controller.polish(skip: true) }.buttonStyle(.glass)
                Spacer()
                Button(i == session.questions.count - 1 ? "Rewrite it" : "Rewrite now") { controller.polish() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.glassProminent)
                    .tint(.purple)
                    .help("⌘Return")
            }
        }
        .transition(.opacity.combined(with: .offset(y: 6)))
    }

    /// A pick shows filled for a beat, then the next question slides in; the last one rewrites.
    private func pick(_ c: String, at i: Int) {
        withAnimation(Motion.tick) { session.meant[i] = c }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            guard session.phase == .clarify, session.step == i else { return } // moved on meanwhile
            advance(from: i)
        }
    }

    private func advance(from i: Int) {
        if i + 1 < session.questions.count {
            withAnimation(Motion.pop) { session.step = i + 1 }
        } else {
            controller.polish()
        }
    }

    // MARK: Feedback

    private var feedback: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(session.answer)
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
                .lineLimit(3)
            if session.phase == .thinking {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Listening closely…").font(.system(size: 13)).foregroundStyle(.secondary)
                }
                .transition(.opacity)
            }
            if !session.polished.isEmpty {
                section("A more polished way to say it", symbol: "sparkles") {
                    Text(session.polished)
                        .font(.system(size: 16, design: .serif))
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !session.phrases.isEmpty {
                section("Worth using", symbol: "text.quote") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(session.phrases, id: \.term) { p in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(p.term).font(.system(size: 13, weight: .semibold))
                                if !p.why.isEmpty { Text(p.why).font(.system(size: 12)).foregroundStyle(.secondary) }
                            }
                            .transition(.opacity.combined(with: .offset(y: 4)))
                        }
                    }
                }
            }
            if !session.tip.isEmpty {
                section("Next time", symbol: "lightbulb") {
                    Text(session.tip).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                }
            }
            if session.polished.isEmpty, session.phase == .feedback {
                section("Phrases that fit this question", symbol: "text.quote") {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(session.prompt.phrases, id: \.self) { Text($0).font(.system(size: 13, design: .serif)) }
                    }
                }
                if let error = session.error { Text(error).font(.caption).foregroundStyle(.secondary) }
            }
            HStack {
                Button("Try again") { controller.tryAgain() }
                if !session.polished.isEmpty {
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(session.polished, forType: .string)
                    }
                }
                Spacer()
                Button("Done") { controller.dismiss() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.glassProminent)
                    .tint(.purple)
            }
            .buttonStyle(.glass)
        }
        .animation(Motion.layout, value: session.phrases.count)
        .animation(Motion.layout, value: session.tip.isEmpty)
        .transition(.opacity.combined(with: .offset(y: 6)))
    }

    private func section(_ title: String, symbol: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.purple)
            content()
        }
        .transition(.opacity.combined(with: .offset(y: 6)))
    }
}

private extension View {
    /// Liquid Glass morphs between the pill and the card (same id in one container); the other
    /// looks use their own surface and a plain crossfade.
    @ViewBuilder
    func surface(_ glass: Bool, id: String, in ns: Namespace.ID, shape: some Shape) -> some View {
        if glass {
            self.glassEffect(.regular.interactive(), in: shape).glassEffectID(id, in: ns)
        } else {
            self.nookSurface(radius: 28).transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
        }
    }
}

/// A chip you pick: fills purple when chosen.
private struct PickStyle: ButtonStyle {
    let on: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(on ? .white : .primary)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(on ? AnyShapeStyle(.purple) : AnyShapeStyle(.quaternary.opacity(configuration.isPressed ? 1 : 0.6)),
                        in: .rect(cornerRadius: 14, style: .continuous))
            .scaleEffect(configuration.isPressed && Motion.moves ? 0.96 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

/// Wraps chips onto as many lines as they need.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews)
        return CGSize(width: rows.map(\.width).max() ?? 0, height: rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            if let last = rows.last, last.width + spacing + size.width <= width {
                rows[rows.count - 1].items.append(i)
                rows[rows.count - 1].width += spacing + size.width
                rows[rows.count - 1].height = max(last.height, size.height)
            } else {
                rows.append(([i], size.width, size.height))
            }
        }
        return rows
    }
}
