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
    /// An island of its own shape doesn't reach the top of the screen: how far down it starts.
    private(set) var roof: CGFloat = 0
    /// As far down as the menu bar goes, which it settles under.
    private(set) var bar: CGFloat = 0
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
    /// Room for five in a row and the longest answer. Only what is drawn in it takes clicks.
    static let room = CGSize(width: 408 + 2 * (4 * (90 + 8) + 36 + 24), height: 600)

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
        // Another in the row needs you.
        if s.row.contains(where: { one in one.asks && was.row.first { $0.id == one.id }?.asks != true }) { dismissed = false }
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
        } else if link.settingUp { link.showSetup() }
        // You asked for Flick, so it opens. Pressing twice for it would be once too many.
        else if link.stage == .off, FlickLink.url != nil { link.turnOn() }
        else if link.stage != .opening { link.find() }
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

    /// Someone is pointing at it, or was a moment ago: long enough to cross the gap to the +.
    private(set) var near = false
    @ObservationIgnored private var far: DispatchWorkItem?
    /// Another Flick came to the front. If you were typing, you still are.
    func turned() { if typing { focus += 1 } else { link.seen() } }

    func hovered(_ on: Bool) {
        over = on
        far?.cancel()
        if on { near = true } else {
            let work = DispatchWorkItem { [weak self] in self?.near = false }
            far = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
        }
        link.front()
        if on { away?.cancel(); link.seen() } else { settle() }
    }

    /// Goes by itself once it has finished and you have had time to read it.
    private func settle() {
        away?.cancel()
        let s = link.state
        guard out, !typing, !over, !kept, !link.busy, !s.underway else { return }
        let words = s.words.count, time = s.words.isEmpty ? 2.5 : min(25, 6 + Double(words) / 22)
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
        let cut = screen.nookConnection, mouth = Mouth.on(screen), top = mouth == nil ? screen.visibleFrame.maxY : screen.frame.maxY
        // Under an island that was moved along, but never off the side of the screen.
        let mid = cut?.midX ?? mouth.map { min(screen.frame.maxX - 230, max(screen.frame.minX + 230, $0.frame.midX)) } ?? screen.frame.midX
        camera = mouth.map { CGSize(width: $0.frame.width, height: top - $0.frame.minY) } ?? CGSize(width: 120, height: 2)
        // Out from under the words in an island that has some, never over them.
        roof = mouth.map { $0.kind == .camera ? 0 : $0.busy ? max(0, camera.height - 10) : top - $0.frame.maxY } ?? 0
        bar = cut == nil ? top - screen.visibleFrame.maxY : 0
        let beside = place == .left && cut != nil
        let wide = beside ? min(Self.room.width, mid - camera.width / 2 - screen.frame.minX) + camera.width : min(Self.room.width, screen.frame.width)
        let x = beside ? mid + camera.width / 2 - wide : mid - wide / 2
        let w = panel ?? make()
        w.setFrame(NSRect(x: x.rounded(), y: top - Self.room.height, width: wide.rounded(), height: Self.room.height), display: false)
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
    var roof: CGFloat = 0, bar: CGFloat = 0
    static let gap: CGFloat = 8

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(out, .init(size.width, size.height)) }
        set { (out, size) = (newValue.first, CGSize(width: newValue.second.first, height: newValue.second.second)) }
    }

    static func rest(_ size: CGSize, camera: CGSize, bar: CGFloat = 0, left: Bool, in rect: CGRect) -> CGRect {
        left ? CGRect(x: rect.maxX - camera.width - gap - size.width, y: 2, width: size.width, height: size.height)
            : CGRect(x: rect.midX - size.width / 2, y: max(camera.height, bar) + gap, width: size.width, height: size.height)
    }

    func path(in rect: CGRect) -> Path {
        let end = Self.rest(size, camera: camera, bar: bar, left: left, in: rect)
        // From the camera's own shape: it stretches out of it rather than growing from nothing.
        let home = left ? CGRect(x: rect.maxX - camera.width, y: 0, width: camera.width - 6, height: camera.height - 2)
            : CGRect(x: rect.midX - camera.width / 2 + 4, y: roof, width: camera.width - 8, height: camera.height - roof - 2)
        let t = out, move = min(1, max(0, t)), wide = move * move * (3 - 2 * move) + (t - move)
        func mix(_ a: CGFloat, _ b: CGFloat, _ k: CGFloat) -> CGFloat { a + (b - a) * k }
        let box = left
            ? CGRect(x: mix(home.maxX, end.maxX, t) - max(20, mix(home.width, end.width, wide)), y: mix(home.minY, end.minY, t), width: max(20, mix(home.width, end.width, wide)), height: max(8, mix(home.height, end.height, t)))
            : CGRect(x: rect.midX - max(20, mix(home.width, end.width, wide)) / 2, y: mix(home.minY, end.minY, t), width: max(20, mix(home.width, end.width, wide)), height: max(8, mix(home.height, end.height, t)))
        var p = Path(roundedRect: box, cornerRadius: min(24, box.height / 2), style: .continuous)
        let hold = 1 - min(1, max(0, (t - 0.35) / 0.5))
        if hold > 0.01, t > 0.02 {
            var q = Path()
            if left {
                let x0 = rect.maxX - camera.width + 4, x1 = box.maxX - 12, y = camera.height / 2, a = (camera.height / 2 - 3), b = min(a, box.height / 2 - 4) * hold
                q.move(to: CGPoint(x: x0, y: y - a)); q.addQuadCurve(to: CGPoint(x: x1, y: y - b), control: CGPoint(x: (x0 + x1) / 2, y: y - b * 0.7))
                q.addLine(to: CGPoint(x: x1, y: y + b)); q.addQuadCurve(to: CGPoint(x: x0, y: y + a), control: CGPoint(x: (x0 + x1) / 2, y: y + b * 0.7))
            } else {
                let y0 = camera.height - 4, y1 = box.minY + 12, x = rect.midX, a = max(camera.width / 2 - 8, camera.width * 0.35), b = min(a, box.width / 2 - 14) * (0.35 + 0.65 * hold) * hold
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
    @State private var size = CGSize(width: FlickPillContent.width, height: 48)
    /// How far it has been pulled down, on its way back to Flick.
    @State private var pull: CGFloat = 0
    /// How long until it is where it is going, to the eye.
    static let arrived = 0.4

    var body: some View {
        let left = pill.place == .left, shape = PillShape(out: pill.out ? 1 : 0, size: size, camera: pill.camera, left: left, roof: pill.roof, bar: pill.bar)
        // In its place: out of the camera, or arrived from where Flick's own pill was.
        let settled = pill.out && pill.landing == nil
        let coming = pill.out ? Motion.spring(0.5, bounce: 0.2) : Motion.spring(0.34, bounce: 0)
        // Left of the camera it keeps to the menu bar's height.
        let row = left ? max(30, pill.camera.height - 4) : 48
        GeometryReader { g in
            let rest = PillShape.rest(size, camera: pill.camera, bar: pill.bar, left: left, in: CGRect(origin: .zero, size: g.size))
            ZStack(alignment: .topLeading) {
                // Behind the pill, so the + and the others come out of its side.
                FlickRow(pill: pill, rest: rest, row: row, left: left, shown: settled)
                // Glass once it is in place; it can't follow a shape that is still moving. It is put under the solid one just
                // before that fades, when both are the same size, so there is never more than one pill to be seen.
                Color.clear.frame(width: rest.width, height: rest.height).nookSurface(radius: 24)
                    .position(x: rest.midX, y: rest.midY).opacity(settled ? 1 : 0)
                    .animation(settled ? .linear(duration: 0.02).delay(Motion.moves ? Self.arrived : 0) : .easeOut(duration: 0.06), value: settled)
                // The shape has its own spring. Left to the fade's timing, it would wait inside the camera and then jump.
                shape.fill(Color(nsColor: .windowBackgroundColor))
                    .animation(coming, value: pill.out)
                    .opacity(pill.out || pill.morphing ? 0 : 1)
                    .animation(pill.out ? .easeOut(duration: 0.2).delay(Motion.moves ? Self.arrived + 0.03 : 0) : .easeOut(duration: 0.06), value: pill.out)
                    .allowsHitTesting(false)
                if pill.morphing {
                    // Flick's own pill, moving from where it was let go into its place under the camera.
                    let f = pill.landing ?? rest
                    RoundedRectangle(cornerRadius: min(24, f.height / 2), style: .continuous).fill(Color(nsColor: .windowBackgroundColor))
                        .frame(width: f.width, height: f.height).position(x: f.midX, y: f.midY)
                        .animation(Motion.moves ? Motion.spring(0.46, bounce: 0.14) : .easeOut(duration: 0.15), value: settled)
                        .opacity(settled ? 0 : 1)
                        .animation(settled ? .easeOut(duration: 0.2).delay(Motion.moves ? Self.arrived + 0.03 : 0) : nil, value: settled)
                        .allowsHitTesting(false)
                }
                FlickPillContent(pill: pill, row: row)
                    .fixedSize()
                    .onGeometryChange(for: CGSize.self, of: \.size) { new in withAnimation(Motion.spring(0.34, bounce: 0.1)) { size = new } }
                    .frame(width: rest.width, height: rest.height, alignment: .top).clipShape(.rect(cornerRadius: 24, style: .continuous))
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
        .animation(coming, value: pill.out)
        .onChange(of: pill.out) { _, out in if out { pull = 0 } }
        .foregroundStyle(.primary)
    }
}
