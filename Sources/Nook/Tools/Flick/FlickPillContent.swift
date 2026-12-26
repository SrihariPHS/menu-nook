import AppKit
import NookCore
import SwiftUI

/// The open Flick, laid out as it is in Flick's own window: what it is doing, what it says, what it asks and where you
/// type. Doing something never changes its shape; only what there is to read or answer does.
struct FlickPillContent: View {
    let pill: FlickPill
    let row: CGFloat
    static let width: CGFloat = 408
    @Bindable private var link = FlickLink.shared
    @FocusState private var writing: Bool
    @Environment(\.colorScheme) private var scheme
    @State private var folded = false
    @State private var more = false
    @State private var tall: CGFloat = 0
    @State private var listed: CGFloat = 0
    @State private var dropping = false
    private static let quiet = Color.primary.opacity(0.7)

    private var s: FlickState { link.state }
    /// “Opened Safari.” fits where you type, so it needs no box of its own.
    private var brief: Bool {
        !s.underway && !s.attention && s.outcome != "ask" && !s.words.isEmpty && !s.words.contains("\n")
            && (s.words as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 15, weight: .medium)]).width <= Self.width - 152
    }
    private var headed: Bool { s.underway || !s.words.isEmpty && !brief }
    private var reading: Bool { s.access.isEmpty && !s.collecting && !s.words.isEmpty && !brief && !folded }
    /// Under a task or a call, the line opens when you ask for it. Otherwise it is always there.
    private var lined: Bool { s.access.isEmpty && (!s.underway || pill.typing) }
    private var chips: Bool { !s.attachment.isEmpty || s.pinned || s.behindNext || !s.hint.isEmpty || !s.learned.isEmpty }
    private var shape: [Bool] { [link.stage == .on, headed, reading, !s.access.isEmpty, lined, chips, s.showsSteps && s.working, s.collecting] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if link.stage != .on { closed.transition(.opacity) }
            else {
                if headed { header.transition(.opacity) }
                if !s.access.isEmpty { asking.transition(.opacity) }
                else if s.collecting { collecting.transition(.opacity) }
                else if reading { said.transition(.opacity) }
                if s.showsSteps, s.working { steps.transition(.opacity) }
                if lined {
                    if headed { Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 1).padding(.horizontal, 14) }
                    if chips { extras.transition(.opacity) }
                    line.transition(.opacity)
                }
            }
        }
        .frame(width: Self.width, alignment: .topLeading)
        .overlay { RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(tint, lineWidth: 1.5).opacity(dropping ? 1 : 0).allowsHitTesting(false) }
        .environment(\.flickRow, row)
        .contentShape(.rect)
        .contextMenu { if link.stage == .on { others } }
        .dropDestination(for: URL.self) { urls, _ in
            guard link.stage == .on, let file = urls.first(where: \.isFileURL), !s.pending else { return false }
            link.send(["do": "attach", "path": file.path])
            pill.open()
            return true
        } isTargeted: { on in withAnimation(Motion.hover) { dropping = on } }
        .notchHover { pill.hovered($0) }
        .animation(Motion.spring(0.28, bounce: 0.06), value: shape)
        .onChange(of: s.words) { folded = false }
        .onChange(of: s.working) { _, on in if on { folded = false } }
        .privacySensitive(link.stage == .on)
    }
    private var tint: Color { FlickMark.colour(s.hue, scheme) }

    // MARK: What it is doing

    private var header: some View {
        HStack(spacing: 10) {
            Press { if s.access.isEmpty { pill.open() } } label: {
                HStack(spacing: 10) {
                    FlickMark(one: me, level: link.level, muted: s.muted)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).contentTransition(.opacity).animation(Motion.fade, value: s.title)
                        // The newest words stay in view as it hears them.
                        if !s.note.isEmpty, row > 40 { Text(s.note.replacingOccurrences(of: "\n", with: " ")).font(.system(size: 12)).foregroundStyle(Self.quiet).lineLimit(1).truncationMode(s.call ? .head : .tail) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if s.call, let since = s.callStarted { Text(since, style: .timer).monospacedDigit().font(.system(size: 12, weight: .medium)).foregroundStyle(Self.quiet).fixedSize() }
                }
                .frame(maxHeight: .infinity).contentShape(.rect)
            }
            .buttonStyle(SoftPress(scale: 1)).help(s.access.isEmpty ? "Type to Flick" : "").accessibilityLabel(s.title)
            controls
        }
        .padding(.leading, 14).padding(.trailing, 8).frame(height: row)
        // Its voice level is only sent while there are bars to show it.
        .background { if s.call, !s.working, !s.muted { Color.clear.onAppear { link.send(["do": "watch", "on": true]) }.onDisappear { link.send(["do": "watch", "on": false]) } } }
    }
    private var me: FlickState.One {
        s.row.first { $0.open } ?? FlickState.One(["id": "one", "open": true, "working": s.working, "call": s.call, "alert": !s.access.isEmpty, "sign": s.sign, "attention": s.attention])!
    }

    private var controls: some View {
        HStack(spacing: 4) {
            if s.underway, s.access.isEmpty { FlickKey(pill.typing ? "keyboard.fill" : "keyboard", "Type to Flick") { pill.typing ? pill.stopTyping() : pill.open() } }
            if !s.words.isEmpty, !brief, s.access.isEmpty { FlickKey(folded ? "chevron.down" : "chevron.up", folded ? "Show reply" : "Hide reply") { folded.toggle() } }
            if s.paused {
                FlickKey("play.fill", "Carry on") { link.act("resume") }.disabled(!s.ready)
                FlickKey("stop.fill", "Discard this task") { link.act(s.knowsRow ? "dropped" : "discard") }
            }
            if s.busy, s.knowsRow { FlickKey(s.behind ? "rectangle.on.rectangle.fill" : "rectangle.on.rectangle", s.behind ? "Working in the background" : "Move to the background") { link.act("behind") }.disabled(s.behind) }
            if s.busy { FlickKey("pause.fill", "Pause") { link.act("pause") } }
            if s.working { FlickKey("stop.fill", "Stop") { link.act("stop") } }
            if s.call {
                FlickKey(s.muted ? "mic.slash.fill" : "mic.fill", s.muted ? "Unmute" : "Mute", fill: s.muted ? FlickKey.orange : Color.primary.opacity(0.1), ink: s.muted ? .black : .primary) { link.act("mute") }
                FlickKey("phone.down.fill", "End the conversation", fill: FlickKey.red, width: 40) { link.act("hangup") }
            }
        }
    }

    // MARK: What needs reading, or an answer

    /// Return doesn't answer it: it may have been meant for something else.
    private var asking: some View {
        let key = s.accessKey
        return VStack(alignment: .leading, spacing: 12) {
            Text(s.access).font(.system(size: 15, weight: .medium)).lineSpacing(2).lineLimit(6).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).help(s.access)
            if !s.accessLines.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(s.accessLines.enumerated()), id: \.offset) { Text($0.element).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading) }
                    }
                    .font(.system(size: 13)).foregroundStyle(Self.quiet)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { listed = $0 }
                }
                // What you are allowing is never cut off without saying there is more.
                .scrollBounceBehavior(.basedOnSize).scrollIndicators(listed > 240 ? .visible : .never)
                .frame(height: min(240, max(18, listed)))
            }
            HStack(spacing: 8) {
                Spacer()
                choice("Deny") { link.answer(false, key: key) }
                choice(s.lasting ? "Always allow" : "Allow", main: true) { link.answer(true, key: key) }
            }
        }
        .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 14)
        .id(key)
    }

    private var collecting: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(s.held.isEmpty ? "I’m listening. Nothing is sent until you say “go”." : s.held).font(.system(size: 14)).foregroundStyle(s.held.isEmpty ? Self.quiet : .primary)
                .lineLimit(3).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            choice("Go", main: true) { link.act("go") }.disabled(s.held.isEmpty)
        }
        .padding(.horizontal, 16).padding(.bottom, 12)
    }

    @ViewBuilder private var said: some View {
        if s.veiled {
            HStack {
                Text("This reply has private details.").font(.system(size: 14)).foregroundStyle(Self.quiet)
                Spacer()
                choice("Show") { link.act("unveil") }
            }
            .padding(.horizontal, 16).padding(.bottom, 12)
        } else {
            ScrollView {
                Text(Self.styled(s.words)).font(.system(size: s.call ? 17 : 15)).lineSpacing(3.5).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 13)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { tall = $0 }
            }
            .scrollBounceBehavior(.basedOnSize).scrollIndicators(.never)
            .onScrollGeometryChange(for: Bool.self) { $0.contentSize.height - $0.visibleRect.maxY > 6 } action: { _, new in withAnimation(Motion.hover) { more = new } }
            // There is more below, so the last line fades instead of being cut.
            .mask { VStack(spacing: 0) { Rectangle(); LinearGradient(colors: [.black, .black.opacity(more ? 0 : 1)], startPoint: .top, endPoint: .bottom).frame(height: 28) } }
            .frame(height: min(380, max(20, tall)))
        }
    }
    private static func styled(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    /// Off until you ask for it. It keeps its height as steps come and go.
    private var steps: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(s.steps.enumerated()), id: \.offset) { Text($0.element).lineLimit(1) }
            Spacer(minLength: 0)
        }
        .font(.system(size: 12)).foregroundStyle(Self.quiet).frame(maxWidth: .infinity, alignment: .leading).frame(height: 76)
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    // MARK: Where you type

    private var prompt: String {
        if s.behindNext { return "Name the app and task…" }
        if s.working { return "Add to this task…" }
        if s.call { return "Type a message…" }
        return s.words.isEmpty ? "Ask Flick…" : "Ask a follow-up…"
    }
    private var line: some View {
        // A short answer shows where you type, and gives way as soon as you go to use it.
        let confirming = brief && link.text.isEmpty && !pill.typing
        return HStack(alignment: .bottom, spacing: 4) {
            Menu { adding } label: { Glyph(confirming ? s.sign : "paperclip").font(.system(size: 15, weight: .semibold)).foregroundStyle(confirming ? (s.outcome == "stopped" ? .secondary : tint) : .primary).frame(width: 32, height: 32).contentShape(.rect) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().disabled(s.pending).help("Add a file, screenshot or selection").accessibilityLabel("Add to request")
            TextField(confirming ? s.words : prompt, text: Binding(get: { link.text }, set: { if pill.typing { link.text = $0 } }), axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 15)).lineLimit(1...8).focused($writing).disabled(s.pending).padding(.vertical, 7).padding(.horizontal, 4).frame(maxWidth: .infinity, minHeight: 32)
                .onKeyPress(keys: [.return], phases: .down) { press in
                    if press.modifiers.contains(.shift) || press.modifiers.contains(.option) { return .ignored }
                    send()
                    return .handled
                }
                .overlay { if !pill.typing { Press { pill.open() } label: { Color.clear.contentShape(.rect) }.buttonStyle(SoftPress(scale: 1)).accessibilityLabel(prompt) } }
                .task(id: pill.focus) {
                    guard pill.typing else { return }
                    for _ in 0..<4 { writing = true; try? await Task.sleep(for: .milliseconds(20)); NotchController.caretToEnd(of: link.text) }
                }
            if !link.text.isEmpty || !s.attachment.isEmpty || s.underway { FlickKey("arrow.up", "Send", fill: .accentColor, act: send).disabled(!link.canSend) }
            else { FlickKey("mic.fill", "Talk to Flick") { link.act("talk"); pill.stopTyping(sent: true) }.disabled(!s.ready) }
            FlickKey("xmark", s.underway ? "Close typing" : s.several ? "Close this Flick" : "Close", act: dismiss)
        }
        .padding(.horizontal, 8).padding(.vertical, max(1, (row - 32) / 2)).frame(minHeight: row)
    }
    private func send() {
        guard link.canSend else { return }
        link.submit()
        pill.stopTyping(sent: true)
    }
    private func dismiss() {
        if s.underway { pill.stopTyping() }
        else if s.several, let open = s.row.first(where: \.open) { link.act("close", on: open) }
        else { pill.close() }
    }

    private var extras: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !s.attachment.isEmpty || s.pinned || s.behindNext {
                HStack(spacing: 6) {
                    if !s.attachment.isEmpty { chip(s.attachment, "paperclip", picture: s.image) { link.act("detach") } }
                    if s.pinned { chip(s.pinnedText.isEmpty ? "Selected text" : s.pinnedText, "pin.fill") { link.act("pin") } }
                    if s.behindNext { chip("In the background", "rectangle.on.rectangle") { link.send(["do": "behindNext", "on": false]) } }
                    Spacer(minLength: 0)
                }
            }
            if !s.hint.isEmpty || !s.learned.isEmpty {
                HStack(spacing: 8) {
                    Text(s.hint.isEmpty ? s.learned : s.hint).font(.system(size: 12, weight: .medium)).foregroundStyle(Self.quiet).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if s.hint.isEmpty { Press { link.act("forget") } label: { Text("Undo").font(.system(size: 12, weight: .semibold)).foregroundStyle(tint).frame(height: 22) }.buttonStyle(SoftPress()) }
                    if s.knowsRow { cross("Clear message") { link.act("clearHint") } }
                }
                .padding(.leading, 6)
            }
        }
        .padding(.horizontal, 12).padding(.top, 10).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func chip(_ words: String, _ symbol: String, picture: String = "", _ remove: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            if !picture.isEmpty { FileThumb(file: URL(filePath: picture), side: 22) } else { Glyph(symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(Self.quiet) }
            Text(words).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
            cross("Remove \(words)", remove)
        }
        .padding(.leading, picture.isEmpty ? 10 : 4).padding(.trailing, 3).frame(height: 30).background(Color.primary.opacity(0.08), in: .rect(cornerRadius: 9, style: .continuous))
    }
    private func cross(_ name: String, _ act: @escaping () -> Void) -> some View {
        Press(action: act) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 22, height: 24).contentShape(.rect) }.buttonStyle(SoftPress(scale: 0.8)).foregroundStyle(Self.quiet).help(name).accessibilityLabel(name)
    }
    private func choice(_ words: String, main: Bool = false, _ act: @escaping () -> Void) -> some View { FlickChoice(words: words, main: main, act: act) }

    // MARK: Menus

    /// Added since the first Flick that Nook could show, and not in every one.
    private func can(_ what: String) -> Bool { s.knowsRow && !s.lacks.contains(what) }
    @ViewBuilder private var adding: some View {
        Button("Attach file…", systemImage: "paperclip", action: choose)
        if can("capture") { Button("Capture screen…", systemImage: "camera.viewfinder") { link.act("capture") }.disabled(s.claude) }
        if !s.lacks.contains("selection") { Button("Use selected text", systemImage: "text.cursor") { link.act(s.knowsRow ? "selection" : "pin") } }
        Button("Paste from clipboard", systemImage: "doc.on.clipboard") { link.act("clipboard") }
        if !s.focus.isEmpty, !s.isPrivate { Button("Include \(s.focus)", systemImage: "macwindow") { link.text += (link.text.isEmpty ? "" : " ") + "[App: \(s.focus)]"; pill.open() } }
        if s.knowsRow, !s.working { Divider(); Toggle("Run in the background", systemImage: "rectangle.on.rectangle", isOn: Binding(get: { s.behindNext }, set: { link.send(["do": "behindNext", "on": $0]) })) }
    }

    /// Everything used less often, one right-click away.
    @ViewBuilder private var others: some View {
        if !s.words.isEmpty, !s.veiled {
            Button("Copy reply", systemImage: "document.on.document") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s.words, forType: .string) }
            Button("Send to someone…", systemImage: "paperplane") { Chats.shared.hold(s.words, []) }
            Button("Remind me about this…", systemImage: "bell") { Remind.about(PlanAbout(title: String(s.words.replacingOccurrences(of: "\n", with: " ").prefix(120)))) }
            Toggle("Keep this open", systemImage: "pin", isOn: Binding(get: { pill.kept }, set: { pill.kept = $0 }))
            Divider()
        }
        if can("steps"), s.working { Toggle("Show steps", systemImage: "list.bullet", isOn: Binding(get: { s.showsSteps }, set: { _ in link.act("steps") })) }
        Button("New chat", systemImage: "square.and.pencil") { link.act("new"); pill.open() }.disabled(s.busy)
        if s.knowsRow {
            Button("New Flick", systemImage: "plus.circle") { link.turn(to: nil) }.disabled(s.full)
            if !s.past.isEmpty { Menu("Recent", systemImage: "clock") { ForEach(s.past) { old in Button(old.title) { link.send(["do": "review", "id": old.id]) } } }.disabled(s.underway) }
            if !can("watchFile") {} else if s.watching.isEmpty { Button("Tell me when a file changes…", systemImage: "eye") { link.act("watchFile") } }
            else { Button("Stop watching \(s.watching)", systemImage: "eye.slash") { link.act("unwatch") } }
        }
        if !s.lacks.contains("pin") { Button(s.pinned ? "Unpin selection" : "Pin selected text", systemImage: "pin") { link.act("pin") } }
        if s.queue > 0 { Button("Next draft (\(s.queue))", systemImage: "tray.and.arrow.up") { link.act("next"); pill.open() }.disabled(s.busy || !link.text.isEmpty) }
        Menu("Call options", systemImage: "phone") {
            Picker("Where you are", selection: Binding(get: { s.room }, set: { link.send(["do": "room", "text": $0]) })) { Text("Quiet room").tag("quiet"); Text("Everyday").tag("normal"); Text("Noisy").tag("noisy") }
            Toggle("Only answer to “Flick”", isOn: Binding(get: { s.onlyNamed }, set: { link.send(["do": "onlyNamed", "on": $0]) }))
            Toggle("Ignore videos on this Mac", isOn: Binding(get: { s.videoMode }, set: { link.send(["do": "videoMode", "on": $0]) }))
            Toggle("Say “unmute” to unmute", isOn: Binding(get: { s.voiceUnmute }, set: { link.send(["do": "voiceUnmute", "on": $0]) }))
        }
        Menu("Intelligence", systemImage: "brain.head.profile") {
            let still = s.busy || s.call
            Picker("Agent", selection: Binding(get: { s.claude }, set: { link.send(["do": "engine", "claude": $0]) })) { Text("Codex").tag(false); Text("Claude").tag(true) }.disabled(still || !s.attachment.isEmpty)
            if !s.models.isEmpty { Picker("Model", selection: Binding(get: { s.model }, set: { link.send(["do": "engine", "model": $0]) })) { ForEach(s.models) { Text($0.name).tag($0.id) } }.disabled(still) }
            Picker("Thinking", selection: Binding(get: { s.effort }, set: { link.send(["do": "engine", "effort": $0]) })) { ForEach(Array(["Low", "Medium", "High", "Extra high", "Max"].enumerated()), id: \.offset) { Text($1).tag($0) } }.disabled(still)
        }
        Divider()
        Button("Memory and activity…", systemImage: "bookmark") { pill.stopTyping(); link.act("library") }
        Button("Flick settings…", systemImage: "gearshape") { pill.stopTyping(); AppModel.shared.settings.show("flick") }
        Button(s.call ? "Hide · call continues" : s.working ? "Hide · task continues" : "Hide Flick", systemImage: "xmark") { pill.close() }
        Button("Quit Flick", systemImage: "power") { pill.stopTyping(); link.turnOff() }
    }
    private func choose() {
        let picker = NSOpenPanel()
        picker.prompt = "Add"
        NSApp.activate()
        picker.begin { if $0 == .OK, let file = picker.url { FlickLink.shared.send(["do": "attach", "path": file.path]); pill.open() } }
    }

    // MARK: When it isn't there

    private var closed: some View {
        HStack(spacing: 10) {
            ArrivingIcon(image: FlickLink.icon, symbol: "cursorarrow.rays", size: 26, coming: link.stage == .opening && !link.settingUp, here: link.stage == .on)
            Text(FlickLink.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).contentTransition(.opacity)
            Spacer(minLength: 10)
            switch link.stage {
            case .off: choice("Open Flick", main: true) { link.turnOn() }
            case .old where FlickLink.inside != nil: choice("Use the newer one", main: true) { link.useInside() }
            case .missing, .old: choice("Set it up", main: true) { pill.close(); AppModel.shared.settings.show("flick") }
            case .stuck: choice("Open it again", main: true) { link.restart() }
            case .refused: choice("Ask again", main: true) { link.askAgain() }
            case .opening where link.settingUp: choice("Carry on", main: true) { link.showSetup() }
            // The light round its icon says it is coming.
            case .opening, .asking, .on: EmptyView()
            }
            FlickKey("xmark", "Close") { pill.close() }
        }
        .padding(.leading, 14).padding(.trailing, 8).frame(height: row)
        .animation(Motion.page, value: link.stage)
    }
}

/// Allow, Deny, Go: text that answers a question.
private struct FlickChoice: View {
    let words: String, main: Bool
    let act: () -> Void
    @State private var over = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.flickRow) private var row
    var body: some View {
        Press(action: act) {
            Text(words).font(.system(size: 14, weight: .semibold)).lineLimit(1).fixedSize().foregroundStyle(main ? Color.white : .primary)
                .padding(.horizontal, 16).frame(minWidth: 64, minHeight: FlickKey.side(row))
                .background(main ? Color.accentColor : Color.primary.opacity(over ? 0.17 : 0.11), in: .capsule).brightness(main && over ? 0.06 : 0)
        }
        .buttonStyle(SoftPress(scale: 0.95)).opacity(enabled ? 1 : 0.4)
        .notchHover { over = $0 }.animation(Motion.hover, value: over)
    }
}
