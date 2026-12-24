nonisolated public struct UnitPoint: Hashable, Sendable {
    public var x: CGFloat, y: CGFloat
    public init(x: CGFloat = 0, y: CGFloat = 0) { (self.x, self.y) = (x, y) }
    public static let zero = UnitPoint(), center = UnitPoint(x: 0.5, y: 0.5), top = UnitPoint(x: 0.5, y: 0), bottom = UnitPoint(x: 0.5, y: 1)
    public static let leading = UnitPoint(x: 0, y: 0.5), trailing = UnitPoint(x: 1, y: 0.5)
    public static let topLeading = UnitPoint(x: 0, y: 0), topTrailing = UnitPoint(x: 1, y: 0), bottomLeading = UnitPoint(x: 0, y: 1), bottomTrailing = UnitPoint(x: 1, y: 1)
}

nonisolated public struct Angle: Hashable, Sendable, Comparable, Animatable {
    public var radians: Double
    public init() { radians = 0 }
    public init(radians: Double) { self.radians = radians }
    public init(degrees: Double) { radians = degrees * .pi / 180 }
    public var degrees: Double { get { radians * 180 / .pi } set { radians = newValue * .pi / 180 } }
    public static func degrees(_ d: Double) -> Angle { .init(degrees: d) }
    public static func radians(_ r: Double) -> Angle { .init(radians: r) }
    public static let zero = Angle()
    public static func < (a: Angle, b: Angle) -> Bool { a.radians < b.radians }
    public var animatableData: Double { get { radians } set { radians = newValue } }
}

nonisolated public struct StrokeStyle: Equatable, Sendable {
    public var lineWidth: CGFloat, lineCap: CGLineCap, lineJoin: CGLineJoin, miterLimit: CGFloat, dash: [CGFloat], dashPhase: CGFloat
    public init(lineWidth: CGFloat = 1, lineCap: CGLineCap = .butt, lineJoin: CGLineJoin = .miter, miterLimit: CGFloat = 10, dash: [CGFloat] = [], dashPhase: CGFloat = 0) {
        (self.lineWidth, self.lineCap, self.lineJoin, self.miterLimit, self.dash, self.dashPhase) = (lineWidth, lineCap, lineJoin, miterLimit, dash, dashPhase)
    }
}
nonisolated public struct FillStyle: Equatable, Sendable {
    public var isEOFilled: Bool
    public init(eoFill: Bool = false, antialiased: Bool = true) { isEOFilled = eoFill }
}

public enum RoundedCornerStyle: Sendable { case circular, continuous }

nonisolated public struct Path: Equatable, Sendable, Shape {
    public enum Element: Equatable, Sendable {
        case move(to: CGPoint), line(to: CGPoint), quadCurve(to: CGPoint, control: CGPoint), curve(to: CGPoint, control1: CGPoint, control2: CGPoint), closeSubpath
    }
    var parts: [Element] = []
    public init() {}
    public init(_ make: (inout Path) -> Void) { make(&self) }
    public init(_ rect: CGRect) { addRect(rect) }
    public init(ellipseIn rect: CGRect) { addEllipse(in: rect) }
    public init(roundedRect r: CGRect, cornerRadius: CGFloat, style: RoundedCornerStyle = .continuous) { addRoundedRect(in: r, cornerSize: .init(width: cornerRadius, height: cornerRadius), style: style) }
    public init(roundedRect r: CGRect, cornerSize: CGSize, style: RoundedCornerStyle = .continuous) { addRoundedRect(in: r, cornerSize: cornerSize, style: style) }
    public func path(in rect: CGRect) -> Path { self }
    public var isEmpty: Bool { parts.isEmpty }
    public var currentPoint: CGPoint? {
        for p in parts.reversed() { switch p { case .move(let a), .line(let a), .quadCurve(let a, _), .curve(let a, _, _): return a; case .closeSubpath: continue } }
        return nil
    }
    public func forEach(_ body: (Element) -> Void) { parts.forEach(body) }
    public mutating func move(to p: CGPoint) { parts.append(.move(to: p)) }
    public mutating func addLine(to p: CGPoint) { parts.append(.line(to: p)) }
    public mutating func addLines(_ p: [CGPoint]) { guard let a = p.first else { return }; move(to: a); p.dropFirst().forEach { addLine(to: $0) } }
    public mutating func addQuadCurve(to p: CGPoint, control c: CGPoint) { parts.append(.quadCurve(to: p, control: c)) }
    public mutating func addCurve(to p: CGPoint, control1 a: CGPoint, control2 b: CGPoint) { parts.append(.curve(to: p, control1: a, control2: b)) }
    public mutating func closeSubpath() { parts.append(.closeSubpath) }
    public mutating func addPath(_ p: Path, transform t: CGAffineTransform = .identity) { parts += t.isIdentity ? p.parts : p.applying(t).parts }
    public mutating func addRect(_ r: CGRect, transform: CGAffineTransform = .identity) {
        var p = Path()
        p.move(to: .init(x: r.minX, y: r.minY)); p.addLine(to: .init(x: r.maxX, y: r.minY)); p.addLine(to: .init(x: r.maxX, y: r.maxY)); p.addLine(to: .init(x: r.minX, y: r.maxY)); p.closeSubpath()
        addPath(p, transform: transform)
    }
    public mutating func addEllipse(in r: CGRect, transform: CGAffineTransform = .identity) {
        let k: CGFloat = 0.5522847498, a = r.width / 2, b = r.height / 2, x = r.midX, y = r.midY
        var p = Path()
        p.move(to: .init(x: x + a, y: y))
        p.addCurve(to: .init(x: x, y: y + b), control1: .init(x: x + a, y: y + b * k), control2: .init(x: x + a * k, y: y + b))
        p.addCurve(to: .init(x: x - a, y: y), control1: .init(x: x - a * k, y: y + b), control2: .init(x: x - a, y: y + b * k))
        p.addCurve(to: .init(x: x, y: y - b), control1: .init(x: x - a, y: y - b * k), control2: .init(x: x - a * k, y: y - b))
        p.addCurve(to: .init(x: x + a, y: y), control1: .init(x: x + a * k, y: y - b), control2: .init(x: x + a, y: y - b * k))
        p.closeSubpath()
        addPath(p, transform: transform)
    }
    public mutating func addRoundedRect(in r: CGRect, cornerSize c: CGSize, style: RoundedCornerStyle = .continuous, transform: CGAffineTransform = .identity) {
        addPath(Self.corners(r, .init(topLeading: c.width, bottomLeading: c.width, bottomTrailing: c.width, topTrailing: c.width), style), transform: transform)
    }
    public mutating func addArc(center c: CGPoint, radius r: CGFloat, startAngle: Angle, endAngle: Angle, clockwise: Bool, transform: CGAffineTransform = .identity) {
        var sweep = endAngle.radians - startAngle.radians
        // "Clockwise" is as Core Graphics means it, which is the other way round with y going down.
        if clockwise { while sweep > 0 { sweep -= 2 * .pi } } else { while sweep < 0 { sweep += 2 * .pi } }
        if abs(sweep) > 2 * .pi { sweep = sweep > 0 ? 2 * .pi : -2 * .pi }
        let n = max(1, Int((abs(sweep) / (.pi / 2)).rounded(.up))), step = sweep / Double(n), k = 4 / 3 * tan(step / 4)
        var p = Path(), a = startAngle.radians
        func at(_ t: Double) -> CGPoint { .init(x: c.x + r * cos(t), y: c.y + r * sin(t)) }
        if parts.isEmpty || !transform.isIdentity { p.move(to: at(a)) } else { p.addLine(to: at(a)) }
        for _ in 0..<n {
            let b = a + step, s = at(a), e = at(b)
            p.addCurve(to: e, control1: .init(x: s.x - k * r * sin(a), y: s.y + k * r * cos(a)), control2: .init(x: e.x + k * r * sin(b), y: e.y - k * r * cos(b)))
            a = b
        }
        addPath(p, transform: transform)
    }
    public func applying(_ t: CGAffineTransform) -> Path {
        var p = Path()
        p.parts = parts.map {
            switch $0 {
            case .move(let a): .move(to: a.applying(t))
            case .line(let a): .line(to: a.applying(t))
            case .quadCurve(let a, let b): .quadCurve(to: a.applying(t), control: b.applying(t))
            case .curve(let a, let b, let c): .curve(to: a.applying(t), control1: b.applying(t), control2: c.applying(t))
            case .closeSubpath: .closeSubpath
            }
        }
        return p
    }
    public func offsetBy(dx: CGFloat, dy: CGFloat) -> Path { applying(.init(translationX: dx, y: dy)) }
    public var boundingRect: CGRect {
        var a = CGPoint(x: CGFloat.infinity, y: .infinity), b = CGPoint(x: -CGFloat.infinity, y: -.infinity)
        for q in flat().joined() { a.x = min(a.x, q.x); a.y = min(a.y, q.y); b.x = max(b.x, q.x); b.y = max(b.y, q.y) }
        return a.x > b.x ? .zero : CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
    }

    /// As straight pieces, for measuring, trimming and finding out what is under the pointer.
    func flat() -> [[CGPoint]] {
        var out: [[CGPoint]] = [], line: [CGPoint] = []
        func end() { if line.count > 1 { out.append(line) }; line = [] }
        for e in parts {
            switch e {
            case .move(let p): end(); line = [p]
            case .line(let p): line.append(p)
            case .quadCurve(let p, let c):
                let s = line.last ?? c
                for i in 1...10 { let t = CGFloat(i) / 10, u = 1 - t; line.append(.init(x: u * u * s.x + 2 * u * t * c.x + t * t * p.x, y: u * u * s.y + 2 * u * t * c.y + t * t * p.y)) }
            case .curve(let p, let a, let b):
                let s = line.last ?? a
                for i in 1...14 {
                    let t = CGFloat(i) / 14, u = 1 - t, k0 = u * u * u, k1 = 3 * u * u * t, k2 = 3 * u * t * t, k3 = t * t * t
                    line.append(.init(x: k0 * s.x + k1 * a.x + k2 * b.x + k3 * p.x, y: k0 * s.y + k1 * a.y + k2 * b.y + k3 * p.y))
                }
            case .closeSubpath: if let f = line.first { line.append(f); let keep = f; end(); line = [keep] }
            }
        }
        end()
        return out
    }
    public func contains(_ p: CGPoint, eoFill: Bool = false) -> Bool {
        var winding = 0, crossings = 0
        for line in flat() {
            guard var a = line.last else { continue }
            for b in line {
                if (a.y <= p.y) != (b.y <= p.y), p.x < a.x + (p.y - a.y) / (b.y - a.y) * (b.x - a.x) { crossings += 1; winding += b.y > a.y ? 1 : -1 }
                a = b
            }
        }
        return eoFill ? crossings % 2 == 1 : winding != 0
    }
    public func trimmedPath(from: CGFloat, to: CGFloat) -> Path {
        if from <= 0, to >= 1 { return self }
        let lines = flat(), lengths = lines.map { l in zip(l, l.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) } }, all = lengths.reduce(0, +)
        let a = max(0, from) * all, b = min(1, to) * all
        var at: CGFloat = 0, p = Path()
        guard b > a else { return p }
        for line in lines {
            var drawing = false
            for (s, e) in zip(line, line.dropFirst()) {
                let d = hypot(e.x - s.x, e.y - s.y), x = at, y = at + d
                at = y
                guard d > 0, y > a, x < b else { drawing = false; continue }
                let u = max(0, (a - x) / d), v = min(1, (b - x) / d)
                if !drawing { p.move(to: .init(x: s.x + (e.x - s.x) * u, y: s.y + (e.y - s.y) * u)); drawing = true }
                p.addLine(to: .init(x: s.x + (e.x - s.x) * v, y: s.y + (e.y - s.y) * v))
            }
        }
        return p
    }

    /// Rounded corners. "Continuous" is the curve Apple's hardware and icons have: it starts to turn well before a circle
    /// would, so there is no edge where straight becomes round. The numbers are the ones UIKit draws it with.
    static func corners(_ r: CGRect, _ c: RectangleCornerRadii, _ style: RoundedCornerStyle) -> Path {
        let most = min(r.width, r.height) / 2
        var p = Path()
        guard r.width > 0, r.height > 0 else { return p }
        func corner(_ radius: CGFloat, _ at: CGPoint, _ inX: CGFloat, _ inY: CGFloat, _ flip: Bool, first: Bool = false) {
            // Along one side to the corner, round it, and off along the next. `flip` swaps which side comes first.
            let R = min(max(0, radius), most)
            func q(_ along: CGFloat, _ off: CGFloat) -> CGPoint { flip ? .init(x: at.x + inX * off, y: at.y + inY * along) : .init(x: at.x + inX * along, y: at.y + inY * off) }
            func start(_ s: CGPoint) { if first { p.move(to: s) } else { p.addLine(to: s) } }
            guard R > 0.01 else { return start(at) }
            // Where there isn't room for the longer curve it tightens towards a circle.
            let room = min(1, max(0, (most / R - 1) / 0.528665))
            if style == .circular || room < 0.02 {
                let k = R * 0.4477152502
                start(q(R, 0)); p.addCurve(to: q(0, R), control1: q(k, 0), control2: q(0, k))
                return
            }
            func m(_ long: CGFloat, _ short: CGFloat) -> CGFloat { (short + (long - short) * room) * R }
            let a = m(1.528665, 1), b = m(1.08849296, 0.8245), c1 = m(0.86840694, 0.652), d = m(0.63149379, 0.5), e = m(0.07491139, 0.134), f = m(0.37282383, 0.348), g = m(0.16905956, 0.2217)
            start(q(a, 0))
            p.addCurve(to: q(d, e), control1: q(b, 0), control2: q(c1, 0))
            p.addCurve(to: q(e, d), control1: q(f, g), control2: q(g, f))
            p.addCurve(to: q(0, a), control1: q(0, c1), control2: q(0, b))
        }
        corner(c.topTrailing, .init(x: r.maxX, y: r.minY), -1, 1, false, first: true)
        corner(c.bottomTrailing, .init(x: r.maxX, y: r.maxY), -1, -1, true)
        corner(c.bottomLeading, .init(x: r.minX, y: r.maxY), 1, -1, false)
        corner(c.topLeading, .init(x: r.minX, y: r.minY), 1, 1, true)
        p.closeSubpath()
        return p
    }
}

nonisolated public struct RectangleCornerRadii: Equatable, Sendable, Animatable {
    public var topLeading: CGFloat, bottomLeading: CGFloat, bottomTrailing: CGFloat, topTrailing: CGFloat
    public init(topLeading: CGFloat = 0, bottomLeading: CGFloat = 0, bottomTrailing: CGFloat = 0, topTrailing: CGFloat = 0) {
        (self.topLeading, self.bottomLeading, self.bottomTrailing, self.topTrailing) = (topLeading, bottomLeading, bottomTrailing, topTrailing)
    }
    public var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(.init(topLeading, bottomLeading), .init(bottomTrailing, topTrailing)) }
        set { (topLeading, bottomLeading, bottomTrailing, topTrailing) = (newValue.first.first, newValue.first.second, newValue.second.first, newValue.second.second) }
    }
}

nonisolated public protocol Shape: Animatable, View, Sendable {
    nonisolated func path(in rect: CGRect) -> Path
    nonisolated func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize
}
nonisolated extension Shape { public func sizeThatFits(_ p: ProposedViewSize) -> CGSize { p.replacingUnspecifiedDimensions() } }
nonisolated public protocol InsettableShape: Shape {
    associatedtype InsetShape: InsettableShape
    nonisolated func inset(by amount: CGFloat) -> InsetShape
}

nonisolated public struct Rectangle: InsettableShape {
    var by: CGFloat = 0
    public init() {}
    public func path(in r: CGRect) -> Path { Path(r.insetBy(dx: by, dy: by)) }
    public func inset(by a: CGFloat) -> Rectangle { var c = self; c.by += a; return c }
}
nonisolated public struct RoundedRectangle: InsettableShape {
    public var cornerSize: CGSize, style: RoundedCornerStyle
    var by: CGFloat = 0
    public init(cornerRadius: CGFloat, style: RoundedCornerStyle = .continuous) { (cornerSize, self.style) = (.init(width: cornerRadius, height: cornerRadius), style) }
    public init(cornerSize: CGSize, style: RoundedCornerStyle = .continuous) { (self.cornerSize, self.style) = (cornerSize, style) }
    public func path(in r: CGRect) -> Path { let r = r.insetBy(dx: by, dy: by); return Path.corners(r, .init(topLeading: max(0, cornerSize.width - by), bottomLeading: max(0, cornerSize.width - by), bottomTrailing: max(0, cornerSize.width - by), topTrailing: max(0, cornerSize.width - by)), style) }
    public func inset(by a: CGFloat) -> RoundedRectangle { var c = self; c.by += a; return c }
    public var animatableData: CGFloat { get { cornerSize.width } set { cornerSize = .init(width: newValue, height: newValue) } }
}
nonisolated public struct UnevenRoundedRectangle: InsettableShape {
    public var cornerRadii: RectangleCornerRadii, style: RoundedCornerStyle
    var by: CGFloat = 0
    public init(cornerRadii: RectangleCornerRadii, style: RoundedCornerStyle = .continuous) { (self.cornerRadii, self.style) = (cornerRadii, style) }
    public init(topLeadingRadius: CGFloat = 0, bottomLeadingRadius: CGFloat = 0, bottomTrailingRadius: CGFloat = 0, topTrailingRadius: CGFloat = 0, style: RoundedCornerStyle = .continuous) {
        self.init(cornerRadii: .init(topLeading: topLeadingRadius, bottomLeading: bottomLeadingRadius, bottomTrailing: bottomTrailingRadius, topTrailing: topTrailingRadius), style: style)
    }
    public func path(in r: CGRect) -> Path { Path.corners(r.insetBy(dx: by, dy: by), cornerRadii, style) }
    public func inset(by a: CGFloat) -> Self { var c = self; c.by += a; return c }
    public var animatableData: RectangleCornerRadii.AnimatableData { get { cornerRadii.animatableData } set { cornerRadii.animatableData = newValue } }
}
nonisolated public struct Capsule: InsettableShape {
    public var style: RoundedCornerStyle
    var by: CGFloat = 0
    public init(style: RoundedCornerStyle = .continuous) { self.style = style }
    public func path(in r: CGRect) -> Path { let r = r.insetBy(dx: by, dy: by), c = min(r.width, r.height) / 2; return Path.corners(r, .init(topLeading: c, bottomLeading: c, bottomTrailing: c, topTrailing: c), .circular) }
    public func inset(by a: CGFloat) -> Capsule { var c = self; c.by += a; return c }
}
nonisolated public struct Circle: InsettableShape {
    var by: CGFloat = 0
    public init() {}
    public func path(in r: CGRect) -> Path { let d = min(r.width, r.height) - by * 2; return d > 0 ? Path(ellipseIn: CGRect(x: r.midX - d / 2, y: r.midY - d / 2, width: d, height: d)) : Path() }
    public func inset(by a: CGFloat) -> Circle { var c = self; c.by += a; return c }
    public func sizeThatFits(_ p: ProposedViewSize) -> CGSize { let s = p.replacingUnspecifiedDimensions(), d = min(s.width, s.height); return CGSize(width: d, height: d) }
}
nonisolated public struct Ellipse: InsettableShape {
    var by: CGFloat = 0
    public init() {}
    public func path(in r: CGRect) -> Path { Path(ellipseIn: r.insetBy(dx: by, dy: by)) }
    public func inset(by a: CGFloat) -> Ellipse { var c = self; c.by += a; return c }
}
nonisolated public struct AnyShape: Shape {
    private let make: @Sendable (CGRect) -> Path, fits: @Sendable (ProposedViewSize) -> CGSize
    public init<S: Shape>(_ s: S) { make = { s.path(in: $0) }; fits = { s.sizeThatFits($0) } }
    public func path(in r: CGRect) -> Path { make(r) }
    public func sizeThatFits(_ p: ProposedViewSize) -> CGSize { fits(p) }
}
extension Shape where Self == Rectangle { nonisolated public static var rect: Rectangle { .init() } }
extension Shape where Self == Circle { nonisolated public static var circle: Circle { .init() } }
extension Shape where Self == Capsule { nonisolated public static var capsule: Capsule { .init() }; nonisolated public static func capsule(style: RoundedCornerStyle) -> Capsule { .init(style: style) } }
extension Shape where Self == Ellipse { nonisolated public static var ellipse: Ellipse { .init() } }
extension Shape where Self == RoundedRectangle { nonisolated public static func rect(cornerRadius: CGFloat, style: RoundedCornerStyle = .continuous) -> RoundedRectangle { .init(cornerRadius: cornerRadius, style: style) } }
extension Shape where Self == UnevenRoundedRectangle {
    nonisolated public static func rect(cornerRadii: RectangleCornerRadii, style: RoundedCornerStyle = .continuous) -> UnevenRoundedRectangle { .init(cornerRadii: cornerRadii, style: style) }
    nonisolated public static func rect(topLeadingRadius: CGFloat = 0, bottomLeadingRadius: CGFloat = 0, bottomTrailingRadius: CGFloat = 0, topTrailingRadius: CGFloat = 0, style: RoundedCornerStyle = .continuous) -> UnevenRoundedRectangle {
        .init(topLeadingRadius: topLeadingRadius, bottomLeadingRadius: bottomLeadingRadius, bottomTrailingRadius: bottomTrailingRadius, topTrailingRadius: topTrailingRadius, style: style)
    }
}

/// A shape put through something first: trimmed, turned, moved, sized.
nonisolated public struct _AlteredShape<S: Shape>: Shape {
    var shape: S, values: AnimatablePair<CGFloat, CGFloat>
    let change: @Sendable (Path, CGRect, AnimatablePair<CGFloat, CGFloat>) -> Path
    public func path(in r: CGRect) -> Path { change(shape.path(in: r), r, values) }
    public var animatableData: AnimatablePair<S.AnimatableData, AnimatablePair<CGFloat, CGFloat>> { get { .init(shape.animatableData, values) } set { (shape.animatableData, values) = (newValue.first, newValue.second) } }
    public func sizeThatFits(_ p: ProposedViewSize) -> CGSize { shape.sizeThatFits(p) }
}
nonisolated extension Shape {
    public func trim(from: CGFloat = 0, to: CGFloat = 1) -> _AlteredShape<Self> { .init(shape: self, values: .init(from, to)) { p, _, v in p.trimmedPath(from: v.first, to: v.second) } }
    public func rotation(_ a: Angle, anchor: UnitPoint = .center) -> _AlteredShape<Self> {
        .init(shape: self, values: .init(a.radians, 0)) { p, r, v in let x = r.minX + r.width * anchor.x, y = r.minY + r.height * anchor.y; return p.applying(CGAffineTransform(translationX: x, y: y).rotated(by: v.first).translatedBy(x: -x, y: -y)) }
    }
    public func offset(x: CGFloat = 0, y: CGFloat = 0) -> _AlteredShape<Self> { .init(shape: self, values: .init(x, y)) { p, _, v in p.offsetBy(dx: v.first, dy: v.second) } }
    public func scale(x: CGFloat = 1, y: CGFloat = 1, anchor: UnitPoint = .center) -> _AlteredShape<Self> {
        .init(shape: self, values: .init(x, y)) { p, r, v in let a = r.minX + r.width * anchor.x, b = r.minY + r.height * anchor.y; return p.applying(CGAffineTransform(translationX: a, y: b).scaledBy(x: v.first, y: v.second).translatedBy(x: -a, y: -b)) }
    }
    public func size(_ s: CGSize) -> _AlteredShape<Self> { let me = self; return .init(shape: self, values: .init(s.width, s.height)) { _, r, v in me.path(in: CGRect(x: r.minX, y: r.minY, width: v.first, height: v.second)) } }
}

nonisolated public struct ProposedViewSize: Hashable, Sendable {
    public var width: CGFloat?, height: CGFloat?
    public init(width: CGFloat?, height: CGFloat?) { (self.width, self.height) = (width, height) }
    public init(_ s: CGSize) { (width, height) = (s.width, s.height) }
    public static let zero = ProposedViewSize(width: 0, height: 0), unspecified = ProposedViewSize(width: nil, height: nil), infinity = ProposedViewSize(width: .infinity, height: .infinity)
    public func replacingUnspecifiedDimensions(by s: CGSize = .init(width: 10, height: 10)) -> CGSize { .init(width: width ?? s.width, height: height ?? s.height) }
}

nonisolated public struct EdgeInsets: Hashable, Sendable {
    public var top: CGFloat, leading: CGFloat, bottom: CGFloat, trailing: CGFloat
    public init(top: CGFloat = 0, leading: CGFloat = 0, bottom: CGFloat = 0, trailing: CGFloat = 0) { (self.top, self.leading, self.bottom, self.trailing) = (top, leading, bottom, trailing) }
}
nonisolated public enum Axis: Int8, CaseIterable, Sendable {
    case horizontal, vertical
    public struct Set: OptionSet, Sendable { public let rawValue: Int8; public init(rawValue: Int8) { self.rawValue = rawValue }; public static let horizontal = Set(rawValue: 1), vertical = Set(rawValue: 2) }
}
nonisolated public enum Edge: Int8, CaseIterable, Sendable {
    case top, leading, bottom, trailing
    public struct Set: OptionSet, Sendable {
        public let rawValue: Int8
        public init(rawValue: Int8) { self.rawValue = rawValue }
        public init(_ e: Edge) { rawValue = 1 << e.rawValue }
        public static let top = Set(.top), leading = Set(.leading), bottom = Set(.bottom), trailing = Set(.trailing)
        public static let all: Set = [.top, .leading, .bottom, .trailing], horizontal: Set = [.leading, .trailing], vertical: Set = [.top, .bottom]
    }
}
nonisolated public enum HorizontalEdge: Int8, Sendable { case leading, trailing; public struct Set: OptionSet, Sendable { public let rawValue: Int8; public init(rawValue: Int8) { self.rawValue = rawValue }; public static let leading = Set(rawValue: 1), trailing = Set(rawValue: 2), all: Set = [.leading, .trailing] } }
nonisolated public enum VerticalEdge: Int8, Sendable { case top, bottom }
nonisolated public enum LayoutDirection: Sendable { case leftToRight, rightToLeft }
