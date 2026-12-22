// Core Animation, as much of it as Nook uses: layers with a place, a transform and a mask, and animations that are handed
// over once and then play by the clock. The same code that moves the notch on a Mac moves it here.

public struct CATransform3D: Equatable, Sendable {
    var t = CGAffineTransform.identity
    init(_ t: CGAffineTransform) { self.t = t }
    public init() {}
    public var m11: CGFloat { get { t.a } set { t.a = newValue } }
    public var m22: CGFloat { get { t.d } set { t.d = newValue } }
    public var m41: CGFloat { get { t.tx } set { t.tx = newValue } }
    public var m42: CGFloat { get { t.ty } set { t.ty = newValue } }
}
nonisolated public let CATransform3DIdentity = CATransform3D(.identity)
nonisolated public func CATransform3DMakeTranslation(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CATransform3D { .init(.init(translationX: x, y: y)) }
nonisolated public func CATransform3DMakeScale(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CATransform3D { .init(.init(scaleX: x, y: y)) }
nonisolated public func CATransform3DMakeAffineTransform(_ t: CGAffineTransform) -> CATransform3D { .init(t) }
nonisolated public func CATransform3DScale(_ t: CATransform3D, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CATransform3D { .init(t.t.scaledBy(x: x, y: y)) }
nonisolated public func CATransform3DTranslate(_ t: CATransform3D, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CATransform3D { .init(t.t.translatedBy(x: x, y: y)) }
nonisolated public func CATransform3DConcat(_ a: CATransform3D, _ b: CATransform3D) -> CATransform3D { .init(a.t.concatenating(b.t)) }
nonisolated public func CATransform3DGetAffineTransform(_ t: CATransform3D) -> CGAffineTransform { t.t }

#if canImport(Darwin)
nonisolated extension Path {
    public init(_ p: CGPath) {
        var out = Path()
        p.applyWithBlock { e in
            let q = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint: out.move(to: q[0])
            case .addLineToPoint: out.addLine(to: q[0])
            case .addQuadCurveToPoint: out.addQuadCurve(to: q[1], control: q[0])
            case .addCurveToPoint: out.addCurve(to: q[2], control1: q[0], control2: q[1])
            default: out.closeSubpath()
            }
        }
        self = out
    }
    public var cgPath: CGPath {
        let q = CGMutablePath()
        forEach { switch $0 { case .move(let a): q.move(to: a); case .line(let a): q.addLine(to: a); case .quadCurve(let a, let b): q.addQuadCurve(to: a, control: b); case .curve(let a, let b, let d): q.addCurve(to: a, control1: b, control2: d); case .closeSubpath: q.closeSubpath() } }
        return q
    }
}
#else
nonisolated public class CGPath: Equatable, @unchecked Sendable {
    fileprivate(set) var path: Path
    init(_ p: Path) { path = p }
    public convenience init(rect: CGRect, transform: UnsafePointer<CGAffineTransform>?) { self.init(Path(rect).applying(transform?.pointee ?? .identity)) }
    public convenience init(ellipseIn r: CGRect, transform: UnsafePointer<CGAffineTransform>?) { self.init(Path(ellipseIn: r).applying(transform?.pointee ?? .identity)) }
    public convenience init(roundedRect r: CGRect, cornerWidth: CGFloat, cornerHeight: CGFloat, transform: UnsafePointer<CGAffineTransform>?) { self.init(Path(roundedRect: r, cornerRadius: cornerWidth, style: .circular).applying(transform?.pointee ?? .identity)) }
    public static func == (a: CGPath, b: CGPath) -> Bool { a === b || a.path == b.path }
    public func copy(using t: UnsafePointer<CGAffineTransform>?) -> CGPath? { CGPath(path.applying(t?.pointee ?? .identity)) }
    public func copy() -> CGPath? { CGPath(path) }
    public var boundingBoxOfPath: CGRect { path.boundingRect }
    public var boundingBox: CGRect { path.boundingRect }
    public var isEmpty: Bool { path.isEmpty }
    public func contains(_ p: CGPoint) -> Bool { path.contains(p) }
}
nonisolated public final class CGMutablePath: CGPath, @unchecked Sendable {
    public init() { super.init(Path()) }
    public func move(to p: CGPoint) { path.move(to: p) }
    public func addLine(to p: CGPoint) { path.addLine(to: p) }
    public func addLines(between p: [CGPoint]) { path.addLines(p) }
    public func addQuadCurve(to p: CGPoint, control c: CGPoint) { path.addQuadCurve(to: p, control: c) }
    public func addCurve(to p: CGPoint, control1 a: CGPoint, control2 b: CGPoint) { path.addCurve(to: p, control1: a, control2: b) }
    public func addRect(_ r: CGRect) { path.addRect(r) }
    public func addEllipse(in r: CGRect) { path.addEllipse(in: r) }
    public func addPath(_ p: CGPath) { path.addPath(p.path) }
    public func addRoundedRect(in r: CGRect, cornerWidth: CGFloat, cornerHeight: CGFloat) { path.addRoundedRect(in: r, cornerSize: .init(width: cornerWidth, height: cornerHeight), style: .circular) }
    public func closeSubpath() { path.closeSubpath() }
}
nonisolated extension Path {
    public init(_ p: CGPath) { self = p.path }
    public var cgPath: CGPath { .init(self) }
}
#endif
nonisolated extension Path {
    /// Part of the way to another made of the same run of pieces.
    func mixed(_ o: Path, _ k: CGFloat) -> Path {
        guard parts.count == o.parts.count else { return k < 0.5 ? self : o }
        func m(_ a: CGPoint, _ b: CGPoint) -> CGPoint { .init(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k) }
        var p = Path()
        p.parts = zip(parts, o.parts).map { a, b in
            switch (a, b) {
            case (.move(let a), .move(let b)): .move(to: m(a, b))
            case (.line(let a), .line(let b)): .line(to: m(a, b))
            case (.quadCurve(let a, let c), .quadCurve(let b, let d)): .quadCurve(to: m(a, b), control: m(c, d))
            case (.curve(let a, let c, let e), .curve(let b, let d, let f)): .curve(to: m(a, b), control1: m(c, d), control2: m(e, f))
            default: k < 0.5 ? a : b
            }
        }
        return p
    }
}

// MARK: Values

enum LayerValue {
    case num(CGFloat), nums([CGFloat]), turn(CGAffineTransform), path(Path), rect(CGRect), point(CGPoint), size(CGSize), color(RGBA)
    init?(_ v: Any?, _ key: String) {
        guard let v else { return nil }
        if let l = v as? LayerValue { self = l; return }
        if key == "path" {
            #if canImport(Darwin)
            if CFGetTypeID(v as CFTypeRef) == CGPath.typeID { self = .path(Path(v as! CGPath)); return }
            #else
            if let p = v as? CGPath { self = .path(Path(p)); return }
            #endif
            return nil
        }
        if key.lowercased().hasSuffix("color") {
            #if canImport(Darwin)
            guard CFGetTypeID(v as CFTypeRef) == CGColor.typeID else { return nil }
            let c = CGColorParts(v as! CGColor)
            #else
            guard let v = v as? CGColor else { return nil }
            let c = CGColorParts(v)
            #endif
            self = .color(.init(c.0, c.1, c.2, c.3)); return
        }
        switch v {
        case let v as CATransform3D: self = .turn(v.t)
        case let v as CGAffineTransform: self = .turn(v)
        case let v as CGFloat: self = .num(v)
        case let v as Double: self = .num(v)
        case let v as Float: self = .num(CGFloat(v))
        case let v as Int: self = .num(CGFloat(v))
        case let v as [NSNumber]: self = .nums(v.map { CGFloat($0.doubleValue) })
        case let v as NSNumber: self = .num(CGFloat(v.doubleValue))
        case let v as CGRect: self = .rect(v)
        case let v as CGPoint: self = .point(v)
        case let v as CGSize: self = .size(v)
        default: return nil
        }
    }
    func mixed(_ o: LayerValue, _ k: CGFloat) -> LayerValue {
        func m(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * k }
        switch (self, o) {
        case (.num(let a), .num(let b)): return .num(m(a, b))
        case (.nums(let a), .nums(let b)) where a.count == b.count: return .nums(zip(a, b).map(m))
        case (.turn(let a), .turn(let b)): return .turn(.init(a: m(a.a, b.a), b: m(a.b, b.b), c: m(a.c, b.c), d: m(a.d, b.d), tx: m(a.tx, b.tx), ty: m(a.ty, b.ty)))
        case (.path(let a), .path(let b)): return .path(a.mixed(b, k))
        case (.rect(let a), .rect(let b)): return .rect(.init(x: m(a.minX, b.minX), y: m(a.minY, b.minY), width: m(a.width, b.width), height: m(a.height, b.height)))
        case (.point(let a), .point(let b)): return .point(.init(x: m(a.x, b.x), y: m(a.y, b.y)))
        case (.size(let a), .size(let b)): return .size(.init(width: m(a.width, b.width), height: m(a.height, b.height)))
        case (.color(let a), .color(let b)): return .color(a + (b - a).scaled(by: k))
        default: return k < 0.5 ? self : o
        }
    }
    var any: Any {
        switch self { case .num(let v): v; case .nums(let v): v.map { NSNumber(value: Double($0)) }; case .turn(let t): CATransform3D(t); case .path(let p): p.cgPath; case .rect(let r): r; case .point(let p): p; case .size(let s): s; case .color(let c): NSColor(c).cgColor }
    }
}
/// How a layer looks at one moment.
struct LayerLook {
    var opacity: CGFloat, bounds: CGRect, position: CGPoint, turn: CGAffineTransform, background: RGBA?, path: Path?, locations: [CGFloat], radius: CGFloat, strokeEnd: CGFloat, over: (Any?, CGFloat)?
    subscript(_ key: String) -> LayerValue? {
        get {
            switch key {
            case "opacity": .num(opacity)
            case "bounds": .rect(bounds)
            case "bounds.size": .size(bounds.size)
            case "bounds.size.width": .num(bounds.width)
            case "bounds.size.height": .num(bounds.height)
            case "position": .point(position)
            case "position.x": .num(position.x)
            case "position.y": .num(position.y)
            case "transform": .turn(turn)
            case "transform.translation.x": .num(turn.tx)
            case "transform.translation.y": .num(turn.ty)
            case "transform.scale", "transform.scale.x": .num(turn.a)
            case "transform.scale.y": .num(turn.d)
            case "path": path.map { .path($0) }
            case "locations": .nums(locations)
            case "cornerRadius": .num(radius)
            case "strokeEnd": .num(strokeEnd)
            case "backgroundColor": background.map { .color($0) }
            default: nil
            }
        }
        set {
            switch (key, newValue) {
            case ("opacity", .num(let v)?): opacity = v
            case ("bounds", .rect(let v)?): bounds = v
            case ("bounds.size", .size(let v)?): bounds.size = v
            case ("bounds.size.width", .num(let v)?): bounds.size.width = v
            case ("bounds.size.height", .num(let v)?): bounds.size.height = v
            case ("position", .point(let v)?): position = v
            case ("position.x", .num(let v)?): position.x = v
            case ("position.y", .num(let v)?): position.y = v
            case ("transform", .turn(let v)?): turn = v
            case ("transform.translation.x", .num(let v)?): turn.tx = v
            case ("transform.translation.y", .num(let v)?): turn.ty = v
            case ("transform.scale", .num(let v)?): turn.a = v; turn.d = v
            case ("transform.scale.x", .num(let v)?): turn.a = v
            case ("transform.scale.y", .num(let v)?): turn.d = v
            case ("path", .path(let v)?): path = v
            case ("locations", .nums(let v)?): locations = v
            case ("cornerRadius", .num(let v)?): radius = v
            case ("strokeEnd", .num(let v)?): strokeEnd = v
            case ("backgroundColor", .color(let v)?): background = v
            default: break
            }
        }
    }
}

// MARK: Animations

public struct CAMediaTimingFillMode: Hashable, Sendable { let before: Bool, after: Bool; public static let forwards = Self(before: false, after: true), backwards = Self(before: true, after: false), both = Self(before: true, after: true), removed = Self(before: false, after: false) }
public struct CAAnimationCalculationMode: Hashable, Sendable { let n: Int; public static let linear = Self(n: 0), discrete = Self(n: 1), cubic = Self(n: 2), paced = Self(n: 3) }
public struct CATransitionType: Hashable, Sendable { let n: Int; public static let fade = Self(n: 0), push = Self(n: 1), moveIn = Self(n: 2), reveal = Self(n: 3) }
public protocol CAAnimationDelegate: AnyObject { func animationDidStop(_ a: CAAnimation, finished: Bool) }

open class CAAnimation: NSObject {
    public var duration: CFTimeInterval = 0, beginTime: CFTimeInterval = 0, timeOffset: CFTimeInterval = 0, speed: Float = 1, repeatCount: Float = 0, autoreverses = false
    public var fillMode = CAMediaTimingFillMode.removed, isRemovedOnCompletion = true, timingFunction: CAMediaTimingFunction?, delegate: CAAnimationDelegate?
    public override init() {}
    var length: Double { duration > 0 ? duration : 0.25 }
    /// Starts from how the layer looks now, unless told otherwise.
    func begin(_ l: LayerLook, _ layer: CALayer) {}
    func set(_ k: Double, _ t: Double, _ l: inout LayerLook) {}
    /// Changes how the layer looks at a time since it was added. False once there is no more to come.
    final func play(_ now: Double, _ l: inout LayerLook) -> Bool {
        var t = now * Double(speed) + timeOffset
        if t < 0 { if fillMode.before { set(eased(0), 0, &l) }; return true }
        let laps = Double(max(1, repeatCount)) * (autoreverses ? 2 : 1)
        if t >= length * laps { if fillMode.after { set(autoreverses ? 0 : 1, autoreverses ? 0 : length, &l) }; return false }
        var back = false
        if laps > 1 { let lap = Int(t / length); t -= Double(lap) * length; back = autoreverses && lap % 2 == 1 }
        if back { t = length - t }
        set(eased(t / length), t, &l)
        return true
    }
    private func eased(_ k: Double) -> Double { timingFunction.map { $0.curve.value(at: k) } ?? k }
}
open class CAPropertyAnimation: CAAnimation { public var keyPath: String?, isAdditive = false, isCumulative = false; public override init() {}; public convenience init(keyPath: String?) { self.init(); self.keyPath = keyPath } }
open class CABasicAnimation: CAPropertyAnimation {
    public var fromValue: Any?, toValue: Any?, byValue: Any?
    fileprivate var a: LayerValue?, b: LayerValue?
    override func begin(_ l: LayerLook, _ layer: CALayer) { let k = keyPath ?? ""; a = LayerValue(fromValue, k) ?? l[k]; b = LayerValue(toValue, k) }
    func amount(_ k: Double, _ t: Double) -> Double { k }
    override func set(_ k: Double, _ t: Double, _ l: inout LayerLook) { guard let key = keyPath, let a, let to = b ?? l[key] else { return }; l[key] = a.mixed(to, amount(k, t)) }
}
public final class CASpringAnimation: CABasicAnimation {
    public var mass: CGFloat = 1, stiffness: CGFloat = 100, damping: CGFloat = 10, initialVelocity: CGFloat = 0
    public override init() {}
    public convenience init(perceptualDuration d: CFTimeInterval, bounce: CGFloat) { self.init(); let s = Spring(duration: d, bounce: bounce); (mass, stiffness, damping) = (s.mass, s.stiffness, s.damping); duration = settlingDuration }
    private var spring: Spring { Spring(mass: mass, stiffness: stiffness, damping: damping) }
    public var settlingDuration: CFTimeInterval { spring.settlingDuration }
    override func amount(_ k: Double, _ t: Double) -> Double { t >= length ? 1 : spring.value(target: 1.0, initialVelocity: Double(initialVelocity), time: t) }
}
public final class CAKeyframeAnimation: CAPropertyAnimation {
    public var values: [Any]?, keyTimes: [NSNumber]?, timingFunctions: [CAMediaTimingFunction]?, calculationMode = CAAnimationCalculationMode.linear, path: CGPath?
    private var made: [LayerValue] = []
    override func begin(_ l: LayerLook, _ layer: CALayer) { let k = keyPath ?? ""; made = (values ?? []).compactMap { LayerValue($0, k) } }
    override func set(_ k: Double, _ t: Double, _ l: inout LayerLook) {
        guard let key = keyPath, let last = made.last else { return }
        guard made.count > 1, k < 1 else { l[key] = last; return }
        var i = Int(k * Double(made.count - 1)), f = k * Double(made.count - 1) - Double(i)
        if let times = keyTimes, times.count == made.count {
            i = max(0, (times.firstIndex { $0.doubleValue > k } ?? times.count - 1) - 1)
            let a = times[i].doubleValue, b = times[i + 1].doubleValue
            f = b > a ? min(1, (k - a) / (b - a)) : 1
        }
        i = min(i, made.count - 2)
        if calculationMode == .discrete { l[key] = made[i]; return }
        if let e = timingFunctions, i < e.count { f = e[i].curve.value(at: f) }
        l[key] = made[i].mixed(made[i + 1], f)
    }
}
public final class CAAnimationGroup: CAAnimation {
    public var animations: [CAAnimation]?
    override func begin(_ l: LayerLook, _ layer: CALayer) { animations?.forEach { if $0.duration == 0 { $0.duration = length }; $0.begin(l, layer) } }
    override func set(_ k: Double, _ t: Double, _ l: inout LayerLook) { animations?.forEach { _ = $0.play(min(t, $0.length - 1e-6) - $0.beginTime, &l) } }
}
/// Only the cross-fade: from the picture that was there to the one there now.
public final class CATransition: CAAnimation {
    public var type = CATransitionType.fade, subtype: String?
    private var was: Any?
    override func begin(_ l: LayerLook, _ layer: CALayer) { was = layer.contents }
    override func set(_ k: Double, _ t: Double, _ l: inout LayerLook) { l.over = (was, k) }
}

// MARK: Transactions

/// Several changes at once. A change to a layer moves only when a duration was asked for.
public final class CATransaction: NSObject {
    private struct One { var still = false, duration: Double?, curve: CAMediaTimingFunction?, done: (() -> Void)?, longest = 0.0 }
    private static var stack: [One] = []
    public static func begin() { stack.append(One(still: stack.last?.still ?? false, duration: stack.last?.duration, curve: stack.last?.curve)) }
    public static func commit() { guard let t = stack.popLast() else { return }; if !stack.isEmpty { stack[stack.count - 1].longest = max(stack.last!.longest, t.longest) }; if let d = t.done { _Platform.later(t.longest, d) } }
    public static func flush() {}
    private static func set(_ f: (inout One) -> Void) { if !stack.isEmpty { f(&stack[stack.count - 1]) } }
    public static func setDisableActions(_ on: Bool) { set { $0.still = on } }
    public static func setAnimationDuration(_ d: Double) { set { $0.duration = d } }
    public static func setAnimationTimingFunction(_ f: CAMediaTimingFunction?) { set { $0.curve = f } }
    public static func setCompletionBlock(_ f: (() -> Void)?) { if stack.isEmpty { if let f { _Platform.soon(f) } } else { set { $0.done = f } } }
    static func added(_ a: CAAnimation) { set { $0.longest = max($0.longest, a.length.isFinite ? a.length : 0) } }
    static func implicit(_ key: String, _ from: Any, _ l: CALayer) {
        guard let t = stack.last, !t.still, let d = t.duration, d > 0 else { return }
        let a = CABasicAnimation(keyPath: key); a.fromValue = from; a.duration = d; a.timingFunction = t.curve
        l.add(a, forKey: key)
    }
}

// MARK: Layers

public struct CALayerContentsGravity: Hashable, Sendable { let n: Int; public static let resize = Self(n: 0), resizeAspect = Self(n: 1), resizeAspectFill = Self(n: 2), center = Self(n: 3), topLeft = Self(n: 4) }
public struct CALayerCornerCurve: Hashable, Sendable { let n: Int; public static let circular = Self(n: 0), continuous = Self(n: 1) }
public struct CACornerMask: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }; public static let layerMinXMinYCorner = Self(rawValue: 1), layerMaxXMinYCorner = Self(rawValue: 2), layerMinXMaxYCorner = Self(rawValue: 4), layerMaxXMaxYCorner = Self(rawValue: 8) }

open class CALayer: NSObject {
    public var bounds = CGRect.zero { didSet { if bounds != oldValue { touch() } } }
    public var position = CGPoint.zero { didSet { if position != oldValue { touch() } } }
    public var anchorPoint = CGPoint(x: 0.5, y: 0.5) { didSet { touch() } }
    public var transform = CATransform3DIdentity { didSet { if transform != oldValue { touch() } } }
    public var opacity: Float = 1 { didSet { if opacity != oldValue { CATransaction.implicit("opacity", oldValue, self); touch() } } }
    public var contents: Any? { didSet { touch() } }
    public var backgroundColor: CGColor? { didSet { touch() } }
    public var cornerRadius: CGFloat = 0 { didSet { if cornerRadius != oldValue { touch() } } }
    public var isHidden = false { didSet { if isHidden != oldValue { touch() } } }
    public var masksToBounds = false, contentsScale: CGFloat = 1, contentsGravity = CALayerContentsGravity.resize, borderWidth: CGFloat = 0, borderColor: CGColor?, zPosition: CGFloat = 0, actions: [String: Any]?, name: String?, shadowOpacity: Float = 0, shadowRadius: CGFloat = 0, shadowOffset = CGSize.zero, shadowColor: CGColor?, shadowPath: CGPath?, cornerCurve = CALayerCornerCurve.circular, maskedCorners: CACornerMask = [], isOpaque = false, allowsEdgeAntialiasing = false, isGeometryFlipped = false, contentsRect = CGRect(x: 0, y: 0, width: 1, height: 1), needsDisplayOnBoundsChange = false, isDoubleSided = true
    public var autoresizingMask: UInt = 0
    public var mask: CALayer? { didSet { oldValue?.superlayer = nil; mask?.superlayer = self; touch() } }
    public private(set) var sublayers: [CALayer]?
    public private(set) weak var superlayer: CALayer?
    /// Those put in after the view already had views in it stand in front of them.
    var ahead: Set<ObjectIdentifier> = []
    weak var view: NSView?
    public required override init() {}
    public init(layer: Any) {}

    public var frame: CGRect {
        get { CGRect(x: position.x - anchorPoint.x * bounds.width, y: position.y - anchorPoint.y * bounds.height, width: bounds.width, height: bounds.height) }
        set { bounds = CGRect(origin: bounds.origin, size: newValue.size); position = CGPoint(x: newValue.minX + anchorPoint.x * newValue.width, y: newValue.minY + anchorPoint.y * newValue.height) }
    }
    func touch() { var l: CALayer? = self; while let c = l { if let v = c.view { v.needsDisplay = true; return }; l = c.superlayer } }
    open func addSublayer(_ l: CALayer) { insertSublayer(l, at: UInt32(sublayers?.count ?? 0)) }
    public func insertSublayer(_ l: CALayer, at i: UInt32) {
        l.removeFromSuperlayer()
        sublayers = sublayers ?? []
        sublayers!.insert(l, at: min(Int(i), sublayers!.count)); l.superlayer = self
        if let view, !view.subviews.isEmpty { ahead.insert(ObjectIdentifier(l)) }
        touch()
    }
    public func insertSublayer(_ l: CALayer, below o: CALayer?) { insertSublayer(l, at: UInt32(sublayers?.firstIndex { $0 === o } ?? 0)) }
    public func insertSublayer(_ l: CALayer, above o: CALayer?) { insertSublayer(l, at: UInt32((sublayers?.firstIndex { $0 === o } ?? (sublayers?.count ?? 0) - 1) + 1)) }
    public func removeFromSuperlayer() { guard let s = superlayer else { return }; s.sublayers?.removeAll { $0 === self }; s.ahead.remove(ObjectIdentifier(self)); s.touch(); superlayer = nil }
    public func setNeedsDisplay() { touch() }
    public func setNeedsLayout() {}
    public func layoutIfNeeded() {}
    public func displayIfNeeded() {}
    public func setAffineTransform(_ t: CGAffineTransform) { transform = .init(t) }
    public func affineTransform() -> CGAffineTransform { transform.t }
    public func convertTime(_ t: CFTimeInterval, from: CALayer?) -> CFTimeInterval { t }
    public func convertTime(_ t: CFTimeInterval, to: CALayer?) -> CFTimeInterval { t }

    // Animations
    private var playing: [(key: String, a: CAAnimation, began: Double)] = []
    public func add(_ a: CAAnimation, forKey k: String?) {
        let key = k ?? "\(ObjectIdentifier(a))"
        a.begin(look(CACurrentMediaTime()), self)
        playing.removeAll { $0.key == key }
        CATransaction.added(a)
        playing.append((key, a, a.beginTime == 0 ? CACurrentMediaTime() : a.beginTime))
        touch()
    }
    public func animation(forKey k: String) -> CAAnimation? { playing.first { $0.key == k }?.a }
    public func animationKeys() -> [String]? { playing.isEmpty ? nil : playing.map(\.key) }
    public func removeAnimation(forKey k: String) { let n = playing.count; playing.removeAll { $0.key == k }; if n != playing.count { touch() } }
    public func removeAllAnimations() { if !playing.isEmpty { playing = []; touch() } }

    func model() -> LayerLook {
        LayerLook(opacity: view.map { $0.alphaValue } ?? CGFloat(opacity), bounds: bounds, position: position, turn: transform.t, background: backgroundColor.map { let c = CGColorParts($0); return RGBA(c.0, c.1, c.2, c.3) }, path: nil, locations: [], radius: cornerRadius, strokeEnd: 1, over: nil)
    }
    final func look(_ now: Double, _ moving: UnsafeMutablePointer<Bool>? = nil) -> LayerLook {
        var l = model(), over: [CAAnimation] = []
        for p in playing where !p.a.play(now - p.began, &l) { if p.a.isRemovedOnCompletion { over.append(p.a) } }
        if !over.isEmpty { playing.removeAll { p in over.contains { $0 === p.a } }; for a in over { a.delegate?.animationDidStop(a, finished: true) } }
        if playing.contains(where: { now - $0.began < 1e4 && ($0.a.isRemovedOnCompletion || (now - $0.began) * Double($0.a.speed) < $0.a.length) }) { moving?.pointee = true }
        return l
    }
    func shape(_ l: LayerLook) { bounds = l.bounds; position = l.position; transform = .init(l.turn); opacity = Float(l.opacity); cornerRadius = l.radius; contents = nil }
    /// How it looks this instant.
    public func presentation() -> Self? { let c = Self(); c.shape(look(CACurrentMediaTime())); return c }
    #if canImport(Darwin)
    open override func value(forKeyPath k: String) -> Any? { model()[k]?.any }
    #else
    open func value(forKeyPath k: String) -> Any? { model()[k]?.any }
    #endif

    // Drawing
    /// From inside a box to outside it, both with y going down, given where Core Animation puts it.
    static func place(_ s: CGSize, _ anchor: CGPoint, _ at: CGPoint, _ turn: CGAffineTransform, in box: CGFloat, flipped: Bool) -> CGAffineTransform {
        let m = CGAffineTransform(translationX: -anchor.x * s.width, y: -anchor.y * s.height).concatenating(turn).concatenating(.init(translationX: at.x, y: at.y))
        return flipped ? m : CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: s.height).concatenating(m).concatenating(.init(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: box))
    }
    final func draw(_ pen: Pen, in box: CGSize, flipped: Bool) {
        guard !isHidden else { return }
        let l = look(pen.now, &pen.moving)
        guard l.opacity > 0.002 else { return }
        pen.save(); defer { pen.restore() }
        pen.concat(Self.place(l.bounds.size, anchorPoint, l.position, l.turn, in: box.height, flipped: flipped))
        if l.opacity > 0.998 { inside(pen, l, flipped) { } } else if sublayers?.isEmpty != false && l.over == nil { pen.faded(l.opacity) { inside(pen, l, flipped) { } } } else { pen.together(opacity: l.opacity) { inside(pen, l, flipped) { } } }
    }
    /// What it holds, with whatever is in the view it belongs to in between.
    final func inside(_ pen: Pen, _ l: LayerLook, _ flipped: Bool, views: () -> Void) {
        let s = l.bounds.size, r = CGRect(origin: .zero, size: s), up = flipped != isGeometryFlipped
        let round = l.radius > 0 ? Path(roundedRect: r, cornerRadius: min(l.radius, min(s.width, s.height) / 2), style: cornerCurve == .continuous ? .continuous : .circular) : Path(r)
        if shadowOpacity > 0, let c = (shadowColor ?? NSColor.black.cgColor) as CGColor? {
            let k = CGColorParts(c), p = shadowPath.map { Path($0).applying(up ? .identity : .init(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: s.height)) } ?? round
            pen.shadow(p, .init(k.0, k.1, k.2, k.3 * Double(shadowOpacity)), radius: shadowRadius, offset: .init(width: shadowOffset.width, height: up ? shadowOffset.height : -shadowOffset.height))
        }
        let cut = masksToBounds || mask is CAShapeLayer
        if cut { pen.save(); if masksToBounds { pen.clip(round) }; if let m = mask as? CAShapeLayer { let k = m.look(pen.now, &pen.moving); if let p = k.path { pen.clip(p.applying(Self.place(k.bounds.size, m.anchorPoint, k.position, k.turn, in: s.height, flipped: up).around(k.bounds.height, up))) } } }
        if let b = l.background, b.a > 0.001 { pen.fill(round, Paint(b), in: r, eo: false) }
        own(pen, l, r, up)
        for c in sublayers ?? [] where !ahead.contains(ObjectIdentifier(c)) { c.draw(pen, in: s, flipped: up) }
        views()
        for c in sublayers ?? [] where ahead.contains(ObjectIdentifier(c)) { c.draw(pen, in: s, flipped: up) }
        if borderWidth > 0, let c = borderColor.map(CGColorParts) { let i = r.insetBy(dx: borderWidth / 2, dy: borderWidth / 2); pen.stroke(l.radius > 0 ? Path(roundedRect: i, cornerRadius: l.radius - borderWidth / 2) : Path(i), StrokeStyle(lineWidth: borderWidth), Paint(.init(c.0, c.1, c.2, c.3)), in: r) }
        if cut { pen.restore() }
    }
    func own(_ pen: Pen, _ l: LayerLook, _ r: CGRect, _ flipped: Bool) {
        if let (was, k) = l.over { picture(pen, was, r, 1); picture(pen, contents, r, k) } else { picture(pen, contents, r, 1) }
    }
    private func picture(_ pen: Pen, _ c: Any?, _ r: CGRect, _ a: Double) {
        guard let c else { return }
        // A view as it is right now, at whatever size this is.
        if let v = c as? NSView { let z = v.bounds.size; if z.width > 0, z.height > 0 { pen.save(); pen.move(r.origin); pen.concat(.init(scaleX: r.width / z.width, y: r.height / z.height)); pen.together(opacity: a) { v._draw(pen) }; pen.restore() }; return }
        if let i = c as? NSImage {
            let ink = i.ink.map { Paint($0) }
            pen.faded(a) {
                if let p = i.picture { pen.picture(p, r, tint: ink, smooth: true) }
                else if let s = i.symbolName, let icon = Icons.find(s) { icon.draw(pen, in: r, ink ?? Paint(.init(0, 0, 0))) }
            }
            return
        }
        #if canImport(Darwin)
        guard CFGetTypeID(c as CFTypeRef) == CGImage.typeID else { return }
        let i = c as! CGImage
        #else
        guard let i = c as? CGImage else { return }
        #endif
        var b = r
        if contentsGravity != .resize {
            let w = CGFloat(i.width) / contentsScale, h = CGFloat(i.height) / contentsScale, k = contentsGravity == .center ? 1 : contentsGravity == .resizeAspect ? min(r.width / w, r.height / h) : max(r.width / w, r.height / h)
            b = CGRect(x: r.midX - w * k / 2, y: r.midY - h * k / 2, width: w * k, height: h * k)
        }
        pen.draw(i, in: b, opacity: a)
    }
}
private extension CGAffineTransform {
    /// For an outline given the way Core Animation has it: from the bottom up, unless flipped.
    func around(_ h: CGFloat, _ flipped: Bool) -> CGAffineTransform { flipped ? self : CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h).concatenating(self) }
}
public struct CAShapeLayerFillRule: Hashable, Sendable { let eo: Bool; public static let nonZero = Self(eo: false), evenOdd = Self(eo: true) }
public struct CAShapeLayerLineCap: Hashable, Sendable { let c: CGLineCap; public static let butt = Self(c: .butt), round = Self(c: .round), square = Self(c: .square) }
public struct CAShapeLayerLineJoin: Hashable, Sendable { let j: CGLineJoin; public static let miter = Self(j: .miter), round = Self(j: .round), bevel = Self(j: .bevel) }
public final class CAShapeLayer: CALayer {
    private var outline: Path?
    public var path: CGPath? { get { outline?.cgPath } set { outline = newValue.map { Path($0) }; touch() } }
    public var fillColor: CGColor? = NSColor.black.cgColor { didSet { touch() } }
    public var strokeColor: CGColor? { didSet { touch() } }
    public var strokeEnd: CGFloat = 1 { didSet { touch() } }
    public var lineWidth: CGFloat = 1, lineCap = CAShapeLayerLineCap.butt, lineJoin = CAShapeLayerLineJoin.miter, fillRule = CAShapeLayerFillRule.nonZero, lineDashPattern: [NSNumber]?
    override func model() -> LayerLook { var l = super.model(); l.path = outline; l.strokeEnd = strokeEnd; return l }
    override func shape(_ l: LayerLook) { super.shape(l); outline = l.path }
    override func own(_ pen: Pen, _ l: LayerLook, _ r: CGRect, _ flipped: Bool) {
        guard var p = l.path else { return }
        if !flipped { p = p.applying(.init(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: r.height)) }
        if let c = fillColor.map(CGColorParts), c.3 > 0.001 { pen.fill(p, Paint(.init(c.0, c.1, c.2, c.3)), in: r, eo: fillRule.eo) }
        if let c = strokeColor.map(CGColorParts), c.3 > 0.001 { pen.stroke(l.strokeEnd < 1 ? p.trimmedPath(from: 0, to: l.strokeEnd) : p, StrokeStyle(lineWidth: lineWidth, lineCap: lineCap.c, lineJoin: lineJoin.j), Paint(.init(c.0, c.1, c.2, c.3)), in: r) }
    }
}
public final class CAGradientLayer: CALayer {
    public var colors: [Any]? { didSet { made = (colors ?? []).compactMap { if case .color(let c)? = LayerValue($0, "color") { c } else { nil } }; touch() } }
    public var locations: [NSNumber]? { didSet { touch() } }
    public var startPoint = CGPoint(x: 0.5, y: 0) { didSet { touch() } }
    public var endPoint = CGPoint(x: 0.5, y: 1) { didSet { touch() } }
    private var made: [RGBA] = []
    override func model() -> LayerLook { var l = super.model(); l.locations = locations?.map { CGFloat($0.doubleValue) } ?? made.indices.map { CGFloat($0) / CGFloat(max(1, made.count - 1)) }; return l }
    override func own(_ pen: Pen, _ l: LayerLook, _ r: CGRect, _ flipped: Bool) {
        guard made.count > 1, l.locations.count == made.count else { return }
        func at(_ p: CGPoint) -> UnitPoint { .init(x: p.x, y: flipped ? p.y : 1 - p.y) }
        pen.fill(Path(r), Paint(.linear(at(startPoint), at(endPoint)), Array(zip(made, l.locations))), in: r, eo: false)
    }
}
public struct CATextLayerAlignmentMode: Hashable, Sendable { let n: Int; public static let left = Self(n: 0), center = Self(n: 1), right = Self(n: 2), natural = Self(n: 0) }
public struct CATextLayerTruncationMode: Hashable, Sendable { let n: Int; public static let none = Self(n: 0), end = Self(n: 1), middle = Self(n: 2) }
public final class CATextLayer: CALayer {
    public var string: Any?, font: Any?, fontSize: CGFloat = 36, foregroundColor: CGColor? = NSColor.white.cgColor, alignmentMode = CATextLayerAlignmentMode.natural, truncationMode = CATextLayerTruncationMode.none, isWrapped = false
    override func own(_ pen: Pen, _ l: LayerLook, _ r: CGRect, _ flipped: Bool) {
        let f = (font as? NSFont)?.resolved ?? NSFont.systemFont(ofSize: fontSize).resolved, c = foregroundColor.map(CGColorParts) ?? (1, 1, 1, 1)
        let t = TextCache.layout([TextRun(text: string as? String ?? "", font: ResolvedFont(size: fontSize, weight: f.weight, design: f.design, wide: 1, italic: false, mono: f.mono), color: nil)], TextShape(width: r.width, lines: isWrapped ? .max : 1, align: .leading, cut: .tail, spacing: 0))
        pen.save(); pen.move(.init(x: alignmentMode.n == 1 ? (r.width - t.size.width) / 2 : alignmentMode.n == 2 ? r.width - t.size.width : 0, y: 0)); pen.text(t, Paint(.init(c.0, c.1, c.2, c.3))); pen.restore()
    }
}
