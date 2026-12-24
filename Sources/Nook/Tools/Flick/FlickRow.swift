import AppKit
import NookCore
import SwiftUI

/// The Flicks beside the open one, and the + that adds another. Each keeps its own colour and carries on by itself.
struct FlickRow: View {
    let pill: FlickPill
    /// Where the open one is.
    let rest: CGRect
    let row: CGFloat
    let left: Bool, shown: Bool
    private var link: FlickLink { .shared }
    static let width: CGFloat = 90, gap: CGFloat = 8, plus: CGFloat = 36

    /// The pill is still on its way out, so what comes out of it waits.
    @State private var early = true

    var body: some View {
        let s = link.state, on = shown && link.stage == .on && s.knowsRow
        // Left of the camera there is only room further left.
        let one = left ? s.before + s.after : s.before, two = left ? [] : s.after
        ZStack(alignment: .topLeading) {
            if on {
                ForEach(Array(one.reversed().enumerated()), id: \.element.id) { i, f in cell(f, x: rest.minX - Self.gap - Self.width / 2 - CGFloat(i) * (Self.width + Self.gap), toward: -1) }
                ForEach(Array(two.enumerated()), id: \.element.id) { i, f in cell(f, x: rest.maxX + Self.gap + Self.width / 2 + CGFloat(i) * (Self.width + Self.gap), toward: 1) }
                if !s.full, s.several || s.underway || pill.typing || pill.near {
                    let past = CGFloat(left ? one.count : two.count) * (Self.width + Self.gap) + Self.gap + Self.plus / 2
                    AddFlick { link.turn(to: nil) }
                        .notchHover { pill.hovered($0) }
                        .position(x: left ? rest.minX - past : rest.maxX + past, y: rest.minY + row / 2)
                        .buds(left ? -1 : 1, to: CGRect(x: (left ? rest.minX - past : rest.maxX + past) - Self.plus / 2, y: rest.minY + (row - Self.plus) / 2, width: Self.plus, height: Self.plus), wait: early ? 0.24 : 0)
                }
            }
        }
        .animation(Motion.spring(0.44, bounce: 0.22), value: s.row.map(\.id))
        .animation(Motion.spring(0.44, bounce: 0.22), value: s.row.first { $0.open }?.id)
        // Not before the pill itself is there to come out of.
        .animation(Motion.spring(0.44, bounce: 0.2).delay(on && Motion.moves ? 0.24 : 0), value: on)
        .task(id: on) { if on { try? await Task.sleep(for: .seconds(0.5)) }; if !Task.isCancelled { early = !on } }
        .animation(Motion.spring(0.34, bounce: 0.24), value: pill.near)
    }

    private func cell(_ f: FlickState.One, x: CGFloat, toward: CGFloat) -> some View {
        WaitingFlick(one: f, height: row)
            .notchHover { pill.hovered($0) }
            .position(x: x, y: rest.minY + row / 2)
            .buds(toward, to: CGRect(x: x - Self.width / 2, y: rest.minY, width: Self.width, height: row), wait: early ? 0.24 : 0)
    }
}

private extension View {
    /// Out of the side of what is beside it to where it goes, and back into it. `toward`: 1 to the right, -1 to the left.
    func buds(_ toward: CGFloat, to spot: CGRect, wait: Double) -> some View {
        transition(Motion.moves ? .modifier(active: Bud(inside: true, toward: toward, spot: spot, wait: wait), identity: Bud(inside: false, toward: toward, spot: spot, wait: wait)) : .opacity)
    }
}

/// A drop on its way out of the pill. It swells from the side, a neck holds on and thins, and then it lets go.
private struct Bud: ViewModifier {
    let inside: Bool, toward: CGFloat, spot: CGRect, wait: Double
    func body(content: Content) -> some View {
        content
            .opacity(inside ? 0 : 1)
            .animation(inside ? .easeOut(duration: 0.08) : .easeOut(duration: 0.16).delay(wait + 0.18), value: inside)
            .offset(x: inside ? -toward * FlickRow.gap : 0)
            .background {
                // Solid while it moves, like the pill on its way out of the camera, and glass once it is there.
                BudShape(out: inside ? 0 : 1, toward: toward, spot: spot).fill(Color(nsColor: .windowBackgroundColor))
                    .animation(Motion.spring(0.44, bounce: 0.2).delay(inside ? 0 : wait), value: inside)
                    .opacity(inside ? 1 : 0)
                    .animation(.easeOut(duration: 0.16).delay(inside ? 0 : wait + 0.34), value: inside)
                    .allowsHitTesting(false)
            }
    }
}
nonisolated private struct BudShape: Shape {
    /// 0 inside the pill, 1 in its place.
    var out: CGFloat
    let toward: CGFloat, spot: CGRect
    var animatableData: CGFloat { get { out } set { out = newValue } }

    func path(in rect: CGRect) -> Path {
        func mix(_ a: CGFloat, _ b: CGFloat, _ k: CGFloat) -> CGFloat { a + (b - a) * k }
        // Nothing to see until it moves: the pill it comes from may not be there yet.
        guard out > 0.01 else { return Path() }
        let rect = spot, edge = toward > 0 ? rect.minX - 8 : rect.maxX + 8, side = min(rect.width, rect.height)
        let w = max(4, mix(side * 0.6, rect.width, out)), h = max(4, mix(side * 0.6, rect.height, out))
        let mid = mix(edge - toward * side * 0.4, rect.midX, out)
        let drop = CGRect(x: mid - w / 2, y: rect.midY - h / 2, width: w, height: h)
        var p = Path(roundedRect: drop, cornerRadius: min(24, min(w, h) / 2), style: .continuous)
        let hold = 1 - min(1, max(0, (out - 0.3) / 0.5))
        if hold > 0.02 {
            // Wide where it leaves the pill and where it meets the drop, thin between.
            let from = edge - toward * 6, to = toward > 0 ? drop.minX + w * 0.35 : drop.maxX - w * 0.35, middle = (from + to) / 2
            let a = rect.height * 0.36 * hold, b = h * 0.42 * hold, thin = min(a, b) * 0.45
            var neck = Path()
            neck.move(to: CGPoint(x: from, y: rect.midY - a)); neck.addQuadCurve(to: CGPoint(x: to, y: rect.midY - b), control: CGPoint(x: middle, y: rect.midY - thin))
            neck.addLine(to: CGPoint(x: to, y: rect.midY + b)); neck.addQuadCurve(to: CGPoint(x: from, y: rect.midY + a), control: CGPoint(x: middle, y: rect.midY + thin))
            neck.closeSubpath()
            p = p.union(neck)
        }
        return p
    }
}

/// One that is waiting: its mark, which opens it, and the one thing to do about it from here.
private struct WaitingFlick: View {
    let one: FlickState.One
    let height: CGFloat
    @State private var over = false
    private var link: FlickLink { .shared }

    var body: some View {
        HStack(spacing: 0) {
            Press { link.turn(to: one.id); FlickPill.shared.turned() } label: {
                FlickMark(one: one, level: 0).scaleEffect(over && Motion.moves ? 1.14 : 1).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).padding(.leading, 14).contentShape(.rect)
            }
            .buttonStyle(SoftPress(scale: 0.96)).accessibilityLabel("Open " + one.title)
            if one.call { FlickKey("phone.down.fill", "End this call", fill: FlickKey.red) { link.act("endCall", on: one) } }
            else if one.working { FlickKey("stop.fill", "Stop this Flick") { link.act("halt", on: one) } }
            else { FlickKey("xmark", "Close this Flick") { link.act("close", on: one) } }
        }
        .padding(.trailing, (height - FlickKey.side(height)) / 2).frame(width: FlickRow.width, height: height)
        .background(Color.primary.opacity(over ? 0.07 : 0))
        .nookSurface(radius: min(24, height / 2))
        .notchHover { over = $0 }.animation(Motion.spring(0.3, bounce: 0.4), value: over)
        .environment(\.flickRow, height)
        .help(one.title).privacySensitive()
    }
}

private struct AddFlick: View {
    let add: () -> Void
    @State private var over = false
    var body: some View {
        Press(action: add) {
            Image(systemName: "plus").font(.system(size: 14, weight: .semibold)).rotationEffect(.degrees(over && Motion.moves ? 90 : 0))
                .frame(width: FlickRow.plus, height: FlickRow.plus).background(Color.primary.opacity(over ? 0.1 : 0)).nookSurface(radius: FlickRow.plus / 2)
        }
        .buttonStyle(SoftPress(scale: 0.84))
        .notchHover { over = $0 }.animation(Motion.spring(0.34, bounce: 0.35), value: over)
        .help("New Flick  ⌥⌘.").accessibilityLabel("New Flick")
    }
}

extension EnvironmentValues {
    private struct FlickRowHeight: EnvironmentKey { static let defaultValue: CGFloat = 48 }
    var flickRow: CGFloat { get { self[FlickRowHeight.self] } set { self[FlickRowHeight.self] = newValue } }
}

/// Every control is the same size, lit where it can be pressed, and answers when it is.
struct FlickKey: View {
    let symbol: String, name: String
    var fill: Color?, ink: Color?, width: CGFloat?
    let act: () -> Void
    @State private var over = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.flickRow) private var row
    static let red = Color(.sRGB, red: 0.89, green: 0.13, blue: 0.19), orange = Color(.sRGB, red: 1, green: 0.64, blue: 0.15)
    static func side(_ row: CGFloat) -> CGFloat { min(32, row - 6) }

    init(_ symbol: String, _ name: String, fill: Color? = nil, ink: Color? = nil, width: CGFloat? = nil, act: @escaping () -> Void) {
        (self.symbol, self.name, self.fill, self.ink, self.width, self.act) = (symbol, name, fill, ink, width, act)
    }

    var body: some View {
        let side = Self.side(row)
        Press(action: act) {
            Glyph(symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(ink ?? (fill == nil ? .primary : .white)).frame(width: width ?? side, height: side)
                .background { Capsule().fill(fill ?? Color.primary.opacity(over && enabled ? 0.12 : 0)); if fill != nil { Capsule().fill(.white.opacity(over && enabled ? 0.1 : 0)) } }
                .contentShape(.capsule)
        }
        .buttonStyle(SoftPress(scale: 0.88)).opacity(enabled ? 1 : 0.38)
        .notchHover { over = $0 }.animation(Motion.hover, value: over)
        .help(name).accessibilityLabel(name)
    }
}

/// What a Flick is doing, in its own colour: beats while it works, bars while it listens, a sign when it is done.
struct FlickMark: View {
    let one: FlickState.One
    var level: Double
    var muted = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let tint = Self.colour(one.hue, scheme)
        Group {
            if one.working, !one.asks { FlickBeats(tint: tint) }
            else if one.call, !one.asks, one.open || !one.unread {
                HStack(spacing: 2.5) {
                    ForEach(0..<5) { i in
                        Capsule().fill(muted ? Color.secondary : tint.opacity(one.open ? 1 : 0.75))
                            .frame(width: 2.5, height: muted || !one.open ? 3 : Motion.moves ? 4 + min(1, level) * [8, 14, 18, 13, 8][i] : 12)
                    }
                }
                .animation(Motion.moves ? .linear(duration: 0.08) : nil, value: level)
            } else if !one.open, one.quiet, !one.asks { Circle().fill(tint).frame(width: 8, height: 8) }
            else { Glyph(one.sign).font(.system(size: 16, weight: .semibold)).foregroundStyle(one.asks && !one.open || one.attention && !one.asks ? Color.orange : one.stopped ? .secondary : tint) }
        }
        .frame(width: 24, height: 24).accessibilityHidden(true)
    }

    /// Flick's own five. Orange and red stay for “muted”, “needs you” and hanging up.
    static func colour(_ hue: Int, _ scheme: ColorScheme) -> Color {
        let dark: [(Double, Double, Double)] = [(0.39, 0.90, 0.84), (0.46, 0.77, 1), (0.77, 0.68, 1), (1, 0.63, 0.80), (0.86, 0.89, 0.47)]
        let light: [(Double, Double, Double)] = [(0, 0.42, 0.39), (0.03, 0.36, 0.70), (0.42, 0.28, 0.78), (0.72, 0.15, 0.43), (0.40, 0.39, 0.02)]
        let c = (scheme == .dark ? dark : light)[min(4, max(0, hue))]
        return Color(.sRGB, red: c.0, green: c.1, blue: c.2)
    }
}

/// Three soft beats. Core Animation runs them, so nothing in Nook does.
#if PORT
private struct FlickBeats: View {
    let tint: Color
    var body: some View { HStack(spacing: 2) { ForEach(0..<3) { _ in Circle().fill(tint.opacity(0.85)).frame(width: 5, height: 5) } } }
}
#else
private struct FlickBeats: NSViewRepresentable {
    let tint: Color
    final class Beats: NSView {
        private let dots = (0..<3).map { _ in CALayer() }
        var tint = NSColor.systemMint { didSet { if tint != oldValue { dots.forEach { $0.backgroundColor = tint.cgColor } } } }
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            for dot in dots { dot.cornerRadius = 2.5; dot.backgroundColor = tint.cgColor; layer?.addSublayer(dot) }
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (i, dot) in dots.enumerated() { dot.frame = CGRect(x: bounds.midX - 2.5 + CGFloat(i - 1) * 7, y: bounds.midY - 2.5, width: 5, height: 5) }
            CATransaction.commit()
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            for (i, dot) in dots.enumerated() {
                dot.removeAllAnimations()
                guard window != nil, Motion.moves else { continue }
                let fade = CAKeyframeAnimation(keyPath: "opacity"), lift = CAKeyframeAnimation(keyPath: "transform.translation.y"), group = CAAnimationGroup()
                (fade.values, lift.values) = ([0.3, 1, 0.3, 0.3], [0, 2.5, 0, 0])
                for a in [fade, lift] { a.keyTimes = [0, 0.28, 0.62, 1]; a.timingFunctions = (0..<3).map { _ in CAMediaTimingFunction(name: .easeInEaseOut) } }
                (group.animations, group.duration, group.repeatCount, group.beginTime) = ([fade, lift], 1.35, .infinity, CACurrentMediaTime() - 1.35 + Double(i) * 0.17)
                dot.add(group, forKey: "beat")
            }
        }
    }
    func makeNSView(context: Context) -> Beats { Beats() }
    func updateNSView(_ view: Beats, context: Context) { view.tint = NSColor(tint) }
}
#endif
