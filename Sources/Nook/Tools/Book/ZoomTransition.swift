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
         level: NSWindow.Level, keyboard: Bool = false, onLand: @escaping () -> Void) {
        self.onLand = onLand
        let bounds = from.union(to).union(start ?? to).insetBy(dx: -54, dy: -58)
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

        // The shortcut has a quicker handoff, with the same uninterrupted path as the tile.
        let close = keyboard ? 0.26 : 0.34
        let enter = keyboard ? 0.31 : 0.4
        let move = opening ? Motion.caSpring("transform", duration: enter, bounce: keyboard ? 0.08 : 0.12)
                           : Motion.caSpring("transform", duration: close, bounce: 0)
        (move as? CABasicAnimation)?.fromValue = a
        (move as? CABasicAnimation)?.toValue = b
        if let spring = move as? CASpringAnimation { spring.duration = spring.settlingDuration }
        layer.add(move, forKey: "zoom")

        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = opening ? [startOpacity, 1, 1] : [1, 1, startOpacity]
        fade.keyTimes = opening ? [0, 0.35, 1] : [0, 0.45, 1]
        fade.duration = opening ? enter : close
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(fade, forKey: "fade")

        // Hand over to the real window when the card has visibly landed, not when the spring's
        // imperceptible tail settles; fading the card off it hides any last pixel of difference.
        let land = opening ? enter * 0.85 : close - 0.02
        DispatchQueue.main.asyncAfter(deadline: .now() + land) { [weak self] in self?.land(crossfade: opening) }
    }

    private func land(crossfade: Bool) {
        guard !isDone else { return }
        onLand?()
        onLand = nil
        guard crossfade else { return finish(interrupted: false) }
        // onLand showed the real window at full strength *under* the card, so fading only the card
        // can't dip. (Fading both ways did: mid-way both were half see-through and the page
        // flickered to 73% opacity, caught by FrameProbe.)
        Self.afterDrawn { [weak self] in
            guard let self, !isDone else { return }
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.12)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            layer.opacity = 0
            CATransaction.commit()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in self?.finish(interrupted: false) }
        }
    }

    /// Where the card is on screen right now, mid-flight; nil once landed.
    var current: (rect: NSRect, opacity: Float)? {
        guard !isDone, let p = layer.presentation() else { return nil }
        return (p.frame.offsetBy(dx: window.frame.minX, dy: window.frame.minY), p.opacity)
    }

    /// End now (also used when interrupted by another open or close). The card stays on screen,
    /// mid-motion, until whatever replaces it has drawn, so no frame ever shows nothing.
    /// Interrupted, it holds still where it is (the new card starts from exactly there).
    func finish(interrupted: Bool = true) {
        guard !isDone else { return }
        isDone = true
        onLand?()
        onLand = nil
        if interrupted, let p = layer.presentation() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = p.transform
            layer.opacity = p.opacity
            CATransaction.commit()
            layer.removeAllAnimations()
        }
        Self.afterDrawn { [window] in window.orderOut(nil) }
    }

    /// Runs `work` once this turn's window and layer changes are on screen: after the main thread
    /// is free (Core Animation commits then), plus two frames for the render server to draw them.
    static func afterDrawn(_ work: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.async { DispatchQueue.main.asyncAfter(deadline: .now() + 2.0 / 60, execute: work) }
    }
}
