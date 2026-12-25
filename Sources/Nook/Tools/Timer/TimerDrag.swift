import AppKit
import NookCore
import SwiftUI

@Observable
final class DragOverlayModel {
    var start: CGPoint = .zero
    var current: CGPoint = .zero
    var label = ""
    var cancelled = true
    var pillOnLeft = false
    var visible = false
    /// Bumped on every step change; `major` says how hard.
    var bump = 0
    var major = false
    var committed = false
    /// What it hangs from, like a drop, until you let go: the notch, or the spot it was taken off.
    var camera = CGRect.zero
    /// What that is: the camera, or the island on a screen without one.
    var mouth: Mouth?
    /// Pulled so far that it came away from the camera.
    var broken = false
    /// Off a dial or a tile it is a drop of this colour, since a black one would be lost on the notch. Nil is black, out of the camera.
    var colour: Color?
}

/// One press-and-pull from a tile (or its pinned icon) to release: Timer picks a length, Awake
/// how long to stay awake. `measure` turns the distance into a value, `label` shows it, and
/// `commit` runs on release.
///
/// The overlay window is click-through, covers only the screen you started on, and exists
/// only for the length of the drag. The pill follows the pointer 1:1 (no animation on
/// position); only the number and the per-step bump animate.
final class PullDragSession: DragHandler {
    private let measure: (_ dy: Double, _ dx: Double) -> DragValue?
    private let label: (DragValue) -> String
    private let commit: (DragValue) -> Void
    private let startPoint: NSPoint
    private let screenFrame: NSRect
    private var value: DragValue?
    private var lastStep: Int?
    private let model = DragOverlayModel()
    private let window: NSPanel
    private var keyMonitor: Any?
    private var finished = false

    /// The Timer's pull: a timer of the length you let go at.
    static func timer(_ tool: TimerTool, origin: NSRect) -> PullDragSession {
        var scale = DragScale(mode: DragScaleMode.current(Pref.timerScale),
                              pointsPerStep: Pref.double(Pref.timerSensitivity),
                              linearMax: Pref.double(Pref.timerLinearMax) * 60)
        return PullDragSession(origin: origin, measure: { scale.value(dy: $0, dx: $1) }, label: { Fmt.short($0.seconds) }) { v in
            tool.add(seconds: v.seconds)
        }
    }

    init(origin: NSRect, colour: Color = .orange, measure: @escaping (Double, Double) -> DragValue?, label: @escaping (DragValue) -> String,
         commit: @escaping (DragValue) -> Void) {
        self.measure = measure
        self.label = label
        self.commit = commit
        startPoint = NSPoint(x: origin.midX, y: origin.minY)
        let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: origin.midX, y: origin.midY)) } ?? NSScreen.main!
        screenFrame = screen.frame

        window = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.level = .popUpMenu
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.contentView = NSHostingView(rootView: DropletView(model: model))

        model.start = local(startPoint)
        model.current = model.start
        model.pillOnLeft = startPoint.x > screen.frame.midX
        if let mouth = Mouth.on(screen), abs(startPoint.y - mouth.frame.minY) < 44 || mouth.frame.insetBy(dx: -70, dy: -2).contains(startPoint) {
            model.mouth = mouth
            model.camera = CGRect(x: mouth.frame.minX - screen.frame.minX, y: screen.frame.maxY - mouth.frame.maxY, width: mouth.frame.width, height: mouth.frame.height)
        } else {
            model.mouth = Mouth(frame: .zero, kind: .capsule)
            model.camera = CGRect(x: model.start.x - 11, y: model.start.y - 11, width: 22, height: 22)
            model.colour = colour
        }
        window.orderFrontRegardless()
        withAnimation(Motion.press) { model.visible = true }

        // Esc cancels. Our panel is key during a tile drag, so a local monitor sees it.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard e.keyCode == 53 else { return e }
            MainActor.assumeIsolated { self?.cancel() }
            return nil
        }
    }

    /// Screen point → SwiftUI point in the overlay (top-left origin).
    private func local(_ p: NSPoint) -> CGPoint {
        CGPoint(x: p.x - screenFrame.minX, y: screenFrame.maxY - p.y)
    }

    /// Where it last ticked: a trembling hand on the line between two steps is not two steps.
    private var felt = CGFloat.infinity
    func update(to p: NSPoint) {
        guard !finished else { return }
        let new = measure(Double(startPoint.y - p.y), Double(p.x - startPoint.x))
        model.current = local(p) // 1:1, never animated
        let far = hypot(max(0, abs(model.current.x - model.start.x) - 40), model.current.y - model.camera.maxY)
        if model.broken ? far < Goo<Text>.joins : far > Goo<Text>.reach {
            Haptic.tick(major: true)
            withAnimation(Motion.moves ? .spring(duration: model.broken ? 0.34 : 0.5, bounce: 0) : nil) { model.broken.toggle() }
        }
        if new?.stepIndex != value?.stepIndex || (new == nil) != (value == nil) {
            if abs(p.y - felt) > 2.5 { felt = p.y; Haptic.tick(major: new?.isMajor == true) }
            if let new {
                model.major = new.isMajor
                model.bump += 1
            }
            withAnimation(Motion.tick) {
                model.label = new.map(label) ?? "Cancel"
                model.cancelled = new == nil
            }
        }
        value = new
    }

    func end() {
        guard !finished else { return }
        if let value { commit(value) }
        dismiss(committed: value != nil)
    }

    func cancel() {
        value = nil
        dismiss(committed: false)
    }

    private func dismiss(committed: Bool) {
        guard !finished else { return }
        finished = true
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        // The drop goes back up into the camera, where its timer will be.
        let home = Motion.moves
        withAnimation(home ? .spring(duration: 0.34, bounce: 0) : Motion.exit) {
            model.committed = committed
            model.visible = false
        }
        let window = window
        DispatchQueue.main.asyncAfter(deadline: .now() + (home ? 0.42 : 0.25)) { window.orderOut(nil) }
    }
}

private struct Bump: ViewModifier {
    let model: DragOverlayModel
    @Binding var scale: CGFloat
    func body(content: Content) -> some View {
        content.onChange(of: model.bump) {
            guard Motion.moves else { return }
            scale = model.major ? 1.14 : 1.05
            withAnimation(Motion.tick) { scale = 1 }
        }
    }
}

/// A drop on a neck that thins as it is pulled. Pulled too far, the neck pinches through: one end springs back into the
/// camera, the other into the drop, and a bead or two falls between them. Bring the drop back up and they join again.
private struct DropletView: View {
    let model: DragOverlayModel
    @State private var bumpScale: CGFloat = 1
    @State private var kick: CGFloat = 0

    var body: some View {
        let ink: Color = model.colour == nil ? (model.cancelled ? Color.gray : Color.orange).mix(with: .white, by: 0.35) : model.cancelled ? .white : .black
        Goo(out: model.visible ? 1 : 0, gap: model.broken ? 1 : 0, kick: kick, at: model.current, home: model.start.x, camera: model.camera, mouth: model.mouth,
            fill: model.colour.map { model.cancelled ? Color(white: 0.36) : $0 } ?? .black) {
            Text(model.label)
                .font(.system(size: 23, weight: .semibold, design: .rounded)).monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(ink)
                .fixedSize()
                .scaleEffect(bumpScale)
        }
        .modifier(Bump(model: model, scale: $bumpScale))
        .onChange(of: model.broken) {
            guard Motion.moves else { return }
            kick = model.broken ? 1 : -0.6
            withAnimation(.spring(duration: 0.5, bounce: 0.55)) { kick = 0 }
        }
    }
}

struct Goo<Words: View>: View, Animatable {
    /// 0 inside the camera, 1 in your hand.
    var out: CGFloat
    /// 0 whole, 1 with both ends gone.
    var gap: CGFloat
    /// How hard the drop is still shaking from the break.
    var kick: CGFloat
    let at: CGPoint, home: CGFloat, camera: CGRect
    var mouth: Mouth?
    var fill = Color.black
    @ViewBuilder var words: Words

    /// How far it stretches before it breaks, and how near it has to come to join again.
    nonisolated static var reach: CGFloat { 250 }
    nonisolated static var joins: CGFloat { 165 }
    nonisolated var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(out, .init(gap, kick)) }
        set { (out, gap, kick) = (newValue.first, newValue.second.first, newValue.second.second) }
    }

    var body: some View {
        let moves = Motion.moves, out = moves ? max(0, out) : 1
        // The middle of an island of its own shape; high up inside anything that hangs from the top.
        let nest = mouth?.kind == .capsule ? camera.midY : camera.maxY - 14
        let spot = CGPoint(x: home + (at.x - home) * out, y: nest + (at.y - nest) * out)
        // Small enough to disappear into the camera on its way back.
        let least = min(0.35, camera.width * 0.8 / 108), grown = min(1, least + (1 - least) * out), size = CGSize(width: (108 - 15 * kick) * grown, height: (50 + 13 * kick) * grown)
        ZStack(alignment: .topLeading) {
            if moves {
                root.fill(fill).opacity(mouth.map { $0.kind == .camera } ?? true ? 1 : Double(min(1, out * 3)))
                neck(to: spot, size).fill(fill)
                Path(roundedRect: CGRect(x: spot.x - size.width / 2, y: spot.y - size.height / 2 + 7 * kick, width: size.width, height: size.height), cornerRadius: size.height / 2, style: .circular).fill(fill)
            }
            words
                .padding(.horizontal, moves ? 0 : 16).padding(.vertical, moves ? 0 : 9)
                .background { if !moves { Capsule().fill(fill) } }
                .scaleEffect(grown).opacity(moves ? Double(out * out) : Double(self.out))
                .position(x: spot.x, y: spot.y + (moves ? 7 * kick : 0))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    /// What it hangs from, solid, so the two are one shape. The camera is black already, and an island with something written
    /// in it is left as it is.
    private var root: Path {
        guard let mouth, mouth.kind != .camera else { return Path(roundedRect: camera.insetBy(dx: 2, dy: 0), cornerRadius: 10) }
        guard !mouth.busy, camera.height > 1 else { return Path() }
        if mouth.kind == .capsule { return Path(roundedRect: camera, cornerRadius: camera.height / 2) }
        let rest = CGSize(width: camera.width, height: camera.height - mouth.sag)
        return HoodShape(hood: .at(0, rest: rest, open: rest, restSag: mouth.sag)).path(in: CGRect(x: camera.minX - 20, y: camera.minY, width: camera.width + 40, height: camera.height))
    }

    private func neck(to drop: CGPoint, _ size: CGSize) -> Path {
        // As wide as a hand's breadth where there is room, and never wider than a small dot it comes out of.
        let wide = min(max(camera.width / 2 - 8, camera.width * 0.4), 50)
        // Out of the screen's own edge where the dip is too shallow to hold it.
        let top = camera.height < 12 ? camera.minY - 1 : camera.maxY - min(6, camera.height / 2), side = min(wide + 4, camera.width / 2)
        // Where it hangs from slides along the camera after your hand, so it leans instead of kinking.
        let root = CGPoint(x: min(max(drop.x, camera.minX + side), camera.maxX - side), y: top)
        let far = hypot(drop.x - root.x, drop.y - root.y)
        guard far > (wide < 20 ? size.height * 0.5 : 4), drop.y > top else { return Path() }
        let lean = CGPoint(x: drop.x - root.x, y: drop.y - root.y - far * 0.25), long = max(1, hypot(lean.x, lean.y))
        let a = CGPoint(x: root.x, y: root.y + far * 0.42), b = CGPoint(x: drop.x - lean.x / long * far * 0.34, y: drop.y - lean.y / long * far * 0.34)
        func on(_ t: CGFloat) -> (CGPoint, CGVector) {
            let u = 1 - t
            let p = CGPoint(x: u * u * u * root.x + 3 * u * u * t * a.x + 3 * u * t * t * b.x + t * t * t * drop.x, y: u * u * u * root.y + 3 * u * u * t * a.y + 3 * u * t * t * b.y + t * t * t * drop.y)
            let d = CGVector(dx: u * u * (a.x - root.x) + 2 * u * t * (b.x - a.x) + t * t * (drop.x - b.x), dy: u * u * (a.y - root.y) + 2 * u * t * (b.y - a.y) + t * t * (drop.y - b.y))
            let l = max(0.001, hypot(d.dx, d.dy))
            return (p, CGVector(dx: -d.dy / l, dy: d.dx / l))
        }
        let upright = pow(max(0, lean.y / long), 3)
        let gap = min(1, max(0, gap)), pull = min(1, far / Self.reach), thin = 3 + 19 * pow(1 - pull, 1.6), whole = 1 - gap
        func half(_ t: CGFloat) -> CGFloat {
            let down = t * far, up = (1 - t) * far
            let mouth = (wide - thin) * pow(max(0, 1 - down / min(54, far * 0.6)), 2.4) * whole
            // It swells into the top of the drop; coming in from the side there is no room to.
            let foot = upright * (size.height * 0.46 - min(thin, size.height * 0.4)) * pow(max(0, min(1, 1 - (up - size.height * 0.42) / 34)), 2)
            return thin + mouth + foot
        }
        /// One piece of it, rounded off at the end that has come away, with the bead that surface tension draws there.
        func piece(_ from: CGFloat, _ to: CGFloat, loose: CGFloat?) -> Path {
            guard to - from > 0.004 else { return Path() }
            let steps = 44
            var left: [CGPoint] = [], right: [CGPoint] = []
            for i in 0...steps {
                // Closer together towards the end that has come away, which is the round one.
                let k = CGFloat(i) / CGFloat(steps), s = loose == nil ? k : loose == to ? 1 - (1 - k) * (1 - k) : k * k
                let t = from + (to - from) * s, (p, n) = on(t)
                var w = half(t)
                if let loose, gap > 0 {
                    let off = abs(t - loose) * far, bead = min(1, gap * 5) * (0.35 + 0.65 * whole), r = w + 3.5 * bead
                    w += 3.5 * bead * exp(-pow(max(0, off - r) / 9, 2))
                    // A half circle at the very end.
                    if off < r { w *= sqrt(max(0, 1 - pow(1 - off / r, 2))) }
                }
                left.append(CGPoint(x: p.x + n.dx * w, y: p.y + n.dy * w)); right.append(CGPoint(x: p.x - n.dx * w, y: p.y - n.dy * w))
            }
            return Path { $0.addLines(left + right.reversed()); $0.closeSubpath() }
        }
        guard gap > 0 else { return piece(0, 1, loose: nil) }
        let cut: CGFloat = 0.44, high = cut * whole, low = cut + (1 - cut) * gap
        var all = piece(0, high, loose: high)
        all.addPath(piece(low, 1, loose: low))
        if whole > 0.02 {
            for (t, r, fall) in [(cut + 0.03, 4.2, 46.0), (cut - 0.06, 2.6, 24.0)] as [(CGFloat, CGFloat, CGFloat)] {
                let (p, _) = on(t), r = r * min(1, gap * 4) * min(1, whole * 2)
                all.addEllipse(in: CGRect(x: p.x - r, y: p.y - r + fall * gap * gap, width: r * 2, height: r * 2))
            }
        }
        return all
    }
}
