import AppKit
import NookCore
import SwiftUI

/// A question, already asked. Answer it here, or turn it over for another.
struct SpeakPage: View {
    let tool: SpeakTool
    @State private var prompt: SpeakPrompt?
    @AppStorage(Pref.speakSchedule) private var on = true
    @AppStorage(Pref.speakEvery) private var every = 60

    var body: some View {
        ZStack(alignment: .top) {
            if let session = tool.card.session {
                AnswerView(session: session, tool: tool).id(ObjectIdentifier(session)).transition(.blurFade)
            } else {
                choosing.transition(.blurFade)
            }
        }
        .frame(width: 580)
        .animation(Motion.page, value: tool.card.session == nil)
        .onAppear { if prompt == nil { prompt = tool.waiting?.prompt ?? tool.question() } }
        .pageKeys("speak", move: { _ in if tool.card.session == nil { another() } }, enter: {
            guard tool.card.session == nil, let prompt else { return false }
            tool.ask(prompt, focus: true)
            return true
        })
    }

    private func another() { withAnimation(Motion.page) { prompt = tool.question(not: prompt) } }

    private var choosing: some View {
        VStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                if let prompt { Question(prompt: prompt, size: 22).id(prompt.id).transition(.blurFade) }
                Spacer(minLength: 16)
                HStack(spacing: 8) {
                    HoodButton(title: "Answer", symbol: "text.bubble.fill", filled: true, label: true) { if let prompt { tool.ask(prompt, focus: true) } }
                    HoodButton(title: "Another question", symbol: "arrow.trianglehead.clockwise", label: true, action: another)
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
    }
}

private struct Question: View {
    let prompt: SpeakPrompt
    let size: CGFloat
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(prompt.topic.label).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(0.78))
            Text(prompt.text).titled(size).fixedSize(horizontal: false, vertical: true)
        }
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

// MARK: - Answering

/// The question and whatever comes next: your words, what the coach asks back, and its version.
private struct AnswerView: View {
    @Bindable var session: SpeakSession
    let tool: SpeakTool
    @FocusState private var writing: Bool
    @AppStorage(Pref.speakHints) private var hints = true
    private var card: SpeakCardController { tool.card }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Question(prompt: session.prompt, size: session.phase == .asking ? 22 : 17)
                Spacer(minLength: 0)
                HoodButton(title: session.phase == .asking && !session.answer.isEmpty ? "Throw this answer away" : "Back to the questions", symbol: "xmark") { card.dismiss() }
            }
            .padding(.horizontal, 4)
            switch session.phase {
            case .asking: asking.transition(.blurFade)
            case .clarify: clarify.transition(.blurFade)
            case .thinking, .feedback: feedback.transition(.blurFade)
            }
        }
        .frame(width: 580, alignment: .leading)
        .animation(Motion.page, value: session.phase)
    }

    // MARK: Your words

    private var words: Int { session.answer.split(whereSeparator: \.isWhitespace).count }

    private var asking: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextEditor(text: $session.answer)
                .font(.system(size: 15, weight: .medium)).lineSpacing(3)
                .scrollContentBackground(.hidden).scrollIndicators(.never)
                .focused($writing)
                .frame(height: 112)
                .overlay(alignment: .topLeading) {
                    if session.answer.isEmpty {
                        Text("Type your answer, or say it with Dictation").font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.white.opacity(0.6)).padding(.leading, 5).allowsHitTesting(false)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 13)
                .well(radius: 20, lit: writing)
                .modifier(Types(focus: $writing, draft: { session.answer }))
                .accessibilityLabel("Your answer")
            if hints, !session.prompt.phrases.isEmpty {
                Wrap {
                    ForEach(session.prompt.phrases, id: \.self) { phrase in
                        HoodButton(title: phrase, symbol: "plus", label: true) { insert(phrase) }.help("Add “\(phrase)” to your answer")
                    }
                }
                .frame(width: 580, alignment: .leading)
            }
            HStack(spacing: 8) {
                Text(words == 0 ? "Take your time." : "\(words) word\(words == 1 ? "" : "s"), about \(max(1, Int((Double(words) / 140 * 60).rounded()))) seconds aloud")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.78)).monospacedDigit()
                    .contentTransition(.numericText()).animation(Motion.tick, value: words)
                Spacer()
                HoodButton(title: Pref.bool(Pref.speakCoach) ? "Get feedback" : "Save", symbol: "checkmark", filled: true, label: true) { card.submit() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(words == 0).opacity(words == 0 ? 0.45 : 1).help("⌘Return")
            }
            .padding(.leading, 4)
        }
    }

    private func insert(_ phrase: String) {
        let gap = session.answer.isEmpty || session.answer.hasSuffix(" ") ? "" : " "
        session.answer += gap + phrase.replacingOccurrences(of: "…", with: "").trimmingCharacters(in: .whitespaces) + " "
        writing = true
    }

    // MARK: What the coach asks back

    private var clarify: some View {
        let i = min(session.step, session.questions.count - 1), all = session.questions[i]
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Text("What did you mean? \(i + 1) of \(session.questions.count)").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(0.78))
                    .contentTransition(.numericText())
                VStack(alignment: .leading, spacing: 8) {
                    Text(all.question).font(.system(size: 15, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    ForEach(all.choices, id: \.self) { choice in
                        Saying(text: choice, on: session.meant[i] == choice) { pick(choice, at: i) }
                    }
                    TextField("Or say it your way", text: Binding(get: { all.choices.contains(session.meant[i]) ? "" : session.meant[i] }, set: { session.meant[i] = $0 }))
                        .textFieldStyle(.plain).font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 13).frame(height: 34).well(radius: 17)
                        .onSubmit { advance(from: i) }
                }
                .id(i).transition(.blurFade)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).well(radius: 22)
            HStack(spacing: 8) {
                if i > 0 { HoodButton(title: "Back", symbol: "chevron.left", label: true) { withAnimation(Motion.page) { session.step = i - 1 } } }
                HoodButton(title: "Skip these", symbol: "forward.fill", label: true) { card.polish(skip: true) }
                Spacer()
                HoodButton(title: "Rewrite it", symbol: "checkmark", filled: true, label: true) { card.polish() }
                    .keyboardShortcut(.return, modifiers: .command).help("⌘Return")
            }
        }
    }

    /// A pick shows filled for a beat, then the next question comes; the last one rewrites.
    private func pick(_ choice: String, at i: Int) {
        withAnimation(Motion.hover) { session.meant[i] = choice }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) {
            guard session.phase == .clarify, session.step == i else { return }
            advance(from: i)
        }
    }
    private func advance(from i: Int) {
        if i + 1 < session.questions.count { withAnimation(Motion.page) { session.step = i + 1 } } else { card.polish() }
    }

    // MARK: Feedback

    private var feedback: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if session.phase == .thinking {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("Reading your answer…").font(.system(size: 13.5, weight: .semibold))
                        }
                        .padding(16).frame(maxWidth: .infinity, alignment: .leading).well(radius: 20).transition(.blurFade)
                    }
                    if !session.polished.isEmpty {
                        part("A clearer way to say it") {
                            Text(session.polished).font(.system(size: 17, weight: .medium)).lineSpacing(4)
                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if !session.phrases.isEmpty {
                        part("Worth using again") {
                            ForEach(session.phrases, id: \.term) { phrase in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(phrase.term).font(.system(size: 13.5, weight: .semibold))
                                    if !phrase.why.isEmpty { Text(phrase.why).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.78)) }
                                }
                                .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    if !session.tip.isEmpty {
                        part("Next time") { Text(session.tip).font(.system(size: 13.5, weight: .medium)).fixedSize(horizontal: false, vertical: true) }
                    }
                    if session.phase == .feedback, let error = session.error {
                        part("No feedback this time") { Text(error + " Your answer is saved.").font(.system(size: 13.5, weight: .medium)).fixedSize(horizontal: false, vertical: true) }
                    }
                    part("What you said") {
                        Text(session.answer).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.86))
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize).scrollIndicators(.never)
            .frame(maxHeight: 340).fixedSize(horizontal: false, vertical: true)
            .clipShape(.rect(cornerRadius: 20, style: .continuous))
            HStack(spacing: 8) {
                HoodButton(title: "Answer again", symbol: "arrow.counterclockwise", label: true) { card.tryAgain() }
                if !session.polished.isEmpty {
                    HoodButton(title: "Copy", symbol: "document.on.document", label: true) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(session.polished, forType: .string)
                        AppModel.shared.notch.confirm("Copied")
                    }
                }
                Spacer()
                HoodButton(title: "Done", symbol: "checkmark", filled: true, label: true) { card.dismiss() }
                    .keyboardShortcut(.return, modifiers: .command).help("⌘Return")
            }
        }
        .animation(Motion.page, value: session.phrases.count)
        .animation(Motion.page, value: session.tip.isEmpty)
        .animation(Motion.page, value: session.polished.isEmpty)
        .privacySensitive()
    }

    private func part(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(0.78))
            content()
        }
        .padding(15).frame(maxWidth: .infinity, alignment: .leading).well(radius: 20).transition(.blurFade)
    }
}

/// One way of putting it, to agree with.
private struct Saying: View {
    let text: String, on: Bool
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            Text(text).font(.system(size: 13, weight: .semibold)).multilineTextAlignment(.leading)
                .foregroundStyle(on ? .black : .white).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 13).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
                .background(.white.opacity(on ? 0.92 : over ? 0.2 : 0.12), in: .rect(cornerRadius: 16, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(SoftPress(scale: 0.98)).notchHover { over = $0 }.animation(Motion.hover, value: over)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A question arriving by itself. It never takes the keyboard. Left alone it goes back to a dot by
/// the camera, and waits there.
struct AskPage: View {
    private var tool: SpeakTool? { AppModel.shared.tool("speak") as? SpeakTool }
    @State private var shown: SpeakPrompt?
    var body: some View {
        // Kept while it leaves, so the notch doesn't empty before it has closed.
        if let tool, let prompt = tool.waiting?.prompt ?? shown {
            VStack(alignment: .leading, spacing: 16) {
                Question(prompt: prompt, size: 20)
                HStack(spacing: 8) {
                    HoodButton(title: "Answer", symbol: "text.bubble.fill", filled: true, label: true) { tool.answerWaiting() }
                    HoodButton(title: "In 10 minutes", symbol: "clock", label: true) { tool.skipWaiting(later: true) }
                    Spacer()
                    HoodButton(title: "Skip", symbol: "xmark", label: true) { tool.skipWaiting() }
                }
            }
            .frame(width: 440, alignment: .leading)
            .onAppear { shown = prompt }
        }
    }
}
