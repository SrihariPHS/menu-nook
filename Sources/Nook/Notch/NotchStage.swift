import AppKit
import NookCore
import SwiftUI

/// One number on a spring, readable at any moment. Asked to go elsewhere mid-flight it keeps its
/// place and its speed.
private struct Flow {
    private var from: CGFloat, to: CGFloat, push: CGFloat = 0, spring = Spring(duration: 0.1, bounce: 0), began = 0.0
    init(_ value: CGFloat) { (from, to) = (value, value) }

    var target: CGFloat { to }
    func value(_ now: Double) -> CGFloat { from == to && push == 0 ? to : from + spring.value(target: to - from, initialVelocity: push, time: max(0, now - began)) }
    mutating func go(_ target: CGFloat, _ spring: Spring, at now: Double) {
        let speed = from == to && push == 0 ? 0 : self.spring.velocity(target: to - from, initialVelocity: push, time: max(0, now - began))
        (from, push, self.spring, began) = (value(now), speed, spring, now)
        to = target
    }
    mutating func jump(_ target: CGFloat) { self = Flow(target) }
}

/// Everything in the notch's window. Core Animation does all the moving: the path of the hood, the
/// page riding in it and the dock are worked out once, handed over as keyframes, and play in the
/// system's compositor. Nothing in the app runs per frame, so building a page, or anything else
/// Nook is busy with, can't make the motion stutter.
///
/// Each page is its own hosting view. It is laid out once, kept while the notch is in use, and
/// taken out of the window when it isn't showing, so nothing in it ticks unseen.
final class NotchHost: NSView {
    private let state: NotchController.State
    private var owner: NotchController { AppModel.shared.notch }

    private let hood = Layered(), pages = Layered(), shade = ShadeView()
    private let glass = HoodSurface.backdrop()
    private let mask = CAShapeLayer(), rim = CAShapeLayer()
    /// The window server lets clicks through wherever a window looks empty, and it looks when the app
    /// draws, not while Core Animation plays. So everything that can be pressed stands on this:
    /// always the finished shape, never animated, and too faint to see.
    private let floor = CAShapeLayer()
    private let lead: Hosted<StripLead>, tail: Hosted<StripTail>, dock: Hosted<DockShelf>
    private let camera = PullHandle.Handle()
    private let corners: [Hosted<CornerPull>]
    private var made: [String: Hosted<PageRoot>] = [:]
    private var recent: [String] = []
    private var shown: Hosted<PageRoot>?, shownID = ""
    private var hot: NSTrackingArea?
    private var prefs: NSObjectProtocol?
    private var leaving = 0, retired = 0

    private var progress = Flow(0), width: Flow, height: Flow, gather = Flow(0)
    /// How wide the shade is laid: the hood's own width, or both while it goes from one to another.
    /// Left any wider it would keep clicks from the app beside the notch.
    private var spread: CGFloat = 0

    init(state: NotchController.State) {
        self.state = state
        (width, height) = (Flow(state.size.width), Flow(state.size.height))
        lead = Hosted(StripLead(state: state)); tail = Hosted(StripTail(state: state)); dock = Hosted(DockShelf(state: state))
        corners = [Hosted(CornerPull(state: state, side: -1)), Hosted(CornerPull(state: state, side: 1))]
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        hood.layer?.mask = mask
        rim.fillColor = nil; rim.lineWidth = 3
        floor.fillColor = CGColor(gray: 0, alpha: 0.01)
        layer?.addSublayer(floor)
        [glass, shade, pages, camera, lead, tail].forEach(hood.addSubview)
        hood.layer?.addSublayer(rim)
        ([hood, dock] + corners).forEach(addSubview)
        lead.alphaValue = 1
        prefs = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.restyle() }
        }
        restyle()
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    isolated deinit { prefs.map(NotificationCenter.default.removeObserver) }

    // MARK: Pages

    /// Builds a page ahead of being asked for it: the pointer is over its button.
    func prepare(_ id: String) {
        guard made[id] == nil, id != "mirror" else { return }
        make(id).layoutSubtreeIfNeeded()
    }

    private func make(_ id: String) -> Hosted<PageRoot> {
        if let page = made[id] { recent.removeAll { $0 == id }; recent.append(id); return page }
        let page = Hosted(PageRoot(state: state, id: id) { [weak self] size in self?.fit(id, size) })
        page.frame = bounds
        made[id] = page
        // Home and the page before this one stay built, so going back is instant; keeping every page you ever opened
        // costs more than making one. What a page let go held goes back to macOS (`giveBack`).
        recent.removeAll { $0 == id }
        recent.append(id)
        while recent.count > 2, let old = recent.first(where: { $0 != "home" && $0 != shownID && $0 != id }) {
            recent.removeAll { $0 == old }
            made[old]?.removeFromSuperview()
            made[old] = nil
            Self.giveBack()
        }
        return page
    }

    /// A page let go leaves its memory free but still counted as Nook's until the allocator hands it back. Once,
    /// a moment after the last page went (so it has really gone), off the main thread.
    private static var giving: DispatchWorkItem?
    static func giveBack() {
        giving?.cancel()
        let work = DispatchWorkItem { Memory.giveBack() }
        giving = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    /// Swaps the page for `state.page`. The old one slips away as the new one comes in beside it.
    func turn(animated: Bool) {
        guard state.page != shownID || shown == nil else { return }
        let old = shown, page = make(state.page), back = -state.direction
        page.frame = pages.bounds
        page.isHidden = false
        page.layer?.removeAllAnimations()
        pages.addSubview(page)
        (shown, shownID) = (page, state.page)
        // Lay it out before anything moves, so the first frame is the finished page.
        page.layoutSubtreeIfNeeded()
        dockHidden(state.page == "drop" || NotchController.quiet.contains(state.page), animated: animated)
        if let size = page.rootView.measured.size { fit(state.page, size, animated: animated) }
        if let old, old !== page {
            guard animated else { return old.removeFromSuperview() }
            retired += 1
            let moves = Motion.moves
            old.play("opacity", to: 0, .easeOut, 0.13)
            if moves { old.play("transform.translation.x", to: 18 * back, .easeOut, 0.15) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self, weak old] in
                guard let self, let old, old !== shown else { return }
                old.removeFromSuperview()
                old.layer?.removeAllAnimations()
            }
            page.arrive("opacity", from: 0, to: 1, Motion.tuned(0.30, 0), after: 0.04)
            if moves { page.arrive("transform.translation.x", from: -26 * back, to: 0, Motion.tuned(0.46, 0.06), after: 0.04) }
        }
    }

    /// Scrolls the page's list a little way.
    func nudge(_ by: Int) {
        #if PORT
        shown?._nudge(CGFloat(by) * 72, animated: Motion.moves)
        #else
        guard let scroll = shown?.scroller, let doc = scroll.documentView else { return }
        let clip = scroll.contentView, most = max(0, doc.frame.height - clip.bounds.height)
        let to = min(most, max(0, clip.bounds.origin.y + CGFloat(by) * 72))
        NSAnimationContext.runAnimationGroup { c in
            c.duration = Motion.moves ? 0.22 : 0
            c.timingFunction = CAMediaTimingFunction(name: .easeOut)
            clip.animator().setBoundsOrigin(NSPoint(x: clip.bounds.origin.x, y: to))
        }
        scroll.reflectScrolledClipView(clip)
        #endif
    }

    // MARK: Holding a spot

    private var held: Layered?
    /// Keeps the spot under an unmoved pointer in the window though nothing is drawn there. The
    /// faintest fill is enough for the window server to send scrolling here.
    func hold(_ point: NSPoint?) {
        held?.removeFromSuperview()
        held = nil
        guard let point, let window else { return }
        let p = convert(window.convertPoint(fromScreen: point), from: nil), spot = Layered()
        spot.frame = NSRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14)
        spot.layer?.backgroundColor = CGColor(gray: 0, alpha: 0.01)
        spot.addTrackingArea(NSTrackingArea(rect: spot.bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: ["held": true]))
        addSubview(spot, positioned: .below, relativeTo: hood)
        held = spot
    }
    func holds(_ point: NSPoint) -> Bool {
        guard let held, let window else { return false }
        return window.convertToScreen(convert(held.frame, to: nil)).contains(point)
    }

    /// The notch has shut: nothing may tick while it waits to be opened again.
    func rest() {
        shown?.removeFromSuperview()
        (shown, shownID) = (nil, "")
    }

    /// A page reports how big it is; the hood flows to fit it.
    private func fit(_ id: String, _ size: CGSize, animated: Bool = true) {
        guard id == shownID, size.width > 40, size.height > 20 else { return }
        let canvas = NotchController.canvas, limit = canvas.height - NotchController.dockHeight * state.scale - 70
        let new = CGSize(width: min(size.width, min(canvas.width, bounds.width) - 60), height: min(size.height, limit))
        guard abs(new.width - state.size.width) > 0.5 || abs(new.height - state.size.height) > 0.5 else { return }
        state.size = new
        flow(animated && state.progress > 0 && !state.sizing ? Motion.tuned(0.46, 0.06) : nil)
        owner.sizeChanged()
    }

    func pull(_ x: CGFloat, animated: Bool) {
        let from = pages.frame.origin.x
        pages.frame.origin.x = x
        pages.layer?.removeAnimation(forKey: "pull")
        if animated, from != x { pages.arrive("transform.translation.x", from: from - x, to: 0, Motion.tuned(0.46, 0.06), key: "pull") }
    }

    private var dockGone = false
    private func dockHidden(_ gone: Bool, animated: Bool) {
        guard gone != dockGone else { return }
        dockGone = gone
        dock.isHidden = gone
        place()
        if !gone, animated { dock.arrive("opacity", from: 0, to: 1, Motion.tuned(0.3, 0), key: "back") }
    }

    // MARK: The hood

    /// Opens or shuts. Nil moves there at once.
    func open(_ on: Bool, _ spring: Spring?) {
        state.progress = on ? 1 : 0
        flow(spring, opening: true)
    }

    /// How long until everything has come to rest.
    private(set) var settles = 0.0

    private func flow(_ spring: Spring?, opening: Bool = false) {
        let now = CACurrentMediaTime(), on = state.progress > 0
        func send(_ f: inout Flow, _ to: CGFloat) {
            guard f.target != to else { return }
            if let spring { f.go(to, spring, at: now) } else { f.jump(to) }
        }
        spread = spring == nil ? state.size.width : max(spread, state.size.width)
        // Quick, and done while the hood is still wide, where it makes no difference to the shape.
        if opening, let spring { gather.go(on ? 0 : 1, on ? spring : Motion.tuned(0.12, 0), at: now) } else if opening { gather.jump(on ? 0 : 1) }
        send(&progress, state.progress); send(&width, state.size.width); send(&height, state.size.height)
        place()
        guard let spring else {
            layers.forEach { $0.removeAnimation(forKey: "hood") }
            glass.frame = glassFrame(state.size)
            leaving += 1
            settles = 0
            return
        }
        settles = max(0.1, min(1.4, spring.settlingDuration))
        let count = Int((settles * 60).rounded(.up)), way = NotchOpening.now
        let frames = (0...count).map { i in
            let t = now + Double(i) / 60, p = i == count ? progress.target : progress.value(t)
            let size = CGSize(width: i == count ? width.target : width.value(t), height: i == count ? height.target : height.value(t))
            return look(p, size, way, gather: i == count ? gather.target : gather.value(t))
        }
        let length = Double(count) / 60
        func run(_ layer: CALayer?, _ path: String, _ values: [Any]) -> CAAnimation {
            let a = CAKeyframeAnimation(keyPath: path)
            a.values = values; a.duration = length; a.calculationMode = .linear
            return a
        }
        func give(_ layer: CALayer?, _ parts: [(String, [Any])]) {
            let g = CAAnimationGroup()
            g.animations = parts.map { run(layer, $0.0, $0.1) }
            g.duration = length
            g.beginTime = layer?.convertTime(now, from: nil) ?? 0
            g.fillMode = .both
            layer?.add(g, forKey: "hood")
        }
        give(mask, [("path", frames.map(\.path))])
        if !rim.isHidden { give(rim, [("path", frames.map(\.path)), ("opacity", frames.map(\.presence))]) }
        give(shade.gradient, [("bounds.size.height", frames.map(\.shade)), ("locations", frames.map(\.stops))])
        give(shade.cover, [("opacity", frames.map { 1 - $0.presence })])
        give(pages.layer, [("transform", frames.map(\.page)), ("opacity", frames.map(\.content))])
        give(lead.layer, [("transform.translation.x", frames.map { -$0.edge }), ("opacity", frames.map(\.content))])
        give(tail.layer, [("transform.translation.x", frames.map(\.edge)), ("opacity", frames.map(\.content))])
        give(dock.layer, [("transform", frames.map(\.dock)), ("opacity", frames.map(\.dockShown))])
        // Glass is never resized in motion; the hood uncovers it. It shrinks once nothing would show.
        let want = glassFrame(state.size), over = want.union(glass.frame)
        if over != glass.frame { glass.frame = over }
        leaving += 1
        let id = leaving
        DispatchQueue.main.asyncAfter(deadline: .now() + length + 0.1) { [weak self] in
            guard let self, leaving == id else { return }
            layers.forEach { $0.removeAnimation(forKey: "hood") }
            glass.frame = glassFrame(state.size)
            spread = state.size.width
            place()
        }
    }

    private var layers: [CALayer] { [mask, rim, shade.gradient, shade.cover] + [pages, lead, tail, dock].compactMap(\.layer) }

    private struct Look {
        var path: CGPath, presence: CGFloat, content: CGFloat, dockShown: CGFloat
        var shade: CGFloat, stops: [NSNumber]
        /// Offsets from where the finished layout puts them.
        var edge: CGFloat, page: CATransform3D, dock: CATransform3D
    }

    private func look(_ p: CGFloat, _ size: CGSize, _ way: Hood.Opening, gather: CGFloat) -> Look {
        let h = Hood.at(p, rest: state.rest, open: size, opening: way, gather: gather, restSag: state.restSag), moves = Motion.moves
        let mid = bounds.midX, top = bounds.height, end = state.size
        // What is beside the camera isn't always as wide on both sides, so it sets off from, and comes home to, where that is.
        let off = state.lean * (1 - min(1, max(0, (h.width - state.rest.width) / max(1, size.width - state.rest.width))))
        var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: off, ty: top)
        let path = HoodShape(hood: h, floating: state.floating).path(in: CGRect(origin: .zero, size: bounds.size)).cgPath.copy(using: &flip)!
        let depth = h.height + h.sag, start = min(0.9, state.strip / max(h.height, 1))
        func scale(_ s: CGFloat, about y: CGFloat, drop: CGFloat) -> CATransform3D {
            CATransform3DScale(CATransform3DMakeTranslation(mid * (1 - s), y * (1 - s) - drop, 0), s, s, 1)
        }
        let ride = moves && way == .pour ? min(0, h.height - size.height) : 0
        let grown = moves && way == .bloom ? max(0.1, h.width / max(size.width, 1)) : 1
        let content = Hood.contentOpacity(p, opening: way), dockShown = Hood.contentOpacity(p - 0.07)
        return Look(path: path, presence: min(1, max(0, p * 1.5)), content: content, dockShown: dockShown, shade: depth,
                    stops: ShadeView.stops(from: start).map { NSNumber(value: Double($0)) },
                    edge: (h.width - end.width) / 2,
                    page: scale(grown, about: top, drop: ride),
                    dock: scale(moves ? 0.86 + 0.14 * dockShown : 1, about: dock.bounds.height, drop: h.height - end.height - (moves ? 26 * (1 - dockShown) : 0)))
    }

    private func glassFrame(_ size: CGSize) -> NSRect {
        // Runs on above the screen, so the glass has no upper rim.
        NSRect(x: bounds.midX - size.width / 2, y: bounds.height - size.height, width: size.width, height: size.height + (state.floating ? 0 : 60))
    }

    /// The finished layout; keyframes only ever describe the way there.
    private func place() {
        guard bounds.width > 1 else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let size = state.size, mid = bounds.midX, top = bounds.height, strip = state.strip
        hood.frame = bounds; shade.frame = bounds
        pages.frame.size = bounds.size
        if glass.frame.isEmpty { glass.frame = glassFrame(size) }
        lead.frame = NSRect(x: mid - size.width / 2 + 12, y: top - strip, width: StripLead.width, height: strip)
        tail.frame = NSRect(x: mid + size.width / 2 - 12 - StripTail.width, y: top - strip, width: StripTail.width, height: strip)
        let gap = state.floating ? 60 : max(60, state.rest.width)
        camera.frame = NSRect(x: mid - gap / 2, y: top - strip, width: gap, height: strip)
        corners[0].frame = NSRect(x: mid - size.width / 2, y: top - size.height, width: 24, height: 24)
        corners[1].frame = NSRect(x: mid + size.width / 2 - 24, y: top - size.height, width: 24, height: 24)
        // Room under it for the names that appear on hover.
        let shelf = (NotchController.dockHeight + 44) * state.scale
        dock.frame = NSRect(x: 0, y: top - size.height - NotchController.dockGap - shelf, width: bounds.width, height: shelf)
        let now = look(progress.target, size, NotchOpening.now, gather: gather.target)
        mask.frame = bounds; rim.frame = bounds
        floor.frame = bounds
        let ground = CGMutablePath()
        if state.open {
            ground.addRect(CGRect(x: mid - size.width / 2, y: top - size.height, width: size.width, height: size.height))
            if !dockGone {
                // Reaches up to the hood, so crossing the gap never leaves the notch.
                let wide = owner.dockWidth * state.scale, tall = NotchController.dockHeight * state.scale + NotchController.dockGap
                ground.addRect(CGRect(x: mid - wide / 2, y: top - size.height - tall, width: wide, height: tall))
            }
        }
        if floor.path != ground {
            floor.path = ground
        }
        mask.path = now.path; rim.path = now.path; rim.opacity = Float(now.presence)
        shade.gradient.bounds = CGRect(x: 0, y: 0, width: spread, height: now.shade)
        shade.gradient.position = CGPoint(x: mid, y: top)
        shade.gradient.locations = now.stops
        shade.cover.frame = CGRect(x: mid - spread / 2, y: 0, width: spread, height: top); shade.cover.opacity = Float(1 - now.presence)
        for (view, value) in [(pages as NSView, now.content), (lead, now.content), (tail, now.content), (dock, now.dockShown)] { view.alphaValue = value }
        CATransaction.commit()
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        shown?.frame = bounds
        place()
    }

    private var strip: [String] = []
    private func restyle() {
        let space = NSWorkspace.shared, high = space.accessibilityDisplayShouldIncreaseContrast
        let solid = high || space.accessibilityDisplayShouldReduceTransparency
        if glass.isHidden != solid { glass.isHidden = solid }
        rim.isHidden = !high
        rim.strokeColor = NSColor.white.withAlphaComponent(0.7).cgColor
        let now = Strip.keys.map { Pref.string($0) } + ["\(Strip.side)"]
        if now != strip {
            strip = now
            state.arranged += 1
            place()
            if state.open { owner.sizeChanged() }
        }
        shade.clear = solid ? 0 : 1 - HoodSurface.foot(Pref.double(Pref.notchGlass))
    }

    /// What is on screen this instant, for the frame-by-frame check.
    var seen: CGFloat {
        let tall = (mask.presentation() ?? mask).path?.boundingBoxOfPath.height ?? 0
        return (tall - state.rest.height) / max(1, state.size.height - state.rest.height)
    }

    // MARK: Pointer and drags

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard state.open else { return nil }
        let hit = super.hitTest(point)
        #if PORT
        // The Mac lets the pointer through wherever nothing is drawn. Windows asks here, and the window is larger than the notch.
        if hit === self || hit === hood || hit === pages || hit === shade || hit === glass || hit === held { return floor.path?.contains(point) == true ? self : nil }
        #endif
        return hit === self || hit === hood || hit === pages || hit === shade || hit === glass || hit === held ? self : hit
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The part of the page in view that takes two-finger swipes at this place, if any.
    func catcher(at point: NSPoint) -> ScrollCatcher.Catcher? {
        func find(_ view: NSView) -> ScrollCatcher.Catcher? {
            guard !view.isHidden else { return nil }
            if let view = view as? ScrollCatcher.Catcher { return view.bounds.contains(view.convert(point, from: nil)) ? view : nil }
            for child in view.subviews.reversed() { if let found = find(child) { return found } }
            return nil
        }
        return shown.flatMap(find)
    }

    func updateHotArea(_ rect: NSRect?) {
        if let hot { removeTrackingArea(hot) }
        hot = nil
        guard let rect, let window else { return }
        let area = NSTrackingArea(rect: convert(window.convertFromScreen(rect), from: nil), options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: ["hot": true])
        addTrackingArea(area)
        hot = area
    }

    override func mouseEntered(with event: NSEvent) {
        if event.trackingArea === hot { if owner.isOpen { owner.inside() } } else { super.mouseEntered(with: event) }
    }
    override func mouseExited(with event: NSEvent) {
        if event.trackingArea === hot { if held == nil { owner.left() } }
        else if event.trackingArea?.userInfo?["held"] != nil { hold(nil); owner.left(grace: 0.7) } else { super.mouseExited(with: event) }
    }

    override func wantsPeriodicDraggingUpdates() -> Bool { false }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { owner.dragOver(sender, on: window?.screen) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { owner.dragOver(sender, on: window?.screen) }
    override func draggingExited(_ sender: NSDraggingInfo?) { owner.dragLeft() }
    override func draggingEnded(_ sender: NSDraggingInfo) { owner.dragLeft() }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { owner.dropped(sender) }
}

/// A plain layer-backed container.
private final class Layered: NSView {
    init() { super.init(frame: .zero); wantsLayer = true }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
}

/// Solid black at the camera, so the seam with the housing never shows, easing into a dark blur.
/// The hood mask supplies the outline for both the blur and its shade.
private final class ShadeView: NSView {
    let gradient = CAGradientLayer(), cover = CALayer()
    var clear = 0.6 { didSet { if clear != oldValue { tint() } } }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        gradient.anchorPoint = CGPoint(x: 0.5, y: 1)
        (gradient.startPoint, gradient.endPoint) = (CGPoint(x: 0.5, y: 1), CGPoint(x: 0.5, y: 0))
        cover.backgroundColor = .black
        layer?.addSublayer(gradient); layer?.addSublayer(cover)
        tint()
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Eased by hand: a straight ramp shows a band where it begins.
    static func stops(from start: CGFloat) -> [CGFloat] { [0, start] + [0.12, 0.34, 0.62].map { start + (1 - start) * $0 } + [1] }
    private func tint() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        gradient.colors = [0, 0, 0.10, 0.45, 0.85, 1].map { CGColor(gray: 0, alpha: 1 - clear * $0) }
        CATransaction.commit()
    }
}

/// SwiftUI content whose place and opacity belong to the stage.
final class Hosted<Content: View>: NSHostingView<HostedRoot<Content>> {
    convenience init(_ content: Content) {
        self.init(rootView: HostedRoot(content: content))
        sizingOptions = []
        wantsLayer = true
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct HostedRoot<Content: View>: View {
    let content: Content
    var body: some View {
        content
            // With a minimum too, a page taller than the window stays pinned to the top, not centred.
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
            // Shared panels' secondary text is tuned for frosted cards; clear glass needs more.
            .foregroundStyle(.white, .white.opacity(0.78), .white.opacity(0.6))
            .environment(\.colorScheme, .dark)
            // Nook is never the app in front, and every first click in it must still count, lists included.
            .allowsWindowActivationEvents(true)
    }
}

extension HostedRoot where Content == PageRoot { var measured: PageRoot.Measured { content.measured } }

private extension NSView {
    func arrive(_ path: String, from: CGFloat, to: CGFloat, _ spring: Spring, after delay: Double = 0, key: String? = nil) {
        let a = CASpringAnimation(perceptualDuration: spring.duration, bounce: spring.bounce)
        (a.keyPath, a.fromValue, a.toValue, a.duration) = (path, from, to, a.settlingDuration)
        if let layer, delay > 0 { a.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay; a.fillMode = .backwards }
        layer?.add(a, forKey: key ?? path)
    }
    /// Leaves from wherever it is now and stays gone until it is removed.
    func play(_ path: String, to: CGFloat, _ curve: CAMediaTimingFunctionName, _ length: Double) {
        let a = CABasicAnimation(keyPath: path)
        a.fromValue = (layer?.presentation() ?? layer)?.value(forKeyPath: path)
        (a.toValue, a.duration, a.fillMode, a.isRemovedOnCompletion) = (to, length, .forwards, false)
        a.timingFunction = CAMediaTimingFunction(name: curve)
        layer?.add(a, forKey: path)
    }
}
