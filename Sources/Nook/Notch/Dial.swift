import AppKit
import NookCore
import SwiftUI

/// Where the dial is. The mark under the lens is kept apart from the exact place, which changes with every
/// touch of the trackpad: only the ruler follows that, and the number beside it moves once a mark.
@Observable
final class DialTurn {
    var position: CGFloat {
        didSet {
            let new = Self.stop(position), now = CACurrentMediaTime()
            guard new != stop else { return }
            if quick != (now - changed < 0.13) { quick.toggle() }
            changed = now
            stop = new
        }
    }
    private(set) var stop: Int
    /// Marks are going by faster than a number can roll to the next. It just changes then: easier to read,
    /// and the roll is blurred by the CPU.
    private(set) var quick = false
    @ObservationIgnored private var changed = 0.0
    private static func stop(_ p: CGFloat) -> Int { min(max(Int(p.rounded()), 0), DialScale.minutes.count - 1) }
    init() {
        let last = (UserDefaults.standard.array(forKey: Pref.timerRecent) as? [Double])?.first { $0 >= 60 } ?? 1500, i = DialScale.index(of: max(1, Int(last / 60)))
        (position, stop) = (CGFloat(i), i)
    }
}

/// A ruler of minutes under a lens. Drag or two-finger swipe it sideways and it coasts to a stop
/// with a tick you feel at each mark; pull down from it and the timer comes away in your hand.
struct TimerZone: View {
    let tool: TimerTool
    /// Always ready to set another, even with one running.
    var sets = false
    /// What Start does with the minutes, when it isn't an ordinary timer.
    var begin: ((Int) -> Void)?
    /// Told the minutes as they change.
    var length: Binding<Int>?
    @State private var dial = DialTurn()
    /// Read only when something is done with it, never while drawing.
    private var position: CGFloat { get { dial.position } nonmutating set { dial.position = newValue } }
    @State private var origin: CGFloat?
    @State private var pull: PullDragSession?
    @State private var over = false
    @State private var lastStop = -1

    private var stop: Int { dial.stop }
    private var minutes: Int { DialScale.minutes[stop] }

    /// Setting another while some are running.
    @State private var another = false
    private var shown: NookTimer? { sets || another ? nil : tool.soonest }

    var body: some View {
        let timer = shown, all = tool.going
        ZStack {
            if timer != nil, all.count > 1 { several(all).transition(.blurFade) }
            else if let timer { running(timer).transition(.blurFade) } else { setting.transition(.blurFade) }
        }
        .animation(Motion.page, value: timer?.id).animation(Motion.page, value: all.count > 1)
        .onChange(of: all.isEmpty) { if all.isEmpty { another = false } }
        .notchHover { over = $0 }
        .onChange(of: begin == nil, initial: true) { _, plain in if !plain, let length { position = CGFloat(DialScale.index(of: max(1, length.wrappedValue))) } }
        .onChange(of: minutes) { if begin != nil { length?.wrappedValue = minutes } }
        .pageKeys(sets ? "timer" : "home", move: turned, enter: entered)
    }

    /// Up is longer, down is shorter.
    private func turned(_ by: Int) {
        if let timer = shown {
            guard timer.owner == nil, !timer.repeats, by < 0 || timer.remaining(at: .now) > 60 else { return }
            tool.extend(timer.id, by: Double(-by) * 60)
        } else { settle(stop - by) }
    }

    private func entered() -> Bool {
        if let timer = shown {
            timer.state == .paused ? tool.resume(timer.id) : tool.pause(timer.id)
        } else { start() }
        return true
    }
    private func start() {
        if let begin { begin(minutes) } else { tool.add(seconds: Double(minutes) * 60) }
        another = false
    }

    private var setting: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("\(minutes)")
                    .lettered(48).monospacedDigit()
                    .contentTransition(dial.quick ? .identity : Motion.moves ? .numericText(value: Double(minutes)) : .opacity)
                    .animation(dial.quick ? nil : Motion.tick, value: minutes)
                Text("min").font(.system(size: 15, weight: .medium)).foregroundStyle(.white.opacity(0.78))
                Spacer(minLength: 4)
                if !sets, another, !tool.going.isEmpty {
                    HoodButton(title: "Back to the timers running", symbol: "xmark") { withAnimation(Motion.page) { another = false } }
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 13 }.transition(.blurFade)
                }
                Press(action: start) {
                    Image(systemName: "play.fill").font(.system(size: 15, weight: .bold)).foregroundStyle(.black)
                        .frame(width: 42, height: 42)
                        .background(.white.opacity(0.92), in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(SoftPress(scale: 0.86))
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 13 }
                .accessibilityLabel(begin == nil ? "Start \(minutes) minute timer" : "Start studying for \(minutes) minutes").help("Start  Return")
            }
            .padding(.horizontal, 4)
            Spacer(minLength: 6)
            LiveTicks(dial: dial, lit: over || origin != nil, held: origin != nil ? 1 : over ? 0.35 : 0)
                .animation(Motion.rebound, value: origin != nil)
                .animation(Motion.hover, value: over)
                .frame(height: 84)
                .contentShape(.rect)
                .gesture(drag)
                .overlay { ScrollCatcher { scrolled($0) } }
                .accessibilityElement()
                .accessibilityLabel("Timer length")
                .accessibilityValue("\(minutes) minutes")
                .accessibilityAdjustableAction { direction in settle(stop + (direction == .increment ? 1 : -1)) }
        }
    }

    private func running(_ timer: NookTimer) -> some View {
        let paused = timer.state == .paused
        return CountdownLabel(timer: timer, compact: false, preview: false) { date, label in
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 6) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(label).lettered(42).monospacedDigit()
                            .opacity(paused ? 0.55 : 1)
                            .lineLimit(1).minimumScaleFactor(0.6)
                        Text(timer.name.isEmpty ? (paused ? "Paused" : "Running") : timer.name)
                            .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.78)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    HoodButton(title: "Set another timer", symbol: "plus") { withAnimation(Motion.page) { another = true } }
                    HoodButton(title: paused ? "Resume timer" : "Pause timer", symbol: paused ? "play.fill" : "pause.fill", filled: true) {
                        paused ? tool.resume(timer.id) : tool.pause(timer.id)
                    }
                    HoodButton(title: "End timer", symbol: "stop.fill") { tool.stop(timer.id) }
                }
                .padding(.horizontal, 4)
                Spacer(minLength: 6)
                // What's left runs down the same ruler it was set on.
                let left = timer.remaining(at: date) / 60
                DialTicks(position: DialTicks.position(minutes: left), lit: !paused, countdown: true)
                    .frame(height: 84)
            }
        }
    }

    /// Everything that's running, soonest first, each with its own buttons.
    private func several(_ timers: [NookTimer]) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text("\(timers.count) timers").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.78)).contentTransition(.numericText())
                Spacer(minLength: 4)
                HoodButton(title: "New timer", symbol: "plus", label: true) { withAnimation(Motion.page) { another = true } }
            }
            .padding(.leading, 4)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(timers) { timer in
                        let paused = timer.state == .paused
                        HStack(spacing: 6) {
                            CountdownLabel(timer: timer, compact: false, preview: false) { _, label in
                                Text(label).lettered(23).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).opacity(paused ? 0.55 : 1)
                            }
                            .layoutPriority(1)
                            Text(timer.name.isEmpty ? "" : timer.name).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.78)).lineLimit(1)
                            Spacer(minLength: 0)
                            HoodButton(title: paused ? "Resume" : "Pause", symbol: paused ? "play.fill" : "pause.fill") { paused ? tool.resume(timer.id) : tool.pause(timer.id) }
                            HoodButton(title: "End timer", symbol: "xmark") { tool.stop(timer.id) }
                        }
                        .padding(.leading, 11).padding(.trailing, 5).frame(height: 38).background(.white.opacity(0.07), in: .rect(cornerRadius: 13, style: .continuous))
                        .transition(.blurFade)
                    }
                }
                .animation(Motion.layout, value: timers.map(\.id))
            }
            .scrollBounceBehavior(.basedOnSize).scrollIndicators(.never)
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { v in
                if let pull { pull.update(to: NSEvent.mouseLocation); return }
                // Mostly downward: take the timer off the dial instead of turning it.
                if origin == nil, v.translation.height > 8, v.translation.height > abs(v.translation.width) * 1.3 {
                    let p = NSEvent.mouseLocation
                    pull = AppModel.shared.notch.startTimerDrag(tool, from: NSRect(x: p.x - 1, y: p.y + v.translation.height, width: 2, height: 2))
                    return
                }
                let from = origin ?? position
                if origin == nil { origin = from }
                turn(to: DialScale.rubber(from - v.translation.width / DialTicks.pitch))
            }
            .onEnded { v in
                if let pull { pull.end(); self.pull = nil; AppModel.shared.notch.endTimerDrag(); return }
                guard origin != nil else { return }
                origin = nil
                settle(DialScale.landing(position, velocity: -v.velocity.width / DialTicks.pitch))
            }
    }

    private func scrolled(_ e: NSEvent) {
        if e.phase == .ended || e.phase == .cancelled || e.momentumPhase == .ended || !e.hasPreciseScrollingDeltas {
            if !e.hasPreciseScrollingDeltas { settle(stop - Int(e.scrollingDeltaY.rounded())) } else if e.momentumPhase == .ended || e.phase == .cancelled { settle(stop) } else { settleSoon() }
            return
        }
        let dx = abs(e.scrollingDeltaX) >= abs(e.scrollingDeltaY) ? e.scrollingDeltaX : 0
        guard dx != 0 else { return }
        coast?.cancel()
        turn(to: DialScale.rubber(position - dx / DialTicks.pitch))
    }

    @State private var coast: DispatchWorkItem?
    /// Fingers up. Momentum usually follows; without it the dial still finds a mark.
    private func settleSoon() {
        let work = DispatchWorkItem { settle(stop) }
        coast = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09, execute: work)
    }

    private func turn(to p: CGFloat) {
        position = p
        if stop != lastStop {
            // Resting on the line between two marks must not tick back and forth.
            guard lastStop < 0 || abs(p - CGFloat(lastStop)) > 0.64 else { return }
            if lastStop >= 0 { Haptic.tick(major: DialScale.labelled(DialScale.minutes[stop])) }
            lastStop = stop
        }
    }

    private func settle(_ i: Int) {
        let i = min(max(i, 0), DialScale.minutes.count - 1)
        withAnimation(Motion.spring(0.44, bounce: 0.16)) { position = CGFloat(i) }
        if i != lastStop { Haptic.tick(major: DialScale.labelled(DialScale.minutes[i])); lastStop = i }
    }
}

/// Every tap Nook gives the trackpad goes through here.
enum Haptic {
    private static var last = 0.0
    /// Follows Settings → Timer → Haptics. For things moving under your fingers only: a click already
    /// taps back on the way down and on the way up, and more on top of those feels like a rattle.
    static func tick(major: Bool) {
        switch NSApp.currentEvent?.type {
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .pressure, .keyDown, .keyUp: return
        default: break
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - last > 0.04 else { return }
        last = now
        let strength = HapticStrength.current(Pref.timerHaptics)
        guard strength != .off, major || Pref.bool(Pref.timerHapticEveryStep) else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(major || strength == .strong ? .levelChange : .alignment, performanceTime: .now)
    }
}

/// The ruler while it is being turned: the one thing that follows every move.
private struct LiveTicks: View {
    let dial: DialTurn, lit: Bool, held: CGFloat
    var body: some View { DialTicks(position: dial.position, lit: lit, held: held) }
}

/// The ruler. Marks passing under the lens are bent by it: pushed apart, taller and brighter.
struct DialTicks: View, Animatable {
    static let pitch: CGFloat = 17
    var position: CGFloat
    var lit: Bool
    var countdown = false

    /// 0 at rest, 1 in your hand: the glass swells to meet you.
    var held: CGFloat = 0

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(position, held) }
        set { (position, held) = (newValue.first, newValue.second) }
    }

    /// Minutes to a place between stops, for a countdown that isn't on one.
    static func position(minutes m: Double) -> CGFloat {
        let s = DialScale.minutes
        guard m > 1 else { return CGFloat(m) - 1 }
        guard let i = s.lastIndex(where: { Double($0) <= m }), i + 1 < s.count else { return CGFloat(s.count - 1) }
        return CGFloat(i) + CGFloat((m - Double(s[i])) / Double(s[i + 1] - s[i]))
    }

    private struct Mark { let minutes: Int, swell: CGFloat, major: Bool, edge: CGFloat; let line: DialGlass.Line }

    private func marks(_ width: CGFloat) -> [Mark] {
        let mid = width / 2, reach = Int(width / Self.pitch / 2) + 3, centre = Int(position.rounded())
        return ((centre - reach)...(centre + reach)).filter(DialScale.minutes.indices.contains).map { i in
            let m = DialScale.minutes[i], flat = (CGFloat(i) - position) * Self.pitch
            // A swell that travels with your hand: the line under it stands tallest, its
            // neighbours rise towards it and step aside.
            let swell = exp(-pow(flat / 25, 2)), d = flat + flat * swell * 0.22
            let major = DialScale.labelled(m), edge = min(1, max(0, (mid - abs(d)) / 40))
            let passed = countdown && CGFloat(i) < position + 0.02
            let warm = Float(max(passed ? 0.85 : 0, min(1, swell * 1.5)))
            let alpha = (0.32 + (major ? 0.18 : 0) + 0.68 * max(swell, passed ? 0.5 : 0)) * edge * (lit ? 1 : 0.88)
            let ink = SIMD3<Float>(1, 1, 1) * (1 - warm) + SIMD3<Float>(1, 0.645, 0.30) * warm
            return Mark(minutes: m, swell: swell, major: major, edge: edge,
                        line: .init(x: mid + d, width: 3.4 + 1.4 * swell, height: (major ? 18 : 11) * (1 - swell) + 36 * swell, colour: SIMD4(ink, Float(min(1, alpha)))))
        }
    }

    var body: some View {
        GeometryReader { g in
            let marks = marks(g.size.width)
            DialGlass(lines: marks.map(\.line), words: marks.filter(\.major).map { .init(minutes: $0.minutes, x: $0.line.x, size: 11 + $0.swell * 2, shown: min(1, 0.62 + $0.swell * 0.4) * $0.edge) },
                      base: 32, pill: CGSize(width: 80 + 8 * held, height: 46 + 4 * held))
        }
    }
}

/// A level told in the dial's own lines: full up to where it is, cresting there, low after.
struct LevelLines: View, Animatable {
    var value: CGFloat
    var count = 15
    var tall: CGFloat = 30
    var animatableData: CGFloat { get { value } set { value = newValue } }

    /// Plain shapes. A `Canvas` draws on the GPU from inside the app, which costs tens of megabytes the first time.
    var body: some View {
        let at = value * CGFloat(count) - 0.5, filling = Int((at + 0.5).rounded(.down))
        GeometryReader { g in
            ZStack {
                lines(0..<count, at, g.size).fill(.white.opacity(0.26))
                // Over the faint ones; together they come to the dial's white.
                lines(0..<max(0, min(count, filling)), at, g.size).fill(.white.opacity(0.946))
                lines(filling..<filling + 1, at, g.size).fill(.white.opacity(0.946 * min(1, max(0, 0.5 + at - CGFloat(filling)))))
            }
        }
        .frame(height: tall)
        .accessibilityHidden(true)
    }

    private func lines(_ which: Range<Int>, _ at: CGFloat, _ size: CGSize) -> Path {
        let pitch = size.width / CGFloat(count), width = pitch * 0.5
        return Path { p in
            for i in which where (0..<count).contains(i) {
                let d = CGFloat(i) - at, crest = value <= 0 ? 0 : exp(-d * d / 3.2)
                let full = min(1, max(0, 0.5 - d)), height = tall * (0.30 + 0.10 * full + 0.60 * crest)
                p.addRoundedRect(in: CGRect(x: (CGFloat(i) + 0.5) * pitch - width / 2, y: (size.height - height) / 2, width: width, height: height), cornerSize: CGSize(width: width / 2, height: width / 2))
            }
        }
    }
}

/// Takes two-finger scrolling for what it covers and lets everything else through.
struct ScrollCatcher: NSViewRepresentable {
    /// False leaves sideways swipes to the notch, which turns the page.
    var sideways = true
    let action: @MainActor (NSEvent) -> Void
    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { (view.action, view.sideways) = (action, sideways) }

    final class Catcher: NSView {
        var action: (@MainActor (NSEvent) -> Void)?
        var sideways = true
        override func hitTest(_ point: NSPoint) -> NSView? {
            NSApp.currentEvent?.type == .scrollWheel ? super.hitTest(point) : nil
        }
        override func scrollWheel(with event: NSEvent) { action?(event) }
    }
}
