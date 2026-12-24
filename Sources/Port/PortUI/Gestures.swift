// Presses, drags and hovering. The innermost thing under the pointer is asked first.

public struct EventModifiers: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let capsLock = Self(rawValue: 1), shift = Self(rawValue: 2), control = Self(rawValue: 4), option = Self(rawValue: 8), command = Self(rawValue: 16), numericPad = Self(rawValue: 32), all: Self = [.capsLock, .shift, .control, .option, .command, .numericPad]
}

/// One press as a gesture sees it.
struct Press0 { var start: CGPoint, now: CGPoint, time: Date, speed: CGSize, clicks: Int, mods: EventModifiers }

/// Follows one press. Says when it is sure the press is its own.
class Recognizer {
    enum State { case waiting, mine, failed, done }
    var state = State.waiting
    weak var node: Node?
    func down(_ p: Press0) {}
    func moved(_ p: Press0) {}
    func up(_ p: Press0) {}
    func cancel() { state = .failed }
}

public protocol Gesture<Value> { associatedtype Value; associatedtype Body: Gesture; var body: Body { get }; func _make(_ on: _Handlers<Value>) -> _Recognizer }
extension Never: Gesture { public typealias Value = Never }
extension Gesture { public func _make(_ on: _Handlers<Value>) -> _Recognizer { fatalError() } }
extension Gesture where Body == Never { public var body: Never { fatalError() } }
public struct _Recognizer { let r: Recognizer }
public struct _Handlers<V> { var changed: [(V) -> Void] = [], ended: [(V) -> Void] = [], updating: [(V?) -> Void] = []; public init() {}
    func change(_ v: V) { updating.forEach { $0(v) }; changed.forEach { $0(v) } }
    func end(_ v: V) { ended.forEach { $0(v) }; updating.forEach { $0(nil) } }
    func stop() { updating.forEach { $0(nil) } }
}

public struct DragGesture: Gesture {
    public struct Value: Equatable, Sendable {
        public var time: Date, location: CGPoint, startLocation: CGPoint, velocity: CGSize
        public var translation: CGSize { .init(width: location.x - startLocation.x, height: location.y - startLocation.y) }
        public var predictedEndTranslation: CGSize { .init(width: translation.width + velocity.width * 0.25, height: translation.height + velocity.height * 0.25) }
        public var predictedEndLocation: CGPoint { .init(x: startLocation.x + predictedEndTranslation.width, y: startLocation.y + predictedEndTranslation.height) }
    }
    public typealias Body = Never
    let least: CGFloat, space: CoordinateSpace
    public init(minimumDistance: CGFloat = 10, coordinateSpace: CoordinateSpace = .local) { (least, space) = (minimumDistance, coordinateSpace) }
    public func _make(_ on: _Handlers<Value>) -> _Recognizer { .init(r: Drag(least, space, on)) }
    private final class Drag: Recognizer {
        let least: CGFloat, space: CoordinateSpace, on: _Handlers<Value>
        init(_ l: CGFloat, _ s: CoordinateSpace, _ h: _Handlers<Value>) { (least, space, on) = (l, s, h) }
        private func value(_ p: Press0) -> Value { guard let node else { return .init(time: p.time, location: p.now, startLocation: p.start, velocity: p.speed) }; return .init(time: p.time, location: space.point(p.now, node), startLocation: space.point(p.start, node), velocity: p.speed) }
        override func down(_ p: Press0) { if least <= 0 { state = .mine; on.change(value(p)) } }
        override func moved(_ p: Press0) {
            if state == .waiting { guard hypot(p.now.x - p.start.x, p.now.y - p.start.y) >= least else { return }; state = .mine }
            if state == .mine { on.change(value(p)) }
        }
        override func up(_ p: Press0) { if state == .mine { on.end(value(p)); state = .done } else { state = .failed } }
        override func cancel() { if state == .mine { on.stop() }; state = .failed }
    }
}
public struct TapGesture: Gesture {
    public typealias Body = Never; public typealias Value = Void
    let count: Int
    public init(count: Int = 1) { self.count = count }
    public func _make(_ on: _Handlers<Void>) -> _Recognizer { .init(r: Tap(count) { _ in on.end(()) }) }
}
public struct SpatialTapGesture: Gesture {
    public struct Value: Equatable, Sendable { public var location: CGPoint }
    public typealias Body = Never
    let count: Int, space: CoordinateSpace
    public init(count: Int = 1, coordinateSpace: CoordinateSpace = .local) { (self.count, space) = (count, coordinateSpace) }
    public func _make(_ on: _Handlers<Value>) -> _Recognizer { let s = space; var t: Tap!; t = Tap(count) { p in on.end(.init(location: t.node.map { s.point(p.now, $0) } ?? p.now)) }; return .init(r: t) }
}
final class Tap: Recognizer {
    let count: Int, act: (Press0) -> Void
    init(_ n: Int, _ a: @escaping (Press0) -> Void) { (count, act) = (n, a) }
    override func moved(_ p: Press0) { if hypot(p.now.x - p.start.x, p.now.y - p.start.y) > 12 { state = .failed } }
    override func up(_ p: Press0) { guard state == .waiting, p.clicks == count || count == 1 && p.clicks > 0 else { state = .failed; return }; state = .done; act(p) }
}
public struct LongPressGesture: Gesture {
    public typealias Body = Never; public typealias Value = Bool
    let least: Double
    public init(minimumDuration: Double = 0.5, maximumDistance: CGFloat = 10) { least = minimumDuration }
    public func _make(_ on: _Handlers<Bool>) -> _Recognizer { .init(r: Hold(least, on)) }
    private final class Hold: Recognizer {
        let least: Double, on: _Handlers<Bool>; var work: DispatchWorkItem?
        init(_ l: Double, _ h: _Handlers<Bool>) { (least, on) = (l, h) }
        override func down(_ p: Press0) { on.change(true); let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { guard let self, self.state == .waiting else { return }; self.state = .mine; self.on.end(true) } }; work = w; DispatchQueue.main.asyncAfter(deadline: .now() + least, execute: w) }
        override func moved(_ p: Press0) { if state == .waiting, hypot(p.now.x - p.start.x, p.now.y - p.start.y) > 10 { cancel() } }
        override func up(_ p: Press0) { work?.cancel(); if state == .waiting { on.stop(); state = .failed } else { state = .done } }
        override func cancel() { work?.cancel(); on.stop(); state = .failed }
    }
}
/// Moves the window it is in.
public struct WindowDragGesture: Gesture {
    public struct Value: Equatable, Sendable {}
    public typealias Body = Never
    public init() {}
    public func _make(_ on: _Handlers<Value>) -> _Recognizer { .init(r: Mover()) }
    private final class Mover: Recognizer { override func moved(_ p: Press0) { if state == .waiting, hypot(p.now.x - p.start.x, p.now.y - p.start.y) > 3 { state = .mine; node?.host.view?.window?._drag() } } }
}

public struct _ChangedGesture<G: Gesture>: Gesture {
    public typealias Value = G.Value; public typealias Body = Never
    let base: G, add: (inout _Handlers<G.Value>) -> Void
    public func _make(_ on: _Handlers<Value>) -> _Recognizer { var h = on; add(&h); return make(base, h) }
}
public struct _MappedGesture<G: Gesture, V>: Gesture {
    public typealias Value = V; public typealias Body = Never
    let base: G, map: (G.Value) -> V
    public func _make(_ on: _Handlers<V>) -> _Recognizer { var h = _Handlers<G.Value>(); let map = map; h.changed = [{ on.change(map($0)) }]; h.ended = [{ on.end(map($0)) }]; h.updating = [{ if $0 == nil { on.stop() } }]; return make(base, h) }
}
private func make<G: Gesture>(_ g: G, _ h: _Handlers<G.Value>) -> _Recognizer { if G.Body.self == Never.self { return g._make(h) }; return makeBody(g.body, h) }
private func makeBody<B: Gesture, V>(_ b: B, _ h: _Handlers<V>) -> _Recognizer { make(b, h as! _Handlers<B.Value>) }
extension Gesture {
    public func onChanged(_ f: @escaping (Value) -> Void) -> _ChangedGesture<Self> { .init(base: self) { $0.changed.append(f) } }
    public func onEnded(_ f: @escaping (Value) -> Void) -> _ChangedGesture<Self> { .init(base: self) { $0.ended.append(f) } }
    public func updating<S>(_ s: GestureState<S>, body: @escaping (Value, inout S, inout Transaction) -> Void) -> _ChangedGesture<Self> {
        .init(base: self) { h in h.updating.append { v in guard let box = s.box else { return }; var t = Transaction(); if let v { var now = box.value; body(v, &now, &t); box.set(now, t) } else { box.set(box.reset, t) } } }
    }
    public func map<T>(_ f: @escaping (Value) -> T) -> _MappedGesture<Self, T> { .init(base: self, map: f) }
}

public struct GestureMask: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let none = Self([]), gesture = Self(rawValue: 1), subviews = Self(rawValue: 2), all: Self = [.gesture, .subviews] }
final class GestureNode: Node {
    enum Rank { case normal, high, alongside }
    var rank = Rank.normal, on = true
    var make: (() -> Recognizer)!
}
extension View {
    private func gestures<G: Gesture>(_ g: G, _ rank: GestureNode.Rank, _ on: Bool) -> some View {
        Around(content: self, make: GestureNode.init) { n, c, _ in n.rank = rank; n.on = on; n.make = { PortUI_make(g) } }
    }
    public func gesture<G: Gesture>(_ g: G, including m: GestureMask = .all) -> some View { gestures(g, .normal, m.contains(.gesture)) }
    public func gesture<G: Gesture>(_ g: G, isEnabled: Bool) -> some View { gestures(g, .normal, isEnabled) }
    public func gesture<G: Gesture>(_ g: G?) -> some View { Around(content: self, make: GestureNode.init) { n, _, _ in n.on = g != nil; if let g { n.make = { PortUI_make(g) } } } }
    public func highPriorityGesture<G: Gesture>(_ g: G, including m: GestureMask = .all) -> some View { gestures(g, .high, m.contains(.gesture)) }
    public func simultaneousGesture<G: Gesture>(_ g: G, including m: GestureMask = .all) -> some View { gestures(g, .alongside, m.contains(.gesture)) }
    public func onTapGesture(count: Int = 1, perform f: @escaping () -> Void) -> some View { gesture(TapGesture(count: count).onEnded { f() }) }
    public func onLongPressGesture(minimumDuration: Double = 0.5, maximumDistance: CGFloat = 10, perform f: @escaping () -> Void, onPressingChanged: ((Bool) -> Void)? = nil) -> some View { gesture(LongPressGesture(minimumDuration: minimumDuration).onEnded { _ in f() }) }
    public func onHover(perform f: @escaping (Bool) -> Void) -> some View { Around(content: self, make: HoverNode.init) { n, _, _ in n.act = f } }
    public func onContinuousHover(coordinateSpace: CoordinateSpace = .local, perform f: @escaping (HoverPhase) -> Void) -> some View {
        Around(content: self, make: HoverNode.init) { n, _, _ in n.moved = { [weak n] p in guard let n else { return }; f(p.map { .active(coordinateSpace.point($0, n)) } ?? .ended) } }
    }
    public func pointerStyle(_ s: PointerStyle?) -> some View { Around(content: self, make: CursorNode.init) { n, _, _ in n.style = s } }
}
func PortUI_make<G: Gesture>(_ g: G) -> Recognizer { make(g, _Handlers()).r }
public enum HoverPhase: Equatable, Sendable { case active(CGPoint), ended }
final class HoverNode: Node { var act: ((Bool) -> Void)?, moved: ((CGPoint?) -> Void)?, over = false }
final class CursorNode: Node { var style: PointerStyle? }
public struct PointerStyle: Hashable, Sendable {
    public enum FrameResizePosition: Hashable, Sendable { case top, leading, bottom, trailing, topLeading, topTrailing, bottomLeading, bottomTrailing }
    enum Kind: Hashable { case arrow, link, text, grab, grabbing, across, upDown, slant, slantBack }
    let kind: Kind
    public static let `default` = Self(kind: .arrow), link = Self(kind: .link), horizontalText = Self(kind: .text), grabIdle = Self(kind: .grab), grabActive = Self(kind: .grabbing), columnResize = Self(kind: .across), rowResize = Self(kind: .upDown)
    public static func frameResize(position p: FrameResizePosition) -> Self { switch p { case .top, .bottom: Self(kind: .upDown); case .leading, .trailing: Self(kind: .across); case .topLeading, .bottomTrailing: Self(kind: .slant); default: Self(kind: .slantBack) } }
}

// MARK: Following the pointer

/// Turns the pointer's comings and goings into gestures, hovers and presses on native views.
final class Pointer {
    unowned let host: ViewHost
    private var live: [(r: Recognizer, rank: GestureNode.Rank)] = []
    private var press: Press0?, trail: [(CGPoint, Double)] = []
    private(set) var hovered: [HoverNode] = []
    private var native: NativeNode?, carried: DragNode?
    init(_ h: ViewHost) { host = h }
    var isDown: Bool { press != nil }

    /// Returns false when there is nothing there to press.
    func down(_ p: CGPoint, clicks: Int, mods: EventModifiers, event: NSEvent) -> Bool {
        cancel()
        let chain = host.hit(p)
        guard !chain.isEmpty else { return false }
        host.view?.window?._focus(chain.first { $0 is FieldNode } as? FieldNode, at: p, clicks: clicks)
        if let n = chain.first(where: { $0 is NativeNode }) as? NativeNode, n.takesMouse(p) { native = n; n.send(.down, event); return true }
        let start = Press0(start: p, now: p, time: .now, speed: .zero, clicks: clicks, mods: mods)
        press = start; trail = [(p, _Platform.clock())]; carried = chain.first { ($0 as? DragNode)?.make != nil } as? DragNode
        let nodes = chain.compactMap { $0 as? GestureNode }.filter { $0.on && $0.env.isEnabled }
        // Whatever claims priority is asked before the things inside it.
        for n in nodes.filter({ $0.rank == .high }).reversed() + nodes.filter({ $0.rank != .high }) { let r = n.make(); r.node = n; live.append((r, n.rank)) }
        for (r, _) in live { r.down(start) }
        settle()
        return true
    }
    func moved(_ p: CGPoint, event: NSEvent) {
        if let native { native.send(.drag, event); return }
        guard var s = press else { return }
        let t = _Platform.clock()
        trail.append((p, t)); trail.removeAll { t - $0.1 > 0.1 }
        if let a = trail.first, t - a.1 > 0.005 { s.speed = .init(width: (p.x - a.0.x) / (t - a.1), height: (p.y - a.0.y) / (t - a.1)) }
        s.now = p; s.time = .now; press = s
        // Pulled off its place, it is dragged as any file is, and the press is over.
        if let d = carried, hypot(p.x - s.start.x, p.y - s.start.y) > 4, !live.contains(where: { $0.r.state == .mine && $0.rank != .alongside }) { carried = nil; cancel(); if let g = d.make?() { Dropping.begin(g) }; return }
        for (r, _) in live where r.state == .waiting || r.state == .mine { r.moved(s); settle() }
    }
    func up(_ p: CGPoint, event: NSEvent) {
        if let n = native { native = nil; n.send(.up, event); return }
        guard var s = press else { return }
        s.now = p; s.time = .now
        press = nil
        let list = live
        for (r, rank) in list where r.state == .waiting || r.state == .mine {
            r.up(s)
            if r.state == .done, rank != .alongside { for (o, k) in list where o !== r && k != .alongside && (o.state == .waiting || o.state == .mine) { o.cancel() } }
        }
        live = []
    }
    func cancel() { live.forEach { if $0.r.state == .waiting || $0.r.state == .mine { $0.r.cancel() } }; live = []; press = nil }
    /// The first to be sure takes the press from the others, except those that go alongside, and those with priority that are
    /// still making up their mind: a button is sure at once, and a pull that comes before it can only be told by moving.
    private func settle() {
        guard let winner = live.first(where: { $0.rank != .alongside && $0.r.state == .mine }) else { return }
        for (r, k) in live where r !== winner.r && k != .alongside && (r.state == .waiting && (k != .high || winner.rank == .high) || r.state == .mine) { r.cancel() }
    }

    func hover(_ p: CGPoint?) {
        let chain = p.map(host.hit) ?? [], now = chain.compactMap { $0 as? HoverNode }
        for n in hovered where !now.contains(where: { $0 === n }) { n.over = false; n.act?(false); n.moved?(nil) }
        for n in now { if !n.over { n.over = true; n.act?(true) }; if let p { n.moved?(p) } }
        hovered = now
        if press == nil { _Platform.cursor(chain.contains { $0 is FieldNode } ? .init(kind: .text) : (chain.first { $0 is CursorNode } as? CursorNode)?.style ?? chain.lazy.compactMap { ($0 as? NativeNode)?.view.cursorHere }.first) }
        host.view?.window?._help((chain.first { $0 is HelpNode } as? HelpNode).map { ($0.text, $0.globalFrame) })
    }
    func scroll(_ p: CGPoint, _ d: CGSize, event: NSEvent) -> Bool {
        let chain = host.hit(p)
        for n in chain {
            if let n = n as? NativeNode, n.takesScroll { n.send(.scroll, event); return true }
            if let s = n as? ScrollNode, s.scroll(by: d, event) { return true }
        }
        return false
    }
}
