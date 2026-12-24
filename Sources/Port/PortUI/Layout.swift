// How things share room: the stacks, frames, padding and the rest, by the rules SwiftUI documents.

nonisolated public enum HorizontalAlignment: Hashable, Sendable {
    case leading, center, trailing, custom(Int)
    func value(_ s: CGSize) -> CGFloat { switch self { case .leading: 0; case .trailing: s.width; default: s.width / 2 } }
}
nonisolated public enum VerticalAlignment: Hashable, Sendable {
    case top, center, bottom, firstTextBaseline, lastTextBaseline
    func value(_ s: CGSize) -> CGFloat { switch self { case .top: 0; case .center: s.height / 2; default: s.height } }
}
nonisolated public struct Alignment: Hashable, Sendable {
    public var horizontal: HorizontalAlignment, vertical: VerticalAlignment
    public init(horizontal: HorizontalAlignment, vertical: VerticalAlignment) { (self.horizontal, self.vertical) = (horizontal, vertical) }
    public static let center = Alignment(horizontal: .center, vertical: .center), leading = Alignment(horizontal: .leading, vertical: .center), trailing = Alignment(horizontal: .trailing, vertical: .center)
    public static let top = Alignment(horizontal: .center, vertical: .top), bottom = Alignment(horizontal: .center, vertical: .bottom)
    public static let topLeading = Alignment(horizontal: .leading, vertical: .top), topTrailing = Alignment(horizontal: .trailing, vertical: .top)
    public static let bottomLeading = Alignment(horizontal: .leading, vertical: .bottom), bottomTrailing = Alignment(horizontal: .trailing, vertical: .bottom)
    public static let leadingFirstTextBaseline = Alignment(horizontal: .leading, vertical: .firstTextBaseline), centerFirstTextBaseline = Alignment(horizontal: .center, vertical: .firstTextBaseline)
}
public enum TextAlignment: CaseIterable, Sendable { case leading, center, trailing }

@MainActor public struct ViewDimensions {
    let node: Node, p: ProposedViewSize
    public var width: CGFloat { node.size(p).width }
    public var height: CGFloat { node.size(p).height }
    public subscript(g: HorizontalAlignment) -> CGFloat { node.guide(g, p) }
    public subscript(g: VerticalAlignment) -> CGFloat { node.guide(g, p) }
}

// MARK: Layout you can write yourself

public protocol LayoutValueKey { associatedtype Value; static var defaultValue: Value { get } }
@MainActor public struct LayoutSubview: Equatable {
    let node: Node
    public nonisolated static func == (a: LayoutSubview, b: LayoutSubview) -> Bool { a.node === b.node }
    public func sizeThatFits(_ p: ProposedViewSize) -> CGSize { node.size(p) }
    public func dimensions(in p: ProposedViewSize) -> ViewDimensions { .init(node: node, p: p) }
    public func place(at o: CGPoint, anchor: UnitPoint = .topLeading, proposal: ProposedViewSize) { let s = node.size(proposal); node.put(.init(x: o.x - s.width * anchor.x, y: o.y - s.height * anchor.y), proposal) }
    public subscript<K: LayoutValueKey>(k: K.Type) -> K.Value { node.layoutValue(ObjectIdentifier(k)) as? K.Value ?? K.defaultValue }
    public var priority: Double { node.priority }
    public var spacing: ViewSpacing { .init() }
    public var containerValues: ContainerValues { node.find { ($0 as? ValueNode)?.container } ?? ContainerValues() }
}
nonisolated public struct ViewSpacing: Sendable { public init() {}; public func distance(to: ViewSpacing, along: Axis) -> CGFloat { 8 } }
public typealias LayoutSubviews = [LayoutSubview]
@MainActor public protocol Layout: Animatable {
    associatedtype Cache = Void
    typealias Subviews = LayoutSubviews
    func makeCache(subviews: Subviews) -> Cache
    func updateCache(_ cache: inout Cache, subviews: Subviews)
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache)
    func _node(_ h: ViewHost) -> _LayoutBox
}
extension Layout {
    public func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = makeCache(subviews: subviews) }
    public func _node(_ h: ViewHost) -> _LayoutBox { .init(CustomNode<Self>(h, self)) }
    public func callAsFunction<V: View>(@ViewBuilder _ content: () -> V) -> some View { _Laid(layout: self, content: content()) }
}
extension Layout where Cache == Void { public func makeCache(subviews: Subviews) {} }
@MainActor public struct _LayoutBox { let node: Node; init(_ n: Node) { node = n } }

class LayoutHolder: Node { func take(_ l: any Layout) -> Bool { false } }
final class CustomNode<L: Layout>: LayoutHolder {
    var layout: L, cache: L.Cache?, cachePass = -1
    init(_ h: ViewHost, _ l: L) { layout = l; super.init(h) }
    override func take(_ l: any Layout) -> Bool { guard let l = l as? L else { return false }; layout = l; return true }
    private var subs: [LayoutSubview] { children.map(LayoutSubview.init) }
    private func with<R>(_ f: (inout L.Cache) -> R) -> R {
        if cachePass != host.pass { if var c = cache { layout.updateCache(&c, subviews: subs); cache = c } else { cache = layout.makeCache(subviews: subs) }; cachePass = host.pass }
        return f(&cache!)
    }
    override func fit(_ p: ProposedViewSize) -> CGSize { with { layout.sizeThatFits(proposal: p, subviews: subs, cache: &$0) } }
    override func arrange(_ p: ProposedViewSize) { with { layout.placeSubviews(in: bounds, proposal: p, subviews: subs, cache: &$0) } }
    override var priority: Double { 0 }
    override var isSpacer: Bool { false }
}
struct _Laid<L: Layout, C: View>: View {
    let layout: L, content: C
    var body: some View { let l = layout; Container(content: content, make: { l._node($0).node }) { n, _, new in if !new { _ = (n as? LayoutHolder)?.take(l) } } }
}
/// One layout that can become another without its views being made again.
public struct AnyLayout: Layout {
    let layout: any Layout
    public init<L: Layout>(_ l: L) { layout = (l as? AnyLayout)?.layout ?? l }
    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { .zero }
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {}
    public func _node(_ h: ViewHost) -> _LayoutBox { .init(AnyLayoutNode(h, layout)) }
}
final class AnyLayoutNode: LayoutHolder {
    private var inner: Node
    init(_ h: ViewHost, _ l: any Layout) { inner = l._node(h).node; super.init(h) }
    override func take(_ l: any Layout) -> Bool { let l = (l as? AnyLayout)?.layout ?? l; if (inner as? LayoutHolder)?.take(l) != true { inner = l._node(host).node }; return true }
    // The inner layout only does sums; the children stay this box's own.
    private func borrow<R>(_ f: () -> R) -> R { inner.children = children; let r = f(); for c in children { c.parent = self }; return r }
    override func fit(_ p: ProposedViewSize) -> CGSize { borrow { inner.fit(p) } }
    override func arrange(_ p: ProposedViewSize) { borrow { inner.put(.zero, p, fixed: size) } }
    override var priority: Double { 0 }
    override var isSpacer: Bool { false }
}

// MARK: Stacks

public struct HStackLayout: Layout {
    public var alignment: VerticalAlignment, spacing: CGFloat?
    public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil) { (self.alignment, self.spacing) = (alignment, spacing) }
    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { .zero }
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {}
    public func _node(_ h: ViewHost) -> _LayoutBox { let n = StackNode(h); _ = n.take(self); return .init(n) }
}
public struct VStackLayout: Layout {
    public var alignment: HorizontalAlignment, spacing: CGFloat?
    public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil) { (self.alignment, self.spacing) = (alignment, spacing) }
    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { .zero }
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {}
    public func _node(_ h: ViewHost) -> _LayoutBox { let n = StackNode(h); _ = n.take(self); return .init(n) }
}
public struct ZStackLayout: Layout {
    public var alignment: Alignment
    public init(alignment: Alignment = .center) { self.alignment = alignment }
    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { .zero }
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {}
    public func _node(_ h: ViewHost) -> _LayoutBox { let n = ZNode(h); _ = n.take(self); return .init(n) }
}
public struct HStack<C: View>: View {
    let layout: HStackLayout, content: C
    public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> C) { (layout, self.content) = (.init(alignment: alignment, spacing: spacing), content()) }
    public var body: some View { _Laid(layout: layout, content: content) }
}
public struct VStack<C: View>: View {
    let layout: VStackLayout, content: C
    public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> C) { (layout, self.content) = (.init(alignment: alignment, spacing: spacing), content()) }
    public var body: some View { _Laid(layout: layout, content: content) }
}
public struct ZStack<C: View>: View {
    let layout: ZStackLayout, content: C
    public init(alignment: Alignment = .center, @ViewBuilder content: () -> C) { (layout, self.content) = (.init(alignment: alignment), content()) }
    public var body: some View { _Laid(layout: layout, content: content) }
}
public typealias LazyHStack = HStack
public typealias LazyVStack = VStack
extension VStack { public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, pinnedViews: PinnedScrollableViews, @ViewBuilder content: () -> C) { self.init(alignment: alignment, spacing: spacing, content: content) } }
public struct PinnedScrollableViews: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let sectionHeaders = Self(rawValue: 1), sectionFooters = Self(rawValue: 2) }

final class StackNode: LayoutHolder {
    private var across = true, spacing: CGFloat = 8, h = HorizontalAlignment.center, v = VerticalAlignment.center
    override func take(_ l: any Layout) -> Bool {
        if let l = l as? HStackLayout { (across, spacing, v) = (true, l.spacing ?? 8, l.alignment); return true }
        if let l = l as? VStackLayout { (across, spacing, h) = (false, l.spacing ?? 8, l.alignment); return true }
        return false
    }
    override var priority: Double { 0 }
    override var isSpacer: Bool { false }
    private var known: [ProposedViewSize: Plan] = [:], knownIn = -1
    private struct Plan { var size = CGSize.zero, spots: [(at: CGPoint, p: ProposedViewSize)] = [] }

    private func along(_ s: CGSize) -> CGFloat { across ? s.width : s.height }
    private func off(_ s: CGSize) -> CGFloat { across ? s.height : s.width }
    private func offer(_ a: CGFloat?, _ b: CGFloat?) -> ProposedViewSize { across ? .init(width: a, height: b) : .init(width: b, height: a) }

    private func plan(_ p: ProposedViewSize) -> Plan {
        if knownIn != host.pass { known = [:]; knownIn = host.pass }
        if let k = known[p] { return k }
        let n = children.count
        var out = Plan()
        guard n > 0 else { known[p] = out; return out }
        let gaps = zip(children, children.dropFirst()).map { a, b in a.isSpacer || b.isSpacer ? min(spacing, spacing) : spacing }
        let room = across ? p.width : p.height, side = across ? p.height : p.width
        var given = Array(repeating: ProposedViewSize.unspecified, count: n), sizes = Array(repeating: CGSize.zero, count: n)
        if let room {
            var left = room - gaps.reduce(0, +)
            // The most important first; among equals, whatever can change least, so the flexible take what is over.
            let least = children.map { along($0.size(offer(0, side))) }, most = children.map { along($0.size(offer(.infinity, side))) }
            let ranks = Set(children.map(\.priority)).sorted(by: >)
            var waiting = Set(0..<n)
            for r in ranks {
                let group = (0..<n).filter { children[$0].priority == r }.sorted { a, b in let x = most[a] - least[a], y = most[b] - least[b]; return x == y ? a < b : x < y }
                waiting.subtract(group)
                // What is less important keeps the least it can manage with.
                let kept = waiting.reduce(0) { $0 + least[$1] }
                for (i, c) in group.enumerated() {
                    let share = max(0, (left - kept) / CGFloat(group.count - i))
                    given[c] = offer(share.isNaN ? 0 : share, side)
                    sizes[c] = children[c].size(given[c])
                    left -= along(sizes[c])
                }
            }
        } else {
            for i in 0..<n { given[i] = offer(nil, side); sizes[i] = children[i].size(given[i]) }
        }
        // Lined up across: the furthest anything reaches before and after the line they share.
        var before: CGFloat = 0, after: CGFloat = 0, guides: [CGFloat] = []
        for i in 0..<n {
            let g = across ? children[i].guide(v, given[i]) : children[i].guide(h, given[i])
            guides.append(g)
            if children[i].isSpacer { continue }
            before = max(before, g); after = max(after, off(sizes[i]) - g)
        }
        var at: CGFloat = 0
        for i in 0..<n {
            let o = before - guides[i]
            out.spots.append((across ? .init(x: at, y: o) : .init(x: o, y: at), given[i]))
            at += along(sizes[i]) + (i < n - 1 ? gaps[i] : 0)
        }
        out.size = across ? .init(width: at, height: before + after) : .init(width: before + after, height: at)
        known[p] = out
        return out
    }
    override func fit(_ p: ProposedViewSize) -> CGSize { plan(p).size }
    override func arrange(_ p: ProposedViewSize) { for (c, s) in zip(children, plan(p).spots) { c.put(s.at, s.p) } }
    override func baseline(_ last: Bool, _ p: ProposedViewSize) -> CGFloat? {
        let s = plan(p).spots
        for i in last ? Array(children.indices.reversed()) : Array(children.indices) { if let b = children[i].baseline(last, s[i].p) { return s[i].at.y + b } }
        return nil
    }
    override func custom(_ g: HorizontalAlignment, _ p: ProposedViewSize) -> CGFloat? {
        guard case .custom = g else { return nil }
        let s = plan(p).spots, all = children.indices.compactMap { i in children[i].custom(g, s[i].p).map { $0 + s[i].at.x } }
        return all.isEmpty ? nil : all.reduce(0, +) / CGFloat(all.count)
    }
}

final class ZNode: LayoutHolder {
    private var align = Alignment.center
    override func take(_ l: any Layout) -> Bool { guard let l = l as? ZStackLayout else { return false }; align = l.alignment; return true }
    override var priority: Double { 0 }
    override var isSpacer: Bool { false }
    private func reach(_ p: ProposedViewSize) -> (left: CGFloat, right: CGFloat, up: CGFloat, down: CGFloat) {
        var r: (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        for c in children { let s = c.size(p), x = c.guide(align.horizontal, p), y = c.guide(align.vertical, p); r = (max(r.0, x), max(r.1, s.width - x), max(r.2, y), max(r.3, s.height - y)) }
        return r
    }
    override func fit(_ p: ProposedViewSize) -> CGSize { let r = reach(p); return .init(width: r.left + r.right, height: r.up + r.down) }
    override func arrange(_ p: ProposedViewSize) { let r = reach(p); for c in children { c.put(.init(x: r.left - c.guide(align.horizontal, p), y: r.up - c.guide(align.vertical, p)), p) } }
    override func baseline(_ last: Bool, _ p: ProposedViewSize) -> CGFloat? { let r = reach(p); for c in children { if let b = c.baseline(last, p) { return r.up - c.guide(align.vertical, p) + b } }; return nil }
}

public struct Spacer: View {
    let least: CGFloat?
    public init(minLength: CGFloat? = nil) { least = minLength }
    public var body: some View { Leaf(make: SpacerNode.init) { n, _, _ in n.least = least ?? 8 } }
}
final class SpacerNode: Node {
    var least: CGFloat = 8
    override var isSpacer: Bool { true }
    /// It only takes what nothing else wants.
    override var priority: Double { -.infinity }
    private var across: Bool { up { $0 !== self && $0.children.count > 1 ? (($0 as? StackNode)?.isAcross ?? false) : nil } ?? false }
    override func fit(_ p: ProposedViewSize) -> CGSize { across ? .init(width: max(least, p.width ?? least), height: 0) : .init(width: 0, height: max(least, p.height ?? least)) }
}
extension StackNode { var isAcross: Bool { across } }

public struct Divider: View {
    public init() {}
    public var body: some View { Leaf(make: DividerNode.init) { _, _, _ in } }
}
final class DividerNode: Node {
    private var upright: Bool { (up { $0 as? StackNode })?.isAcross ?? false }
    override func fit(_ p: ProposedViewSize) -> CGSize { upright ? .init(width: 1, height: p.height ?? 10) : .init(width: p.width ?? 10, height: 1) }
    override func paint(_ pen: Pen, _ s: CGSize) { let r = CGRect(origin: .zero, size: s); pen.fill(Path(r), SeparatorShapeStyle()._paint(env).paint, in: r, eo: false) }
}

// MARK: Boxes around one thing

final class FrameNode: Node {
    var w: CGFloat?, hh: CGFloat?, align = Alignment.center
    private func inner(_ p: ProposedViewSize) -> ProposedViewSize { .init(width: w ?? p.width, height: hh ?? p.height) }
    override func fit(_ p: ProposedViewSize) -> CGSize { if let w, let hh { return .init(width: w, height: hh) }; let s = children.first?.size(inner(p)) ?? .zero; return .init(width: w ?? s.width, height: hh ?? s.height) }
    override func arrange(_ p: ProposedViewSize) { children.first.map { $0.put(spot($0, inner(p), size, align), inner(p)) } }
    override func baseline(_ last: Bool, _ p: ProposedViewSize) -> CGFloat? { children.first.flatMap { c in c.baseline(last, inner(p)).map { $0 + spot(c, inner(p), size(p), align).y } } }
    override var isSpacer: Bool { false }
}
/// Where something goes in a bigger (or smaller) box, lined up as asked.
func spot(_ c: Node, _ p: ProposedViewSize, _ box: CGSize, _ a: Alignment) -> CGPoint {
    let x = a.horizontal.value(box) - c.guide(a.horizontal, p)
    let s = c.size(p)
    let y: CGFloat = switch a.vertical { case .firstTextBaseline: 0; case .lastTextBaseline: box.height - s.height; default: a.vertical.value(box) - c.guide(a.vertical, p) }
    return .init(x: x, y: y)
}
final class FlexNode: Node {
    var minW: CGFloat?, idealW: CGFloat?, maxW: CGFloat?, minH: CGFloat?, idealH: CGFloat?, maxH: CGFloat?, align = Alignment.center
    private func inner(_ p: ProposedViewSize) -> ProposedViewSize {
        func one(_ v: CGFloat?, _ lo: CGFloat?, _ ideal: CGFloat?, _ hi: CGFloat?) -> CGFloat? { guard let v = v ?? ideal else { return nil }; return min(max(v, lo ?? -.infinity), hi ?? .infinity) }
        return .init(width: one(p.width, minW, idealW, maxW), height: one(p.height, minH, idealH, maxH))
    }
    override func fit(_ p: ProposedViewSize) -> CGSize {
        let s = children.first?.size(inner(p)) ?? .zero
        func one(_ v: CGFloat?, _ c: CGFloat, _ lo: CGFloat?, _ ideal: CGFloat?, _ hi: CGFloat?) -> CGFloat {
            // Without a limit on one side, the content's own size is the limit there.
            let low = lo ?? (hi == nil ? c : min(c, hi!)), high = hi ?? (lo == nil ? c : max(c, lo!))
            guard let v = v ?? ideal else { return min(max(c, lo ?? c), max(lo ?? c, hi.map { min($0, max(c, lo ?? c)) } ?? max(c, lo ?? c))) }
            if lo == nil, hi == nil { return c }
            return max(low, min(high, v))
        }
        return .init(width: one(p.width, s.width, minW, idealW, maxW), height: one(p.height, s.height, minH, idealH, maxH))
    }
    override func arrange(_ p: ProposedViewSize) { let q = inner(p); children.first.map { $0.put(spot($0, q, size, align), q) } }
    override func baseline(_ last: Bool, _ p: ProposedViewSize) -> CGFloat? { let q = inner(p); return children.first.flatMap { c in c.baseline(last, q).map { $0 + spot(c, q, size(p), align).y } } }
    override var isSpacer: Bool { false }
}
final class PadNode: Node {
    var e = EdgeInsets()
    private func inner(_ p: ProposedViewSize) -> ProposedViewSize { .init(width: p.width.map { max(0, $0 - e.leading - e.trailing) }, height: p.height.map { max(0, $0 - e.top - e.bottom) }) }
    override func fit(_ p: ProposedViewSize) -> CGSize { let s = children.first?.size(inner(p)) ?? .zero; return .init(width: max(0, s.width + e.leading + e.trailing), height: max(0, s.height + e.top + e.bottom)) }
    override func arrange(_ p: ProposedViewSize) { children.first?.put(.init(x: e.leading, y: e.top), inner(p)) }
    override func baseline(_ last: Bool, _ p: ProposedViewSize) -> CGFloat? { children.first?.baseline(last, inner(p)).map { $0 + e.top } }
    override func custom(_ h: HorizontalAlignment, _ p: ProposedViewSize) -> CGFloat? { children.first?.custom(h, inner(p)).map { $0 + e.leading } }
    override var isSpacer: Bool { false }
}
final class FixedNode: Node {
    var h = true, v = true
    private func inner(_ p: ProposedViewSize) -> ProposedViewSize { .init(width: h ? nil : p.width, height: v ? nil : p.height) }
    override func fit(_ p: ProposedViewSize) -> CGSize { children.first?.size(inner(p)) ?? .zero }
    override func arrange(_ p: ProposedViewSize) { children.first?.put(.zero, inner(p)) }
    override func baseline(_ last: Bool, _ p: ProposedViewSize) -> CGFloat? { children.first?.baseline(last, inner(p)) }
}
final class PositionNode: Node {
    var to = CGPoint.zero
    override func fit(_ p: ProposedViewSize) -> CGSize { let s = children.first?.size(p) ?? .zero; return .init(width: p.width ?? s.width, height: p.height ?? s.height) }
    override func arrange(_ p: ProposedViewSize) { children.first.map { let s = $0.size(p); $0.put(.init(x: to.x - s.width / 2, y: to.y - s.height / 2), p) } }
}
final class AspectNode: Node {
    var ratio: CGFloat?, fill = false
    private func inner(_ p: ProposedViewSize) -> ProposedViewSize {
        let own = children.first?.size(.unspecified) ?? .zero
        guard let r = ratio ?? (own.height > 0 ? own.width / own.height : nil), r > 0 else { return p }
        switch (p.width, p.height) {
        case (nil, nil): return ratio == nil ? .unspecified : .init(width: own.width, height: own.width / r)
        case (let w?, nil): return .init(width: w, height: w / r)
        case (nil, let h?): return .init(width: h * r, height: h)
        case (let w?, let h?): return (w / r <= h) != fill ? .init(width: w, height: w / r) : .init(width: h * r, height: h)
        }
    }
    override func fit(_ p: ProposedViewSize) -> CGSize { children.first?.size(inner(p)) ?? .zero }
    override func arrange(_ p: ProposedViewSize) { children.first?.put(.zero, inner(p)) }
}
/// Things behind and in front, given the size of what they go with.
final class LayerNode: Pairing {
    var align = Alignment.center, behind = false
    override func fit(_ p: ProposedViewSize) -> CGSize { firsts.first?.size(p) ?? .zero }
    override func arrange(_ p: ProposedViewSize) {
        firsts.forEach { $0.put(.zero, p) }
        let q = ProposedViewSize(size)
        // Several in one overlay lie on top of one another, as in a ZStack.
        for c in others { c.put(spot(c, q, size, align), q) }
    }
    override func paint(_ pen: Pen, _ s: CGSize) {
        ghosts.forEach { $0.draw(pen) }
        if behind { others.forEach { $0.draw(pen) }; firsts.forEach { $0.draw(pen) } } else { firsts.forEach { $0.draw(pen) }; others.forEach { $0.draw(pen) } }
    }
    override func hit(_ p: CGPoint, _ out: inout [Node]) -> Bool {
        let list = behind ? Array(others) + Array(firsts) : Array(firsts) + Array(others)
        for c in list.reversed() where c.hit(c.inward(p - c.origin), &out) { out.append(self); return true }
        return false
    }
    override var isSpacer: Bool { false }
    override var priority: Double { firsts.first?.priority ?? 0 }
    override func layoutValue(_ k: ObjectIdentifier) -> Any? { firsts.first?.layoutValue(k) }
    override var z: Double { firsts.first?.z ?? 0 }
}
/// Things about a view that its container asks for.
final class ValueNode: Node {
    var own: Double?, zz: Double?, values: [ObjectIdentifier: Any] = [:], container: ContainerValues?
    var hGuide: (HorizontalAlignment, (ViewDimensions) -> CGFloat)?, vGuide: (VerticalAlignment, (ViewDimensions) -> CGFloat)?
    override var priority: Double { own ?? super.priority }
    override var z: Double { zz ?? super.z }
    override func layoutValue(_ k: ObjectIdentifier) -> Any? { values[k] ?? super.layoutValue(k) }
    override func custom(_ h: HorizontalAlignment, _ p: ProposedViewSize) -> CGFloat? { if let (g, f) = hGuide, g == h, let c = children.first { return f(.init(node: c, p: p)) }; return children.first?.custom(h, p) }
    override func custom(_ v: VerticalAlignment, _ p: ProposedViewSize) -> CGFloat? { if let (g, f) = vGuide, g == v, let c = children.first { return f(.init(node: c, p: p)) }; return children.first?.custom(v, p) }
    /// A line of text moved by hand is where everything around it looks for one.
    override func baseline(_ last: Bool, _ p: ProposedViewSize) -> CGFloat? {
        if let (g, f) = vGuide, g == (last ? .lastTextBaseline : .firstTextBaseline), let c = children.first { return f(.init(node: c, p: p)) }
        return super.baseline(last, p)
    }
}
public struct ContainerValues { var values: [AnyHashable: Any] = [:]; public init() {}; public subscript<K: ContainerValueKey>(k: K.Type) -> K.Value { get { values[ObjectIdentifier(k)] as? K.Value ?? K.defaultValue } set { values[ObjectIdentifier(k)] = newValue } } }
public protocol ContainerValueKey { associatedtype Value; static var defaultValue: Value { get } }

extension View {
    public func frame(width: CGFloat? = nil, height: CGFloat? = nil, alignment: Alignment = .center) -> some View { Around(content: self, make: FrameNode.init) { n, _, _ in (n.w, n.hh, n.align) = (width, height, alignment) } }
    public func frame(minWidth: CGFloat? = nil, idealWidth: CGFloat? = nil, maxWidth: CGFloat? = nil, minHeight: CGFloat? = nil, idealHeight: CGFloat? = nil, maxHeight: CGFloat? = nil, alignment: Alignment = .center) -> some View {
        Around(content: self, make: FlexNode.init) { n, _, _ in (n.minW, n.idealW, n.maxW, n.minH, n.idealH, n.maxH, n.align) = (minWidth, idealWidth, maxWidth, minHeight, idealHeight, maxHeight, alignment) }
    }
    public func padding(_ e: EdgeInsets) -> some View { Around(content: self, make: PadNode.init) { n, _, _ in n.e = e } }
    public func padding(_ edges: Edge.Set = .all, _ length: CGFloat? = nil) -> some View { let l = length ?? 16; return padding(EdgeInsets(top: edges.contains(.top) ? l : 0, leading: edges.contains(.leading) ? l : 0, bottom: edges.contains(.bottom) ? l : 0, trailing: edges.contains(.trailing) ? l : 0)) }
    public func padding(_ l: CGFloat) -> some View { padding(.all, l) }
    public func fixedSize(horizontal: Bool = true, vertical: Bool = true) -> some View { Around(content: self, make: FixedNode.init) { n, _, _ in (n.h, n.v) = (horizontal, vertical) } }
    public func position(_ p: CGPoint) -> some View { Around(content: self, make: PositionNode.init) { n, _, _ in n.to = p } }
    public func position(x: CGFloat = 0, y: CGFloat = 0) -> some View { position(CGPoint(x: x, y: y)) }
    public func aspectRatio(_ r: CGFloat? = nil, contentMode m: ContentMode) -> some View { Around(content: self, make: AspectNode.init) { n, _, _ in (n.ratio, n.fill) = (r, m == .fill) } }
    public func scaledToFit() -> some View { aspectRatio(contentMode: .fit) }
    public func scaledToFill() -> some View { aspectRatio(contentMode: .fill) }
    public func layoutPriority(_ v: Double) -> some View { Around(content: self, make: ValueNode.init) { n, _, _ in n.own = v } }
    public func zIndex(_ v: Double) -> some View { Around(content: self, make: ValueNode.init) { n, _, _ in n.zz = v } }
    public func layoutValue<K: LayoutValueKey>(key: K.Type, value: K.Value) -> some View { Around(content: self, make: ValueNode.init) { n, _, _ in n.values[ObjectIdentifier(key)] = value } }
    public func containerValue<V>(_ path: WritableKeyPath<ContainerValues, V>, _ value: V) -> some View { Around(content: self, make: ValueNode.init) { n, _, _ in var c = n.container ?? .init(); c[keyPath: path] = value; n.container = c } }
    public func alignmentGuide(_ g: HorizontalAlignment, computeValue f: @escaping (ViewDimensions) -> CGFloat) -> some View { Around(content: self, make: ValueNode.init) { n, _, _ in n.hGuide = (g, f) } }
    public func alignmentGuide(_ g: VerticalAlignment, computeValue f: @escaping (ViewDimensions) -> CGFloat) -> some View { Around(content: self, make: ValueNode.init) { n, _, _ in n.vGuide = (g, f) } }

    private func layer<B: View>(_ b: B, _ a: Alignment, behind: Bool) -> some View { Paired(first: self, second: b, make: LayerNode.init) { n, _, _ in (n.align, n.behind) = (a, behind) } }
    public func background<B: View>(alignment: Alignment = .center, @ViewBuilder content: () -> B) -> some View { layer(content(), alignment, behind: true) }
    @_disfavoredOverload public func background<B: View>(_ b: B, alignment: Alignment = .center) -> some View { layer(b, alignment, behind: true) }
    public func background<S: ShapeStyle>(_ s: S, ignoresSafeAreaEdges: Edge.Set = .all) -> some View { layer(Rectangle().fill(s), .center, behind: true) }
    public func background<S: ShapeStyle, T: Shape>(_ s: S, in shape: T, fillStyle: FillStyle = .init()) -> some View { layer(shape.fill(s, style: fillStyle), .center, behind: true) }
    public func background<T: Shape>(in shape: T, fillStyle: FillStyle = .init()) -> some View { layer(shape.fill(BackgroundStyle(), style: fillStyle), .center, behind: true) }
    public func overlay<B: View>(alignment: Alignment = .center, @ViewBuilder content: () -> B) -> some View { layer(content(), alignment, behind: false) }
    @_disfavoredOverload public func overlay<B: View>(_ b: B, alignment: Alignment = .center) -> some View { layer(b, alignment, behind: false) }
    public func overlay<S: ShapeStyle, T: Shape>(_ s: S, in shape: T, fillStyle: FillStyle = .init()) -> some View { layer(shape.fill(s, style: fillStyle), .center, behind: false) }
    public func ignoresSafeArea(_ r: SafeAreaRegions = .all, edges: Edge.Set = .all) -> some View { self }
    public func safeAreaInset<V: View>(edge: VerticalEdge, alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> V) -> some View { let c = content(); return VStack(alignment: alignment, spacing: spacing ?? 0) { if edge == .top { c }; self; if edge == .bottom { c } } }
}
public struct SafeAreaRegions: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let all = Self(rawValue: 7), container = Self(rawValue: 1), keyboard = Self(rawValue: 2) }
public enum ContentMode: CaseIterable, Sendable { case fit, fill }

// MARK: Reading the room

@MainActor public struct GeometryProxy {
    let node: Node
    let given: CGSize
    public var size: CGSize { given }
    public func frame(in s: some CoordinateSpaceProtocol) -> CGRect { let g = node.globalFrame; return s._convert(g, node) }
    public var safeAreaInsets: EdgeInsets { .init() }
}
@MainActor public protocol CoordinateSpaceProtocol { func _convert(_ r: CGRect, _ n: Any) -> CGRect }
public struct CoordinateSpace: CoordinateSpaceProtocol, Hashable {
    enum Kind: Hashable { case global, local, named(AnyHashable) }
    let kind: Kind
    public static let global = Self(kind: .global), local = Self(kind: .local)
    public static func named(_ n: some Hashable) -> Self { .init(kind: .named(AnyHashable(n))) }
    public func _convert(_ r: CGRect, _ n: Any) -> CGRect {
        let n = n as! Node
        switch kind {
        case .global: return r
        case .local: return n.bounds
        case .named(let k): guard let s = n.up({ ($0 as? SpaceNode)?.name == k ? $0 : nil }) else { return r }; let o = s.localPoint(r.origin); return .init(origin: o, size: r.size)
        }
    }
    func point(_ g: CGPoint, _ n: Node) -> CGPoint {
        switch kind { case .global: g; case .local: n.localPoint(g); case .named(let k): (n.up { ($0 as? SpaceNode)?.name == k ? $0 : nil })?.localPoint(g) ?? g }
    }
}
public typealias GlobalCoordinateSpace = CoordinateSpace
public typealias NamedCoordinateSpace = CoordinateSpace
extension CoordinateSpaceProtocol where Self == CoordinateSpace {
    public static var global: Self { CoordinateSpace(kind: .global) }
    public static var local: Self { CoordinateSpace(kind: .local) }
    public static func named(_ n: some Hashable) -> Self { CoordinateSpace(kind: .named(AnyHashable(n))) }
}
final class SpaceNode: Node { var name = AnyHashable(0) }

public struct GeometryReader<C: View>: Primitive {
    let content: (GeometryProxy) -> C
    public init(@ViewBuilder content: @escaping (GeometryProxy) -> C) { self.content = content }
    private final class Slot: _Live<GeometryReader<C>> {
        let node: ReaderNode
        var child: _Live<C>!
        var tx = Transaction()
        override init(_ v: GeometryReader<C>, _ c: _Context) { node = ReaderNode(c.host); super.init(v, c); node.env = c.env; node.build = { [weak self] s in self?.build(s) } }
        override var kids: [Element] { child.map { [$0] } ?? [] }
        override func update(_ v: GeometryReader<C>, _ c: _Context) { super.update(v, c); node.env = c.env; tx = c.tx; node.mark(c.tx, host.pass); node.built = nil }
        override func refresh(_ t: Transaction) { tx = t; node.built = nil }
        /// Its content depends on its size, so it is made while things are being placed.
        private func build(_ s: CGSize) {
            let v = host.watching(self, 0, { 0 }) { view.content(GeometryProxy(node: node, given: s)) }
            let c = context(tx)
            if let child { child.update(v, c) } else { child = C._make(v, c) }
            child.settle()
            node.children = child.nodes
            tx = Transaction()
        }
        override func collect(_ out: inout [Node]) { out.append(node) }
        override func transitions(_ out: inout [Transitioning]) {}
    }
    public static func _make(_ v: Self, _ c: _Context) -> _Live<Self> { Slot(v, c) }
}
final class ReaderNode: Node {
    var build: ((CGSize) -> Void)!, built: CGSize?
    override func fit(_ p: ProposedViewSize) -> CGSize { p.replacingUnspecifiedDimensions() }
    override func arrange(_ p: ProposedViewSize) { if built != size { built = size; build(size) }; for c in children { c.put(.zero, .init(size)) } }
    override var priority: Double { 0 }
    override var isSpacer: Bool { false }
}

/// Says when something about a view's place or size changes.
final class WatchNode: Node, Measuring {
    var check: ((Node) -> Void)?, memory: Any?
    func measuredNow() { check?(self) }
}
extension View {
    public func onGeometryChange<T: Equatable>(for: T.Type, of read: @escaping (GeometryProxy) -> T, action: @escaping (T) -> Void) -> some View { onGeometryChange(for: T.self, of: read) { _, v in action(v) } }
    public func onGeometryChange<T: Equatable>(for: T.Type, of read: @escaping (GeometryProxy) -> T, action: @escaping (T, T) -> Void) -> some View {
        Around(content: self, make: WatchNode.init) { n, _, new in
            var last: T? = new ? nil : (n.memory as? T)
            n.check = { n in
                let v = read(GeometryProxy(node: n, given: n.size))
                guard v != last else { return }
                let from = last ?? v
                last = v; (n as! WatchNode).memory = v
                n.host.afterwards { action(from, v) }
            }
        }
    }
    public func coordinateSpace(_ s: NamedCoordinateSpace) -> some View { Around(content: self, make: SpaceNode.init) { n, _, _ in if case .named(let k) = s.kind { n.name = k } } }
    public func coordinateSpace<T: Hashable>(name: T) -> some View { coordinateSpace(.named(name)) }
}

public struct ViewThatFits<C: View>: View {
    let axes: Axis.Set, content: C
    public init(in axes: Axis.Set = [.horizontal, .vertical], @ViewBuilder content: () -> C) { (self.axes, self.content) = (axes, content()) }
    public var body: some View { Container(content: content, make: FitsNode.init) { n, _, _ in n.axes = axes } }
}
final class FitsNode: Node {
    var axes: Axis.Set = []
    private func pick(_ p: ProposedViewSize) -> Node? {
        children.first { c in let s = c.size(.unspecified); return (!axes.contains(.horizontal) || s.width <= (p.width ?? .infinity) + 0.01) && (!axes.contains(.vertical) || s.height <= (p.height ?? .infinity) + 0.01) } ?? children.last
    }
    private var chosen: Node?
    override func fit(_ p: ProposedViewSize) -> CGSize { pick(p)?.size(p) ?? .zero }
    override func arrange(_ p: ProposedViewSize) { chosen = pick(p); chosen?.put(.zero, p) }
    override func paint(_ pen: Pen, _ s: CGSize) { chosen?.draw(pen) }
    override func hit(_ p: CGPoint, _ out: inout [Node]) -> Bool { guard let c = chosen, c.hit(c.inward(p - c.origin), &out) else { return false }; out.append(self); return true }
    override func baseline(_ last: Bool, _ p: ProposedViewSize) -> CGFloat? { pick(p)?.baseline(last, p) }
}

// MARK: Grids

public struct GridItem: Sendable {
    public enum Size: Sendable { case fixed(CGFloat), flexible(minimum: CGFloat = 10, maximum: CGFloat = .infinity), adaptive(minimum: CGFloat, maximum: CGFloat = .infinity) }
    public var size: Size, spacing: CGFloat?, alignment: Alignment?
    public init(_ s: Size = .flexible(), spacing: CGFloat? = nil, alignment: Alignment? = nil) { (size, self.spacing, self.alignment) = (s, spacing, alignment) }
}
public struct LazyVGrid<C: View>: View {
    let columns: [GridItem], alignment: HorizontalAlignment, spacing: CGFloat?, content: C
    public init(columns: [GridItem], alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, pinnedViews: PinnedScrollableViews = [], @ViewBuilder content: () -> C) { (self.columns, self.alignment, self.spacing, self.content) = (columns, alignment, spacing, content()) }
    public var body: some View { Container(content: content, make: GridNode.init) { n, _, _ in (n.columns, n.gap) = (columns, spacing ?? 8) } }
}
final class GridNode: Node {
    var columns: [GridItem] = [], gap: CGFloat = 8
    private func widths(_ room: CGFloat?) -> [(w: CGFloat, gap: CGFloat, align: Alignment)] {
        var list: [(GridItem.Size, CGFloat, Alignment)] = []
        let all = room ?? columns.reduce(0) { a, c in a + { switch c.size { case .fixed(let w): w; case .flexible(let m, _): m; case .adaptive(let m, _): m } }() }
        for c in columns {
            if case .adaptive(let m, let x) = c.size { let g = c.spacing ?? 8, n = max(1, Int((all + g) / (m + g))); for _ in 0..<n { list.append((.flexible(minimum: m, maximum: x), g, c.alignment ?? .center)) } } else { list.append((c.size, c.spacing ?? 8, c.alignment ?? .center)) }
        }
        var left = all - list.dropLast().reduce(0) { $0 + $1.1 }, flex = 0
        for l in list { if case .fixed(let w) = l.0 { left -= w } else { flex += 1 } }
        return list.map { size, g, a in
            switch size {
            case .fixed(let w): return (w, g, a)
            case .flexible(let m, let x), .adaptive(let m, let x): let w = min(x, max(m, left / CGFloat(max(1, flex)))); left -= w; flex -= 1; return (w, g, a)
            }
        }
    }
    private func run(_ room: CGFloat?, _ place: Bool) -> CGSize {
        let w = widths(room), n = max(1, w.count), all = w.reduce(0) { $0 + $1.w } + w.dropLast().reduce(0) { $0 + $1.gap }
        var y: CGFloat = 0
        for start in stride(from: 0, to: children.count, by: n) {
            let row = Array(children[start..<min(children.count, start + n)])
            let tall = row.enumerated().map { $1.size(.init(width: w[$0].w, height: nil)).height }.max() ?? 0
            if place { var x: CGFloat = 0; for (i, c) in row.enumerated() { let p = ProposedViewSize(width: w[i].w, height: tall), o = spot(c, p, .init(width: w[i].w, height: tall), w[i].align); c.put(.init(x: x + o.x, y: y + o.y), p); x += w[i].w + w[i].gap } }
            y += tall + (start + n < children.count ? gap : 0)
        }
        return .init(width: all, height: y)
    }
    override func fit(_ p: ProposedViewSize) -> CGSize { run(p.width, false) }
    override func arrange(_ p: ProposedViewSize) { _ = run(size.width, true) }
    override var priority: Double { 0 }
}
public struct Grid<C: View>: View {
    let alignment: Alignment, h: CGFloat, v: CGFloat, content: C
    public init(alignment: Alignment = .center, horizontalSpacing: CGFloat? = nil, verticalSpacing: CGFloat? = nil, @ViewBuilder content: () -> C) { (self.alignment, h, v, self.content) = (alignment, horizontalSpacing ?? 8, verticalSpacing ?? 8, content()) }
    public var body: some View { Container(content: content, make: TableNode.init) { n, _, _ in (n.align, n.h, n.v) = (alignment, h, v) } }
}
public struct GridRow<C: View>: View {
    let alignment: VerticalAlignment?, content: C
    public init(alignment: VerticalAlignment? = nil, @ViewBuilder content: () -> C) { (self.alignment, self.content) = (alignment, content()) }
    public var body: some View { Container(content: content, make: RowNode.init) { _, _, _ in } }
}
final class RowNode: Node {}
final class TableNode: Node {
    var align = Alignment.center, h: CGFloat = 8, v: CGFloat = 8
    /// How much each of some rows or columns gets: what it asks for, or a fair share of the room there is.
    private func share(_ least: [CGFloat], _ usual: [CGFloat], _ most: [CGFloat], _ gap: CGFloat, _ room: CGFloat?) -> [CGFloat] {
        guard let room, room.isFinite else { return room == nil ? usual : most }
        var out = usual, left = room - gap * CGFloat(max(0, usual.count - 1))
        for (n, i) in usual.indices.sorted(by: { let x = most[$0] - least[$0], y = most[$1] - least[$1]; return x == y ? $0 < $1 : x < y }).enumerated() {
            out[i] = min(most[i], max(least[i], left / CGFloat(usual.count - n))); left -= out[i]
        }
        return out
    }
    private var known: [ProposedViewSize: (w: [CGFloat], tall: [CGFloat])] = [:], knownIn = -1
    private func sums(_ p: ProposedViewSize) -> (w: [CGFloat], tall: [CGFloat]) {
        if knownIn != host.pass { known = [:]; knownIn = host.pass }
        if let k = known[p] { return k }
        let rows = children.filter { $0 is RowNode }, n = rows.map(\.children.count).max() ?? 0
        func across(_ w: CGFloat?) -> [CGFloat] { (0..<n).map { i in rows.map { i < $0.children.count ? $0.children[i].size(.init(width: w, height: nil)).width : 0 }.max() ?? 0 } }
        let w = share(across(0), across(nil), across(.infinity), h, p.width), full = w.reduce(0, +) + h * CGFloat(max(0, n - 1))
        func down(_ t: CGFloat?) -> [CGFloat] { children.map { r in r is RowNode ? r.children.enumerated().map { $1.size(.init(width: w[$0], height: t)).height }.max() ?? 0 : r.size(.init(width: n == 0 ? p.width : full, height: t)).height } }
        let out = (w, share(down(0), down(nil), down(.infinity), v, p.height))
        known[p] = out
        return out
    }
    override func fit(_ p: ProposedViewSize) -> CGSize { let s = sums(p); return .init(width: s.w.reduce(0, +) + h * CGFloat(max(0, s.w.count - 1)), height: s.tall.reduce(0, +) + v * CGFloat(max(0, s.tall.count - 1))) }
    override func arrange(_ p: ProposedViewSize) {
        let s = sums(p)
        var y: CGFloat = 0
        for (r, t) in zip(children, s.tall) {
            r.put(.init(x: 0, y: y), .init(width: size.width, height: t), fixed: .init(width: size.width, height: t))
            var x: CGFloat = 0
            if r is RowNode { for (i, c) in r.children.enumerated() { let q = ProposedViewSize(width: s.w[i], height: t), o = spot(c, q, .init(width: s.w[i], height: t), align); c.put(.init(x: x + o.x, y: o.y), q); x += s.w[i] + h } }
            y += t + v
        }
    }
}
