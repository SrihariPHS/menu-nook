// What a view tree comes to: boxes with a place and a size, which measure, draw and find what is under the pointer.

/// One box. Where it belongs changes at once; where it is seen follows, if something asked for the change to be animated.
class Node {
    unowned let host: ViewHost
    weak var parent: Node?
    var children: [Node] = [] { didSet { for c in children { c.parent = self } } }
    /// Drawn while they leave, though nothing makes room for them any more.
    var ghosts: [Node] = []
    var rowID: AnyHashable?, viewID: AnyHashable?, tag: AnyHashable?
    var env = EnvironmentValues()
    init(_ h: ViewHost) { host = h }

    // MARK: Measuring
    private var measured: [ProposedViewSize: CGSize] = [:], measuredIn = -1
    final func size(_ p: ProposedViewSize) -> CGSize {
        if measuredIn != host.pass { measured.removeAll(keepingCapacity: true); measuredIn = host.pass }
        if let s = measured[p] { return s }
        let s = fit(p)
        measured[p] = s
        return s
    }
    func fit(_ p: ProposedViewSize) -> CGSize { children.first?.size(p) ?? .zero }
    var priority: Double { children.first?.priority ?? 0 }
    var z: Double { children.first?.z ?? 0 }
    /// Spacers and the like only take room along the stack they are in.
    var isSpacer: Bool { children.count == 1 && children[0].isSpacer }
    /// How far down the first or last line of text sits.
    func baseline(_ last: Bool, _ p: ProposedViewSize) -> CGFloat? { children.first?.baseline(last, p) }
    func guide(_ h: HorizontalAlignment, _ p: ProposedViewSize) -> CGFloat { custom(h, p) ?? h.value(size(p)) }
    func guide(_ v: VerticalAlignment, _ p: ProposedViewSize) -> CGFloat { custom(v, p) ?? { switch v { case .firstTextBaseline: baseline(false, p) ?? size(p).height; case .lastTextBaseline: baseline(true, p) ?? size(p).height; default: v.value(size(p)) } }() }
    func custom(_ h: HorizontalAlignment, _ p: ProposedViewSize) -> CGFloat? { nil }
    func custom(_ v: VerticalAlignment, _ p: ProposedViewSize) -> CGFloat? { nil }
    func layoutValue(_ k: ObjectIdentifier) -> Any? { children.count == 1 ? children[0].layoutValue(k) : nil }

    // MARK: Placing
    private(set) var origin = CGPoint.zero, size = CGSize.zero, proposal = ProposedViewSize.unspecified
    private var at = Moving(CGPoint.zero), span = Moving(CGSize.zero)
    private(set) var placed = false
    private var tx: Transaction?, txPass = -1
    func mark(_ t: Transaction, _ pass: Int) { (tx, txPass) = (t, pass) }
    var transaction: Transaction { txPass == host.pass ? tx! : host.tx }

    final func put(_ o: CGPoint, _ p: ProposedViewSize, fixed: CGSize? = nil) {
        let s = fixed ?? size(p), o = CGPoint(x: host.snap(o.x), y: host.snap(o.y))
        let a = placed ? transaction.animation : nil
        at.go(o, a, host.now); span.go(s, a, host.now)
        (origin, size, proposal, placed) = (o, s, p, true)
        arrange(p)
    }
    /// Gives each child its place.
    func arrange(_ p: ProposedViewSize) { for c in children { c.put(.zero, p) } }
    var bounds: CGRect { CGRect(origin: .zero, size: size) }
    /// Comes in from where something else was.
    func fly(from r: CGRect, _ a: Animation) { at.arrive(from: r.origin, a, host.now); span.arrive(from: r.size, a, host.now) }

    func globalPoint(_ p: CGPoint) -> CGPoint { var n: Node? = self, q = p; while let c = n { q = c.outward(q); q = q + c.origin; n = c.parent }; return q }
    func localPoint(_ g: CGPoint) -> CGPoint { var chain: [Node] = []; var n: Node? = self; while let c = n { chain.append(c); n = c.parent }; var q = g; for c in chain.reversed() { q = c.inward(q - c.origin) }; return q }
    var globalFrame: CGRect { let a = globalPoint(.zero), b = globalPoint(CGPoint(x: size.width, y: size.height)); return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y)) }
    /// From inside this to where its parent sees it, and back: for things that scale, turn, move or scroll their content.
    func outward(_ p: CGPoint) -> CGPoint { p }
    func inward(_ p: CGPoint) -> CGPoint { p }

    // MARK: Drawing
    /// Fades in or out as a whole when it comes or goes without a transition of its own.
    var fade: Moving<Double>?
    final func draw(_ pen: Pen) {
        let o = at.value(pen.now), s = span.value(pen.now)
        if at.isMoving || span.isMoving { pen.moving = true }
        pen.save(); defer { pen.restore() }
        if o != .zero { pen.move(o) }
        if fade != nil {
            let a = fade!.value(pen.now)
            if fade!.isMoving { pen.moving = true } else if a >= 1 { fade = nil }
            if a <= 0.001 { return }
            if a < 1 { return pen.faded(a, simple: simple) { paint(pen, s) } }
        }
        paint(pen, s)
    }
    func paint(_ pen: Pen, _ s: CGSize) { paintChildren(pen) }
    final func paintChildren(_ pen: Pen) {
        for g in ghosts { g.draw(pen) }
        for c in ordered { c.draw(pen) }
    }
    private var ordered: [Node] {
        guard children.count > 1, children.contains(where: { $0.z != 0 }) else { return children }
        return children.enumerated().sorted { ($0.element.z, $0.offset) < ($1.element.z, $1.offset) }.map(\.element)
    }
    /// One thing drawn once, so making it fainter needs no picture of its own.
    var simple: Bool { ghosts.isEmpty && (children.isEmpty || children.count == 1 && children[0].simple) }

    // MARK: Finding
    /// The boxes under a point, the innermost first. False when nothing here can be pressed.
    func hit(_ p: CGPoint, _ out: inout [Node]) -> Bool {
        for c in ordered.reversed() where c.hit(c.inward(p - c.origin), &out) { out.append(self); return true }
        if solid(p) { out.append(self); return true }
        return false
    }
    /// It is there to be pressed even where its children aren't.
    func solid(_ p: CGPoint) -> Bool { false }
    func each(_ f: (Node) -> Void) { f(self); children.forEach { $0.each(f) } }
    func find<T>(_ f: (Node) -> T?) -> T? { if let t = f(self) { return t }; for c in children { if let t = c.find(f) { return t } }; return nil }
    func up<T>(_ f: (Node) -> T?) -> T? { var n: Node? = self; while let c = n { if let t = f(c) { return t }; n = c.parent }; return nil }
}

// MARK: Elements that own boxes

/// A box with nothing in it that is a view.
struct Leaf<N: Node>: Primitive {
    let make: (ViewHost) -> N, set: (N, _Context, Bool) -> Void
    private final class Slot: _Live<Leaf<N>> {
        let node: N
        override init(_ v: Leaf<N>, _ c: _Context) { node = v.make(c.host); super.init(v, c); node.env = c.env; v.set(node, c, true) }
        override func update(_ v: Leaf<N>, _ c: _Context) { super.update(v, c); node.env = c.env; node.mark(c.tx, host.pass); v.set(node, c, false) }
        override func collect(_ out: inout [Node]) { out.append(node) }
        override func transitions(_ out: inout [Transitioning]) {}
    }
    static func _make(_ v: Self, _ c: _Context) -> _Live<Self> { Slot(v, c) }
}

/// A box that lays out everything its content comes to.
struct Container<C: View, N: Node>: Primitive {
    let content: C
    let make: (ViewHost) -> N, set: (N, _Context, Bool) -> Void
    private final class Slot: Wrapping<Container<C, N>, C> {
        let node: N
        override init(_ v: Container<C, N>, _ c: _Context) {
            node = v.make(c.host)
            super.init(v, c)
            node.env = c.env; v.set(node, c, true)
            var c = c.under(self); c.entering = false
            child = C._make(v.content, c)
        }
        override func update(_ v: Container<C, N>, _ c: _Context) { super.update(v, c); node.env = c.env; node.mark(c.tx, host.pass); v.set(node, c, false); child.update(v.content, c.under(self)) }
        override func settle() { super.settle(); node.children = child.nodes }
        override func collect(_ out: inout [Node]) { out.append(node) }
        override func transitions(_ out: inout [Transitioning]) {}
    }
    static func _make(_ v: Self, _ c: _Context) -> _Live<Self> { Slot(v, c) }
}

/// A box around each thing its content comes to: a frame, padding, an effect.
struct Around<C: View, N: Node>: Primitive {
    let content: C
    let make: (ViewHost) -> N, set: (N, _Context, Bool) -> Void
    private final class Slot: Wrapping<Around<C, N>, C> {
        var boxes: [N] = []
        var last: _Context!
        override init(_ v: Around<C, N>, _ c: _Context) { super.init(v, c); last = c; child = C._make(v.content, c.under(self)) }
        override func update(_ v: Around<C, N>, _ c: _Context) {
            super.update(v, c); last = c
            for b in boxes { b.env = c.env; b.mark(c.tx, host.pass); v.set(b, c, false) }
            child.update(v.content, c.under(self))
        }
        override func settle() {
            super.settle()
            let inner = child.nodes
            if boxes.count == inner.count, zip(boxes, inner).allSatisfy({ $0.children.first === $1 }) { return }
            var old = boxes
            boxes = inner.map { n in
                if let i = old.firstIndex(where: { $0.children.first === n }) { return old.remove(at: i) }
                // One thing swapped for another in the same frame keeps the frame.
                if inner.count == 1, old.count == 1 { let b = old.removeFirst(); b.children = [n]; return b }
                let b = view.make(host)
                b.env = last.env; view.set(b, last, true)
                b.children = [n]
                return b
            }
        }
        override func collect(_ out: inout [Node]) { out += boxes as [Node] }
    }
    static func _make(_ v: Self, _ c: _Context) -> _Live<Self> { Slot(v, c) }
}

/// Two contents, one for the box and one that goes behind it, over it or shapes it.
struct Paired<A: View, B: View, N: Node>: Primitive {
    let first: A, second: B
    let make: (ViewHost) -> N, set: (N, _Context, Bool) -> Void
    private final class Slot: _Live<Paired<A, B, N>> {
        let node: N
        var a: _Live<A>!, b: _Live<B>!
        override init(_ v: Paired, _ c: _Context) {
            node = v.make(c.host); super.init(v, c)
            node.env = c.env; v.set(node, c, true)
            var u = c.under(self)
            a = A._make(v.first, u); u.entering = false; b = B._make(v.second, u)
        }
        override var kids: [Element] { a == nil ? [] : b == nil ? [a] : [a, b] }
        override func update(_ v: Paired, _ c: _Context) { super.update(v, c); node.env = c.env; node.mark(c.tx, host.pass); v.set(node, c, false); a.update(v.first, c.under(self)); b.update(v.second, c.under(self)) }
        override func settle() { super.settle(); let x = a.nodes; (node as! Pairing).main = x.count; node.children = x + b.nodes }
        override func collect(_ out: inout [Node]) { if !a.nodes.isEmpty { out.append(node) } }
        override func transitions(_ out: inout [Transitioning]) { a.transitions(&out) }
    }
    static func _make(_ v: Self, _ c: _Context) -> _Live<Self> { Slot(v, c) }
}
/// The first `main` children are the box; the rest go with it.
class Pairing: Node {
    var main = 1
    var firsts: ArraySlice<Node> { children.prefix(main) }
    var others: ArraySlice<Node> { children.dropFirst(main) }
}

// MARK: The host

/// A tree of views and where it is shown.
public final class ViewHost {
    private(set) var root: Element!
    private var waiting: [ObjectIdentifier: (element: Element, tx: Transaction)] = [:]
    private var scheduled = false, updating = false
    private var after: [() -> Void] = []
    private var each: [ObjectIdentifier: Element] = [:]
    private var arriving: [(Element, Animation)] = []
    private(set) var pass = 0
    private(set) var tx = Transaction()
    var now = _Platform.clock()
    var scale: CGFloat = 1
    var focusAsked = false
    /// Something is different, or is moving, so it should be drawn again.
    public var onDirty: () -> Void = {}
    public var onSize: (CGSize) -> Void = { _ in }
    weak var view: NSView?
    public private(set) var size = CGSize.zero
    var matched: [AnyHashable: (node: Node, rect: CGRect)] = [:]

    public init<V: View>(_ v: V, env: EnvironmentValues = .init()) {
        rootNode = RootNode(self)
        root = V._make(v, _Context(host: self, parent: nil, env: env, tx: Transaction()))
        pass = 1
        root.settle()
        rootNode.children = root.nodes
    }
    private var rootNode: RootNode!
    var node: RootNode { rootNode }
    public func replace<V: View>(_ v: V) {
        guard let live = root as? _Live<V> else { return }
        pass += 1
        live.update(v, _Context(host: self, parent: nil, env: live.env, tx: Transaction.current))
        finish(Transaction.current)
    }
    public func close() { root.end(); run() }

    func snap(_ v: CGFloat) -> CGFloat { (v * scale * 2).rounded() / (scale * 2) }

    // Changes gather until the main queue comes round, as they do in SwiftUI.
    nonisolated func changed(_ e: Element) {
        let t = Transaction.current
        if Thread.isMainThread { MainActor.assumeIsolated { note(e, t) } } else { DispatchQueue.main.async { MainActor.assumeIsolated { self.note(e, t) } } }
    }
    private func note(_ e: Element, _ t: Transaction) {
        guard !e.gone else { return }
        if let was = waiting[ObjectIdentifier(e)], was.tx.animation != nil, t.animation == nil { return }
        waiting[ObjectIdentifier(e)] = (e, t)
        guard !scheduled, !updating else { return }
        scheduled = true
        _Platform.soon { [weak self] in self?.flush() }
    }
    func watching<R>(_ e: Element, _ id: Int, _ latest: @escaping () -> Int, _ body: () -> R) -> R {
        withObservationTracking(body) { [weak self, weak e] in
            guard let self, let e else { return }
            self.changed(e)
        }
    }
    func afterwards(_ f: @escaping () -> Void) { after.append(f); if !updating { _Platform.soon { [weak self] in self?.run() } } }
    func everyFrame(_ e: Element) { each[ObjectIdentifier(e)] = e; onDirty() }

    /// Brings everything up to date now rather than when the queue comes round.
    public func flush() {
        scheduled = false
        guard !updating else { return }
        var rounds = 0
        while !waiting.isEmpty || !after.isEmpty, rounds < 12 {
            rounds += 1
            if !waiting.isEmpty {
                updating = true
                now = _Platform.clock()
                pass += 1
                let list = waiting.values.sorted { $0.element.depth < $1.element.depth }
                waiting = [:]
                tx = list.first { $0.tx.animation != nil }?.tx ?? list[0].tx
                for (e, t) in list where !e.gone && refreshed(e) { e.refresh(t) }
                updating = false
                finish(tx)
            }
            run()
        }
    }
    /// A parent made again in this pass has already taken its children with it.
    private func refreshed(_ e: Element) -> Bool { true }
    private func run() { let list = after; after = []; list.forEach { $0() } }

    private func finish(_ t: Transaction) {
        tx = t
        root.settle()
        rootNode.children = root.nodes
        for (e, a) in arriving { for n in e.nodes { n.fade = { var m = Moving(1.0); m.arrive(from: 0, a, now); return m }() } }
        arriving = []
        layout()
        onDirty()
        scheduleRun()
    }
    private func scheduleRun() { if !after.isEmpty { _Platform.soon { [weak self] in self?.flush() } } }

    // MARK: Coming and going

    func enter(_ e: Element, _ t: Transaction) {
        var list: [Transitioning] = []
        e.transitions(&list)
        if !list.isEmpty { list.forEach { $0.enter(t) } } else if let a = t.animation { arriving.append((e, a)) }
    }
    func leave(_ e: Element, from: Element, _ t: Transaction) {
        var list: [Transitioning] = []
        e.transitions(&list)
        let nodes = e.nodes
        guard let box = nodes.first?.parent, nodes[0].placed, !(nodes[0] is MatchedNode) else { return e.end() }
        var last = 0.0
        if !list.isEmpty { for l in list { last = max(last, l.leave(t)) } }
        else if let a = t.animation { last = a.total; for n in nodes { var m = n.fade ?? Moving(1.0); m.go(0, a, now); n.fade = m } }
        guard last > 0 else { return e.end() }
        box.ghosts += nodes
        e.settle()
        // Laid out where they were, now at their transition's end.
        for n in nodes { n.put(n.origin, n.proposal) }
        let until = min(last, 3)
        _Platform.later(until) { [weak box, weak self] in
            box?.ghosts.removeAll { g in nodes.contains { $0 === g } }
            e.end()
            self?.run(); self?.onDirty()
        }
    }

    // MARK: Size and drawing

    public func resize(_ s: CGSize) { guard s != size else { return }; size = s; pass += 1; tx = Transaction(); now = _Platform.clock(); layout(); onDirty() }
    /// The room it would like.
    public func fitting(_ p: ProposedViewSize = .unspecified) -> CGSize { rootNode.size(p) }
    /// Everything measured and placed again with nothing else changed.
    func relayout() { guard !updating else { return }; pass += 1; tx = Transaction(); now = _Platform.clock(); layout(); onDirty() }
    private func layout() {
        let before = matched
        matched = [:]
        rootNode.put(.zero, ProposedViewSize(size), fixed: size)
        rootNode.each { n in
            if let m = n as? MatchedNode, m.isSource {
                let r = m.globalFrame
                if let old = before[m.key], old.node !== m, let a = m.transaction.animation ?? tx.animation {
                    let o = m.parent?.localPoint(old.rect.origin) ?? old.rect.origin
                    m.fade = nil
                    m.fly(from: CGRect(origin: o, size: old.rect.size), a)
                }
                matched[m.key] = (m, r)
            }
            n.laidOut()
        }
        if focusAsked { focusAsked = false; NotificationCenter.default.post(name: ._portFocus, object: self) }
    }
    /// Draws the lot, and says whether anything is still on its way.
    public func draw(_ pen: Pen) {
        now = pen.now
        if !each.isEmpty {
            let list = each.values.filter { !$0.gone }
            each = [:]
            updating = true; pass += 1
            tx = Transaction()
            list.forEach { $0.refresh(Transaction()) }
            updating = false
            let was = onDirty; onDirty = {}
            finish(Transaction())
            onDirty = was
            pen.moving = true
        }
        rootNode.draw(pen)
    }
    func hit(_ p: CGPoint) -> [Node] { var out: [Node] = []; _ = rootNode.hit(p, &out); return out }
}
extension Notification.Name { static let _portFocus = Notification.Name("PortFocus") }
extension Node { func laidOut() { (self as? Measuring)?.measuredNow() } }
protocol Measuring { func measuredNow() }

final class RootNode: Node {
    override func fit(_ p: ProposedViewSize) -> CGSize { children.first?.size(p) ?? .zero }
    override func arrange(_ p: ProposedViewSize) {
        for c in children { let s = c.size(p); c.put(.init(x: (size.width - s.width) / 2, y: (size.height - s.height) / 2), p) }
    }
}

// MARK: Transitions

public struct AnyTransition {
    enum Phase { case entering, here, leaving }
    let apply: (AnyView, Phase) -> AnyView
    var animation: Animation?
    init(_ a: @escaping (AnyView, Phase) -> AnyView) { apply = a }
    private init(look: Look) { self.init { v, p in AnyView(v.modifier(p == .here ? Look() : look)) } }
    struct Look: ViewModifier {
        var opacity = 1.0, scale: CGFloat = 1, anchor = UnitPoint.center, blur: CGFloat = 0, offset = CGSize.zero, share = CGSize.zero
        func body(content: Content) -> some View { content._look(opacity: opacity, scale: CGSize(width: scale, height: scale), anchor: anchor, blur: blur, offset: offset, share: share) }
    }
    public static let identity = AnyTransition { v, _ in v }
    public static let opacity = AnyTransition(look: Look(opacity: 0))
    public static let scale = AnyTransition.scale(scale: 0.001)
    public static func scale(scale: CGFloat, anchor: UnitPoint = .center) -> AnyTransition { .init(look: Look(scale: scale, anchor: anchor)) }
    public static let slide = AnyTransition.asymmetric(insertion: .move(edge: .leading), removal: .move(edge: .trailing))
    public static func move(edge: Edge) -> AnyTransition { .init(look: Look(share: edge == .top ? .init(width: 0, height: -1) : edge == .bottom ? .init(width: 0, height: 1) : edge == .leading ? .init(width: -1, height: 0) : .init(width: 1, height: 0))) }
    public static func push(from edge: Edge) -> AnyTransition { .asymmetric(insertion: .move(edge: edge), removal: .move(edge: edge == .top ? .bottom : edge == .bottom ? .top : edge == .leading ? .trailing : .leading)).combined(with: .opacity) }
    public static func offset(_ o: CGSize) -> AnyTransition { .init(look: Look(offset: o)) }
    public static func offset(x: CGFloat = 0, y: CGFloat = 0) -> AnyTransition { offset(CGSize(width: x, height: y)) }
    public static let blurReplace = AnyTransition(look: Look(opacity: 0, scale: 0.96, blur: 6))
    public static func modifier<M: ViewModifier>(active: M, identity: M) -> AnyTransition { .init { v, p in AnyView(v.modifier(p == .here ? identity : active)) } }
    public static func asymmetric(insertion a: AnyTransition, removal b: AnyTransition) -> AnyTransition { .init { v, p in b.apply(a.apply(v, p == .entering ? .entering : .here), p == .leaving ? .leaving : .here) } }
    public func combined(with o: AnyTransition) -> AnyTransition { let me = self; return .init { v, p in o.apply(me.apply(v, p), p) } }
    public func animation(_ a: Animation?) -> AnyTransition { var c = self; c.animation = a; return c }
}

/// Holds something with a transition: how it looks on its way in, while here, and on its way out.
class Transitioning: Element {
    func enter(_ t: Transaction) {}
    func leave(_ t: Transaction) -> Double { 0 }
}
struct Transitions<C: View>: Primitive {
    let content: C, transition: AnyTransition
    static func _make(_ v: Self, _ c: _Context) -> _Live<Self> { Slot(v, c) }
    private final class Slot: _Live<Transitions<C>> {
        var phase = AnyTransition.Phase.here
        var child: _Live<AnyView>!
        var proxy: Proxy!
        override init(_ v: Transitions<C>, _ c: _Context) { super.init(v, c); if c.entering, c.tx.animation != nil || v.transition.animation != nil { phase = .entering }; var u = c.under(self); u.entering = false; child = AnyView._make(shown, u); proxy = Proxy(c); proxy.slot = self }
        var shown: AnyView { view.transition.apply(AnyView(view.content), phase) }
        override var kids: [Element] { child.map { [$0] } ?? [] }
        override func update(_ v: Transitions<C>, _ c: _Context) { super.update(v, c); child.update(shown, c.under(self)) }
        override func transitions(_ out: inout [Transitioning]) { out.append(proxy) }
        func turn(_ p: AnyTransition.Phase, _ t: Transaction) { phase = p; child.update(shown, context(t)) }
    }
    private final class Proxy: Transitioning {
        weak var slot: Slot?
        private func own(_ t: Transaction) -> Transaction { var t = t; if let a = slot?.view.transition.animation { t.animation = a }; return t }
        // Its boxes exist only once they are gathered, and they must be at the beginning before they set off.
        override func enter(_ t: Transaction) { guard let slot, slot.phase == .entering else { return }; slot.settle(); slot.turn(.here, own(t)) }
        override func leave(_ t: Transaction) -> Double { let t = own(t); guard let slot, let a = t.animation else { return 0 }; slot.turn(.leaving, t); return a.total }
    }
}
extension View { public func transition(_ t: AnyTransition) -> some View { Transitions(content: self, transition: t) } }

final class MatchedNode: Node { var key = AnyHashable(0), isSource = true }
extension View {
    public func matchedGeometryEffect<ID: Hashable>(id: ID, in ns: Namespace.ID, properties: MatchedGeometryProperties = .frame, anchor: UnitPoint = .center, isSource: Bool = true) -> some View {
        Around(content: self, make: MatchedNode.init) { n, _, _ in n.key = AnyHashable([AnyHashable(id), AnyHashable(ns)]); n.isSource = isSource }
    }
}
public struct MatchedGeometryProperties: OptionSet, Sendable { public let rawValue: UInt32; public init(rawValue: UInt32) { self.rawValue = rawValue }; public static let position = Self(rawValue: 1), size = Self(rawValue: 2), frame: Self = [.position, .size] }
