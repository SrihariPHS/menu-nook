// Colours, gradients and what "foreground" means where you are.

nonisolated struct RGBA: Hashable, Sendable, VectorArithmetic {
    var r: Double, g: Double, b: Double, a: Double
    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) { (self.r, self.g, self.b, self.a) = (r, g, b, a) }
    static let zero = RGBA(0, 0, 0, 0), white = RGBA(1, 1, 1), black = RGBA(0, 0, 0)
    // Mixed with the see-through part taken into account, so fading from clear never shows a dark step.
    static func + (x: RGBA, y: RGBA) -> RGBA { .init(x.r + y.r, x.g + y.g, x.b + y.b, x.a + y.a) }
    static func - (x: RGBA, y: RGBA) -> RGBA { .init(x.r - y.r, x.g - y.g, x.b - y.b, x.a - y.a) }
    mutating func scale(by k: Double) { r *= k; g *= k; b *= k; a *= k }
    var magnitudeSquared: Double { r * r + g * g + b * b + a * a }
    func faded(_ k: Double) -> RGBA { .init(r, g, b, a * k) }
    var clamped: RGBA { .init(min(1, max(0, r)), min(1, max(0, g)), min(1, max(0, b)), min(1, max(0, a))) }
}

/// What a shape is filled with, ready to draw in a given box.
struct Paint: Equatable {
    enum Kind: Equatable { case solid, linear(UnitPoint, UnitPoint), radial(UnitPoint, CGFloat, CGFloat), angular(UnitPoint, Double, Double) }
    var kind = Kind.solid
    var stops: [(color: RGBA, at: CGFloat)]
    init(_ c: RGBA) { stops = [(c, 0)] }
    init(_ k: Kind, _ s: [(RGBA, CGFloat)]) { kind = k; stops = s.map { (color: $0.0, at: $0.1) } }
    static func == (a: Paint, b: Paint) -> Bool { a.kind == b.kind && a.stops.count == b.stops.count && zip(a.stops, b.stops).allSatisfy { $0.color == $1.color && $0.at == $1.at } }
    func faded(_ k: Double) -> Paint { var p = self; for i in p.stops.indices { p.stops[i].color.a *= k }; return p }
    var visible: Bool { stops.contains { $0.color.a > 0.0005 } }
    static let clear = Paint(.zero)
}

/// A paint on its way from one look to another.
struct MovingPaint {
    private var kind = Paint.Kind.solid, colours: [Moving<RGBA>] = [], places: [CGFloat] = []
    mutating func go(_ p: Paint, _ a: Animation?, _ now: Double) {
        if colours.count != p.stops.count || a == nil { colours = p.stops.map { Moving($0.color) } }
        else { for i in colours.indices { colours[i].go(p.stops[i].color, a, now) } }
        (kind, places) = (p.kind, p.stops.map(\.at))
    }
    mutating func value(_ pen: Pen) -> Paint {
        var out: [(RGBA, CGFloat)] = []
        for i in colours.indices { out.append((colours[i].value(pen.now).clamped, places[i])); if colours[i].isMoving { pen.moving = true } }
        return Paint(kind, out)
    }
}

public protocol ShapeStyle: Sendable {
    associatedtype Resolved: ShapeStyle = Never
    /// A style may be another one, chosen by where it is used.
    nonisolated func resolve(in environment: EnvironmentValues) -> Resolved
    nonisolated func _paint(_ env: EnvironmentValues) -> _Paint
}
extension ShapeStyle { nonisolated public func _paint(_ env: EnvironmentValues) -> _Paint { resolve(in: env)._paint(env) } }
extension ShapeStyle where Resolved == Never { nonisolated public func resolve(in environment: EnvironmentValues) -> Never { fatalError() } }
extension Never: ShapeStyle { nonisolated public func _paint(_ env: EnvironmentValues) -> _Paint { fatalError() } }
nonisolated public struct _Paint { let paint: Paint; init(_ p: Paint) { paint = p } }

nonisolated public struct AnyShapeStyle: ShapeStyle {
    let style: any ShapeStyle
    public init<S: ShapeStyle>(_ s: S) { style = (s as? AnyShapeStyle)?.style ?? s }
    public func _paint(_ env: EnvironmentValues) -> _Paint { style._paint(env) }
    func words(_ env: EnvironmentValues) -> Paint? { (style as? HierarchicalShapeStyle)?._words(env) ?? (style as? _Faded).flatMap { f in f.style.words(env)?.faded(f.by) } }
}

nonisolated public struct Color: ShapeStyle, View, Hashable, Sendable {
    indirect enum Kind: Hashable, Sendable { case plain(RGBA), level(Int), accent, adaptive(light: RGBA, dark: RGBA), faded(Kind, Double), mixed(Kind, Kind, Double) }
    var kind: Kind
    init(_ k: Kind) { kind = k }
    init(_ c: RGBA) { kind = .plain(c) }
    public enum RGBColorSpace: Sendable { case sRGB, sRGBLinear, displayP3 }
    public init(_ space: RGBColorSpace = .sRGB, red: Double, green: Double, blue: Double, opacity: Double = 1) { kind = .plain(.init(red, green, blue, opacity)) }
    public init(_ space: RGBColorSpace = .sRGB, white: Double, opacity: Double = 1) { kind = .plain(.init(white, white, white, opacity)) }
    public init(hue h: Double, saturation s: Double, brightness v: Double, opacity: Double = 1) {
        let i = Int(h * 6) % 6, f = h * 6 - Double(Int(h * 6)), p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s)
        let c = [(v, t, p), (q, v, p), (p, v, t), (p, q, v), (t, p, v), (v, p, q)][max(0, i)]
        kind = .plain(.init(c.0, c.1, c.2, opacity))
    }
    public init(cgColor c: CGColor) { self.init(CGColorParts(c)) }
    private init(_ p: (Double, Double, Double, Double)) { kind = .plain(.init(p.0, p.1, p.2, p.3)) }

    func resolve(_ env: EnvironmentValues) -> RGBA { Self.resolve(kind, env) }
    private static func resolve(_ k: Kind, _ env: EnvironmentValues) -> RGBA {
        switch k {
        case .plain(let c): c
        case .level(let n): RGBA(env.colorScheme == .dark ? 1 : 0, env.colorScheme == .dark ? 1 : 0, env.colorScheme == .dark ? 1 : 0, [0.85, 0.55, 0.25, 0.1, 0.05][min(4, n)])
        case .accent: env.tint?._paint(env).paint.stops.first?.color ?? _Platform.accent
        case .adaptive(let l, let d): env.colorScheme == .dark ? d : l
        case .faded(let k, let o): resolve(k, env).faded(o)
        case .mixed(let a, let b, let t): { let x = resolve(a, env), y = resolve(b, env); return x + (y - x).scaled(by: t) }()
        }
    }
    public func _paint(_ env: EnvironmentValues) -> _Paint { .init(Paint(resolve(env))) }
    public func opacity(_ o: Double) -> Color { .init(.faded(kind, o)) }
    public func mix(with c: Color, by t: Double) -> Color { .init(.mixed(kind, c.kind, t)) }
    public var gradient: LinearGradient { LinearGradient(colors: [mix(with: .white, by: 0.12), self], startPoint: .top, endPoint: .bottom) }
    public var cgColor: CGColor? { let c = resolve(EnvironmentValues()); return CGColor(red: c.r, green: c.g, blue: c.b, alpha: c.a) }

    public static let white = Color(RGBA.white), black = Color(RGBA.black), clear = Color(RGBA.zero)
    public static let primary = Color(.level(0)), secondary = Color(.level(1)), accentColor = Color(.accent)
    private static func pair(_ l: (Double, Double, Double), _ d: (Double, Double, Double)) -> Color { .init(.adaptive(light: .init(l.0 / 255, l.1 / 255, l.2 / 255), dark: .init(d.0 / 255, d.1 / 255, d.2 / 255))) }
    // Apple's own system colours, light and dark.
    public static let red = pair((255, 56, 60), (255, 66, 69)), orange = pair((255, 141, 40), (255, 146, 48)), yellow = pair((255, 204, 0), (255, 214, 0))
    public static let green = pair((52, 199, 89), (48, 209, 88)), mint = pair((0, 200, 179), (0, 218, 195)), teal = pair((0, 195, 208), (0, 210, 224))
    public static let cyan = pair((0, 192, 232), (60, 211, 254)), blue = pair((0, 136, 255), (0, 145, 255)), indigo = pair((97, 85, 245), (109, 124, 255))
    public static let purple = pair((203, 48, 224), (219, 52, 242)), pink = pair((255, 45, 85), (255, 55, 95)), brown = pair((172, 127, 94), (183, 138, 102)), gray = pair((142, 142, 147), (142, 142, 147))
}
extension Color { public static func _make(_ v: Color, _ c: _Context) -> _Live<Color> { _Shaped.live(v, c, Rectangle(), v) }; public var body: Never { fatalError() } }
#if canImport(Darwin)
nonisolated func CGColorParts(_ c: CGColor) -> (Double, Double, Double, Double) { let c = c.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil) ?? c, p = c.components ?? [0, 0]; return p.count >= 4 ? (p[0], p[1], p[2], p[3]) : (p[0], p[0], p[0], p[1]) }
#else
nonisolated func CGColorParts(_ c: CGColor) -> (Double, Double, Double, Double) { (c.red, c.green, c.blue, c.alpha) }
#endif

extension ShapeStyle where Self == Color {
    nonisolated public static var white: Color { Color.white }
    nonisolated public static var black: Color { Color.black }
    nonisolated public static var clear: Color { Color.clear }
    nonisolated public static var red: Color { Color.red }
    nonisolated public static var orange: Color { Color.orange }
    nonisolated public static var yellow: Color { Color.yellow }
    nonisolated public static var green: Color { Color.green }
    nonisolated public static var mint: Color { Color.mint }
    nonisolated public static var teal: Color { Color.teal }
    nonisolated public static var cyan: Color { Color.cyan }
    nonisolated public static var blue: Color { Color.blue }
    nonisolated public static var indigo: Color { Color.indigo }
    nonisolated public static var purple: Color { Color.purple }
    nonisolated public static var pink: Color { Color.pink }
    nonisolated public static var brown: Color { Color.brown }
    nonisolated public static var gray: Color { Color.gray }
}

/// First, second, third: each a quieter version of whatever the foreground is.
nonisolated public struct HierarchicalShapeStyle: ShapeStyle {
    let level: Int
    public static let primary = Self(level: 0), secondary = Self(level: 1), tertiary = Self(level: 2), quaternary = Self(level: 3), quinary = Self(level: 4)
    public func _paint(_ env: EnvironmentValues) -> _Paint {
        let f = env.foreground
        if f.count > 1 { return f[min(level, f.count - 1)]._paint(env.plain) }
        if let base = f.first { return .init(base._paint(env.plain).paint.faded(Self.quieter[min(4, level)])) }
        return Color(.level(level))._paint(env)
    }
    private static let quieter = [1, 0.5, 0.25, 0.18, 0.18]
    /// Set on words themselves it is a quieter version of what they would have been, not one of the styles around them.
    func _words(_ env: EnvironmentValues) -> Paint { env.foreground.isEmpty ? _paint(env).paint : ForegroundStyle()._paint(env).paint.faded(Self.quieter[min(4, level)]) }
    public func opacity(_ o: Double) -> AnyShapeStyle { AnyShapeStyle(_Faded(style: AnyShapeStyle(self), by: o)) }
}
nonisolated extension EnvironmentValues { fileprivate var plain: EnvironmentValues { var e = self; e.foreground = []; e.current = nil; return e } }
nonisolated extension ShapeStyle where Self == HierarchicalShapeStyle {
    public static var primary: Self { .init(level: 0) }
    public static var secondary: Self { .init(level: 1) }
    public static var tertiary: Self { .init(level: 2) }
    public static var quaternary: Self { .init(level: 3) }
    public static var quinary: Self { .init(level: 4) }
}
nonisolated public struct ForegroundStyle: ShapeStyle { public init() {}; public func _paint(_ env: EnvironmentValues) -> _Paint { env.current?._paint(env.plain) ?? HierarchicalShapeStyle.primary._paint(env) } }
nonisolated public struct TintShapeStyle: ShapeStyle { public init() {}; public func _paint(_ env: EnvironmentValues) -> _Paint { Color.accentColor._paint(env) } }
nonisolated public struct BackgroundStyle: ShapeStyle { public init() {}; public func _paint(_ env: EnvironmentValues) -> _Paint { Color(.adaptive(light: .init(0.93, 0.93, 0.93), dark: .init(0.12, 0.12, 0.12)))._paint(env) } }
nonisolated public struct SeparatorShapeStyle: ShapeStyle { public init() {}; public func _paint(_ env: EnvironmentValues) -> _Paint { Color(.adaptive(light: .init(0, 0, 0, 0.1), dark: .init(1, 1, 1, 0.1)))._paint(env) } }
nonisolated extension ShapeStyle where Self == ForegroundStyle { public static var foreground: Self { .init() } }
nonisolated extension ShapeStyle where Self == TintShapeStyle { public static var tint: Self { .init() } }
nonisolated extension ShapeStyle where Self == BackgroundStyle { public static var background: Self { .init() } }
nonisolated extension ShapeStyle where Self == SeparatorShapeStyle { public static var separator: Self { .init() } }
nonisolated struct _Faded: ShapeStyle { let style: AnyShapeStyle, by: Double; func _paint(_ env: EnvironmentValues) -> _Paint { .init(style._paint(env).paint.faded(by)) } }
nonisolated extension ShapeStyle { @_disfavoredOverload public func opacity(_ o: Double) -> some ShapeStyle { _Faded(style: AnyShapeStyle(self), by: o) } }

nonisolated public struct Material: ShapeStyle {
    let level: Double
    public static let ultraThin = Material(level: 0.1), thin = Material(level: 0.14), regular = Material(level: 0.18), thick = Material(level: 0.24), ultraThick = Material(level: 0.3), bar = Material(level: 0.2)
    public func _paint(_ env: EnvironmentValues) -> _Paint { .init(Paint(env.colorScheme == .dark ? RGBA(level + 0.04, level + 0.04, level + 0.05, 0.86) : RGBA(0.96, 0.96, 0.97, 0.86))) }
}
nonisolated extension ShapeStyle where Self == Material {
    public static var ultraThinMaterial: Self { .ultraThin }
    public static var thinMaterial: Self { .thin }
    public static var regularMaterial: Self { .regular }
    public static var thickMaterial: Self { .thick }
    public static var ultraThickMaterial: Self { .ultraThick }
    public static var bar: Self { .bar }
}

nonisolated public struct Gradient: Equatable, Sendable {
    public struct Stop: Equatable, Sendable { public var color: Color, location: CGFloat; public init(color: Color, location: CGFloat) { (self.color, self.location) = (color, location) } }
    public var stops: [Stop]
    public init(stops: [Stop]) { self.stops = stops }
    public init(colors: [Color]) { stops = colors.enumerated().map { .init(color: $1, location: colors.count < 2 ? 0 : CGFloat($0) / CGFloat(colors.count - 1)) } }
    fileprivate func resolve(_ env: EnvironmentValues) -> [(RGBA, CGFloat)] { stops.map { ($0.color.resolve(env), $0.location) } }
}
nonisolated public struct LinearGradient: ShapeStyle, View {
    let g: Gradient, a: UnitPoint, b: UnitPoint
    public init(gradient: Gradient, startPoint: UnitPoint, endPoint: UnitPoint) { (g, a, b) = (gradient, startPoint, endPoint) }
    public init(colors: [Color], startPoint: UnitPoint, endPoint: UnitPoint) { self.init(gradient: .init(colors: colors), startPoint: startPoint, endPoint: endPoint) }
    public init(stops: [Gradient.Stop], startPoint: UnitPoint, endPoint: UnitPoint) { self.init(gradient: .init(stops: stops), startPoint: startPoint, endPoint: endPoint) }
    public func _paint(_ env: EnvironmentValues) -> _Paint { .init(Paint(.linear(a, b), g.resolve(env))) }
}
nonisolated public struct RadialGradient: ShapeStyle, View {
    let g: Gradient, c: UnitPoint, r0: CGFloat, r1: CGFloat
    public init(gradient: Gradient, center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) { (g, c, r0, r1) = (gradient, center, startRadius, endRadius) }
    public init(colors: [Color], center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) { self.init(gradient: .init(colors: colors), center: center, startRadius: startRadius, endRadius: endRadius) }
    public init(stops: [Gradient.Stop], center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) { self.init(gradient: .init(stops: stops), center: center, startRadius: startRadius, endRadius: endRadius) }
    public func _paint(_ env: EnvironmentValues) -> _Paint { .init(Paint(.radial(c, r0, r1), g.resolve(env))) }
}
nonisolated public struct AngularGradient: ShapeStyle, View {
    let g: Gradient, c: UnitPoint, from: Angle, to: Angle
    public init(gradient: Gradient, center: UnitPoint, startAngle: Angle = .zero, endAngle: Angle = .degrees(360)) { (g, c, from, to) = (gradient, center, startAngle, endAngle) }
    public init(colors: [Color], center: UnitPoint, startAngle: Angle, endAngle: Angle) { self.init(gradient: .init(colors: colors), center: center, startAngle: startAngle, endAngle: endAngle) }
    public init(colors: [Color], center: UnitPoint, angle: Angle = .zero) { self.init(gradient: .init(colors: colors), center: center, startAngle: angle, endAngle: angle + .degrees(360)) }
    public func _paint(_ env: EnvironmentValues) -> _Paint { .init(Paint(.angular(c, from.radians, to.radians), g.resolve(env))) }
}
nonisolated func + (a: Angle, b: Angle) -> Angle { .init(radians: a.radians + b.radians) }
extension LinearGradient { public var body: Never { fatalError() }; public static func _make(_ v: Self, _ c: _Context) -> _Live<Self> { _Shaped.live(v, c, Rectangle(), v) } }
extension RadialGradient { public var body: Never { fatalError() }; public static func _make(_ v: Self, _ c: _Context) -> _Live<Self> { _Shaped.live(v, c, Rectangle(), v) } }
extension AngularGradient { public var body: Never { fatalError() }; public static func _make(_ v: Self, _ c: _Context) -> _Live<Self> { _Shaped.live(v, c, Rectangle(), v) } }
nonisolated extension ShapeStyle where Self == LinearGradient { public static func linearGradient(colors: [Color], startPoint: UnitPoint, endPoint: UnitPoint) -> LinearGradient { .init(colors: colors, startPoint: startPoint, endPoint: endPoint) }; public static func linearGradient(stops: [Gradient.Stop], startPoint: UnitPoint, endPoint: UnitPoint) -> LinearGradient { .init(stops: stops, startPoint: startPoint, endPoint: endPoint) } }

// MARK: Shapes on screen

/// A shape with paint in it.
final class ShapeNode: Node {
    var drawShape: ((CGRect, Pen) -> Path)!
    var still: ((CGRect) -> Path)!, fits: ((ProposedViewSize) -> CGSize)!
    var paint = MovingPaint(), stroke: StrokeStyle?, eo = false
    var width = Moving<CGFloat>(0), clear = false
    override func fit(_ p: ProposedViewSize) -> CGSize { fits(p) }
    override func paint(_ pen: Pen, _ s: CGSize) {
        let look = paint.value(pen)
        guard look.visible else { return }
        let r = CGRect(origin: .zero, size: s), path = drawShape(r, pen)
        guard !path.isEmpty else { return }
        if var stroke { stroke.lineWidth = width.value(pen.now); if width.isMoving { pen.moving = true }; pen.stroke(path, stroke, look, in: r) } else { pen.fill(path, look, in: r, eo: eo) }
    }
    override func solid(_ p: CGPoint) -> Bool {
        guard !clear, bounds.insetBy(dx: -4, dy: -4).contains(p) else { return false }
        if stroke != nil { return false }
        return still(bounds).contains(p, eoFill: eo)
    }
}

/// Fills or strokes a shape, moving between shapes and paints when asked to.
enum _Shaped {
    private final class Slot<V: View, S: Shape>: _Live<V> {
        let node: ShapeNode
        var data: Moving<S.AnimatableData>
        var shape: S
        let read: (V) -> (S, any ShapeStyle, StrokeStyle?, FillStyle)
        init(_ v: V, _ c: _Context, _ read: @escaping (V) -> (S, any ShapeStyle, StrokeStyle?, FillStyle)) {
            self.read = read
            node = ShapeNode(c.host)
            let now = read(v)
            (shape, data) = (now.0, Moving(now.0.animatableData))
            super.init(v, c)
            set(now, c, nil)
        }
        private func set(_ now: (S, any ShapeStyle, StrokeStyle?, FillStyle), _ c: _Context, _ a: Animation?) {
            node.env = c.env
            let paint = now.1._paint(c.env).paint
            shape = now.0
            data.go(shape.animatableData, a, host.now)
            node.paint.go(paint, a, host.now)
            node.clear = !paint.visible
            (node.stroke, node.eo) = (now.2, now.3.isEOFilled)
            node.width.go(now.2?.lineWidth ?? 0, a, host.now)
            let s = shape
            node.still = { s.path(in: $0) }
            node.fits = { s.sizeThatFits($0) }
            node.drawShape = { [weak self] r, pen in
                guard let self, data.isMoving else { return s.path(in: r) }
                var m = shape
                m.animatableData = data.value(pen.now)
                pen.moving = true
                return m.path(in: r)
            }
        }
        override func update(_ v: V, _ c: _Context) { super.update(v, c); node.mark(c.tx, host.pass); set(read(v), c, c.tx.animation) }
        override func collect(_ out: inout [Node]) { out.append(node) }
    }
    static func live<V: View, S: Shape, P: ShapeStyle>(_ v: V, _ c: _Context, _ s: S, _ p: P) -> _Live<V> { Slot(v, c) { v in (s, (v as? P).map { $0 as any ShapeStyle } ?? p, nil, FillStyle()) } }
    static func live<V: View, S: Shape>(_ v: V, _ c: _Context, _ read: @escaping (V) -> (S, any ShapeStyle, StrokeStyle?, FillStyle)) -> _Live<V> { Slot(v, c, read) }
}
extension Shape {
    nonisolated public var body: Never { fatalError() }
    public static func _make(_ v: Self, _ c: _Context) -> _Live<Self> { _Shaped.live(v, c) { ($0, ForegroundStyle(), nil, FillStyle()) } }
}
public struct _ShapeView<S: Shape, P: ShapeStyle>: Primitive {
    let shape: S, style: P, stroke: StrokeStyle?, fill: FillStyle
    public static func _make(_ v: Self, _ c: _Context) -> _Live<Self> { _Shaped.live(v, c) { ($0.shape, $0.style, $0.stroke, $0.fill) } }
}
nonisolated public struct _Inset<S: InsettableShape>: Shape { let shape: S; let by: CGFloat; public func path(in r: CGRect) -> Path { shape.inset(by: by).path(in: r) }; public func sizeThatFits(_ p: ProposedViewSize) -> CGSize { shape.sizeThatFits(p) } }
extension Shape {
    public func fill<P: ShapeStyle>(_ s: P, style: FillStyle = .init()) -> _ShapeView<Self, P> { .init(shape: self, style: s, stroke: nil, fill: style) }
    public func fill(style: FillStyle = .init()) -> _ShapeView<Self, ForegroundStyle> { .init(shape: self, style: .init(), stroke: nil, fill: style) }
    public func stroke<P: ShapeStyle>(_ s: P, lineWidth: CGFloat = 1) -> _ShapeView<Self, P> { .init(shape: self, style: s, stroke: .init(lineWidth: lineWidth), fill: .init()) }
    public func stroke<P: ShapeStyle>(_ s: P, style: StrokeStyle) -> _ShapeView<Self, P> { .init(shape: self, style: s, stroke: style, fill: .init()) }
    public func stroke(lineWidth: CGFloat = 1) -> _ShapeView<Self, ForegroundStyle> { stroke(ForegroundStyle(), lineWidth: lineWidth) }
    public func stroke(style: StrokeStyle) -> _ShapeView<Self, ForegroundStyle> { stroke(ForegroundStyle(), style: style) }
}
extension InsettableShape {
    public func strokeBorder<P: ShapeStyle>(_ s: P, lineWidth: CGFloat = 1) -> _ShapeView<_Inset<Self>, P> { strokeBorder(s, style: .init(lineWidth: lineWidth)) }
    public func strokeBorder<P: ShapeStyle>(_ s: P, style: StrokeStyle) -> _ShapeView<_Inset<Self>, P> { .init(shape: _Inset(shape: self, by: style.lineWidth / 2), style: s, stroke: style, fill: .init()) }
    public func strokeBorder(style: StrokeStyle) -> _ShapeView<_Inset<Self>, ForegroundStyle> { strokeBorder(ForegroundStyle(), style: style) }
}

extension View {
    public func foregroundStyle<S: ShapeStyle>(_ s: S) -> some View { let a = AnyShapeStyle(s); return told { $0.env.setForeground([a]) } }
    public func foregroundStyle<A: ShapeStyle, B: ShapeStyle>(_ a: A, _ b: B) -> some View { let l = [AnyShapeStyle(a), AnyShapeStyle(b)]; return told { $0.env.setForeground(l) } }
    public func foregroundStyle<A: ShapeStyle, B: ShapeStyle, C: ShapeStyle>(_ a: A, _ b: B, _ c: C) -> some View { let l = [AnyShapeStyle(a), AnyShapeStyle(b), AnyShapeStyle(c)]; return told { $0.env.setForeground(l) } }
    public func foregroundColor(_ c: Color?) -> some View { let l = c.map { [AnyShapeStyle($0)] } ?? []; return told { $0.env.setForeground(l) } }
    public func tint(_ c: Color?) -> some View { let s = c.map { AnyShapeStyle($0) }; return told { $0.env.tint = s } }
    public func tint<S: ShapeStyle>(_ s: S?) -> some View { let s = s.map { AnyShapeStyle($0) }; return told { $0.env.tint = s } }
    public func backgroundStyle<S: ShapeStyle>(_ s: S) -> some View { let s = AnyShapeStyle(s); return told { $0.env.backgroundStyle = s } }
    public func colorScheme(_ s: ColorScheme) -> some View { environment(\.colorScheme, s) }
    public func preferredColorScheme(_ s: ColorScheme?) -> some View { told { if let s { $0.env.colorScheme = s } } }
}
nonisolated extension EnvironmentValues {
    /// ".secondary" as a foreground is one of the styles already there; anything else takes their place.
    mutating func setForeground(_ l: [AnyShapeStyle]) {
        let was = self
        func fixed(_ s: some ShapeStyle) -> AnyShapeStyle { AnyShapeStyle(_Fixed(paint: s._paint(was).paint)) }
        if l.count == 1, let h = l[0].style as? HierarchicalShapeStyle { current = h.level == 0 ? nil : fixed(h); return }
        if l.count == 1, l[0].style is ForegroundStyle { return }
        current = nil
        if l.count == 1, let f = l[0].style as? _Faded, let h = f.style.style as? HierarchicalShapeStyle {
            foreground = (0..<3).map { fixed(_Faded(style: AnyShapeStyle(HierarchicalShapeStyle(level: h.level + $0)), by: f.by)) }
            return
        }
        foreground = l.map { $0.style is HierarchicalShapeStyle || $0.style is ForegroundStyle || $0.style is _Faded ? fixed($0) : $0 }
    }
}
nonisolated struct _Fixed: ShapeStyle, @unchecked Sendable { let paint: Paint; func _paint(_ env: EnvironmentValues) -> _Paint { .init(paint) } }
