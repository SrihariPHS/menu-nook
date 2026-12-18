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
        (move as? CABasicAnimation)?.fromValue = NSValue(caTransform3D: a)
        (move as? CABasicAnimation)?.toValue = NSValue(caTransform3D: b)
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

/// Frame-by-frame record of a flight, for catching flicker (scripts/frame-check.sh).
/// Off unless `defaults write app.nook.Nook debugFrames -bool YES`; costs nothing otherwise.
/// Each display frame logs the real window's alpha, the flying card's on-screen opacity, and
/// what you actually see where they overlap: 1 − (1 − window)(1 − card).
final class FrameProbe: NSObject {
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Application Support/Nook/frames.log")
    /// With a window to film: 30 snapshots a second, side by side in one picture.
    static let sheetURL = url.deletingPathExtension().appendingPathExtension("png")
    private static var active: FrameProbe?
    /// Animated values views report while a probe runs (SwiftUI interpolates them per frame).
    static var values: [String: Double] = [:]
    static var isRecording: Bool { active != nil }
    /// While frames are logged, the folder and its cards open as they do on a Mac with no notch, so they can be measured.
    static var isOn: Bool { UserDefaults.standard.bool(forKey: "debugFrames") }

    private var link: CADisplayLink?
    private let start = CACurrentMediaTime()
    private let sample: () -> [Double]
    private var rows: [String]
    private weak var window: NSWindow?
    private var nextShot = 0.0
    private var shots: [CGImage] = []

    /// Logs one row per display frame for 0.9 s, only with `defaults write app.nook.Nook debugFrames -bool YES`.
    /// With `film`, also snapshots that window 30 times a second: what it drew (its layers; Liquid
    /// Glass blur doesn't show) and, as columns, where the drawn content sits on screen.
    static func start(_ label: String, columns: [String], film: NSWindow? = nil, sample: @escaping () -> [Double]) {
        guard isOn else { return }
        active?.stop()
        values = [:]
        let probe = FrameProbe(label, columns: columns + (film == nil ? [] : ["shot", "ctop", "cbottom", "cleft", "cright", "edge"]), sample: sample)
        probe.window = UserDefaults.standard.bool(forKey: "debugNoFilm") ? nil : film
        probe.link = NSScreen.main?.displayLink(target: probe, selector: #selector(tick))
        probe.link?.add(to: .main, forMode: .common)
        active = probe
    }

    private init(_ label: String, columns: [String], sample: @escaping () -> [Double]) {
        self.sample = sample
        rows = ["# \(label)", (["ms"] + columns).joined(separator: "\t")]
    }

    @objc private func tick(_ link: CADisplayLink) {
        let t = CACurrentMediaTime() - start
        var row = sample()
        if let window {
            // Content edges in screen points (y up), and 1 when content touches the window's edge (clipped).
            var shot = [-1.0, -1, -1, -1, -1, 0]
            if t >= nextShot, let (image, box) = snapshot(window) {
                nextShot += 1.0 / 30
                shots.append(image)
                let f = window.frame
                let edge = box.minX <= 0 || box.minY <= 0 || box.maxX >= f.width || box.maxY >= f.height
                shot = box.isEmpty ? [Double(shots.count), -1, -1, -1, -1, 0]
                    : [Double(shots.count), f.maxY - box.minY, f.maxY - box.maxY, f.minX + box.minX, f.minX + box.maxX, edge ? 1 : 0]
            }
            row += shot
        }
        rows.append(([String(format: "%.0f", t * 1000)] + row.map { String(format: "%.3f", $0) }).joined(separator: "\t"))
        if t > 0.9 { stop() }
    }

    /// The window's layers drawn at 1x, and the box around everything visible (top-left origin).
    private func snapshot(_ window: NSWindow) -> (CGImage, CGRect)? {
        guard window.isVisible, let layer = window.contentView?.layer else { return nil }
        let w = Int(window.frame.width), h = Int(window.frame.height)
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                                space: CGColorSpaceCreateDeviceRGB(),
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        if window.contentView?.isFlipped == false || layer.isGeometryFlipped {
            ctx.translateBy(x: 0, y: CGFloat(h)) // draw top-down, so row 0 is the window's top
            ctx.scaleBy(x: 1, y: -1)
        }
        layer.render(in: ctx)
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            for x in 0..<w where data[(y * w + x) * 4 + 3] > 170 { // full-strength content only: faint and grey parts fading in would grow the box
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard let image = ctx.makeImage() else { return nil }
        let box = maxX < 0 ? CGRect.zero : CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        return (image, box)
    }

    /// Snapshots in a grid, 8 a row, top-aligned on grey with each window's edge outlined in red.
    private func writeSheet() {
        guard !shots.isEmpty else { return }
        let cw = shots.map(\.width).max()! + 8, ch = shots.map(\.height).max()! + 8
        let cols = min(8, shots.count), lines = (shots.count + cols - 1) / cols
        guard let ctx = CGContext(data: nil, width: cw * cols, height: ch * lines, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return }
        ctx.setFillColor(gray: 0.55, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: cw * cols, height: ch * lines))
        for (i, shot) in shots.enumerated() {
            let r = CGRect(x: (i % cols) * cw + 4, y: (lines - 1 - i / cols) * ch + ch - 4 - shot.height,
                           width: shot.width, height: shot.height)
            ctx.draw(shot, in: r)
            ctx.setStrokeColor(red: 1, green: 0, blue: 0, alpha: 1)
            ctx.stroke(r.insetBy(dx: -0.5, dy: -0.5), width: 1)
        }
        guard let image = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(Self.sheetURL as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }

    /// Every visible Nook window drawn at 2x into `dir` as PNGs, for the README (with debugFrames
    /// on: `open -g "nook://debug/shot?arg=<dir>"`). Draws layers, so Liquid Glass comes out blank:
    /// use the Animated look.
    static func shoot(to dir: URL) {
        guard isOn else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (i, window) in NSApp.windows.enumerated() where window.isVisible && window.alphaValue > 0 {
            guard let layer = window.contentView?.layer else { continue }
            let w = Int(window.frame.width) * 2, h = Int(window.frame.height) * 2
            guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            if window.contentView?.isFlipped == false || layer.isGeometryFlipped {
                ctx.translateBy(x: 0, y: CGFloat(h))
                ctx.scaleBy(x: 1, y: -1)
            }
            ctx.scaleBy(x: 2, y: 2)
            layer.render(in: ctx)
            guard let image = ctx.makeImage(),
                  let dest = CGImageDestinationCreateWithURL(dir.appending(path: "window-\(i).png") as CFURL, "public.png" as CFString, 1, nil)
            else { continue }
            CGImageDestinationAddImage(dest, image, nil)
            CGImageDestinationFinalize(dest)
        }
    }

    private func stop() {
        link?.invalidate()
        link = nil
        try? (rows.joined(separator: "\n") + "\n").write(to: Self.url, atomically: true, encoding: .utf8)
        writeSheet()
        if Self.active === self { Self.active = nil }
    }
}
