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
    /// Pulled from the notch: the timer hangs from it like a drop until you let go.
    var camera: CGRect?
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

    init(origin: NSRect, measure: @escaping (Double, Double) -> DragValue?, label: @escaping (DragValue) -> String,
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
        window.contentView = NSHostingView(rootView: DragOverlayView(model: model))

        model.start = local(startPoint)
        model.current = model.start
        model.pillOnLeft = startPoint.x > screen.frame.midX
        if let seam = screen.nookConnection, abs(startPoint.y - seam.minY) < 44 || seam.insetBy(dx: -70, dy: -2).contains(startPoint) {
            model.camera = CGRect(x: seam.minX - screen.frame.minX, y: 0, width: seam.width, height: seam.height)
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
        withAnimation(Motion.exit) {
            model.committed = committed
            model.visible = false
        }
        let window = window
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { window.orderOut(nil) }
    }
}

struct DragOverlayView: View {
    let model: DragOverlayModel
    @State private var bumpScale: CGFloat = 1
    @AppStorage(Pref.accent) private var accentRaw = Accent.blue.rawValue

    var body: some View {
        let accent = (Accent(rawValue: accentRaw) ?? .blue).color
        let tint = model.cancelled ? Color.secondary : accent
        if let camera = model.camera {
            DropletView(model: model, camera: camera, bumpScale: bumpScale, tint: model.cancelled ? .gray : .orange)
                .modifier(Bump(model: model, scale: $bumpScale))
        } else { line(tint) }
    }

    private func line(_ tint: Color) -> some View {
        ZStack(alignment: .topLeading) {
            Path { p in
                p.move(to: model.start)
                p.addLine(to: model.current)
            }
            .stroke(tint.opacity(model.cancelled ? 0.5 : 0.9),
                    style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: model.cancelled ? [3, 7] : []))

            Circle()
                .fill(tint)
                .frame(width: 10, height: 10)
                .position(model.start)

            Circle()
                .fill(tint)
                .frame(width: 7, height: 7)
                .position(model.current)

            Text(model.label)
                .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                .contentTransition(.numericText())
                .foregroundStyle(model.cancelled ? .secondary : .primary)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .glassEffect(.regular, in: .capsule)
                .fixedSize()
                .scaleEffect(bumpScale)
                .position(x: model.current.x + (model.pillOnLeft ? -64 : 64), y: model.current.y)
                .opacity(model.label.isEmpty ? 0 : 1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(model.visible ? 1 : 0)
        .scaleEffect(model.visible || !Motion.moves ? 1 : (model.committed ? 0.97 : 1))
        .modifier(Bump(model: model, scale: $bumpScale))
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

/// A drop on a neck that thins as it is pulled: the camera lets go of it. Past its reach the neck breaks.
private struct DropletView: View {
    let model: DragOverlayModel
    let camera: CGRect
    let bumpScale: CGFloat
    let tint: Color

    /// The camera, the drop, and the neck between them: wide where it leaves the camera, thinning to nothing.
    private func drop(_ at: CGPoint, _ stretch: CGFloat, _ home: CGPoint) -> Path {
        let blob = CGRect(x: at.x - 54, y: at.y - 25, width: 108, height: 50), drop = Path(roundedRect: blob, cornerRadius: 25, style: .circular)
        let body = Path(roundedRect: camera.insetBy(dx: 2, dy: 0), cornerRadius: 10).union(drop)
        guard stretch < 1 else { return body }
        let top = camera.maxY - 6, foot = blob.minY + 12, hold = 1 - stretch, wide = min(camera.width / 2 - 8, 60), thin = 4 + 22 * hold * hold
        guard foot > top else { return body }
        let neck = Path { p in
            let y = top + (foot - top) * 0.5, x = (home.x + at.x) / 2
            p.move(to: CGPoint(x: home.x - wide, y: top))
            p.addCurve(to: CGPoint(x: x - thin, y: y), control1: CGPoint(x: home.x - wide * 0.45, y: top + 3), control2: CGPoint(x: x - thin, y: y - (y - top) * 0.55))
            p.addCurve(to: CGPoint(x: at.x - 34, y: foot), control1: CGPoint(x: x - thin, y: y + (foot - y) * 0.6), control2: CGPoint(x: at.x - 22, y: foot - 5))
            p.addLine(to: CGPoint(x: at.x + 34, y: foot))
            p.addCurve(to: CGPoint(x: x + thin, y: y), control1: CGPoint(x: at.x + 22, y: foot - 5), control2: CGPoint(x: x + thin, y: y + (foot - y) * 0.6))
            p.addCurve(to: CGPoint(x: home.x + wide, y: top), control1: CGPoint(x: x + thin, y: y - (y - top) * 0.55), control2: CGPoint(x: home.x + wide * 0.45, y: top + 3))
            p.closeSubpath()
        }
        return body.union(neck)
    }

    var body: some View {
        let reach: CGFloat = 210
        let depth = max(0, model.current.y - camera.maxY)
        let stretch = min(1, depth / reach)
        let home = CGPoint(x: model.start.x, y: camera.maxY - 14)
        let at = model.visible || !Motion.moves ? model.current : home
        ZStack(alignment: .topLeading) {
            if Motion.moves {
                drop(at, stretch, home).fill(.black)
                .allowsHitTesting(false)
            }
            Text(model.label)
                .font(.system(size: 23, weight: .semibold, design: .rounded)).monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(tint.mix(with: .white, by: 0.35))
                .fixedSize()
                .padding(.horizontal, Motion.moves ? 0 : 16).padding(.vertical, Motion.moves ? 0 : 9)
                .background { if !Motion.moves { Capsule().fill(.black) } }
                .scaleEffect(bumpScale)
                .position(at)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(model.visible ? 1 : 0)
    }
}
