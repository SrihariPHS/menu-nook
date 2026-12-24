// The parts of AppKit that Nook talks to: windows, native views, events and screens. Places on screen are as AppKit has
// them, from the bottom left of the main screen, so Nook's own sums hold; `Backing` turns them into the system's.

public typealias NSRect = CGRect
public typealias NSPoint = CGPoint
public typealias NSSize = CGSize
extension CGRect {
    public static func NSInsetRect(_ r: CGRect, _ x: CGFloat, _ y: CGFloat) -> CGRect { r.insetBy(dx: x, dy: y) }
    public func fill() {}
}

// MARK: Events

public final class NSEvent: NSObject {
    public enum EventType: UInt, Sendable { case leftMouseDown = 1, leftMouseUp, rightMouseDown, rightMouseUp, mouseMoved, leftMouseDragged, rightMouseDragged, mouseEntered, mouseExited, keyDown, keyUp, flagsChanged, appKitDefined, systemDefined, applicationDefined, periodic, cursorUpdate, scrollWheel = 22, otherMouseDown = 25, otherMouseUp, otherMouseDragged, gesture = 29, magnify = 30, swipe = 31, smartMagnify = 32, pressure = 34 }
    public struct EventTypeMask: OptionSet, Sendable {
        public let rawValue: UInt64
        public init(rawValue: UInt64) { self.rawValue = rawValue }
        init(_ t: EventType) { rawValue = 1 << UInt64(t.rawValue) }
        public static let leftMouseDown = Self(.leftMouseDown), leftMouseUp = Self(.leftMouseUp), rightMouseDown = Self(.rightMouseDown), rightMouseUp = Self(.rightMouseUp), mouseMoved = Self(.mouseMoved), leftMouseDragged = Self(.leftMouseDragged), rightMouseDragged = Self(.rightMouseDragged), mouseEntered = Self(.mouseEntered), mouseExited = Self(.mouseExited), keyDown = Self(.keyDown), keyUp = Self(.keyUp), flagsChanged = Self(.flagsChanged), scrollWheel = Self(.scrollWheel), otherMouseDown = Self(.otherMouseDown), otherMouseUp = Self(.otherMouseUp), otherMouseDragged = Self(.otherMouseDragged), systemDefined = Self(.systemDefined), magnify = Self(.magnify), swipe = Self(.swipe), gesture = Self(.gesture), any = Self(rawValue: .max)
    }
    public struct ModifierFlags: OptionSet, Sendable, Hashable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }; public static let capsLock = Self(rawValue: 1 << 16), shift = Self(rawValue: 1 << 17), control = Self(rawValue: 1 << 18), option = Self(rawValue: 1 << 19), command = Self(rawValue: 1 << 20), numericPad = Self(rawValue: 1 << 21), function = Self(rawValue: 1 << 23), deviceIndependentFlagsMask = Self(rawValue: 0xffff0000) }
    public struct Phase: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }; public static let began = Self(rawValue: 1), stationary = Self(rawValue: 2), changed = Self(rawValue: 4), ended = Self(rawValue: 8), cancelled = Self(rawValue: 16), mayBegin = Self(rawValue: 32) }
    public internal(set) var type: EventType, locationInWindow = NSPoint.zero, modifierFlags: ModifierFlags = [], timestamp = ProcessInfo.processInfo.systemUptime, clickCount = 0, buttonNumber = 0
    public internal(set) var deltaX: CGFloat = 0, deltaY: CGFloat = 0, scrollingDeltaX: CGFloat = 0, scrollingDeltaY: CGFloat = 0, hasPreciseScrollingDeltas = false, phase: Phase = [], momentumPhase: Phase = [], magnification: CGFloat = 0
    public internal(set) var keyCode: UInt16 = 0, characters: String?, charactersIgnoringModifiers: String?, isARepeat = false, subtype = 0, data1 = 0, windowNumber = 0
    public internal(set) weak var window: NSWindow?
    public internal(set) var trackingArea: NSTrackingArea?
    public var isDirectionInvertedFromDevice: Bool { false }
    init(_ t: EventType) { type = t }

    nonisolated(unsafe) public static var mouseLocation = NSPoint.zero
    nonisolated(unsafe) public static var pressedMouseButtons = 0
    nonisolated(unsafe) public static var modifierFlags: ModifierFlags = []
    public static var doubleClickInterval: TimeInterval { 0.5 }
    public static var isMouseCoalescingEnabled = true

    final class Monitor { let mask: EventTypeMask, act: (NSEvent) -> NSEvent?; init(_ m: EventTypeMask, _ a: @escaping (NSEvent) -> NSEvent?) { (mask, act) = (m, a) } }
    static var local: [Monitor] = []
    static var global: [Monitor] = [] { didSet { _Platform.watchPointer(!global.isEmpty) } }
    public static func addLocalMonitorForEvents(matching m: EventTypeMask, handler: @escaping (NSEvent) -> NSEvent?) -> Any? { let x = Monitor(m, handler); local.append(x); return x }
    public static func addGlobalMonitorForEvents(matching m: EventTypeMask, handler: @escaping (NSEvent) -> Void) -> Any? { let x = Monitor(m) { handler($0); return $0 }; global.append(x); return x }
    public static func removeMonitor(_ x: Any) { let x = x as AnyObject; local.removeAll { $0 === x }; if global.contains(where: { $0 === x }) { global.removeAll { $0 === x } } }
    /// Local monitors may take an event for themselves.
    func offered() -> NSEvent? { var e: NSEvent? = self; for m in Self.local where m.mask.contains(EventTypeMask(type)) { guard let now = e else { return nil }; e = m.act(now) }; return e }
    func toldElsewhere() { for m in Self.global where m.mask.contains(EventTypeMask(type)) { _ = m.act(self) } }
    var mods: EventModifiers { var m: EventModifiers = []; if modifierFlags.contains(.shift) { m.insert(.shift) }; if modifierFlags.contains(.control) { m.insert(.control) }; if modifierFlags.contains(.option) { m.insert(.option) }; if modifierFlags.contains(.command) { m.insert(.command) }; return m }
}

public final class NSCursor: NSObject { let style: PointerStyle; init(_ s: PointerStyle) { style = s }; public static let arrow = NSCursor(.default), openHand = NSCursor(.grabIdle), closedHand = NSCursor(.grabActive), pointingHand = NSCursor(.link), iBeam = NSCursor(.horizontalText); public func set() { _Platform.cursor(style) } }

// MARK: Views

public final class NSTrackingArea: NSObject {
    public struct Options: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }; public static let mouseEnteredAndExited = Self(rawValue: 1), mouseMoved = Self(rawValue: 2), cursorUpdate = Self(rawValue: 4), activeWhenFirstResponder = Self(rawValue: 16), activeInKeyWindow = Self(rawValue: 32), activeInActiveApp = Self(rawValue: 64), activeAlways = Self(rawValue: 128), assumeInside = Self(rawValue: 256), inVisibleRect = Self(rawValue: 512), enabledDuringMouseDrag = Self(rawValue: 1024) }
    public let rect: NSRect, options: Options, userInfo: [AnyHashable: Any]?
    public private(set) weak var owner: AnyObject?
    var inside = false
    public init(rect: NSRect, options: Options, owner: Any?, userInfo: [AnyHashable: Any]? = nil) { (self.rect, self.options, self.userInfo) = (rect, options, userInfo); self.owner = owner as AnyObject? }
}
public struct NSDragOperation: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }; public static let copy = Self(rawValue: 1), link = Self(rawValue: 2), generic = Self(rawValue: 4), `private` = Self(rawValue: 8), move = Self(rawValue: 16), delete = Self(rawValue: 32), every = Self(rawValue: .max) }
public protocol NSDraggingInfo: AnyObject { var draggingPasteboard: NSPasteboard { get }; var draggingLocation: NSPoint { get }; var draggingSource: Any? { get }; var draggingSequenceNumber: Int { get }; var draggingSourceOperationMask: NSDragOperation { get }; var numberOfValidItemsForDrop: Int { get set } }

open class NSResponder: NSObject {
    open var nextResponder: NSResponder?
    open var acceptsFirstResponder: Bool { false }
    open func becomeFirstResponder() -> Bool { true }
    open func resignFirstResponder() -> Bool { true }
    open func mouseDown(with e: NSEvent) { nextResponder?.mouseDown(with: e) }
    open func mouseDragged(with e: NSEvent) { nextResponder?.mouseDragged(with: e) }
    open func mouseUp(with e: NSEvent) { nextResponder?.mouseUp(with: e) }
    open func mouseMoved(with e: NSEvent) {}
    open func mouseEntered(with e: NSEvent) {}
    open func mouseExited(with e: NSEvent) {}
    open func rightMouseDown(with e: NSEvent) { nextResponder?.rightMouseDown(with: e) }
    open func rightMouseUp(with e: NSEvent) {}
    open func otherMouseDown(with e: NSEvent) {}
    open func scrollWheel(with e: NSEvent) { nextResponder?.scrollWheel(with: e) }
    open func magnify(with e: NSEvent) {}
    open func keyDown(with e: NSEvent) { nextResponder?.keyDown(with: e) }
    open func keyUp(with e: NSEvent) {}
    open func flagsChanged(with e: NSEvent) {}
    open func cancelOperation(_ s: Any?) {}
    open func performKeyEquivalent(with e: NSEvent) -> Bool { false }
    public override init() {}
}

open class NSView: NSResponder {
    public struct AutoresizingMask: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }; public static let width = Self(rawValue: 2), height = Self(rawValue: 16), minXMargin = Self(rawValue: 1), maxXMargin = Self(rawValue: 4), minYMargin = Self(rawValue: 8), maxYMargin = Self(rawValue: 32) }
    private var place = NSRect.zero
    open var frame: NSRect { get { place } set { let s = place.size; if kept == nil { kept = s }; place = newValue; if s != newValue.size { setFrameSize(newValue.size); needsLayout = true }; needsDisplay = true } }
    open var bounds: NSRect { get { .init(origin: .zero, size: place.size) } set { place.size = newValue.size } }
    public internal(set) weak var superview: NSView?
    private var kids: [NSView] = []
    public var subviews: [NSView] { get { kids } set { for v in kids where !newValue.contains(where: { $0 === v }) { v.removeFromSuperview() }; for v in newValue where v.superview !== self { addSubview(v) } } }
    weak var holder: NSWindow?
    /// The box it is shown in, when it stands among views.
    weak var node: NativeNode?
    public var window: NSWindow? { holder ?? superview?.window ?? node?.host.view?.window }
    open var isFlipped: Bool { false }
    public var isHidden = false { didSet { if isHidden != oldValue { needsDisplay = true } } }
    public var alphaValue: CGFloat = 1 { didSet { if alphaValue != oldValue { needsDisplay = true } } }
    public var wantsLayer = false { didSet { if wantsLayer, layer == nil { layer = makeBackingLayer() } } }
    public var layer: CALayer? { didSet { layer?.view = self } }
    open func makeBackingLayer() -> CALayer { CALayer() }
    open var wantsUpdateLayer: Bool { false }
    open func updateLayer() {}
    public var toolTip: String?, identifier: String?, autoresizingMask: AutoresizingMask = [], translatesAutoresizingMaskIntoConstraints = true, clipsToBounds = false, layerUsesCoreImageFilters = false, menu: NSMenu?, appearance: NSAppearance?
    public var trackingAreas: [NSTrackingArea] = []
    public var needsLayout = false { didSet { if needsLayout { window?._relayout() } } }
    public var needsDisplay = false { didSet { if needsDisplay { needsDisplay = false; window?._dirty() } } }
    public init(frame: NSRect) { place = frame; super.init() }
    public override convenience init() { self.init(frame: .zero) }
    public required init?(coder: NSCoder) { nil }

    open func setFrameSize(_ s: NSSize) {
        let was = kept ?? place.size
        place.size = s; kept = s
        for v in subviews where !v.autoresizingMask.isEmpty { v.follow(was, s) }
    }
    /// Its size the last time those in it were fitted to it.
    private var kept: NSSize?
    private func follow(_ a: NSSize, _ b: NSSize) {
        let m = autoresizingMask, dx = b.width - a.width, dy = b.height - a.height
        guard dx != 0 || dy != 0 else { return }
        var r = frame
        if m.contains(.width) { r.size.width = max(0, r.width + dx) } else if m.contains(.minXMargin) { r.origin.x += m.contains(.maxXMargin) ? dx / 2 : dx }
        if m.contains(.height) { r.size.height = max(0, r.height + dy) } else if m.contains(.minYMargin) { r.origin.y += m.contains(.maxYMargin) ? dy / 2 : dy }
        frame = r
    }
    open func setFrameOrigin(_ p: NSPoint) { place.origin = p; needsDisplay = true }
    open func addSubview(_ v: NSView) { addSubview(v, positioned: .above, relativeTo: nil) }
    public func addSubview(_ v: NSView, positioned: NSWindow.OrderingMode, relativeTo other: NSView?) {
        let was = v.window
        v.superview?.kids.removeAll { $0 === v }
        v.superview = self; v.nextResponder = self
        let i = other.flatMap { o in subviews.firstIndex { $0 === o } }
        kids.insert(v, at: positioned == .below ? i ?? 0 : i.map { $0 + 1 } ?? subviews.count)
        if was !== window { v._moved() }
        v.needsLayout = true; needsDisplay = true
    }
    open func removeFromSuperview() { guard let s = superview else { return }; viewWillMove(toWindow: nil); s.kids.removeAll { $0 === self }; superview = nil; nextResponder = nil; _moved(); s.needsDisplay = true }
    func _moved() { viewDidMoveToWindow(); subviews.forEach { $0._moved() } }
    open func viewDidMoveToWindow() {}
    open func viewWillMove(toWindow w: NSWindow?) {}
    open func viewDidMoveToSuperview() {}
    open func viewDidChangeBackingProperties() {}
    open func layout() {}
    open func updateTrackingAreas() {}
    open func draw(_ r: NSRect) {}
    open func resetCursorRects() {}
    /// A cursor for all of it, which is how Nook uses these.
    public func addCursorRect(_ r: NSRect, cursor: NSCursor) { cursorHere = cursor.style }
    var cursorHere: PointerStyle?
    open func addTrackingArea(_ a: NSTrackingArea) { trackingAreas.append(a) }
    open func removeTrackingArea(_ a: NSTrackingArea) { trackingAreas.removeAll { $0 === a } }
    open func layoutSubtreeIfNeeded() { needsLayout = false; layout(); subviews.forEach { $0.layoutSubtreeIfNeeded() } }
    open func acceptsFirstMouse(for e: NSEvent?) -> Bool { false }
    open func hitTest(_ p: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01, frame.contains(p) else { return nil }
        let q = _fromSuper(p)
        for v in subviews.reversed() { if let h = v.hitTest(q) { return h } }
        return self
    }
    public func isDescendant(of v: NSView) -> Bool { var n: NSView? = self; while let c = n { if c === v { return true }; n = c.superview }; return false }
    func _fromSuper(_ p: NSPoint) -> NSPoint { let up = superview?.isFlipped ?? (node != nil); return .init(x: p.x - frame.minX, y: up == isFlipped ? p.y - frame.minY : frame.height - (p.y - frame.minY)) }
    func _toSuper(_ p: NSPoint) -> NSPoint { let up = superview?.isFlipped ?? (node != nil); return .init(x: p.x + frame.minX, y: up == isFlipped ? p.y + frame.minY : frame.minY + frame.height - p.y) }
    private func toWindow(_ p: NSPoint) -> NSPoint { var q = p, v = self; while true { q = v._toSuper(q); if let s = v.superview { v = s } else if let n = v.node, let h = n.host.view { q = n.parent?.globalPoint(.zero) == nil ? q : q; v = h } else { return q } } }
    private func fromWindow(_ p: NSPoint) -> NSPoint { var chain: [NSView] = [self]; while let v = chain.last, let s = v.superview ?? v.node?.host.view { chain.append(s) }; var q = p; for v in chain.reversed() { q = v._fromSuper(q) }; return q }
    public func convert(_ p: NSPoint, to v: NSView?) -> NSPoint { let w = toWindow(p); return v.map { $0.fromWindow(w) } ?? w }
    public func convert(_ p: NSPoint, from v: NSView?) -> NSPoint { fromWindow(v.map { $0.toWindow(p) } ?? p) }
    private func rect(_ a: NSPoint, _ b: NSPoint) -> NSRect { .init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)) }
    public func convert(_ r: NSRect, to v: NSView?) -> NSRect { rect(convert(r.origin, to: v), convert(.init(x: r.maxX, y: r.maxY), to: v)) }
    public func convert(_ r: NSRect, from v: NSView?) -> NSRect { rect(convert(r.origin, from: v), convert(.init(x: r.maxX, y: r.maxY), from: v)) }
    open func registerForDraggedTypes(_ t: [NSPasteboard.PasteboardType]) { takesDrops = true }
    open func unregisterDraggedTypes() { takesDrops = false }
    var takesDrops = false
    open func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { [] }
    open func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation { draggingEntered(s) }
    open func draggingExited(_ s: NSDraggingInfo?) {}
    open func draggingEnded(_ s: NSDraggingInfo) {}
    open func prepareForDragOperation(_ s: NSDraggingInfo) -> Bool { true }
    open func performDragOperation(_ s: NSDraggingInfo) -> Bool { false }
    open func concludeDragOperation(_ s: NSDraggingInfo?) {}
    open func wantsPeriodicDraggingUpdates() -> Bool { true }
    open var intrinsicContentSize: NSSize { .init(width: -1, height: -1) }
    open var fittingSize: NSSize { frame.size }
    open var mouseDownCanMoveWindow: Bool { false }
    public func setAccessibilityLabel(_ s: String?) {}
    public func setAccessibilityElement(_ on: Bool) {}

    /// Draws this and everything in it. The pen is at its top left.
    func _draw(_ pen: Pen, _ l: LayerLook? = nil) {
        guard !isHidden else { return }
        func own() { portDraw(pen); for v in subviews { v._drawIn(pen, bounds.size, isFlipped) } }
        guard let layer else { if alphaValue > 0.002 { if alphaValue < 0.999 { pen.together(opacity: alphaValue, own) } else { own() } }; return }
        var l = l ?? layer.look(pen.now, &pen.moving)
        l.bounds = bounds
        if l.opacity > 0.998 { layer.inside(pen, l, isFlipped, views: own) } else if l.opacity > 0.002 { pen.together(opacity: l.opacity) { layer.inside(pen, l, isFlipped, views: own) } }
    }
    func _drawIn(_ pen: Pen, _ box: CGSize, _ flipped: Bool) {
        pen.save(); defer { pen.restore() }
        let l = layer?.look(pen.now, &pen.moving)
        if let t = l?.turn, !t.isIdentity { pen.concat(CALayer.place(frame.size, .zero, frame.origin, t, in: box.height, flipped: flipped)) } else { pen.move(.init(x: frame.minX, y: flipped ? frame.minY : box.height - frame.maxY)) }
        _draw(pen, l)
    }
    /// For views written for this layer.
    open func portDraw(_ pen: Pen) {}
    /// Anything in it that wants telling about the pointer.
    func _tracked(_ f: (NSView) -> Void) { f(self); subviews.forEach { $0._tracked(f) } }
}
public class NSAppearance: NSObject { public struct Name: Hashable, Sendable { let n: String; public static let darkAqua = Name(n: "dark"), aqua = Name(n: "light"), vibrantDark = Name(n: "dark") }; public let name: Name; public init?(named n: Name) { name = n }; public func bestMatch(from l: [Name]) -> Name? { l.contains(.darkAqua) ? .darkAqua : l.first } }
open class NSControl: NSView { public struct StateValue: Equatable, Sendable { let n: Int; public static let on = Self(n: 1), off = Self(n: 0), mixed = Self(n: -1) } }

/// A native view standing among SwiftUI ones.
public protocol NSViewRepresentable: View where Body == Never {
    associatedtype NSViewType: NSView
    associatedtype Coordinator = Void
    typealias Context = NSViewRepresentableContext<Self>
    func makeNSView(context: Context) -> NSViewType
    func updateNSView(_ v: NSViewType, context: Context)
    static func dismantleNSView(_ v: NSViewType, coordinator: Coordinator)
    func makeCoordinator() -> Coordinator
    func sizeThatFits(_ p: ProposedViewSize, nsView: NSViewType, context: Context) -> CGSize?
}
public struct NSViewRepresentableContext<R: NSViewRepresentable> { public let coordinator: R.Coordinator, environment: EnvironmentValues, transaction: Transaction }
extension NSViewRepresentable {
    public var body: Never { fatalError() }
    public static func dismantleNSView(_ v: NSViewType, coordinator: Coordinator) {}
    public func sizeThatFits(_ p: ProposedViewSize, nsView: NSViewType, context: Context) -> CGSize? { nil }
    public static func _make(_ v: Self, _ c: _Context) -> _Live<Self> { NativeLive(v, c) }
}
extension NSViewRepresentable where Coordinator == Void { public func makeCoordinator() {} }
private final class NativeLive<R: NSViewRepresentable>: _Live<R> {
    let node: NativeNode, made: R.NSViewType, coordinator: R.Coordinator
    override init(_ v: R, _ c: _Context) {
        node = NativeNode(c.host); coordinator = v.makeCoordinator()
        let ctx = NSViewRepresentableContext<R>(coordinator: coordinator, environment: c.env, transaction: c.tx)
        made = v.makeNSView(context: ctx)
        super.init(v, c)
        node.env = c.env; node.view = made; made.node = node
        v.updateNSView(made, context: ctx)
        node.fits = { [weak self] p in guard let self else { return nil }; return view.sizeThatFits(p, nsView: made, context: context(node.env, Transaction())) }
        c.host.afterwards { [weak made] in made?._moved() }
    }
    private func context(_ e: EnvironmentValues, _ t: Transaction) -> R.Context { .init(coordinator: coordinator, environment: e, transaction: t) }
    override func update(_ v: R, _ c: _Context) { super.update(v, c); node.env = c.env; node.mark(c.tx, host.pass); v.updateNSView(made, context: context(c.env, c.tx)) }
    override func collect(_ out: inout [Node]) { out.append(node) }
    override func end() { if !gone { made.viewWillMove(toWindow: nil); made.node = nil; made._moved(); R.dismantleNSView(made, coordinator: coordinator) }; super.end() }
}
final class NativeNode: Node, Measuring {
    enum Kind { case down, drag, up, right, scroll }
    var view: NSView!, fits: ((ProposedViewSize) -> CGSize?)!
    override func fit(_ p: ProposedViewSize) -> CGSize { fits(p) ?? { let i = view.intrinsicContentSize; return .init(width: p.width ?? max(0, i.width), height: p.height ?? max(0, i.height)) }() }
    override func arrange(_ p: ProposedViewSize) {}
    func measuredNow() { let g = globalFrame; if view.frame != g { let s = view.frame.size; view.frame = g; if s != g.size { view.layoutSubtreeIfNeeded() } } }
    override func paint(_ pen: Pen, _ s: CGSize) {
        // Seen at a size on the way to its own, it is drawn at that one.
        if s != view.bounds.size, view.bounds.width > 0, view.bounds.height > 0 { pen.concat(.init(scaleX: s.width / view.bounds.width, y: s.height / view.bounds.height)) }
        view._draw(pen)
    }
    override func solid(_ p: CGPoint) -> Bool { guard bounds.contains(p) else { return false }; let k = view.frame.width / max(1, size.width); return view.hitTest(.init(x: view.frame.minX + p.x * k, y: view.frame.minY + p.y * k)) != nil }
    func takesMouse(_ p: CGPoint) -> Bool { true }
    var takesScroll: Bool { true }
    func send(_ k: Kind, _ e: NSEvent) {
        let at = view.superview == nil ? (view.window?.contentView).map { $0.convert(e.locationInWindow, from: nil) } ?? .zero : .zero
        let to = target ?? view.hitTest(at) ?? view!
        switch k { case .down: target = to; to.mouseDown(with: e); case .drag: to.mouseDragged(with: e); case .up: target = nil; to.mouseUp(with: e); case .right: to.rightMouseDown(with: e); case .scroll: to.scrollWheel(with: e) }
    }
    private weak var target: NSView?
}

public struct NSHostingSizingOptions: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let minSize = Self(rawValue: 1), intrinsicContentSize = Self(rawValue: 2), maxSize = Self(rawValue: 4), preferredContentSize = Self(rawValue: 8), standardBounds: Self = [.minSize, .intrinsicContentSize, .maxSize] }
/// SwiftUI views in a window.
open class NSHostingView<Content: View>: NSView, _Hosts {
    public typealias SizingOptions = NSHostingSizingOptions
    public var rootView: Content { didSet { host.replace(rootView) } }
    public let host: ViewHost
    public var sizingOptions: SizingOptions = .standardBounds, safeAreaRegions = SafeAreaRegions.all
    let pointer: Pointer
    public var _host: ViewHost { host }
    public required init(rootView: Content) {
        self.rootView = rootView
        host = ViewHost(rootView)
        pointer = Pointer(host)
        super.init(frame: .zero)
        host.view = self
        host.onDirty = { [weak self] in self?.needsDisplay = true }
    }
    public required init?(coder: NSCoder) { nil }
    open override var isFlipped: Bool { true }
    open override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); host.scale = window?.backingScaleFactor ?? host.scale; host.resize(s) }
    open override func layoutSubtreeIfNeeded() { host.flush(); if host.size != frame.size { host.resize(frame.size) }; needsLayout = false }
    open override var fittingSize: NSSize { host.flush(); return host.fitting() }
    open override var intrinsicContentSize: NSSize { fittingSize }
    open override func portDraw(_ pen: Pen) { host.draw(pen) }
    var _pointer: Pointer { pointer }
    open override func hitTest(_ p: NSPoint) -> NSView? { guard !isHidden, frame.contains(p) else { return nil }; return host.hit(_fromSuper(p)).isEmpty ? nil : self }
    open override func mouseDown(with e: NSEvent) { if !pointer.down(convert(e.locationInWindow, from: nil), clicks: e.clickCount, mods: e.mods, event: e) { super.mouseDown(with: e) } }
    open override func mouseDragged(with e: NSEvent) { pointer.moved(convert(e.locationInWindow, from: nil), event: e) }
    open override func mouseUp(with e: NSEvent) { pointer.up(convert(e.locationInWindow, from: nil), event: e) }
    open override func scrollWheel(with e: NSEvent) { if !pointer.scroll(convert(e.locationInWindow, from: nil), .init(width: e.scrollingDeltaX, height: e.scrollingDeltaY), event: e) { super.scrollWheel(with: e) } }
    open override func rightMouseDown(with e: NSEvent) {
        let chain = host.hit(convert(e.locationInWindow, from: nil))
        for n in chain { if let n = n as? NativeNode { n.send(.right, e); return }; if let m = (n as? ContextNode)?.make?() { m.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil); return } }
        super.rightMouseDown(with: e)
    }
    isolated deinit { host.close() }
}
protocol _Hosts: NSView { var _host: ViewHost { get }; var _pointer: Pointer { get } }
public final class NSHostingController<Content: View>: NSObject {
    public let view: NSHostingView<Content>
    public init(rootView: Content) { view = NSHostingView(rootView: rootView) }
    public var sizingOptions: NSHostingSizingOptions { get { view.sizingOptions } set { view.sizingOptions = newValue } }
    public func sizeThatFits(in s: CGSize) -> CGSize { view.host.flush(); return view.host.fitting(.init(width: s.width, height: s.height)) }
}

// MARK: Windows

/// A window as the system has it. Rectangles are in AppKit's terms.
public protocol Backing: AnyObject {
    func frame(_ r: NSRect)
    func show(_ order: NSWindow.OrderingMode, key: Bool)
    func style(_ w: NSWindow)
    func dirty()
    func close()
    func drag()
    func letGo()
    func title(_ s: String)
    /// Fills the screen, shrinks away, or comes back.
    func size(_ how: String)
    var scale: CGFloat { get }
}
open class NSWindow: NSResponder {
    public struct StyleMask: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }; public static let borderless = Self([]), titled = Self(rawValue: 1), closable = Self(rawValue: 2), miniaturizable = Self(rawValue: 4), resizable = Self(rawValue: 8), fullScreen = Self(rawValue: 1 << 14), fullSizeContentView = Self(rawValue: 1 << 15), utilityWindow = Self(rawValue: 16), nonactivatingPanel = Self(rawValue: 1 << 7), hudWindow = Self(rawValue: 1 << 13) }
    public struct Level: Hashable, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let normal = Self(rawValue: 0), floating = Self(rawValue: 3), modalPanel = Self(rawValue: 8), mainMenu = Self(rawValue: 24), statusBar = Self(rawValue: 25), popUpMenu = Self(rawValue: 101), screenSaver = Self(rawValue: 1000) }
    public struct CollectionBehavior: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }; public static let canJoinAllSpaces = Self(rawValue: 1), moveToActiveSpace = Self(rawValue: 2), managed = Self(rawValue: 4), transient = Self(rawValue: 8), stationary = Self(rawValue: 16), ignoresCycle = Self(rawValue: 64), fullScreenPrimary = Self(rawValue: 128), fullScreenAuxiliary = Self(rawValue: 256), fullScreenNone = Self(rawValue: 512), canJoinAllApplications = Self(rawValue: 1 << 18), fullScreenDisallowsTiling = Self(rawValue: 1 << 12) }
    public enum OrderingMode: Int, Sendable { case above = 1, below = -1, out = 0 }
    public enum BackingStoreType: UInt, Sendable { case buffered = 2 }
    public enum AnimationBehavior: Int, Sendable { case `default`, none = 2, documentWindow, utilityWindow, alertPanel }
    public enum TitleVisibility: Int, Sendable { case visible, hidden }
    public enum SharingType: UInt, Sendable { case none, readOnly }
    public enum ButtonType: UInt, Sendable { case closeButton, miniaturizeButton, zoomButton }
    static var all: [NSWindow] = []
    public static var _all: [NSWindow] { all }
    var back: Backing!
    private var place: NSRect
    public private(set) var isVisible = false
    public var styleMask: StyleMask
    public var level = Level.normal { didSet { back.style(self) } }
    public var title = "" { didSet { back.title(title) } }
    public var isOpaque = true, hasShadow = true, backgroundColor: NSColor! = .windowBackgroundColor, collectionBehavior: CollectionBehavior = [], hidesOnDeactivate = false, isReleasedWhenClosed = true, animationBehavior = AnimationBehavior.default, isMovableByWindowBackground = false, isMovable = true, titlebarAppearsTransparent = false, titleVisibility = TitleVisibility.visible, sharingType = SharingType.readOnly, appearance: NSAppearance?, acceptsMouseMovedEvents = false, isRestorable = true, becomesKeyOnlyIfNeeded = false, isFloatingPanel = false, worksWhenModal = false, minSize = NSSize(width: 0, height: 0), maxSize = NSSize(width: 1e5, height: 1e5), contentMinSize = NSSize.zero, contentMaxSize = NSSize(width: 1e5, height: 1e5), aspectRatio = NSSize.zero, contentAspectRatio = NSSize.zero, representedURL: URL?, preventsApplicationTerminationWhenModal = false, isExcludedFromWindowsMenu = false, preservesContentDuringLiveResize = true, inLiveResize = false
    public var ignoresMouseEvents = false { didSet { if ignoresMouseEvents != oldValue { back.style(self) } } }
    public var alphaValue: CGFloat = 1 { didSet { _dirty() } }
    public weak var delegate: NSWindowDelegate?
    public private(set) var isKeyWindow = false
    public var childWindows: [NSWindow]? = nil
    public weak var parent: NSWindow?
    public let windowNumber: Int
    private static var numbers = 0
    public var contentView: NSView? { didSet { oldValue?.holder = nil; oldValue?._moved(); if let v = contentView { v.holder = self; v.nextResponder = self; v.frame = inside; v._moved(); v.needsLayout = true }; _dirty() } }
    public private(set) var firstResponder: NSResponder?
    var over: Set<ObjectIdentifier> = []

    public init(contentRect r: NSRect, styleMask s: StyleMask, backing b: BackingStoreType, defer d: Bool) {
        var r = r; if s.contains(.titled), !s.contains(.fullSizeContentView) { r.size.height += WindowBar.tall }
        place = r; styleMask = s; Self.numbers += 1; windowNumber = Self.numbers
        super.init()
        back = _Platform.window(self)
        back.frame(r)
        Self.all.append(self)
        NotificationCenter.default.addObserver(forName: ._portFocus, object: nil, queue: nil) { [weak self] n in nonisolated(unsafe) let n = n; MainActor.assumeIsolated { guard let self, let h = n.object as? ViewHost, h.view?.window === self else { return }; self._askFocus(h) } }
    }
    public convenience init(contentRect r: NSRect, styleMask s: StyleMask, backing b: BackingStoreType, defer d: Bool, screen: NSScreen?) { self.init(contentRect: r, styleMask: s, backing: b, defer: d) }

    open var frame: NSRect { place }
    /// The title's own strip, above what is in the window.
    private var strip: CGFloat { styleMask.contains(.titled) && !styleMask.contains(.fullSizeContentView) ? WindowBar.tall : 0 }
    private var inside: NSRect { NSRect(x: 0, y: 0, width: place.width, height: max(0, place.height - strip)) }
    private lazy var titleBar = WindowBar(self)
    open var canBecomeKey: Bool { true }
    open var canBecomeMain: Bool { true }
    public var isMainWindow: Bool { isKeyWindow }
    public var screen: NSScreen? { let s = NSScreen.screens; return s.max { a, b in area(a) < area(b) } }
    private func area(_ s: NSScreen) -> CGFloat { let i = s.frame.intersection(place); return i.isNull ? 0 : i.width * i.height }
    public var backingScaleFactor: CGFloat { back.scale }
    public var occlusionState: OcclusionState { isVisible ? .visible : [] }
    public struct OcclusionState: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }; public static let visible = Self(rawValue: 2) }
    open func setFrame(_ r: NSRect, display: Bool) { guard r != place else { return }; let s = place.size, o = place.origin; place = r; back.frame(r); if s != r.size { contentView?.frame = inside; contentView?.layoutSubtreeIfNeeded(); delegate?.windowDidResize(Notification(name: .init("resize"), object: self)) }; if o != r.origin { delegate?.windowDidMove(Notification(name: .init("move"), object: self)) }; _dirty() }
    public func setFrame(_ r: NSRect, display: Bool, animate: Bool) { setFrame(r, display: display) }
    public func setFrameOrigin(_ p: NSPoint) { setFrame(.init(origin: p, size: place.size), display: true) }
    public func setFrameTopLeftPoint(_ p: NSPoint) { setFrameOrigin(.init(x: p.x, y: p.y - place.height)) }
    public func setContentSize(_ s: NSSize) { setFrame(.init(x: place.minX, y: place.maxY - s.height - strip, width: s.width, height: s.height + strip), display: true) }
    public func contentRect(forFrameRect r: NSRect) -> NSRect { .init(x: r.minX, y: r.minY, width: r.width, height: r.height - strip) }
    public func frameRect(forContentRect r: NSRect) -> NSRect { .init(x: r.minX, y: r.minY, width: r.width, height: r.height + strip) }
    public func center() { if let s = screen ?? NSScreen.main { let v = s.visibleFrame; setFrameOrigin(.init(x: v.midX - place.width / 2, y: v.midY - place.height / 2 + v.height * 0.06)) } }
    private func appear(_ o: OrderingMode, key: Bool) { let new = !isVisible; isVisible = true; contentView?.layoutSubtreeIfNeeded(); back.show(o, key: key); if key { _key(true) }; if new { _dirty() } }
    open func orderFront(_ s: Any?) { appear(.above, key: false) }
    open func orderFrontRegardless() { appear(.above, key: false) }
    open func orderBack(_ s: Any?) { appear(.below, key: false) }
    open func order(_ m: OrderingMode, relativeTo n: Int) { m == .out ? orderOut(nil) : appear(m, key: false) }
    open func orderOut(_ s: Any?) { guard isVisible else { return }; isVisible = false; _key(false); leave(); back.show(.out, key: false) }
    open func makeKeyAndOrderFront(_ s: Any?) { appear(.above, key: canBecomeKey) }
    open func makeKey() { if canBecomeKey, isVisible { back.show(.above, key: true); _key(true) } }
    open func makeMain() {}
    open func becomeKey() { delegate?.windowDidBecomeKey(Notification(name: .init("key"), object: self)); NotificationCenter.default.post(name: Self.didBecomeKeyNotification, object: self) }
    open func resignKey() {
        // Given up by Nook itself, as the notch does when it closes: whoever had the keyboard before gets it back.
        if isKeyWindow { isKeyWindow = false; back.letGo(); (firstResponder as? FieldEditor)?.field?.focus(false); firstResponder = nil }
        delegate?.windowDidResignKey(Notification(name: .init("key"), object: self)); NotificationCenter.default.post(name: Self.didResignKeyNotification, object: self)
    }
    open func close() { guard delegate?.windowShouldClose(self) != false else { return }; delegate?.windowWillClose(Notification(name: .init("close"), object: self)); NotificationCenter.default.post(name: Self.willCloseNotification, object: self); orderOut(nil); if isReleasedWhenClosed { back.close(); Self.all.removeAll { $0 === self } } }
    open func performClose(_ s: Any?) { close() }
    open func miniaturize(_ s: Any?) { back.size("min") }
    open func sendEvent(_ e: NSEvent) { _route(e) }
    open func display() { _dirty() }
    open func displayIfNeeded() { _dirty() }
    open func invalidateShadow() {}
    open func invalidateCursorRects(for v: NSView) {}
    public func addChildWindow(_ w: NSWindow, ordered: OrderingMode) { childWindows = (childWindows ?? []) + [w]; w.parent = self }
    public func removeChildWindow(_ w: NSWindow) { childWindows?.removeAll { $0 === w }; w.parent = nil }
    public func convertPoint(toScreen p: NSPoint) -> NSPoint { .init(x: p.x + place.minX, y: p.y + place.minY) }
    public func convertPoint(fromScreen p: NSPoint) -> NSPoint { .init(x: p.x - place.minX, y: p.y - place.minY) }
    public func convertToScreen(_ r: NSRect) -> NSRect { r.offsetBy(dx: place.minX, dy: place.minY) }
    public func convertFromScreen(_ r: NSRect) -> NSRect { r.offsetBy(dx: -place.minX, dy: -place.minY) }
    public func performDrag(with e: NSEvent) { back.drag() }
    public func standardWindowButton(_ b: ButtonType) -> NSView? { nil }
    public func setFrameAutosaveName(_ n: String) -> Bool { true }
    public func setAccessibilityLabel(_ s: String?) {}
    public static func windowNumber(at p: NSPoint, belowWindowWithWindowNumber n: Int) -> Int { all.last { $0.isVisible && $0.frame.contains(p) && !$0.ignoresMouseEvents }?.windowNumber ?? 0 }
    public static let willCloseNotification = Notification.Name("NSWindowWillClose"), didBecomeKeyNotification = Notification.Name("NSWindowDidBecomeKey"), didResignKeyNotification = Notification.Name("NSWindowDidResignKey"), didMoveNotification = Notification.Name("NSWindowDidMove"), didResizeNotification = Notification.Name("NSWindowDidResize"), didChangeOcclusionStateNotification = Notification.Name("NSWindowOcclusion"), didChangeScreenNotification = Notification.Name("NSWindowScreen"), didEndLiveResizeNotification = Notification.Name("NSWindowEndResize")

    func _dirty() { if isVisible { back.dirty() } }
    private var laying = false
    func _relayout() { guard isVisible, !laying else { return }; laying = true; _Platform.soon { [weak self] in guard let self else { return }; laying = false; contentView?._layoutIfAsked(); _dirty() } }
    /// Draws a frame. True when there is another to come.
    public func _paint(_ pen: Pen) -> Bool {
        if let c = backgroundColor, c.rgba.a > 0.01 { let r = NSRect(origin: .zero, size: place.size); pen.fill(Path(r), Paint(c.rgba), in: r, eo: false) }
        pen.alpha = alphaValue
        pen.save(); pen.move(.init(x: 0, y: strip)); contentView?._draw(pen); pen.restore()
        if styleMask.contains(.titled) { titleBar.draw(pen, place.width, titleVisibility == .visible) }
        return pen.moving
    }
    /// The system gave the keyboard to this window, or took it.
    public func _key(_ on: Bool) {
        guard on != isKeyWindow else { return }
        if on { for w in Self.all where w !== self && w.isKeyWindow { w._key(false) } }
        isKeyWindow = on
        if on { becomeKey(); contentView?._tracked { if let h = $0 as? any _Hosts { _askFocus(h._host) } } } else { resignKey(); (firstResponder as? FieldEditor)?.field?.focus(false); firstResponder = nil }
    }
    func _drag() { back.drag() }
    var helpShown: ((String, CGRect)?) -> Void = { _ in }
    private var helped: String?, helpWork = 0
    func _help(_ h: (String, CGRect)?) {
        guard h?.0 != helped else { return }
        helped = h?.0; helpWork += 1
        let n = helpWork
        _Platform.tip(nil, .zero)
        guard let h, !h.0.isEmpty else { return }
        _Platform.later(0.7) { [weak self] in guard let self, helpWork == n, isVisible else { return }; _Platform.tip(h.0, NSEvent.mouseLocation) }
    }

    // Focus
    @discardableResult open func makeFirstResponder(_ r: NSResponder?) -> Bool {
        guard r !== firstResponder else { return true }
        let old = firstResponder
        firstResponder = r
        (old as? FieldEditor)?.field?.focus(false); _ = old?.resignFirstResponder()
        (r as? FieldEditor)?.field?.focus(true); _ = r?.becomeFirstResponder()
        _Platform.typing((r as? FieldEditor)?.field)
        return true
    }
    func _focus(_ f: FieldNode?, at p: CGPoint, clicks: Int) { guard let f else { return }; if canBecomeKey, !isKeyWindow { makeKey() }; makeFirstResponder(f.editor); f.click(p, clicks); drags = f }
    private weak var drags: FieldNode?
    func _askFocus(_ h: ViewHost) {
        guard isKeyWindow else { return }
        var want: FieldNode?
        h.node.each { if let f = $0 as? FieldNode, f.wantsFocus { want = f } }
        if let want { makeFirstResponder(want.editor) } else if let f = (firstResponder as? FieldEditor)?.field, f.host === h { makeFirstResponder(nil) }
    }

    // Events, from the system
    private weak var pressed: NSView?
    func _route(_ e: NSEvent) {
        e.window = self
        switch e.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            _help(nil)
            if styleMask.contains(.titled), e.type == .leftMouseDown, titleBar.press(e, place.size, contentView) { return }
            guard let v = contentView, let hit = v.hitTest(e.locationInWindow) else { return }
            if e.type == .leftMouseDown { pressed = hit; if canBecomeKey, !isKeyWindow, !styleMask.contains(.nonactivatingPanel) { makeKey() }; hit.mouseDown(with: e) } else if e.type == .rightMouseDown { hit.rightMouseDown(with: e) } else { hit.otherMouseDown(with: e) }
        case .leftMouseDragged: if let f = drags { f.click(f.host.view?.convert(e.locationInWindow, from: nil) ?? .zero, 1, drag: true) }; pressed?.mouseDragged(with: e)
        case .leftMouseUp: drags = nil; let p = pressed; pressed = nil; p?.mouseUp(with: e); hover(e)
        case .mouseMoved: hover(e)
        case .mouseExited: leave()
        case .scrollWheel: contentView?.hitTest(e.locationInWindow)?.scrollWheel(with: e)
        case .keyDown: _ = keyed(e)
        default: break
        }
    }
    /// Whether there is anything at a place, from the bottom left.
    func _solid(_ p: NSPoint) -> Bool { !ignoresMouseEvents && (styleMask.contains(.titled) || isOpaque || (backgroundColor?.rgba.a ?? 0) > 0.02 || contentView?.hitTest(p) != nil) }
    private func hover(_ e: NSEvent) {
        if styleMask.contains(.titled) { titleBar.hover(e.locationInWindow, place.height) }
        let hit = contentView?.hitTest(e.locationInWindow)
        contentView?._tracked { v in
            if let h = v as? any _Hosts { h._pointer.hover(hit === v ? v.convert(e.locationInWindow, from: nil) : nil); h._host.node.each { if let n = $0 as? NativeNode { n.view._tracked { self.track($0, e) } } } }
            track(v, e)
            if v === hit { v.mouseMoved(with: e) }
        }
    }
    private func track(_ v: NSView, _ e: NSEvent) {
        for a in v.trackingAreas {
            let r = a.options.contains(.inVisibleRect) || a.rect.isEmpty ? v.bounds : a.rect, now = !v.isHidden && r.contains(v.convert(e.locationInWindow, from: nil))
            guard now != a.inside else { if now, a.options.contains(.mouseMoved) { (a.owner as? NSResponder)?.mouseMoved(with: e) }; continue }
            a.inside = now
            let m = NSEvent(now ? .mouseEntered : .mouseExited); (m.locationInWindow, m.window, m.trackingArea, m.modifierFlags) = (e.locationInWindow, self, a, e.modifierFlags)
            if now { (a.owner as? NSResponder)?.mouseEntered(with: m) } else { (a.owner as? NSResponder)?.mouseExited(with: m) }
        }
    }
    private func leave() { _help(nil); let e = NSEvent(.mouseMoved); e.locationInWindow = .init(x: -1e6, y: -1e6); e.window = self; hover(e) }

    /// Shortcuts first, then whoever asked for keys, then the field being typed in.
    private func keyed(_ e: NSEvent) -> Bool {
        if performKeyEquivalent(with: e) { return true }
        let field = (firstResponder as? FieldEditor)?.field
        let k = KeyPress(phase: e.isARepeat ? .repeat : .down, key: .init(e._key ?? "\0"), characters: e.characters ?? "", modifiers: e.mods)
        var tookIt = false
        contentView?._tracked { v in
            guard !tookIt, !v.isHidden, let h = v as? any _Hosts else { return }
            var list: [KeyNode] = []
            // The ones around the field being typed in come first, from the inside out.
            if let field, field.host === h._host { var n: Node? = field; while let c = n { if let c = c as? KeyNode { list.append(c) }; n = c.parent } }
            h._host.node.each { if let c = $0 as? KeyNode, !list.contains(where: { $0 === c }) { list.append(c) } }
            for n in list where n.on {
                if let s = n.shortcut, s.key == k.key || String(s.key.character).lowercased() == String(k.key.character).lowercased(), s.modifiers == k.modifiers.subtracting([.capsLock, .numericPad]) { n.act?(); tookIt = true; return }
                if n.wants?(k) == true, n.press?(k) == .handled { tookIt = true; return }
            }
        }
        if tookIt { return true }
        if let field, field.key(e) { return true }
        if e.keyCode == 53 { cancelOperation(nil); return true }
        firstResponder?.keyDown(with: e)
        return false
    }
}
extension NSView { func _layoutIfAsked() { if needsLayout { layoutSubtreeIfNeeded() } else { subviews.forEach { $0._layoutIfAsked() } } } }
extension NSEvent {
    var _key: Character? {
        switch keyCode { case 126: "\u{F700}"; case 125: "\u{F701}"; case 123: "\u{F702}"; case 124: "\u{F703}"; case 53: "\u{1B}"; case 51: "\u{7F}"; case 117: "\u{F728}"; case 115: "\u{F729}"; case 119: "\u{F72B}"; case 116: "\u{F72C}"; case 121: "\u{F72D}"; case 36, 76: "\r"; case 48: "\t"; case 49: " "; default: charactersIgnoringModifiers?.first }
    }
}
public protocol NSWindowDelegate: AnyObject { func windowWillClose(_ n: Notification); func windowShouldClose(_ w: NSWindow) -> Bool; func windowDidResize(_ n: Notification); func windowDidMove(_ n: Notification); func windowDidBecomeKey(_ n: Notification); func windowDidResignKey(_ n: Notification); func windowWillResize(_ w: NSWindow, to s: NSSize) -> NSSize }
extension NSWindowDelegate { public func windowWillClose(_ n: Notification) {}; public func windowShouldClose(_ w: NSWindow) -> Bool { true }; public func windowDidResize(_ n: Notification) {}; public func windowDidMove(_ n: Notification) {}; public func windowDidBecomeKey(_ n: Notification) {}; public func windowDidResignKey(_ n: Notification) {}; public func windowWillResize(_ w: NSWindow, to s: NSSize) -> NSSize { s } }
open class NSPanel: NSWindow {}

/// The top of a window: its three buttons, its name, and somewhere to hold it by.
private final class WindowBar {
    static let tall: CGFloat = 32
    private unowned let window: NSWindow
    private var over = false, down: Int?
    init(_ w: NSWindow) { window = w }
    private func box(_ i: Int) -> CGRect { CGRect(x: 9 + 23 * CGFloat(i), y: 9, width: 14, height: 14) }
    private func on(_ i: Int) -> Bool { window.styleMask.contains([.closable, .miniaturizable, .resizable][i]) }
    func draw(_ pen: Pen, _ w: CGFloat, _ named: Bool) {
        if named, !window.title.isEmpty {
            let t = TextCache.layout([TextRun(text: window.title, font: NSFont.systemFont(ofSize: 13, weight: .bold).resolved, color: nil)], TextShape(width: max(0, w - 180), lines: 1, align: .center, cut: .tail, spacing: 0))
            pen.save(); pen.move(.init(x: 87, y: (Self.tall - t.size.height) / 2)); pen.text(t, Paint(.init(1, 1, 1, window.isKeyWindow ? 0.85 : 0.4))); pen.restore()
        }
        let lit = window.isKeyWindow || over
        for (i, c) in [RGBA(1, 0.373, 0.341), RGBA(0.996, 0.737, 0.18), RGBA(0.157, 0.784, 0.251)].enumerated() {
            let r = box(i)
            pen.fill(Path(ellipseIn: r), Paint(lit && on(i) ? down == i ? RGBA(c.r * 0.75, c.g * 0.75, c.b * 0.75) : c : RGBA(1, 1, 1, 0.2)), in: r, eo: false)
            guard over, on(i) else { continue }
            var p = Path(); let m = CGPoint(x: r.midX, y: r.midY), a: CGFloat = 2.8, ink = Paint(RGBA(0, 0, 0, 0.55))
            switch i {
            case 0: p.move(to: .init(x: m.x - a, y: m.y - a)); p.addLine(to: .init(x: m.x + a, y: m.y + a)); p.move(to: .init(x: m.x + a, y: m.y - a)); p.addLine(to: .init(x: m.x - a, y: m.y + a))
            case 1: p.move(to: .init(x: m.x - 3.6, y: m.y)); p.addLine(to: .init(x: m.x + 3.6, y: m.y))
            default:
                p.addLines([.init(x: m.x - 3.1, y: m.y - 1.6), .init(x: m.x - 3.1, y: m.y + 3.1), .init(x: m.x + 1.6, y: m.y + 3.1)]); p.closeSubpath()
                p.addLines([.init(x: m.x + 3.1, y: m.y + 1.6), .init(x: m.x + 3.1, y: m.y - 3.1), .init(x: m.x - 1.6, y: m.y - 3.1)]); p.closeSubpath()
                pen.fill(p, ink, in: r, eo: false); continue
            }
            pen.stroke(p, StrokeStyle(lineWidth: 1.3, lineCap: .round), ink, in: r)
        }
    }
    func hover(_ p: NSPoint, _ h: CGFloat) { let now = CGRect(x: 4, y: 4, width: 70, height: 24).contains(CGPoint(x: p.x, y: h - p.y)); if now != over { over = now; window._dirty() } }
    /// Takes a press on a button, or on the bar where nothing else is.
    func press(_ e: NSEvent, _ s: CGSize, _ content: NSView?) -> Bool {
        let p = CGPoint(x: e.locationInWindow.x, y: s.height - e.locationInWindow.y)
        guard p.y < Self.tall else { return false }
        if let i = (0..<3).first(where: { box($0).insetBy(dx: -4, dy: -4).contains(p) }) {
            if on(i) { switch i { case 0: window.performClose(nil); case 1: window.miniaturize(nil); default: window.back.size("zoom") } }
            return true
        }
        if window.styleMask.contains(.fullSizeContentView), let h = content?.hitTest(e.locationInWindow) as? any _Hosts, h._host.hit(h.convert(e.locationInWindow, from: nil)).contains(where: { $0 is GestureNode || $0 is FieldNode || $0 is NativeNode }) { return false }
        if e.clickCount == 2 { window.back.size("zoom") } else { window.back.drag() }
        return true
    }
}

public final class NSScreen: NSObject {
    nonisolated(unsafe) static var list: [NSScreen] = [NSScreen(frame: .init(x: 0, y: 0, width: 1440, height: 900), visible: .init(x: 0, y: 48, width: 1440, height: 852), scale: 1, id: 1, name: "Display")]
    public static var screens: [NSScreen] { list }
    public static var main: NSScreen? { list.first { $0.frame.contains(NSEvent.mouseLocation) } ?? list.first }
    public let frame: NSRect, visibleFrame: NSRect, backingScaleFactor: CGFloat, localizedName: String
    nonisolated let id: UInt32
    init(frame: NSRect, visible: NSRect, scale: CGFloat, id: UInt32, name: String, hertz: Int = 60, builtin: Bool = false) { (self.frame, visibleFrame, backingScaleFactor, self.id, localizedName, maximumFramesPerSecond, self.builtin) = (frame, visible, scale, id, name, hertz, builtin) }
    public var safeAreaInsets: NSEdgeInsets { .init() }
    public var auxiliaryTopLeftArea: NSRect? { nil }
    public var auxiliaryTopRightArea: NSRect? { nil }
    public let maximumFramesPerSecond: Int, builtin: Bool
    public var deviceDescription: [NSDeviceDescriptionKey: Any] { [.init("NSScreenNumber"): NSNumber(value: id)] }
    nonisolated public override func isEqual(_ o: Any?) -> Bool { (o as? NSScreen)?.id == id }
    nonisolated public override var hash: Int { Int(id) }
}
public struct NSEdgeInsets: Equatable, Sendable { public var top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0; public init() {}; public init(top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat) { (self.top, self.left, self.bottom, self.right) = (top, left, bottom, right) } }
public struct NSDeviceDescriptionKey: Hashable, Sendable { let raw: String; public init(_ s: String) { raw = s }; public init(rawValue: String) { raw = rawValue } }

public func CACurrentMediaTime() -> CFTimeInterval { _Platform.clock() }
#if !canImport(Darwin)
public struct NSKeyValueObservingOptions: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }; public static let new = Self(rawValue: 1), old = Self(rawValue: 2), initial = Self(rawValue: 4) }
public typealias CFTimeInterval = Double
public struct Selector: Hashable, Sendable { let name: String; public init(_ s: String) { name = s } }
#endif
public final class NSHapticFeedbackManager { public enum FeedbackPattern: Sendable { case generic, alignment, levelChange }; public enum PerformanceTime: Sendable { case `default`, now, drawCompleted }; public static let defaultPerformer = NSHapticFeedbackManager(); public func perform(_ p: FeedbackPattern, performanceTime: PerformanceTime) {} }
