// What can be done to something once it has its place: faded, moved, scaled, turned, blurred, cut to a shape.

final class LookNode: Node {
    var opacity = Moving(1.0), scale = Moving(CGSize(width: 1, height: 1)), offset = Moving(CGSize.zero), share = Moving(CGSize.zero), blur = Moving<CGFloat>(0), angle = Moving(0.0), saturation = Moving(1.0)
    var anchor = UnitPoint.center, hits = true
    override func paint(_ pen: Pen, _ s: CGSize) {
        let t = pen.now, a = opacity.value(t), k = scale.value(t), o = offset.value(t), h = share.value(t), b = blur.value(t), r = angle.value(t), c = saturation.value(t)
        if opacity.isMoving || scale.isMoving || offset.isMoving || share.isMoving || blur.isMoving || angle.isMoving || saturation.isMoving { pen.moving = true }
        guard a > 0.002, k.width != 0, k.height != 0 else { return }
        pen.save(); defer { pen.restore() }
        pen.concat(matrix(k, CGSize(width: o.width + h.width * s.width, height: o.height + h.height * s.height), r, s))
        if b > 0.05 || c < 0.995 { pen.begin(opacity: min(1, a), blur: b, saturation: c, mask: nil); paintChildren(pen); pen.end() } else { pen.faded(min(1, a), simple: simple) { paintChildren(pen) } }
    }
    private func matrix(_ k: CGSize, _ o: CGSize, _ r: Double, _ s: CGSize) -> CGAffineTransform {
        if k.width == 1, k.height == 1, r == 0 { return CGAffineTransform(translationX: o.width, y: o.height) }
        let x = s.width * anchor.x, y = s.height * anchor.y
        return CGAffineTransform(translationX: x + o.width, y: y + o.height).rotated(by: r).scaledBy(x: k.width, y: k.height).translatedBy(x: -x, y: -y)
    }
    private var final: CGAffineTransform { let h = share.target, o = offset.target; return matrix(scale.target, CGSize(width: o.width + h.width * size.width, height: o.height + h.height * size.height), angle.target, size) }
    override func outward(_ p: CGPoint) -> CGPoint { p.applying(final) }
    override func inward(_ p: CGPoint) -> CGPoint { p.applying(final.inverted()) }
    override func hit(_ p: CGPoint, _ out: inout [Node]) -> Bool { hits && opacity.target > 0.001 ? super.hit(p, &out) : false }
}
final class ClipNode: Node {
    var shape: ((CGRect, Pen?) -> Path)!
    override func paint(_ pen: Pen, _ s: CGSize) { pen.save(); pen.clip(shape(CGRect(origin: .zero, size: s), pen)); paintChildren(pen); pen.restore() }
    override func hit(_ p: CGPoint, _ out: inout [Node]) -> Bool { shape(bounds, nil).contains(p) && super.hit(p, &out) }
}
/// Only where something else is drawn.
final class MaskNode: Pairing {
    override func fit(_ p: ProposedViewSize) -> CGSize { firsts.first?.size(p) ?? .zero }
    var align = Alignment.center
    override func arrange(_ p: ProposedViewSize) { firsts.forEach { $0.put(.zero, p) }; let q = ProposedViewSize(size); for c in others { c.put(spot(c, q, size, align), q) } }
    override func paint(_ pen: Pen, _ s: CGSize) {
        // A gradient or a plain shape can be drawn through; that is all Nook masks with.
        var look: Paint?, r = CGRect(origin: .zero, size: s)
        func find(_ n: Node, _ at: CGPoint) { if let n = n as? ShapeNode, look == nil { look = n.paint.value(pen); r = CGRect(origin: at, size: n.size) }; for c in n.children { find(c, at + c.origin) } }
        others.forEach { find($0, $0.origin) }
        pen.begin(opacity: 1, blur: 0, saturation: 1, mask: look.map { ($0, r) }); firsts.forEach { $0.draw(pen) }; pen.end()
    }
    override func hit(_ p: CGPoint, _ out: inout [Node]) -> Bool { for c in firsts where c.hit(c.inward(p - c.origin), &out) { out.append(self); return true }; return false }
}
final class ShadowNode: Node {
    var color = RGBA.black, radius: CGFloat = 0, by = CGSize.zero
    override func paint(_ pen: Pen, _ s: CGSize) {
        // Cast by the outline of whatever is inside.
        var path: Path?
        func find(_ n: Node, _ at: CGPoint) { guard path == nil else { return }; if let n = n as? ShapeNode, !n.clear, n.stroke == nil { path = n.still(n.bounds).offsetBy(dx: at.x, dy: at.y) } else if let c = n as? ClipNode { path = c.shape(c.bounds, nil).offsetBy(dx: at.x, dy: at.y) }; for c in n.children { find(c, at + c.origin) } }
        for c in children { find(c, c.origin) }
        if let path, color.a > 0 { pen.shadow(path, color, radius: radius, offset: by) }
        paintChildren(pen)
    }
}
/// Decides what counts as being on it.
final class AreaNode: Node {
    var shape: ((CGRect) -> Path)?, allows = true
    override func hit(_ p: CGPoint, _ out: inout [Node]) -> Bool {
        guard allows else { return false }
        guard let shape else { return super.hit(p, &out) }
        guard shape(bounds).contains(p) else { return false }
        for c in children.reversed() where c.hit(c.inward(p - c.origin), &out) { out.append(self); return true }
        out.append(self)
        return true
    }
}

extension View {
    func look(_ change: @escaping (LookNode, Animation?, Double) -> Void) -> some View { Around(content: self, make: LookNode.init) { n, c, new in change(n, new ? nil : c.tx.animation, n.host.now) } }
    func _look(opacity: Double, scale: CGSize, anchor: UnitPoint, blur: CGFloat, offset: CGSize, share: CGSize) -> some View {
        look { n, a, t in n.opacity.go(opacity, a, t); n.scale.go(scale, a, t); n.anchor = anchor; n.blur.go(blur, a, t); n.offset.go(offset, a, t); n.share.go(share, a, t) }
    }
    public func opacity(_ o: Double) -> some View { look { $0.opacity.go(o, $1, $2) } }
    public func scaleEffect(_ s: CGFloat, anchor: UnitPoint = .center) -> some View { look { $0.scale.go(.init(width: s, height: s), $1, $2); $0.anchor = anchor } }
    public func scaleEffect(_ s: CGSize, anchor: UnitPoint = .center) -> some View { look { $0.scale.go(s, $1, $2); $0.anchor = anchor } }
    public func scaleEffect(x: CGFloat = 1, y: CGFloat = 1, anchor: UnitPoint = .center) -> some View { scaleEffect(CGSize(width: x, height: y), anchor: anchor) }
    public func rotationEffect(_ r: Angle, anchor: UnitPoint = .center) -> some View { look { $0.angle.go(r.radians, $1, $2); $0.anchor = anchor } }
    public func rotation3DEffect(_ r: Angle, axis: (x: CGFloat, y: CGFloat, z: CGFloat), anchor: UnitPoint = .center, anchorZ: CGFloat = 0, perspective: CGFloat = 1) -> some View { look { $0.scale.go(.init(width: axis.y != 0 ? cos(r.radians) : 1, height: axis.x != 0 ? cos(r.radians) : 1), $1, $2); $0.anchor = anchor } }
    public func offset(_ o: CGSize) -> some View { look { $0.offset.go(o, $1, $2) } }
    public func offset(x: CGFloat = 0, y: CGFloat = 0) -> some View { offset(CGSize(width: x, height: y)) }
    public func blur(radius: CGFloat, opaque: Bool = false) -> some View { look { $0.blur.go(radius, $1, $2) } }
    public func saturation(_ s: Double) -> some View { look { $0.saturation.go(s, $1, $2) } }
    public func grayscale(_ s: Double) -> some View { saturation(1 - s) }
    public func brightness(_ b: Double) -> some View { self }
    public func contrast(_ b: Double) -> some View { self }
    public func compositingGroup() -> some View { self }
    public func drawingGroup() -> some View { self }
    public func geometryGroup() -> some View { self }
    public func luminanceToAlpha() -> some View { self }
    public func blendMode(_ m: BlendMode) -> some View { self }
    public func clipShape<S: Shape>(_ s: S, style: FillStyle = .init()) -> some View { modifier(Clips(shape: s)) }
    public func clipped(antialiased: Bool = false) -> some View { clipShape(Rectangle()) }
    public func cornerRadius(_ r: CGFloat) -> some View { clipShape(RoundedRectangle(cornerRadius: r)) }
    public func mask<M: View>(alignment: Alignment = .center, @ViewBuilder _ m: () -> M) -> some View { Paired(first: self, second: m(), make: MaskNode.init) { n, _, _ in n.align = alignment } }
    public func mask<M: View>(_ m: M) -> some View { mask { m } }
    public func shadow(color: Color = Color(white: 0, opacity: 0.33), radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0) -> some View { Around(content: self, make: ShadowNode.init) { n, c, _ in (n.color, n.radius, n.by) = (color.resolve(c.env), radius, .init(width: x, height: y)) } }
    public func contentShape<S: Shape>(_ s: S, eoFill: Bool = false) -> some View { Around(content: self, make: AreaNode.init) { n, _, _ in n.shape = { s.path(in: $0) } } }
    public func contentShape<S: Shape>(_ k: ContentShapeKinds, _ s: S, eoFill: Bool = false) -> some View { contentShape(s) }
    public func allowsHitTesting(_ on: Bool) -> some View { Around(content: self, make: AreaNode.init) { n, _, _ in n.allows = on } }
    public func hidden() -> some View { opacity(0) }
    public func disabled(_ off: Bool) -> some View { told { if off { $0.env.isEnabled = false } } }
    public func glassEffect(_ g: Glass = .regular, in s: some Shape = .capsule) -> some View { background(g.paint, in: s) }
    public func glassEffectID<ID: Hashable>(_ id: ID?, in ns: Namespace.ID) -> some View { self }
}
public enum BlendMode: Sendable { case normal, multiply, screen, overlay, plusLighter, plusDarker, destinationOut, softLight, hardLight, difference, luminosity, color }
public struct ContentShapeKinds: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let interaction = Self(rawValue: 1), dragPreview = Self(rawValue: 2), focusEffect = Self(rawValue: 4) }
public struct Glass: Sendable {
    var level = 0.1, colour: Color?
    public static let regular = Glass(), clear = Glass(level: 0.06), identity = Glass(level: 0)
    public func tint(_ c: Color?) -> Glass { var g = self; g.colour = c; return g }
    public func interactive(_ on: Bool = true) -> Glass { self }
    var paint: Color { level == 0 ? .clear : colour ?? Color(red: 0.16, green: 0.16, blue: 0.17, opacity: 0.94) }
}
public struct GlassEffectContainer<C: View>: View { let content: C; public init(spacing: CGFloat? = nil, @ViewBuilder content: () -> C) { self.content = content() }; public var body: some View { content } }

private struct Clips<S: Shape>: ViewModifier {
    let shape: S
    func body(content: Content) -> some View { ClipView(content: content, shape: shape) }
}
private struct ClipView<C: View, S: Shape>: View {
    let content: C, shape: S
    @State private var motion = Held(Moving<S.AnimatableData>(.zero))
    var body: some View {
        let shape = shape, motion = motion
        Around(content: content, make: ClipNode.init) { n, c, new in
            if new { motion.value.jump(shape.animatableData) } else { motion.value.go(shape.animatableData, c.tx.animation, n.host.now) }
            n.shape = { r, pen in
                guard let pen, motion.value.isMoving else { return shape.path(in: r) }
                var s = shape; s.animatableData = motion.value.value(pen.now); pen.moving = true
                return s.path(in: r)
            }
        }
    }
}

// MARK: Accessibility and other words about a view. Kept so the same source builds; Windows' own reader support is separate.

public struct AccessibilityTraits: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let isButton = Self(rawValue: 1), isHeader = Self(rawValue: 2), isSelected = Self(rawValue: 4), isToggle = Self(rawValue: 8), isImage = Self(rawValue: 16), isLink = Self(rawValue: 32), updatesFrequently = Self(rawValue: 64), isStaticText = Self(rawValue: 128), isModal = Self(rawValue: 256), isSearchField = Self(rawValue: 512), playsSound = Self(rawValue: 1024), startsMediaSession = Self(rawValue: 2048), allowsDirectInteraction = Self(rawValue: 4096)
}
public enum AccessibilityChildBehavior: Sendable { case ignore, contain, combine }
public enum AccessibilityAdjustmentDirection: Sendable { case increment, decrement }
public enum AccessibilityActionKind: Sendable { case `default`, escape, magicTap, delete, showMenu }
final class SpeakNode: Node { var label: String?, traits = AccessibilityTraits(), act: (() -> Void)?, value: String? }
extension View {
    func speaks(_ f: @escaping (SpeakNode) -> Void) -> some View { Around(content: self, make: SpeakNode.init) { n, _, _ in f(n) } }
    public func accessibilityElement(children: AccessibilityChildBehavior = .ignore) -> some View { self }
    public func accessibilityLabel<S: StringProtocol>(_ s: S) -> some View { let s = Here.say(String(s)); return speaks { $0.label = s } }
    public func accessibilityLabel(_ t: Text) -> some View { let s = t.string; return speaks { $0.label = s } }
    public func accessibilityValue<S: StringProtocol>(_ s: S) -> some View { let s = String(s); return speaks { $0.value = s } }
    public func accessibilityHint<S: StringProtocol>(_ s: S) -> some View { self }
    public func accessibilityHidden(_ on: Bool) -> some View { self }
    public func accessibilityAddTraits(_ t: AccessibilityTraits) -> some View { speaks { $0.traits = t } }
    public func accessibilityRemoveTraits(_ t: AccessibilityTraits) -> some View { self }
    public func accessibilityAction(_ k: AccessibilityActionKind = .default, _ f: @escaping () -> Void) -> some View { speaks { $0.act = f } }
    public func accessibilityAction(named: String, _ f: @escaping () -> Void) -> some View { self }
    public func accessibilityAdjustableAction(_ f: @escaping (AccessibilityAdjustmentDirection) -> Void) -> some View { self }
    public func accessibilityIdentifier(_ s: String) -> some View { self }
    public func accessibilitySortPriority(_ p: Double) -> some View { self }
    public func accessibilityRepresentation<V: View>(@ViewBuilder _ v: () -> V) -> some View { self }
    public func help(_ s: String) -> some View { Around(content: self, make: HelpNode.init) { n, _, _ in n.text = Here.say(s) } }
    public func help(_ t: Text) -> some View { help(t.string) }
    public func scrollEdgeEffectStyle(_ s: ScrollEdgeEffectStyle?, for e: Edge.Set) -> some View { self }
    public func allowsWindowActivationEvents(_ on: Bool?) -> some View { self }
    public func speechAnnouncementsQueued(_ on: Bool = true) -> some View { self }
}
public struct ScrollEdgeEffectStyle: Sendable { public static let soft = Self(), hard = Self(), automatic = Self() }
/// The words shown when the pointer rests on something.
final class HelpNode: Node { var text = "" }
