import AppKit
import NookCore
import SwiftUI

/// Where Flick's pill comes out.
nonisolated enum FlickPlace: String, Choice {
    case below, left
    var label: String { self == .below ? "Under the camera" : "Left of the camera" }
}

/// Flick's own pill coming out of the camera: what it is doing, what it heard, its answer, and a line to
/// type on. It is only as big as what it has to say, and goes back into the camera when there is nothing more.
@Observable
final class FlickPill {
    static let shared = FlickPill()
    /// A line to type on, or what Flick is doing.
    private(set) var typing = false
    private(set) var out = false
    /// The answer stays until you close it.
    var kept = false { didSet { settle() } }
    /// Bumped to take the keyboard again.
    private(set) var focus = 0
    private(set) var place = FlickPlace.below
    /// The camera, and where it is in the pill's window.
    private(set) var camera = CGSize(width: 180, height: 32)
    /// Where Flick's own pill was let go, in the pill's window, while it moves from there into its place.
    private(set) var landing: CGRect?
    /// Coming in from Flick's own pill rather than out of the camera.
    private(set) var morphing = false
    /// Pulled down out of the notch: it fades where it is, back to Flick.
    private(set) var handedBack = false

    @ObservationIgnored private var panel: FloatingPanel?
    @ObservationIgnored private var away: DispatchWorkItem?
    @ObservationIgnored private var leaving: DispatchWorkItem?
    @ObservationIgnored private var over = false
    /// Put away by hand: it stays in the camera until there is something new.
    @ObservationIgnored private var dismissed = false
    @ObservationIgnored private var was = FlickState()
    @ObservationIgnored private var arriving: CGRect?
    private var link: FlickLink { .shared }
    static let room = CGSize(width: 560, height: 420)

    /// Whether what you press or type now is meant for Flick.
    var front: Bool { out && (over || panel?.isKeyWindow == true) }

    // MARK: What brings it out

    /// Something changed in Flick.
    func changed() {
        let s = link.state
        defer { was = s }
        guard link.stage == .on else { if !typing { hide() }; return }
        if s.access != was.access, !s.access.isEmpty { dismissed = false }
        if s.working != was.working || s.call != was.call || s.unread && !was.unread { dismissed = false }
        if s.active, !dismissed { show() }
        else if !typing, !s.active, was.active || out { settle() }
        if out { settle() }
    }

    /// Its shortcut, its place in the strip, or the dot by the camera.
    func open(toggling: Bool = false) {
        if toggling, typing, panel?.isKeyWindow == true { return close() }
        let notch = AppModel.shared.notch
        if notch.isOpen { notch.hide() }
        dismissed = false
        if link.stage == .on {
            // Flick notes which app you're in before this takes the keyboard.
            if !typing { link.act("opened") }
            link.seen()
        } else { link.find() }
        withAnimation(Motion.page) { typing = true }
        show()
        panel?.makeKeyAndOrderFront(nil)
        focus += 1
        link.front()
    }

    /// Flick's own pill was pushed into the notch (`FlickDock`): this one grows out of where it was let go.
    func arrive(from frame: CGRect) {
        arriving = frame
        open()
    }

    /// Pulled down out of the notch: Flick shows its own again.
    func handBack() {
        withAnimation(.easeOut(duration: 0.16)) { handedBack = true }
        typing = false
        if panel?.isKeyWindow == true { panel?.resignKey() }
        hide()
    }

    /// Sent, or Esc: back to what it is doing, or away.
    /// `sent`: Flick is about to start on it, so it stays out rather than going in and coming straight back.
    func stopTyping(sent: Bool = false) {
        withAnimation(Motion.page) { typing = false }
        if panel?.isKeyWindow == true { panel?.resignKey() }
        link.front()
        if !link.state.active, !sent { hide() } else { settle() }
    }
    func close() {
        dismissed = true
        link.seen()
        withAnimation(Motion.page) { typing = false }
        hide()
    }

    func hovered(_ on: Bool) {
        over = on
        link.front()
        if on { away?.cancel(); link.seen() } else { settle() }
    }

    /// Goes by itself once it has finished and you have had time to read it.
    private func settle() {
        away?.cancel()
        let s = link.state
        guard out, !typing, !over, !kept, !s.working, !s.call, !s.paused, s.access.isEmpty else { return }
        let words = s.answer.count + s.reply.count, time = s.answer.isEmpty ? 2.5 : min(25, 6 + Double(words) / 22)
        let work = DispatchWorkItem { [weak self] in self?.dismissed = true; self?.hide() }
        away = work
        DispatchQueue.main.asyncAfter(deadline: .now() + time, execute: work)
    }

    // MARK: On the screen

    /// The notch is open over it.
    func covered(_ on: Bool) {
        if on { if typing { typing = false }; retreat(forget: false) } else if link.state.active, !dismissed, link.stage == .on { show() }
    }

    private func show() {
        guard !AppModel.shared.notch.isOpen else { return }
        leaving?.cancel()
        guard !out || panel == nil else { return }
        guard let screen = NSScreen.screens.first(where: { $0.nookCutout != nil }) ?? NSScreen.main else { return }
        place = .current(Pref.flickPlace)
        let cut = screen.nookConnection, mid = cut?.midX ?? screen.frame.midX, top = cut == nil ? screen.visibleFrame.maxY : screen.frame.maxY
        camera = cut?.size ?? CGSize(width: 120, height: 2)
        let beside = place == .left && cut != nil, wide = beside ? Self.room.width + camera.width : Self.room.width
        let x = beside ? mid + camera.width / 2 - wide : mid - wide / 2
        let w = panel ?? make()
        w.setFrame(NSRect(x: x.rounded(), y: top - Self.room.height, width: wide, height: Self.room.height), display: false)
        handedBack = false
        if let from = arriving {
            arriving = nil
            // In the window's own terms, from its top left, kept inside it.
            let f = w.frame, width = min(from.width, f.width), height = min(from.height, f.height)
            landing = CGRect(x: min(max(0, from.minX - f.minX), f.width - width), y: min(max(0, f.maxY - from.maxY), f.height - height), width: width, height: height)
            morphing = true
        }
        w.orderFrontRegardless()
        // Drawn inside the camera first, then it comes out. Or, from Flick's pill: already out, where that was.
        DispatchQueue.main.async { [self] in
            guard landing != nil else { out = true; return link.front() }
            var still = Transaction(); still.disablesAnimations = true
            withTransaction(still) { out = true }
            link.front()
            DispatchQueue.main.async { [self] in
                withAnimation(Motion.moves ? Motion.spring(0.46, bounce: 0.14) : .easeOut(duration: 0.15)) { landing = nil }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in if self?.landing == nil { self?.morphing = false } }
            }
        }
    }
    private func hide() { kept = false; retreat(forget: true) }
    private func retreat(forget: Bool) {
        away?.cancel()
        guard out else { return }
        out = false
        over = false
        link.front()
        leaving?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !out else { return }
            panel?.orderOut(nil)
            panel?.contentView = nil
            panel = nil
        }
        leaving = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    private func make() -> FloatingPanel {
        let w = FloatingPanel()
        w.title = "Flick in Nook"
        w.level = .nookShelf
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        w.onEscape = { [weak self] in self?.stopTyping() }
        w.onClose = { [weak self] in self?.close() }
        let host = Host(rootView: FlickPillView(pill: self))
        host.sizingOptions = []
        w.contentView = host
        panel = w
        return w
    }
    private final class Host: NSHostingView<FlickPillView> { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }
}

// MARK: - Drawing

/// The pill on its way out of the camera. A neck holds on to the camera until it is nearly clear.
nonisolated private struct PillShape: Shape {
    /// 0 inside the camera, 1 in its place.
    var out: CGFloat, size: CGSize
    let camera: CGSize, left: Bool
    static let gap: CGFloat = 8

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(out, .init(size.width, size.height)) }
        set { (out, size) = (newValue.first, CGSize(width: newValue.second.first, height: newValue.second.second)) }
    }

    static func rest(_ size: CGSize, camera: CGSize, left: Bool, in rect: CGRect) -> CGRect {
        left ? CGRect(x: rect.maxX - camera.width - gap - size.width, y: 2, width: size.width, height: size.height)
            : CGRect(x: rect.midX - size.width / 2, y: camera.height + gap, width: size.width, height: size.height)
    }

    func path(in rect: CGRect) -> Path {
        let end = Self.rest(size, camera: camera, left: left, in: rect)
        // From the camera's own shape: it stretches out of it rather than growing from nothing.
        let home = left ? CGRect(x: rect.maxX - camera.width, y: 0, width: camera.width - 6, height: camera.height - 2)
            : CGRect(x: rect.midX - camera.width / 2 + 4, y: 0, width: camera.width - 8, height: camera.height - 2)
        let t = out, move = min(1, max(0, t)), wide = move * move * (3 - 2 * move) + (t - move)
        func mix(_ a: CGFloat, _ b: CGFloat, _ k: CGFloat) -> CGFloat { a + (b - a) * k }
        let box = left
            ? CGRect(x: mix(home.maxX, end.maxX, t) - max(20, mix(home.width, end.width, wide)), y: mix(home.minY, end.minY, t), width: max(20, mix(home.width, end.width, wide)), height: max(8, mix(home.height, end.height, t)))
            : CGRect(x: rect.midX - max(20, mix(home.width, end.width, wide)) / 2, y: mix(home.minY, end.minY, t), width: max(20, mix(home.width, end.width, wide)), height: max(8, mix(home.height, end.height, t)))
        var p = Path(roundedRect: box, cornerRadius: min(22, box.height / 2), style: .continuous)
        let hold = 1 - min(1, max(0, (t - 0.35) / 0.5))
        if hold > 0.01, t > 0.02 {
            var q = Path()
            if left {
                let x0 = rect.maxX - camera.width + 4, x1 = box.maxX - 12, y = camera.height / 2, a = (camera.height / 2 - 3), b = min(a, box.height / 2 - 4) * hold
                q.move(to: CGPoint(x: x0, y: y - a)); q.addQuadCurve(to: CGPoint(x: x1, y: y - b), control: CGPoint(x: (x0 + x1) / 2, y: y - b * 0.7))
                q.addLine(to: CGPoint(x: x1, y: y + b)); q.addQuadCurve(to: CGPoint(x: x0, y: y + a), control: CGPoint(x: (x0 + x1) / 2, y: y + b * 0.7))
            } else {
                let y0 = camera.height - 4, y1 = box.minY + 12, x = rect.midX, a = camera.width / 2 - 8, b = min(a, box.width / 2 - 14) * (0.35 + 0.65 * hold) * hold
                q.move(to: CGPoint(x: x - a, y: y0)); q.addQuadCurve(to: CGPoint(x: x - b, y: y1), control: CGPoint(x: x - b, y: y0 + 3))
                q.addLine(to: CGPoint(x: x + b, y: y1)); q.addQuadCurve(to: CGPoint(x: x + a, y: y0), control: CGPoint(x: x + b, y: y0 + 3))
            }
            q.closeSubpath()
            p = p.union(q)
        }
        return p
    }
}

struct FlickPillView: View {
    let pill: FlickPill
    @State private var size = CGSize(width: 240, height: 43)
    /// How far it has been pulled down, on its way back to Flick.
    @State private var pull: CGFloat = 0

    var body: some View {
        let left = pill.place == .left, shape = PillShape(out: pill.out ? 1 : 0, size: size, camera: pill.camera, left: left)
        // In its place: out of the camera, or arrived from where Flick's own pill was.
        let settled = pill.out && pill.landing == nil
        GeometryReader { g in
            let rest = PillShape.rest(size, camera: pill.camera, left: left, in: CGRect(origin: .zero, size: g.size))
            ZStack(alignment: .topLeading) {
                // Glass once it is in place; it can't follow a shape that is still moving.
                Color.clear.frame(width: rest.width, height: rest.height).nookSurface(radius: 22)
                    .position(x: rest.midX, y: rest.midY).opacity(settled ? 1 : 0)
                    .animation(settled ? .easeOut(duration: 0.2).delay(Motion.moves ? 0.3 : 0) : .easeOut(duration: 0.06), value: settled)
                shape.fill(Color(nsColor: .windowBackgroundColor))
                    .opacity(pill.out || pill.morphing ? 0 : 1)
                    .animation(pill.out ? .easeOut(duration: 0.2).delay(Motion.moves ? 0.3 : 0) : .easeOut(duration: 0.06), value: pill.out)
                    .allowsHitTesting(false)
                if pill.morphing {
                    // Flick's own pill, moving from where it was let go into its place under the camera.
                    let f = pill.landing ?? rest
                    RoundedRectangle(cornerRadius: min(22, f.height / 2), style: .continuous).fill(Color(nsColor: .windowBackgroundColor))
                        .frame(width: f.width, height: f.height).position(x: f.midX, y: f.midY)
                        .opacity(settled ? 0 : 1)
                        .animation(settled ? .easeOut(duration: 0.2).delay(Motion.moves ? 0.34 : 0) : nil, value: settled)
                        .allowsHitTesting(false)
                }
                FlickPillContent(pill: pill, row: left ? max(30, pill.camera.height - 4) : 43)
                    .fixedSize()
                    .onGeometryChange(for: CGSize.self, of: \.size) { new in withAnimation(Motion.spring(0.34, bounce: 0.1)) { size = new } }
                    .frame(width: rest.width, height: rest.height, alignment: .top).clipShape(.rect(cornerRadius: 22, style: .continuous))
                    .position(x: rest.midX, y: rest.midY)
                    .opacity(settled ? 1 : 0).offset(y: settled || !Motion.moves ? 0 : -14)
                    .animation(settled ? Motion.spring(0.36, bounce: 0.1).delay(Motion.moves ? (pill.morphing ? 0.26 : 0.13) : 0) : .easeOut(duration: 0.1), value: settled)
                    // Never past the edge of the pill while it is still growing.
                    .clipShape(shape)
            }
            .offset(y: pull)
            .opacity(pill.handedBack ? 0 : 1)
            // Pulled down out of the notch, it goes back to being Flick's own. Up, it only gives a little.
            .gesture(DragGesture(minimumDistance: 8)
                .onChanged { v in
                    let y = v.translation.height, next = y > 0 ? y : -12 * tanh(-y / 60)
                    if FlickDocking.pulledOut(next) != FlickDocking.pulledOut(pull) { Haptic.tick(major: true) }
                    pull = next
                }
                .onEnded { v in
                    if FlickDocking.pulledOut(max(v.translation.height, v.predictedEndTranslation.height / 2)) { FlickDock.shared.giveBack() }
                    else { withAnimation(Motion.moves ? Motion.spring(0.4, bounce: 0.2) : nil) { pull = 0 } }
                })
        }
        .animation(pill.out ? Motion.spring(0.5, bounce: 0.2) : Motion.spring(0.34, bounce: 0), value: pill.out)
        .onChange(of: pill.out) { _, out in if out { pull = 0 } }
        .foregroundStyle(.primary)
    }
}

/// Flick's row, with the same signs and colours it uses in its own window, and the answer under it.
private struct FlickPillContent: View {
    let pill: FlickPill
    let row: CGFloat
    @Bindable private var link = FlickLink.shared
    @FocusState private var writing: Bool
    @State private var more = false
    private static let blue = Color(red: 0.2, green: 0.55, blue: 1)

    private var answer: String {
        let s = link.state
        guard !s.working, s.access.isEmpty else { return "" }
        return s.call ? s.reply : s.answer
    }

    var body: some View {
        let s = link.state, on = link.stage == .on
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if !on { closed }
                else if !s.access.isEmpty { asking }
                else if pill.typing { line }
                else { doing }
            }
            .padding(.leading, 13).padding(.trailing, 7).frame(minWidth: 210, alignment: .leading).frame(height: row)
            if on, pill.typing, !s.attachment.isEmpty || s.pinned || !s.hint.isEmpty { extras.transition(.blurFade) }
            if on, !answer.isEmpty { said.transition(.blurFade) }
        }
        .font(.system(size: 13, weight: .medium))
        .notchHover { pill.hovered($0) }
        .animation(Motion.page, value: s.working).animation(Motion.page, value: s.call).animation(Motion.page, value: s.access).animation(Motion.page, value: pill.typing)
        .privacySensitive(on)
    }

    // MARK: What it's doing

    /// Its sign: your voice while it listens, otherwise what it is at.
    @ViewBuilder private var mark: some View {
        let s = link.state, going = s.working || s.call
        if s.call, s.listening, !s.muted, !s.working {
            HStack(spacing: 2) { ForEach(0..<5) { i in Capsule().fill(.mint).frame(width: 2.5, height: 4 + min(1, link.level) * [8, 15, 20, 13, 8][i]) } }
                .frame(width: 22, height: 24).animation(Motion.moves ? .linear(duration: 0.08) : nil, value: link.level).accessibilityHidden(true)
                .onAppear { link.send(["do": "watch", "on": true]) }.onDisappear { link.send(["do": "watch", "on": false]) }
        } else {
            Glyph(s.mark).font(.system(size: 15, weight: .medium)).frame(width: 22)
                .foregroundStyle(s.failed || s.phase == "Blocked" ? .orange : going ? .cyan : .mint)
        }
    }

    private var doing: some View {
        let s = link.state, going = s.working || s.call
        return Group {
            Press { pill.open() } label: {
                HStack(spacing: 9) {
                    mark
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.phase.isEmpty ? "Ready" : s.phase).font(.system(size: 13, weight: .semibold)).lineLimit(1).contentTransition(.opacity)
                        // The words as it hears them, or the step it is on. The newest end stays in view.
                        let words = !s.caption.isEmpty ? s.caption : s.working ? s.question : ""
                        if !words.isEmpty, row > 36 {
                            Text(words.replacingOccurrences(of: "\n", with: " ")).font(.system(size: 11.5, weight: .medium)).italic(s.hearing || s.call && !s.working).foregroundStyle(Color.primary.opacity(0.8))
                                .lineLimit(1).truncationMode(s.working ? .tail : .head).contentTransition(.opacity)
                        }
                    }
                    .frame(maxWidth: 236, alignment: .leading)
                    if going, let since = s.call && !s.working ? s.callStarted : s.started {
                        Text(since, style: .timer).monospacedDigit().font(.system(size: 11.5)).foregroundStyle(Color.primary.opacity(0.7)).fixedSize()
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(SoftPress(scale: 0.98)).help("Type to Flick")
            Spacer(minLength: 2)
            icon("keyboard", "Type to Flick") { pill.open() }
            if !s.call { icon("mic.fill", "Talk to Flick") { link.act("talk") }.disabled(!s.ready) }
            if s.paused { icon("play.fill", "Carry on") { link.act("resume") }.disabled(!s.ready) }
            if s.busy { icon("pause.fill", "Pause") { link.act("pause") } }
            if s.working { icon("stop.fill", "Stop", filled: true) { link.act("stop") } }
            if s.call { call }
            else if !s.working {
                if !answer.isEmpty { icon(pill.kept ? "pin.fill" : "pin", pill.kept ? "Let it close by itself" : "Keep this in view") { pill.kept.toggle() } }
                icon("xmark", s.paused ? "Forget it" : "Close") { if s.paused { link.act("discard") }; pill.close() }
            }
        }
    }

    private var call: some View {
        let s = link.state
        return HStack(spacing: 5) {
            Button { link.act("mute") } label: {
                Glyph(s.muted ? "mic.slash.fill" : "mic.fill").font(.system(size: 12, weight: .medium)).foregroundStyle(s.muted ? Color.black : Color.primary)
                    .frame(width: 29, height: 29).background(s.muted ? .orange : Color.primary.opacity(0.13), in: .circle)
            }
            .help(s.muted ? "Unmute" : "Mute").accessibilityLabel(s.muted ? "Unmute" : "Mute")
            menu("slider.horizontal.3", "Listening options") {
                Picker("Where you are", selection: Binding(get: { s.room }, set: { link.send(["do": "room", "text": $0]) })) { Text("Quiet room").tag("quiet"); Text("Everyday").tag("normal"); Text("Noisy").tag("noisy") }
                Toggle("Only when I say “Flick”", isOn: Binding(get: { s.onlyNamed }, set: { link.send(["do": "onlyNamed", "on": $0]) }))
                Toggle("Unmute when I speak", isOn: Binding(get: { s.voiceUnmute }, set: { link.send(["do": "voiceUnmute", "on": $0]) }))
                Toggle("Ignore the sound of videos", isOn: Binding(get: { s.videoMode }, set: { link.send(["do": "videoMode", "on": $0]) }))
            }
            Button { link.act("hangup") } label: { Image(systemName: "phone.down.fill").font(.system(size: 12, weight: .medium)).frame(width: 36, height: 29).foregroundStyle(.white).background(.red, in: .capsule) }
                .help("End the conversation").accessibilityLabel("End the conversation")
        }
        .buttonStyle(SoftPress(scale: 0.88))
    }

    // MARK: Asking, and being asked

    private var line: some View {
        let s = link.state
        return Group {
            Image(systemName: "cursorarrow.rays").font(.system(size: 15, weight: .medium)).foregroundStyle(Color.accentColor).frame(width: 22).accessibilityHidden(true)
            TextField(s.busy ? "Add to it, or change it" : s.focus.isEmpty || s.isPrivate ? "Ask Flick…" : "Ask Flick about \(s.focus)…", text: Binding(get: { link.text }, set: { if pill.typing { link.text = $0 } }), axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 15)).lineLimit(1...4).frame(width: 268).focused($writing).disabled(s.pending)
                .onKeyPress(keys: [.return], phases: .down) { press in
                    if press.modifiers.contains(.shift) || press.modifiers.contains(.option) { return .ignored }
                    send()
                    return .handled
                }
                .task(id: pill.focus) { for _ in 0..<4 { writing = true; try? await Task.sleep(for: .milliseconds(20)); NotchController.caretToEnd(of: link.text) } }
            menu("plus", "Add something") {
                Button("Choose a file…", systemImage: "doc", action: choose)
                Button("What I last copied", systemImage: "doc.on.clipboard") { link.act("clipboard") }
                Button(s.pinned ? "Let go of the selected text" : "The text I have selected", systemImage: "selection.pin.in.out") { link.act("pin") }
                Divider()
                options
            }
            if link.text.isEmpty, !s.call { icon("mic.fill", "Talk to Flick") { link.act("talk"); pill.stopTyping() }.disabled(!s.ready) }
            Press(action: send) { Image(systemName: "arrow.up.circle.fill").font(.system(size: 25)).foregroundStyle(Color.accentColor) }
                .buttonStyle(SoftPress(scale: 0.86)).disabled(!link.canSend).opacity(link.canSend ? 1 : 0.4).help("Send  Return").accessibilityLabel("Send")
        }
    }
    private func send() {
        guard link.canSend else { return }
        link.submit()
        pill.stopTyping(sent: true)
    }

    private var extras: some View {
        let s = link.state
        return HStack(spacing: 6) {
            if !s.attachment.isEmpty { chip(s.attachment, "paperclip") { link.act("detach") } }
            if s.pinned { chip("Selected text", "pin.fill") { link.act("pin") } }
            if !s.hint.isEmpty { Text(s.hint).font(.system(size: 11.5)).foregroundStyle(Color.primary.opacity(0.75)).lineLimit(1).frame(maxWidth: 300, alignment: .leading) }
        }
        .padding(.horizontal, 13).padding(.bottom, 10)
    }
    private func chip(_ words: String, _ symbol: String, _ remove: @escaping () -> Void) -> some View {
        HStack(spacing: 5) {
            Glyph(symbol).font(.system(size: 10, weight: .bold))
            Text(words).font(.system(size: 11.5, weight: .semibold)).lineLimit(1).truncationMode(.middle).frame(maxWidth: 180)
            Press(action: remove) { Image(systemName: "xmark").font(.system(size: 8.5, weight: .heavy)).frame(width: 16, height: 16).contentShape(.circle) }.buttonStyle(SoftPress(scale: 0.8)).accessibilityLabel("Remove \(words)")
        }
        .padding(.leading, 9).padding(.trailing, 4).frame(height: 24).background(Color.primary.opacity(0.13), in: .capsule).fixedSize()
    }

    /// Return doesn't answer it: it may have been meant for something else.
    private var asking: some View {
        let key = link.state.accessKey
        return Group {
            Image(systemName: "hand.raised").font(.system(size: 15, weight: .medium)).foregroundStyle(Color.accentColor).frame(width: 22)
            Text(link.state.access).lineLimit(2).frame(maxWidth: 260, alignment: .leading).fixedSize(horizontal: false, vertical: true).help(link.state.access)
            Spacer(minLength: 4)
            action("Don’t allow", plain: true) { link.answer(false, key: key) }
            action("Allow") { link.answer(true, key: key) }
        }
        .id(key)
    }

    // MARK: What it said

    private var said: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Color.primary.opacity(0.14)).frame(height: 1).padding(.horizontal, 14)
            ScrollView {
                Text(Self.styled(answer)).font(.system(size: 15, weight: .medium)).lineSpacing(3).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 11)
            }
            .scrollBounceBehavior(.basedOnSize).scrollIndicators(.never)
            .onScrollGeometryChange(for: Bool.self) { $0.contentSize.height - $0.visibleRect.maxY > 6 } action: { _, new in withAnimation(Motion.hover) { more = new } }
            // There is more below, so the last line fades instead of being cut.
            .mask { VStack(spacing: 0) { Rectangle(); LinearGradient(colors: [.black, .black.opacity(more ? 0 : 1)], startPoint: .top, endPoint: .bottom).frame(height: 34) } }
            .frame(maxHeight: 230).fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: Self.width(answer))
        .contextMenu {
            Button("Copy", systemImage: "document.on.document") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(answer, forType: .string) }
            Button("New chat", systemImage: "square.and.pencil") { link.act("new"); pill.open() }
            Button("Send to someone…", systemImage: "paperplane") { Chats.shared.hold(answer, []) }
            Button("Remind me about this…", systemImage: "bell") { Remind.about(PlanAbout(title: String(answer.replacingOccurrences(of: "\n", with: " ").prefix(120)))) }
        }
    }
    /// No wider than a short answer needs.
    private static func width(_ words: String) -> CGFloat { min(440, max(340, ceil((words as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 15, weight: .medium)]).width) + 36)) }
    private static func styled(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    // MARK: When it isn't there

    private var closed: some View {
        Group {
            if let icon = FlickLink.icon { ArtIcon(image: icon, size: 24) } else { Image(systemName: "cursorarrow.rays").font(.system(size: 15, weight: .medium)).frame(width: 22) }
            Text(FlickLink.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).fixedSize().contentTransition(.opacity)
            Spacer(minLength: 10)
            switch link.stage {
            case .off: action("Open Flick") { link.turnOn() }
            case .missing, .old: action("Set it up") { pill.close(); AppModel.shared.settings.show("flick") }
            case .refused: action("Ask again") { link.askAgain() }
            case .opening, .asking, .on: ProgressView().controlSize(.small).padding(.trailing, 4)
            }
            icon("xmark", "Close") { pill.close() }
        }
        .animation(Motion.page, value: link.stage)
    }
    private func action(_ words: String, plain: Bool = false, _ act: @escaping () -> Void) -> some View {
        Press(action: act) { Text(words).fontWeight(.semibold).lineLimit(1).fixedSize().padding(.horizontal, plain ? 8 : 12).frame(height: 28).foregroundStyle(plain ? Color.primary : Color.white).background(plain ? Color.primary.opacity(0.13) : Self.blue, in: .capsule) }.buttonStyle(SoftPress(scale: 0.92))
    }

    // MARK: Parts

    private func icon(_ symbol: String, _ name: String, filled: Bool = false, _ act: @escaping () -> Void) -> some View {
        Press(action: act) {
            Glyph(symbol).font(.system(size: 12, weight: .medium)).frame(width: 26, height: 28)
                .background { if filled { Circle().fill(Color.primary.opacity(0.14)) } }.contentShape(.rect)
        }
        .buttonStyle(SoftPress(scale: 0.84)).foregroundStyle(Color.primary.opacity(0.92)).help(name).accessibilityLabel(name)
    }
    private func menu<C: View>(_ symbol: String, _ name: String, @ViewBuilder _ content: () -> C) -> some View {
        Menu(content: content) { Glyph(symbol).font(.system(size: 12, weight: .medium)).frame(width: 26, height: 28).contentShape(.rect) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help(name).accessibilityLabel(name)
    }
    @ViewBuilder private var options: some View {
        let s = link.state, still = s.busy || s.call
        Picker("Agent", selection: Binding(get: { s.claude }, set: { link.send(["do": "engine", "claude": $0]) })) { Text("Codex").tag(false); Text("Claude").tag(true) }.disabled(still || !s.attachment.isEmpty)
        if !s.models.isEmpty { Picker("Model", selection: Binding(get: { s.model }, set: { link.send(["do": "engine", "model": $0]) })) { ForEach(s.models) { Text($0.name).tag($0.id) } }.disabled(still) }
        Picker("Thinking", selection: Binding(get: { s.effort }, set: { link.send(["do": "engine", "effort": $0]) })) { ForEach(Array(["Low", "Medium", "High", "Extra high", "Max"].enumerated()), id: \.offset) { Text($1).tag($0) } }.disabled(still)
        Divider()
        if !s.answer.isEmpty { Button("New chat", systemImage: "square.and.pencil") { link.act("new") }.disabled(s.busy) }
        Button("Memory and activity…", systemImage: "brain") { pill.stopTyping(); link.act("library") }
        Button("Flick settings…", systemImage: "gearshape") { pill.stopTyping(); AppModel.shared.settings.show("flick") }
        Button("Quit Flick", systemImage: "power") { pill.stopTyping(); link.turnOff() }
    }
    private func choose() {
        let picker = NSOpenPanel()
        picker.prompt = "Add"
        NSApp.activate()
        picker.begin { if $0 == .OK, let file = picker.url { FlickLink.shared.send(["do": "attach", "path": file.path]); pill.open() } }
    }
}
