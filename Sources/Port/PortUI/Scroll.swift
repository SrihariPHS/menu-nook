// Scrolling, and being taken to something in a list.

public struct ScrollGeometry: Equatable, Sendable { public var contentOffset: CGPoint, contentSize: CGSize, containerSize: CGSize; public var visibleRect: CGRect { .init(origin: contentOffset, size: containerSize) }; public var bounds: CGRect { visibleRect }; public var contentInsets: EdgeInsets { .init() } }
final class ScrollNode: Node {
    var axes: Axis.Set = .vertical, bars = true
    var offset = Moving(CGPoint.zero), content = CGSize.zero
    var watch: ((ScrollGeometry) -> Void)?
    private var barShown = Moving(0.0), barWork = 0
    private func inner(_ p: ProposedViewSize) -> ProposedViewSize { .init(width: axes.contains(.horizontal) ? nil : p.width, height: axes.contains(.vertical) ? nil : p.height) }
    override func fit(_ p: ProposedViewSize) -> CGSize { let s = children.first?.size(inner(p)) ?? .zero; return .init(width: axes.contains(.horizontal) ? p.width ?? s.width : s.width, height: axes.contains(.vertical) ? p.height ?? s.height : s.height) }
    override var priority: Double { 0 }
    override var isSpacer: Bool { false }
    override func arrange(_ p: ProposedViewSize) {
        let q = inner(p)
        guard let c = children.first else { return }
        content = c.size(q)
        // Shorter than the room for it, it sits at the top, and in the middle across.
        c.put(.init(x: axes.contains(.horizontal) ? 0 : max(0, (size.width - content.width) / 2), y: axes.contains(.vertical) ? 0 : max(0, (size.height - content.height) / 2)), q)
        let to = limit(offset.target)
        if to != offset.target { offset.jump(to) }
        up { $0 as? ScrollWatchNode }?.tell(self)
    }
    private func limit(_ p: CGPoint) -> CGPoint { .init(x: min(max(0, p.x), max(0, content.width - size.width)), y: min(max(0, p.y), max(0, content.height - size.height))) }
    override func paint(_ pen: Pen, _ s: CGSize) {
        let o = offset.value(pen.now)
        if offset.isMoving { pen.moving = true }
        pen.save(); pen.clip(Path(CGRect(origin: .zero, size: s))); pen.move(.init(x: -o.x, y: -o.y)); paintChildren(pen); pen.restore()
        let a = barShown.value(pen.now)
        if barShown.isMoving { pen.moving = true }
        if bars, a > 0.01, axes.contains(.vertical), content.height > s.height + 1 {
            let tall = max(28, s.height * s.height / content.height), y = (s.height - tall - 6) * o.y / max(1, content.height - s.height) + 3, r = CGRect(x: s.width - 8, y: y, width: 5, height: tall)
            pen.fill(Path(roundedRect: r, cornerRadius: 2.5, style: .circular), Paint(.init(1, 1, 1, 0.4 * a)), in: r, eo: false)
        }
    }
    override var simple: Bool { false }
    override func outward(_ p: CGPoint) -> CGPoint { .init(x: p.x - offset.target.x, y: p.y - offset.target.y) }
    override func inward(_ p: CGPoint) -> CGPoint { p + offset.target }
    override func hit(_ p: CGPoint, _ out: inout [Node]) -> Bool {
        // The point has already been moved by the scrolling; what is out of view can't be pressed.
        let seen = p - offset.target
        guard bounds.contains(seen) else { return false }
        for c in children.reversed() where c.hit(c.inward(p - c.origin), &out) { out.append(self); return true }
        out.append(self)
        return true
    }
    func go(_ to: CGPoint, _ a: Animation?) {
        let t = limit(to)
        guard t != offset.target else { return }
        offset.go(t, a, _Platform.clock())
        host.onDirty()
        up { $0 as? ScrollWatchNode }?.tell(self)
        guard bars else { return }
        barShown.go(1, .easeOut(duration: 0.1), _Platform.clock())
        barWork += 1
        let n = barWork
        _Platform.later(0.9) { [weak self] in guard let self, barWork == n else { return }; barShown.go(0, .easeOut(duration: 0.3), _Platform.clock()); host.onDirty() }
    }
    func scroll(by d: CGSize, _ e: NSEvent) -> Bool {
        // A wheel counts its clicks; each goes about three lines.
        var d = e.hasPreciseScrollingDeltas ? d : .init(width: d.width * 48, height: d.height * 48)
        if axes == .horizontal, d.width == 0 { d.width = d.height }
        let to = limit(.init(x: offset.target.x - (axes.contains(.horizontal) ? d.width : 0), y: offset.target.y - (axes.contains(.vertical) ? d.height : 0)))
        guard content.height > size.height + 0.5 && axes.contains(.vertical) || content.width > size.width + 0.5 && axes.contains(.horizontal) else { return false }
        // A wheel moves in jumps, so those are eased; a touchpad is already smooth.
        go(to, e.hasPreciseScrollingDeltas ? nil : .spring(duration: 0.22, bounce: 0))
        return true
    }
    func show(_ n: Node, _ anchor: UnitPoint?, _ a: Animation?) {
        guard let c = children.first else { return }
        let g = n.globalFrame, o = c.localPoint(g.origin), r = CGRect(origin: o + c.origin, size: n.size), at = offset.target
        var to = at
        if let anchor { to = .init(x: r.minX - (size.width - r.width) * anchor.x, y: r.minY - (size.height - r.height) * anchor.y) }
        else {
            if r.minY < at.y { to.y = r.minY } else if r.maxY > at.y + size.height { to.y = r.maxY - size.height }
            if r.minX < at.x { to.x = r.minX } else if r.maxX > at.x + size.width { to.x = r.maxX - size.width }
        }
        go(to, a)
    }
}
public struct ScrollView<C: View>: View {
    let axes: Axis.Set, content: C
    public init(_ axes: Axis.Set = .vertical, showsIndicators: Bool = true, @ViewBuilder content: () -> C) { (self.axes, self.content) = (axes, content()) }
    public var body: some View { Container(content: _Laid(layout: VStackLayout(spacing: 0), content: content), make: ScrollNode.init) { n, c, _ in n.axes = axes; n.bars = c.env.scrollIndicators } }
}
@MainActor public struct ScrollViewProxy {
    let at: Held<Node?>
    public func scrollTo<ID: Hashable>(_ id: ID, anchor: UnitPoint? = nil) {
        let a = Transaction.current.animation, k = AnyHashable(id), at = at
        // After whatever put it there has been laid out.
        func go() -> Bool {
            guard let root = at.value else { return false }
            var hit: Node?
            root.each { if hit == nil, $0.viewID == k || $0.rowID == k { hit = $0 } }
            guard let n = hit, let s = n.up({ $0 as? ScrollNode }) else { return false }
            s.show(n, anchor, a)
            return true
        }
        _Platform.soon { at.value?.host.flush(); if !go() { _Platform.soon { _ = go() } } }
    }
}
public struct ScrollViewReader<C: View>: View {
    let content: (ScrollViewProxy) -> C
    @State private var at = Held<Node?>(nil)
    public init(@ViewBuilder content: @escaping (ScrollViewProxy) -> C) { self.content = content }
    public var body: some View { let at = at; Container(content: content(.init(at: at)), make: BoxNode.init) { n, _, _ in at.value = n } }
}
/// Holds one thing without changing anything about it.
final class BoxNode: Node {}
final class ScrollWatchNode: Node { var seen: Any?, check: ((ScrollGeometry, ScrollWatchNode) -> Void)?; func tell(_ s: ScrollNode) { check?(.init(contentOffset: s.offset.target, contentSize: s.content, containerSize: s.size), self) } }
extension View {
    public func onScrollGeometryChange<T: Equatable>(for: T.Type, of read: @escaping (ScrollGeometry) -> T, action: @escaping (T, T) -> Void) -> some View {
        Around(content: self, make: ScrollWatchNode.init) { n, _, _ in n.check = { g, n in let v = read(g), old = n.seen as? T; guard v != old else { return }; n.seen = v; n.host.afterwards { action(old ?? v, v) } } }
    }
    public func scrollIndicators(_ v: ScrollIndicatorVisibility, axes: Axis.Set = [.vertical, .horizontal]) -> some View { environment(\.scrollIndicators, v != .never && v != .hidden) }
    public func scrollBounceBehavior(_ b: ScrollBounceBehavior, axes: Axis.Set = [.vertical]) -> some View { self }
    public func scrollDisabled(_ on: Bool) -> some View { self }
    public func scrollClipDisabled(_ on: Bool = true) -> some View { self }
    public func scrollContentBackground(_ v: Visibility) -> some View { self }
    public func scrollTargetLayout(isEnabled: Bool = true) -> some View { self }
    public func contentMargins(_ e: Edge.Set, _ l: CGFloat?, for: ContentMarginPlacement = .automatic) -> some View { self }
    public func defaultScrollAnchor(_ a: UnitPoint?) -> some View { self }
}
public enum ScrollIndicatorVisibility: Sendable { case automatic, visible, hidden, never }
public enum ScrollBounceBehavior: Sendable { case automatic, always, basedOnSize }
public enum Visibility: Sendable { case automatic, visible, hidden }
public enum ContentMarginPlacement: Sendable { case automatic, scrollContent, scrollIndicators }
