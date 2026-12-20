import NookCore
import SwiftUI

/// A small live sky. Its clouds drift for a few seconds after it appears and rain falls, then it rests.
/// The pictures come from `SkyPaint`; moving them is left to Core Animation, so nothing in Nook runs for it.
struct SkyView: NSViewRepresentable {
    let scene: SkyScene
    var moves = true

    func makeNSView(context: Context) -> SkyPaintView { SkyPaintView() }
    func updateNSView(_ view: SkyPaintView, context: Context) { view.update(scene, moves: moves) }
}

final class SkyPaintView: NSView {
    private var scene: SkyScene?, moves = true
    private let sky = CALayer(), clouds = CALayer(), fall = CALayer(), flash = CALayer()
    private var shown: (scene: SkyScene, size: CGSize)?
    private var job: Task<Void, Never>?
    /// A new size is painted once it has stayed for a moment: a page settling passes through sizes it never keeps.
    private var settle: DispatchWorkItem?
    /// Another arrangement of clouds each time Nook opens.
    private static let seed = Float.random(in: 0...200)
    /// The last few, so the same sky is there at once next time.
    private static var kept: [(scene: SkyScene, size: CGSize, made: SkyPaint.Pictures)] = []
    static func rest() { kept = [] }
    /// Skies being painted right now (the checks wait for none before measuring a page at rest).
    private(set) static var painting = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        for l in [sky, clouds, fall, flash] {
            l.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull()]
            l.contentsGravity = .resize
            layer?.addSublayer(l)
        }
        (flash.backgroundColor, flash.opacity) = (CGColor(srgbRed: 0.6, green: 0.68, blue: 0.95, alpha: 1), 0)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(_ scene: SkyScene, moves: Bool) {
        (self.scene, self.moves) = (scene, moves)
        paint()
    }
    override func layout() { super.layout(); paint() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { job?.cancel(); job = nil; settle?.cancel() } else if shown != nil { drift() } else { paint() }
    }

    private func paint(settled: Bool = false) {
        let size = CGSize(width: bounds.width.rounded(), height: bounds.height.rounded())
        guard let scene, window != nil, size.width > 4, size.height > 4, shown?.scene != scene || shown?.size != size else { return }
        // The same sky at another size: stretch what is there now, and paint it afresh only if the size stays.
        if !settled, let shown, shown.scene == scene {
            fit(size)
            settle?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.paint(settled: true) }
            settle = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
            return
        }
        if let hit = Self.kept.first(where: { $0.scene == scene && $0.size == size }) { return show(hit.made, scene, size) }
        job?.cancel()
        Self.painting += 1
        job = Task { [weak self] in
            let made = await Self.made(scene, size)
            Self.painting -= 1
            guard let made, !Task.isCancelled, let self else { return }
            Self.kept = Array(([(scene, size, made)] + Self.kept).prefix(3))
            show(made, scene, size)
        }
    }
    @concurrent private nonisolated static func made(_ scene: SkyScene, _ size: CGSize) async -> SkyPaint.Pictures? { await SkyPaint.paint(scene, size: size, seed: seed) }

    private func show(_ made: SkyPaint.Pictures, _ scene: SkyScene, _ size: CGSize) {
        // Another day's sky fades in; the same one at another size just fits.
        let fades = shown.map { $0.scene != scene } ?? true
        shown = (scene, size)
        fit(size)
        for (l, image) in [(sky, made.sky), (clouds, made.clouds), (fall, made.fall)] {
            if fades {
                let t = CATransition()
                (t.type, t.duration, t.timingFunction) = (.fade, 0.3, CAMediaTimingFunction(name: .easeOut))
                l.add(t, forKey: "fade")
            }
            l.contents = image
        }
        // Only another sky starts drifting afresh; the same one carries on from where it is.
        if fades || clouds.animation(forKey: "move") == nil { drift() }
    }

    private func fit(_ size: CGSize) {
        let tall = size.height * SkyPaint.fallen
        for (l, r) in [(sky, CGRect(origin: .zero, size: size)), (flash, CGRect(origin: .zero, size: size)),
                       (clouds, CGRect(x: 0, y: 0, width: size.width + SkyPaint.drift, height: size.height)),
                       (fall, CGRect(x: 0, y: 0, width: size.width + tall * SkyPaint.lean, height: tall))] { place(l, r) }
    }

    /// Where the clouds' and rain's left edges sit before their slide, after fitting again (for the checks: always 0).
    func edgesAfterRefit() -> [CGFloat] {
        fit(CGSize(width: bounds.width.rounded(), height: bounds.height.rounded()))
        return [clouds, fall].map { $0.position.x - $0.bounds.width / 2 }
    }

    /// Size and place, never `frame`: the clouds and rain are already slid along, and a frame set on a moved
    /// layer lands it that far the other way, which left a bare strip down the left edge until the drift caught up.
    private func place(_ l: CALayer, _ r: CGRect) {
        l.bounds = CGRect(origin: .zero, size: r.size)
        l.position = CGPoint(x: r.midX, y: r.midY)
    }

    /// Comes to rest where it is drawn, so stopping is never a jump.
    private func drift() {
        [clouds, fall, flash].forEach { $0.removeAnimation(forKey: "move") }
        guard moves, let shown else { return }
        clouds.transform = CATransform3DMakeTranslation(-SkyPaint.drift, 0, 0)
        move(clouds, from: CGPoint(x: 0, y: 0), to: CGPoint(x: -SkyPaint.drift, y: 0), 7)
        if fall.contents != nil {
            let by = shown.size.height * (SkyPaint.fallen - 1), lean = by * SkyPaint.lean
            move(fall, from: CGPoint(x: 0, y: -by), to: CGPoint(x: -lean, y: 0), scene?.snow ?? 0 > 0.01 ? 7 : 2.6)
            fall.transform = CATransform3DMakeTranslation(-lean, 0, 0)
        }
        if scene?.storm == true {
            let a = CAKeyframeAnimation(keyPath: "opacity")
            (a.values, a.keyTimes, a.duration, a.beginTime) = ([0, 0.55, 0.1, 0.4, 0], [0, 0.04, 0.12, 0.17, 0.4], 1.6, CACurrentMediaTime() + 0.7)
            flash.add(a, forKey: "move")
        }
    }
    private func move(_ l: CALayer, from: CGPoint, to: CGPoint, _ time: Double) {
        let a = CABasicAnimation(keyPath: "transform")
        a.fromValue = CATransform3DMakeTranslation(from.x, from.y, 0)
        a.toValue = CATransform3DMakeTranslation(to.x, to.y, 0)
        (a.duration, a.timingFunction) = (time, CAMediaTimingFunction(controlPoints: 0.2, 0.5, 0.35, 1))
        l.add(a, forKey: "move")
    }
}
