import AppKit
import NookCore
import SwiftUI

/// Flick, drawn as part of the notch: what it is doing, what it said, and one box to ask from.
struct FlickPage: View {
    @Bindable private var link = FlickLink.shared
    @FocusState private var focused: Bool
    private static let wide: CGFloat = 560
    private static let ideas = ["What’s on my screen?", "Turn on Do Not Disturb", "Open my Downloads"]

    var body: some View {
        let s = link.state, on = link.stage == .on
        VStack(alignment: .leading, spacing: 12) {
            header
            if on {
                if !s.access.isEmpty { permission.transition(.blurFade) }
                if s.call { CallRow(link: link).transition(.blurFade) }
                if !s.answer.isEmpty || !s.reply.isEmpty { said.transition(.blurFade) }
                if s.paused { paused.transition(.blurFade) }
                composer.transition(.blurFade)
                if s.question.isEmpty, s.answer.isEmpty, !s.working, !s.call, link.text.isEmpty, s.attachment.isEmpty { ideas.transition(.blurFade) }
            }
        }
        .frame(width: Self.wide)
        .animation(Motion.page, value: link.stage)
        .animation(Motion.page, value: s.access).animation(Motion.page, value: s.call).animation(Motion.page, value: s.paused)
        .animation(Motion.page, value: s.working).animation(Motion.page, value: s.attachment).animation(Motion.page, value: s.hint)
        .animation(Motion.page, value: s.answer.isEmpty && s.reply.isEmpty).animation(Motion.page, value: link.text.isEmpty)
        .notchHover { if $0 { link.seen() } }
        .onAppear { if link.stage != .on { link.find() } }
        .pageKeys("flick", move: { _ in })
    }

    // MARK: What it's doing

    static func title(_ link: FlickLink) -> String {
        let s = link.state
        return switch link.stage {
        case .missing: "Flick isn’t on this Mac"
        case .off: "Flick is closed"
        case .opening: "Opening Flick…"
        case .old: "Flick needs an update"
        case .asking: "Allow Nook in Flick"
        case .refused: "Nook isn’t allowed in Flick"
        case .on: s.phase.isEmpty ? "Ready" : s.phase == "Blocked" ? "Couldn’t finish" : s.phase
        }
    }
    private var detail: String {
        let s = link.state
        switch link.stage {
        case .missing: return "It controls your Mac by talking or typing."
        case .off: return "Open it to type or talk to your Mac from here."
        case .opening: return "This takes a moment."
        case .old: return "The one on this Mac can’t show in the notch yet. It still works in its own window."
        case .asking: return "Flick is asking once, in a window of its own."
        case .refused: return "Quit Flick and open it again to be asked again."
        case .on:
            if s.isPrivate { return "Private. Nothing from this chat is kept." }
            if !s.working, !s.call, let ends = link.ends { return "Quits at \(ends.formatted(date: .omitted, time: .shortened)) if you don’t use it." }
            if !s.question.isEmpty { return s.question.replacingOccurrences(of: "\n", with: " ") }
            return s.ready ? s.engine : "Connecting…"
        }
    }

    private var header: some View {
        let s = link.state, on = link.stage == .on
        return HStack(spacing: 14) {
            Group {
                if on, s.working || s.call || s.failed {
                    Image(systemName: s.mark).font(.system(size: 27, weight: .medium)).foregroundStyle(s.failed ? .orange : .white)
                        .contentTransition(Motion.moves ? .symbolEffect(.replace) : .opacity)
                } else if let icon = FlickLink.icon { ArtIcon(image: icon, size: 46).saturation(on ? 1 : 0).opacity(on ? 1 : 0.7) }
                else { Image(systemName: "cursorarrow.rays").font(.system(size: 27, weight: .medium)) }
            }
            .frame(width: 52, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Self.title(link)).font(.system(size: 20, weight: .semibold)).lineLimit(1).truncationMode(.middle).contentTransition(.opacity)
                    if on, let since = s.call ? s.callStarted : s.busy ? s.started : nil {
                        Text(since, style: .timer).font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(.white.opacity(0.78)).fixedSize()
                    }
                }
                Text(detail).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.78)).lineLimit(on ? 1 : 2).contentTransition(.opacity)
            }
            .privacySensitive(on)
            Spacer(minLength: 8)
            switch link.stage {
            case .on:
                if !s.answer.isEmpty, !s.busy { HoodButton(title: "New chat", symbol: "square.and.pencil") { link.act("new"); focused = true } }
                RoundMenu(title: "More", symbol: "ellipsis") { more }
            case .missing: HoodButton(title: "Get Flick", symbol: "arrow.up.right", filled: true, label: true) { AppModel.shared.notch.hide(); NSWorkspace.shared.open(FlickLink.guide) }
            case .old: HoodButton(title: "Get the update", symbol: "arrow.up.right", filled: true, label: true) { AppModel.shared.notch.hide(); NSWorkspace.shared.open(FlickLink.guide) }
            case .off: HoodButton(title: "Open Flick", symbol: "power", filled: true, label: true) { link.turnOn() }
            case .refused: HoodButton(title: "Quit Flick", symbol: "power", label: true) { link.turnOff() }
            case .opening, .asking: EmptyView()
            }
        }
    }

    @ViewBuilder private var more: some View {
        let s = link.state, still = s.busy || s.call
        Section(s.claude ? "Uses your Claude plan" : "Uses Codex") {
            Picker("Agent", selection: Binding(get: { s.claude }, set: { link.send(["do": "engine", "claude": $0]) })) { Text("Codex").tag(false); Text("Claude").tag(true) }.disabled(still || !s.attachment.isEmpty)
            if !s.models.isEmpty { Picker("Model", selection: Binding(get: { s.model }, set: { link.send(["do": "engine", "model": $0]) })) { ForEach(s.models) { Text($0.name).tag($0.id) } }.disabled(still) }
            Picker("Thinking", selection: Binding(get: { s.effort }, set: { link.send(["do": "engine", "effort": $0]) })) { ForEach(Array(["Low", "Medium", "High", "Extra high", "Max"].enumerated()), id: \.offset) { Text($1).tag($0) } }.disabled(still)
        }
        Divider()
        Button("Memory and activity…", systemImage: "brain") { AppModel.shared.notch.hide(); link.act("library") }
        Button("Settings…", systemImage: "gearshape") { AppModel.shared.notch.hide(); AppModel.shared.settings.show("flick") }
        Button("Quit Flick", systemImage: "power") { link.turnOff() }
    }

    // MARK: What it needs, and what it said

    private var permission: some View {
        let key = link.state.accessKey
        return HStack(spacing: 12) {
            Image(systemName: "hand.raised.fill").font(.system(size: 17, weight: .semibold)).frame(width: 26)
            Text(link.state.access).font(.system(size: 14, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            HoodButton(title: "Don’t allow", symbol: "xmark", label: true) { link.answer(false, key: key) }
            HoodButton(title: "Allow", symbol: "checkmark", filled: true, label: true) { link.answer(true, key: key) }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).well(radius: 20, lit: true).id(key)
    }

    private var said: some View {
        let words = link.state.call && !link.state.reply.isEmpty ? link.state.reply : link.state.answer
        return ScrollView {
            Text(Self.styled(words)).font(.system(size: 15, weight: .medium)).lineSpacing(3.5).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        }
        .scrollBounceBehavior(.basedOnSize).scrollIndicators(.never)
        .frame(maxHeight: 220).fixedSize(horizontal: false, vertical: true)
        .well(radius: 20).clipShape(.rect(cornerRadius: 20, style: .continuous))
        .privacySensitive()
        .contextMenu {
            Button("Copy", systemImage: "document.on.document") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(words, forType: .string); AppModel.shared.notch.confirm("Copied") }
            Button("Send to someone…", systemImage: "paperplane") { Chats.shared.hold(words, []) }
            Button("Remind me about this…", systemImage: "bell") { Remind.about(PlanAbout(title: String(words.replacingOccurrences(of: "\n", with: " ").prefix(120)))) }
        }
    }
    private static func styled(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    private var paused: some View {
        HStack(spacing: 8) {
            Text("It stopped part way, and can carry on.").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.78))
            Spacer(minLength: 8)
            HoodButton(title: "Forget it", symbol: "xmark", label: true) { link.act("discard") }
            HoodButton(title: "Carry on", symbol: "play.fill", filled: link.text.isEmpty, label: true) { link.act("resume") }.disabled(!link.state.ready)
        }
        .padding(.leading, 4)
    }

    private var ideas: some View {
        HStack(spacing: 7) {
            // These only fill the box, so nothing happens until you send it.
            ForEach(Self.ideas, id: \.self) { idea in HoodButton(title: idea, symbol: "plus", label: true) { link.text = idea; focused = true } }
        }
        .disabled(!link.state.ready).opacity(link.state.ready ? 1 : 0.5)
    }

    // MARK: Asking

    private var composer: some View {
        let s = link.state
        return VStack(alignment: .leading, spacing: 10) {
            if !s.attachment.isEmpty || s.pinned {
                HStack(spacing: 6) {
                    if !s.attachment.isEmpty { Chip(text: s.attachment, symbol: "paperclip") { link.act("detach") } }
                    if s.pinned { Chip(text: "Selected text, kept", symbol: "pin.fill") { link.act("pin") } }
                }
            }
            TextField(s.busy ? "Add to it, or change what it’s doing" : s.listening ? "Listening. Pause to send" : "Ask, or say what to do", text: $link.text, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 16, weight: .medium)).lineLimit(1...4).focused($focused).disabled(s.pending)
                .onKeyPress(keys: [.return], phases: .down) { press in
                    if press.modifiers.contains(.shift) || press.modifiers.contains(.option) { return .ignored }
                    link.submit()
                    return .handled
                }
                .padding(.horizontal, 5)
            HStack(spacing: 8) {
                RoundMenu(title: "Add something", symbol: "plus") {
                    Button("Choose a file…", systemImage: "doc", action: choose)
                    Button("What I last copied", systemImage: "doc.on.clipboard") { link.act("clipboard") }
                    Button(s.pinned ? "Let go of the selected text" : "The text I have selected", systemImage: "selection.pin.in.out") { link.act("pin") }
                    if s.queue > 0 { Button("The next one waiting (\(s.queue))", systemImage: "text.line.first.and.arrowtriangle.forward") { link.act("next") }.disabled(s.busy || !link.text.isEmpty) }
                }
                Text(s.hint.isEmpty ? s.working || s.focus.isEmpty || s.isPrivate ? "" : "Looking at \(s.focus)" : s.hint)
                    .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.78)).lineLimit(1).contentTransition(.opacity)
                Spacer(minLength: 4)
                if s.busy { HoodButton(title: "Pause", symbol: "pause.fill") { link.act("pause") } }
                if s.working { HoodButton(title: "Stop", symbol: "stop.fill", label: true) { link.act("stop") } }
                else if !s.call { HoodButton(title: link.text.isEmpty ? "Talk to Flick" : "Send or clear what you typed to talk", symbol: "mic.fill") { link.act("talk") }.disabled(!s.ready || !link.text.isEmpty).opacity(s.ready && link.text.isEmpty ? 1 : 0.45) }
                HoodButton(title: s.busy ? "Add it" : "Send", symbol: "arrow.up", filled: true) { link.submit() }.disabled(!link.canSend).opacity(link.canSend ? 1 : 0.45)
            }
        }
        .padding(12).well(radius: 22, lit: focused)
        .privacySensitive()
        .modifier(Types(focus: $focused, always: false, draft: { link.text }))
        // Flick notes which app you're in before this takes the keyboard.
        .onChange(of: focused) { _, on in if on { link.begin(); NotchController.caretToEnd(of: link.text); DispatchQueue.main.async { NotchController.caretToEnd(of: link.text) } } }
        .dropDestination(for: URL.self) { urls, _ in
            guard let file = urls.first(where: \.isFileURL) else { return false }
            link.send(["do": "attach", "path": file.path])
            return true
        }
    }

    private func choose() {
        let picker = NSOpenPanel()
        picker.prompt = "Add"
        NSApp.activate()
        picker.begin { if $0 == .OK, let file = picker.url { FlickLink.shared.send(["do": "attach", "path": file.path]) } }
    }
}

/// Talking: that it hears you, what it heard, and how to end it.
private struct CallRow: View {
    let link: FlickLink
    var body: some View {
        let s = link.state
        HStack(spacing: 12) {
            HStack(spacing: 3) {
                ForEach(0..<5) { i in
                    Capsule().frame(width: 3.5, height: 5 + (s.muted ? 0 : min(1, link.level)) * [13, 21, 27, 21, 13][i])
                }
            }
            .frame(width: 34, height: 34).opacity(s.muted ? 0.4 : 1)
            .animation(Motion.moves ? .linear(duration: 0.08) : nil, value: link.level)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                // What it heard. The title above already says whether it's listening.
                Text(s.caption.isEmpty ? s.muted ? "It can’t hear you" : "Say what you’d like, then pause" : s.caption).font(.system(size: 14, weight: .semibold))
                    .lineLimit(1).truncationMode(.head).contentTransition(.opacity).privacySensitive(!s.caption.isEmpty)
            }
            Spacer(minLength: 8)
            RoundMenu(title: "Listening options", symbol: "slider.horizontal.3") {
                Picker("Where you are", selection: Binding(get: { s.room }, set: { link.send(["do": "room", "text": $0]) })) {
                    Text("Quiet room").tag("quiet"); Text("Everyday").tag("normal"); Text("Noisy").tag("noisy")
                }
                Toggle("Only when I say “Flick”", isOn: Binding(get: { s.onlyNamed }, set: { link.send(["do": "onlyNamed", "on": $0]) }))
                Toggle("Unmute when I speak", isOn: Binding(get: { s.voiceUnmute }, set: { link.send(["do": "voiceUnmute", "on": $0]) }))
                Toggle("Ignore the sound of videos", isOn: Binding(get: { s.videoMode }, set: { link.send(["do": "videoMode", "on": $0]) }))
            }
            HoodButton(title: s.muted ? "Unmute" : "Mute", symbol: s.muted ? "mic.slash.fill" : "mic.fill", filled: s.muted) { link.act("mute") }
            HoodButton(title: "End", symbol: "phone.down.fill", label: true) { link.act("hangup") }
        }
        .padding(.horizontal, 14).padding(.vertical, 11).frame(maxWidth: .infinity).well(radius: 20)
        .onAppear { link.send(["do": "watch", "on": true]) }
        .onDisappear { link.send(["do": "watch", "on": false]) }
    }
}

private struct Chip: View {
    let text: String, symbol: String
    let remove: () -> Void
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 10.5, weight: .bold))
            Text(text).font(.system(size: 11.5, weight: .semibold)).lineLimit(1).truncationMode(.middle).frame(maxWidth: 220)
            Button(action: remove) { Image(systemName: "xmark").font(.system(size: 9, weight: .heavy)).frame(width: 18, height: 18).contentShape(.circle) }
                .buttonStyle(SoftPress(scale: 0.8)).accessibilityLabel("Remove \(text)")
        }
        .padding(.leading, 10).padding(.trailing, 4).frame(height: 28).background(.white.opacity(0.12), in: .capsule).fixedSize()
    }
}

/// A `HoodButton` that opens a menu.
private struct RoundMenu<Content: View>: View {
    let title: String, symbol: String
    @ViewBuilder let content: () -> Content
    @State private var over = false
    var body: some View {
        Menu(content: content) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).frame(width: 30, height: 30)
                .background(.white.opacity(over ? 0.22 : 0.12), in: .circle).contentShape(.circle)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .notchHover { over = $0 }.animation(Motion.hover, value: over)
        .accessibilityLabel(title).help(title)
    }
}
