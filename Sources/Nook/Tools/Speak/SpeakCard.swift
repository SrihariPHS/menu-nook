import AppKit
#if !PORT
import FoundationModels
#endif
import NookCore
import SwiftUI

/// One question, from arrival to feedback. Lives until it is finished or put away.
@Observable
final class SpeakSession {
    enum Phase { case asking, thinking, clarify, feedback }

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

/// Runs a question from being asked to its feedback. It is answered on the notch's Speak page.
@Observable
final class SpeakCardController {
    @ObservationIgnored private var task: Task<Void, Never>?
    private(set) var session: SpeakSession?
    @ObservationIgnored private weak var tool: SpeakTool?

    /// A question is being answered. One opened and left without a word is free to make way.
    var isShowing: Bool {
        guard let session else { return false }
        return !(session.phase == .asking && session.answer.isEmpty)
    }

    /// Answered on the notch's page, which draws whatever `session` holds. It stays there until it
    /// is finished or put away, so closing the notch halfway loses nothing.
    func begin(_ session: SpeakSession, tool: SpeakTool) {
        task?.cancel()
        coachSession = nil
        self.tool = tool
        withAnimation(Motion.page) { self.session = session }
        if session.phase == .asking { prewarm() }
    }

    /// Load the model while you think, so feedback starts sooner. Only while a card is open.
    func prewarm() {
        guard coachSession == nil, Pref.bool(Pref.speakCoach), SpeakCoach.available else { return }
        coachSession = SpeakCoach.session()
        coachSession?.prewarm()
    }

    @ObservationIgnored private var coachSession: LanguageModelSession?

    func dismiss() {
        guard session != nil else { return }
        task?.cancel()
        tool?.saveNow()
        coachSession = nil
        withAnimation(Motion.page) { self.session = nil }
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
        #if !PORT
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
        #endif
    }

    /// Rewrite the answer, with what you said you meant (skipped questions are left out).
    func polish(skip: Bool = false) {
        guard let session, let tool, let record = session.record, let coach = coachSession else { return }
        task?.cancel()
        let meant = skip ? [] : zip(session.questions, session.meant).compactMap { q, m in
            m.trimmingCharacters(in: .whitespaces).isEmpty ? nil : (q.question, m)
        }
        if session.phase != .thinking { withAnimation(Motion.pop) { session.phase = .thinking } }
        #if !PORT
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
        #endif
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
