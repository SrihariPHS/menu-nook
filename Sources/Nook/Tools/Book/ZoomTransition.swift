import AppKit

/// Quick Look–style flight between a small rect (the tile or menu bar icon) and the reader.
///
/// A window can't draw outside its own frame, so the flight happens in a short-lived,
/// click-through window covering both rects, holding a snapshot layer. Core Animation runs
/// it on the render server: no per-frame app work. The window is gone when the flight ends.
final class ZoomTransition {
    private let window: NSPanel
    private let layer: CALayer
    private var onLand: (() -> Void)?
    private(set) var isDone = false

    /// `from` is the small rect, `to` the reader's frame. `start` continues an interrupted flight
    /// from where it was on screen instead of jumping back to an end (Emil: interruptible).
    init(content: CALayer, from: NSRect, to: NSRect, start: NSRect? = nil, radius: CGFloat, startOpacity: Float, opening: Bool,
         level: NSWindow.Level, onLand: @escaping () -> Void) {
        self.onLand = onLand
        let bounds = from.union(to).union(start ?? to)
        window = NSPanel(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.level = level
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let view = NSView(frame: NSRect(origin: .zero, size: bounds.size))
        view.wantsLayer = true
        view.layerUsesCoreImageFilters = true
        window.contentView = view

        // Shadow on a container, rounded clipping on the card, so both survive the scale.
        layer = CALayer()
        layer.frame = to.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = 0.28
        layer.shadowRadius = 22
        layer.shadowOffset = CGSize(width: 0, height: -8)
        layer.shadowPath = CGPath(roundedRect: CGRect(origin: .zero, size: to.size), cornerWidth: radius, cornerHeight: radius,
                                  transform: nil)
        content.frame = CGRect(origin: .zero, size: to.size)
        content.cornerRadius = radius
        content.cornerCurve = .continuous
        content.masksToBounds = true
        layer.addSublayer(content)
        view.layer?.addSublayer(layer)

        // Uniform scale (pages never stretch), centred on the given rect.
        func transform(_ r: NSRect) -> CATransform3D {
            let s = min(r.width / to.width, r.height / to.height)
            return CATransform3DConcat(CATransform3DMakeScale(s, s, 1), CATransform3DMakeTranslation(r.midX - to.midX, r.midY - to.midY, 0))
        }
        let small = transform(from)
        let a = start.map(transform) ?? (opening ? small : CATransform3DIdentity)
        let b = opening ? CATransform3DIdentity : small

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = b
        layer.opacity = opening ? 1 : 0
        CATransaction.commit()
        window.orderFrontRegardless()

        // Entrances take the bouncy zoom spring; exits are quicker with no bounce (Emil).
        let move = opening ? Motion.caSpring("transform", duration: 0.4, bounce: 0.12)
                           : Motion.caSpring("transform", duration: 0.24, bounce: 0)
        (move as? CABasicAnimation)?.fromValue = NSValue(caTransform3D: a)
        (move as? CABasicAnimation)?.toValue = NSValue(caTransform3D: b)
        if let spring = move as? CASpringAnimation { spring.duration = spring.settlingDuration }
        layer.add(move, forKey: "zoom")

        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = opening ? [startOpacity, 1, 1] : [1, 1, startOpacity]
        fade.keyTimes = opening ? [0, 0.35, 1] : [0, 0.45, 1]
        fade.duration = opening ? 0.4 : 0.24
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(fade, forKey: "fade")

        // Hand over to the real window when the card has visibly landed, not when the spring's
        // imperceptible tail settles; a 0.1 s crossfade hides any last pixel of difference.
        let land = opening ? 0.34 : 0.22
        DispatchQueue.main.asyncAfter(deadline: .now() + land) { [weak self] in self?.land(crossfade: opening) }
    }

    private func land(crossfade: Bool) {
        guard !isDone else { return }
        onLand?()
        onLand = nil
        guard crossfade else { return finish() }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.1)
        layer.opacity = 0
        CATransaction.commit()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in self?.finish() }
    }

    /// Where the card is on screen right now, mid-flight; nil once landed.
    var current: (rect: NSRect, opacity: Float)? {
        guard !isDone, let p = layer.presentation() else { return nil }
        return (p.frame.offsetBy(dx: window.frame.minX, dy: window.frame.minY), p.opacity)
    }

    /// End now (also used when interrupted by another open or close).
    func finish() {
        guard !isDone else { return }
        isDone = true
        onLand?()
        onLand = nil
        layer.removeAllAnimations()
        window.orderOut(nil)
    }
}
