// Words: fonts, how they are set, and the numbers that roll over when they change.

nonisolated public struct Font: Hashable, Sendable {
    public enum Design: Hashable, Sendable { case `default`, serif, rounded, monospaced }
    public struct Weight: Hashable, Sendable {
        let value: Int
        public static let ultraLight = Self(value: 200), thin = Self(value: 200), light = Self(value: 300), regular = Self(value: 400), medium = Self(value: 500), semibold = Self(value: 600), bold = Self(value: 700), heavy = Self(value: 800), black = Self(value: 900)
    }
    public struct Width: Hashable, Sendable { let value: CGFloat; public static let compressed = Self(value: 0.8), condensed = Self(value: 0.9), standard = Self(value: 1), expanded = Self(value: 1.22) }
    public enum TextStyle: CaseIterable, Sendable { case largeTitle, title, title2, title3, headline, subheadline, body, callout, footnote, caption, caption2 }
    public enum Leading: Sendable { case standard, tight, loose }
    var size: CGFloat, weight: Weight?, design: Design?, slanted = false, monoDigits = false, wide: Width?
    init(size: CGFloat, weight: Weight? = nil, design: Design? = nil) { (self.size, self.weight, self.design) = (size, weight, design) }
    public static func system(size: CGFloat, weight: Weight? = nil, design: Design? = nil) -> Font { .init(size: size, weight: weight, design: design) }
    public static func system(_ s: TextStyle, design: Design? = nil, weight: Weight? = nil) -> Font { var f = style(s); f.design = design; if let weight { f.weight = weight }; return f }
    public static func custom(_ name: String, size: CGFloat) -> Font { .init(size: size, design: name.contains("New York") || name.contains("Georgia") ? .serif : nil) }
    public static func custom(_ name: String, fixedSize: CGFloat) -> Font { custom(name, size: fixedSize) }
    private static func style(_ s: TextStyle) -> Font {
        switch s { case .largeTitle: .init(size: 26); case .title: .init(size: 22); case .title2: .init(size: 17); case .title3: .init(size: 15); case .headline: .init(size: 13, weight: .bold); case .subheadline: .init(size: 11); case .body: .init(size: 13); case .callout: .init(size: 12); case .footnote, .caption: .init(size: 10); case .caption2: .init(size: 10, weight: .medium) }
    }
    public static let largeTitle = system(.largeTitle), title = system(.title), title2 = system(.title2), title3 = system(.title3), headline = system(.headline), subheadline = system(.subheadline), body = system(.body), callout = system(.callout), footnote = system(.footnote), caption = system(.caption), caption2 = system(.caption2)
    public func weight(_ w: Weight) -> Font { var f = self; f.weight = w; return f }
    public func bold() -> Font { weight(.bold) }
    public func italic() -> Font { var f = self; f.slanted = true; return f }
    public func monospacedDigit() -> Font { var f = self; f.monoDigits = true; return f }
    public func monospaced() -> Font { var f = self; f.design = .monospaced; return f }
    public func width(_ w: Width) -> Font { var f = self; f.wide = w; return f }
    public func leading(_ l: Leading) -> Font { self }
}
extension EnvironmentValues {
    func resolve(_ own: Font? = nil) -> ResolvedFont {
        let f = own ?? font ?? .body
        return ResolvedFont(size: f.size, weight: bold ? max(700, (weight ?? f.weight ?? .regular).value) : (weight ?? f.weight ?? .regular).value, design: design ?? f.design ?? .default, wide: (fontWidth ?? f.wide ?? .standard).value, italic: italic || f.slanted, mono: monoDigits || f.monoDigits)
    }
}
extension ResolvedFont {
    // As AppKit rounds the system font and New York: to the nearest point, but at small sizes the part below the baseline goes up.
    var ascent: CGFloat { (size * (design == .serif ? 0.95215 : 0.966797)).rounded() }
    var descent: CGFloat { (size * (design == .serif ? 0.241211 : 0.2109375)).rounded(size < 22 ? .up : .toNearestOrAwayFromZero) }
    var lineHeight: CGFloat { ascent + descent }
}

nonisolated public struct LocalizedStringKey: ExpressibleByStringInterpolation, Equatable, Sendable {
    let text: String, styled: Text?
    public init(_ s: String) { (text, styled) = (s, nil) }
    public init(stringLiteral s: String) { (text, styled) = (s, nil) }
    public init(stringInterpolation i: StringInterpolation) { (text, styled) = (i.text, i.pieces.map(Text.init(pieces:))) }
    public static func == (a: Self, b: Self) -> Bool { a.text == b.text }
    public struct StringInterpolation: StringInterpolationProtocol {
        var text = "", pieces: [Text.Piece]?
        public init(literalCapacity: Int, interpolationCount: Int) {}
        private mutating func add(_ s: String) { text += s; if pieces != nil { pieces!.append(.init(text: s)) } }
        public mutating func appendLiteral(_ s: String) { add(s) }
        public mutating func appendInterpolation<T>(_ v: T) { add("\(v)") }
        public mutating func appendInterpolation(_ v: String) { add(v) }
        public mutating func appendInterpolation(_ t: Text) { if pieces == nil { pieces = text.isEmpty ? [] : [.init(text: text)] }; pieces! += t.pieces; text += t.string }
        public mutating func appendInterpolation(_ i: Image) { appendInterpolation(Text(i)) }
        public mutating func appendInterpolation<F: FormatStyle>(_ v: F.FormatInput, format: F) where F.FormatOutput == String { add(format.format(v)) }
        public mutating func appendInterpolation(_ v: Double, specifier: String) { add(String(format: specifier, v)) }
    }
}

nonisolated public struct Text: Equatable, @unchecked Sendable {
    public enum TruncationMode: Sendable { case head, tail, middle }
    public enum Case: Sendable { case uppercase, lowercase }
    struct Piece: Equatable { var text: String, change = Change(), symbol: String? = nil, clock: Clock? = nil }
    /// Minutes and seconds that count by themselves.
    struct Clock: Equatable { var from: Date, to: Date, down: Bool
        var words: String { let n = min(max(.now, from), to), s = max(0, Int((down ? to.timeIntervalSince(n).rounded(.up) : n.timeIntervalSince(from)))); return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60) }
        /// How long until it says something else.
        var next: Double? { let now = Date.now; guard now < to else { return nil }; let t = down ? to.timeIntervalSince(now) : now.timeIntervalSince(from); return max(0.02, down ? t - (t.rounded(.up) - 1) : t.rounded(.down) + 1 - t) + 0.005 }
    }
    public init(timerInterval r: ClosedRange<Date>, pauseTime: Date? = nil, countsDown: Bool = true, showsHours: Bool = true) { let c = Clock(from: r.lowerBound, to: r.upperBound, down: countsDown); pieces = [.init(text: c.words, clock: c)] }
    var ticks: Double? { pieces.compactMap { $0.clock?.next }.min() }
    var ticked: Text { var t = self; for i in pieces.indices { if let c = pieces[i].clock { t.pieces[i].text = c.words } }; return t }
    struct Change: Equatable {
        var font: Font?, weight: Font.Weight?, wide: Font.Width?, design: Font.Design?, bold = false, italic = false, mono = false, underline = false, strike = false, tracking: CGFloat?, style: AnyShapeStyle?
        static func == (a: Self, b: Self) -> Bool { a.font == b.font && a.weight == b.weight && a.wide == b.wide && a.bold == b.bold && a.italic == b.italic && a.mono == b.mono && a.strike == b.strike && a.underline == b.underline && a.tracking == b.tracking }
    }
    var pieces: [Piece]
    init(pieces: [Piece]) { self.pieces = pieces }
    public init(verbatim s: String) { pieces = [.init(text: Here.say(s))] }
    @_disfavoredOverload public init<S: StringProtocol>(_ s: S) { pieces = [.init(text: Here.say(String(s)))] }
    public init(_ k: LocalizedStringKey) { pieces = k.styled?.pieces ?? Self.marked(Here.say(k.text)) }
    public init(_ i: Image) { pieces = [.init(text: "\u{FFFC}", symbol: i.symbol)] }
    public init<F: FormatStyle>(_ v: F.FormatInput, format: F) where F.FormatOutput == String { pieces = [.init(text: format.format(v))] }
    @_disfavoredOverload public init(_ a: AttributedString) {
        pieces = a.runs.map { r in
            var p = Piece(text: String(a[r.range].characters))
            if let c = r[PortAttributes.ForegroundKey.self] { p.change.style = AnyShapeStyle(c) }
            if let f = r[PortAttributes.FontKey.self] { p.change.font = f }
            if r[PortAttributes.BoldKey.self] == true { p.change.bold = true }
            if r[PortAttributes.SlantKey.self] == true { p.change.italic = true }
            #if canImport(Darwin)
            if let i = r.inlinePresentationIntent { if i.contains(.stronglyEmphasized) { p.change.bold = true }; if i.contains(.emphasized) { p.change.italic = true } }
            #endif
            return p
        }
    }
    public enum DateStyle: Sendable { case time, date, relative, offset, timer }
    public init(_ d: Date, style: DateStyle) { if style == .timer { self.init(timerInterval: d...max(d, .distantFuture), countsDown: d > .now); return }; self.init(verbatim: style == .time ? d.formatted(date: .omitted, time: .shortened) : style == .date ? d.formatted(date: .long, time: .omitted) : d.formatted(.relative(presentation: .numeric))) }
    /// `**bold**` and `*italic*`, as string literals may have.
    private static func marked(_ s: String) -> [Piece] {
        guard s.contains("**") || s.contains("`") else { return [.init(text: s)] }
        return s.components(separatedBy: "**").enumerated().filter { !$1.isEmpty }.map { i, t in var p = Piece(text: t); p.change.bold = i % 2 == 1; return p }
    }
    var string: String { pieces.map(\.text).joined() }
    public static func + (a: Text, b: Text) -> Text { .init(pieces: a.pieces + b.pieces) }

    private func with(_ f: (inout Change) -> Void) -> Text { var t = self; for i in t.pieces.indices { f(&t.pieces[i].change) }; return t }
    public func font(_ f: Font?) -> Text { with { $0.font = $0.font ?? f } }
    public func fontWeight(_ w: Font.Weight?) -> Text { with { $0.weight = $0.weight ?? w } }
    public func fontWidth(_ w: Font.Width?) -> Text { with { $0.wide = $0.wide ?? w } }
    public func fontDesign(_ d: Font.Design?) -> Text { with { $0.design = $0.design ?? d } }
    public func bold(_ on: Bool = true) -> Text { with { $0.bold = on } }
    public func italic(_ on: Bool = true) -> Text { with { $0.italic = on } }
    public func monospacedDigit() -> Text { with { $0.mono = true } }
    public func underline(_ on: Bool = true, color: Color? = nil) -> Text { with { $0.underline = on } }
    public func strikethrough(_ on: Bool = true, color: Color? = nil) -> Text { with { $0.strike = on } }
    public func tracking(_ t: CGFloat) -> Text { with { $0.tracking = t } }
    public func kerning(_ t: CGFloat) -> Text { tracking(t) }
    public func foregroundStyle<S: ShapeStyle>(_ s: S) -> Text { with { $0.style = $0.style ?? AnyShapeStyle(s) } }
    public func foregroundColor(_ c: Color?) -> Text { c.map { foregroundStyle($0) } ?? self }

    @MainActor func runs(_ env: EnvironmentValues) -> [TextRun] {
        pieces.filter { !$0.text.isEmpty }.map { p in
            var e = env
            if let w = p.change.weight { e.weight = w }; if let w = p.change.wide { e.fontWidth = w }; if let d = p.change.design { e.design = d }
            if p.change.bold { e.bold = true }; if p.change.italic { e.italic = true }; if p.change.mono { e.monoDigits = true }
            if p.change.font != nil { if p.change.weight == nil { e.weight = nil }; if p.change.design == nil { e.design = nil } }
            let text = e.textCase == .uppercase ? p.text.uppercased() : e.textCase == .lowercase ? p.text.lowercased() : p.text
            return TextRun(text: text, font: e.resolve(p.change.font), color: p.change.style.map { $0._paint(env).paint.stops[0].color }, underline: p.change.underline || env.underline, strike: p.change.strike || env.strike, tracking: p.change.tracking ?? env.tracking, symbol: p.symbol)
        }
    }
}
extension Text: View {
    public var body: Never { fatalError() }
    public static func _make(_ v: Text, _ c: _Context) -> _Live<Text> { TextLive(v, c) }
}
private final class TextLive: _Live<Text> {
    let node: TextNode
    override init(_ v: Text, _ c: _Context) { node = TextNode(c.host); super.init(v, c); node.set(v, c, new: true) }
    override func update(_ v: Text, _ c: _Context) { super.update(v, c); node.mark(c.tx, host.pass); node.set(v, c, new: false) }
    override func collect(_ out: inout [Node]) { out.append(node) }
}
/// Attributes a string can carry from code that sets them.
public enum PortAttributes: AttributeScope {
    public enum ForegroundKey: AttributedStringKey { public typealias Value = Color; public static let name = "PortForeground" }
    enum BoldKey: AttributedStringKey { typealias Value = Bool; static let name = "PortBold" }
    enum SlantKey: AttributedStringKey { typealias Value = Bool; static let name = "PortSlant" }
    public enum FontKey: AttributedStringKey { public typealias Value = Font; public static let name = "PortFont" }
}
extension AttributedString {
    public var foregroundColor: Color? { get { self[PortAttributes.ForegroundKey.self] } set { self[PortAttributes.ForegroundKey.self] = newValue } }
    public var font: Font? { get { self[PortAttributes.FontKey.self] } set { self[PortAttributes.FontKey.self] = newValue } }
}
extension AttributedSubstring {
    public var foregroundColor: Color? { get { self[PortAttributes.ForegroundKey.self] } set { self[PortAttributes.ForegroundKey.self] = newValue } }
    public var font: Font? { get { self[PortAttributes.FontKey.self] } set { self[PortAttributes.FontKey.self] = newValue } }
}

struct TextKey: Hashable { let runs: [TextRun], shape: TextShape }
@MainActor enum TextCache {
    private static var kept: [TextKey: TextLayout] = [:]
    static func layout(_ runs: [TextRun], _ shape: TextShape) -> TextLayout {
        let k = TextKey(runs: runs, shape: shape)
        if let l = kept[k] { return l }
        if kept.count > 1200 { kept.removeAll(keepingCapacity: true) }
        let l = TextLayout(runs, shape)
        kept[k] = l
        return l
    }
    static func clear() { kept = [:] }
}

final class TextNode: Node {
    private(set) var text = Text(verbatim: ""), runs: [TextRun] = []
    private var paint = MovingPaint()
    private var old: (runs: [TextRun], shape: TextShape)?, mix = Moving<Double>(1)
    private var laid: (runs: [TextRun], shape: TextShape)?
    var string: String { text.string }

    private var turn = 0
    private func tick() { turn += 1; if let wait = text.ticks { let n = turn; _Platform.later(wait) { [weak self] in guard let self, n == turn, parent != nil else { return }; runs = text.ticked.runs(env); host.relayout(); tick() } } }
    func set(_ t: Text, _ c: _Context, new: Bool) {
        let t = t.ticks == nil ? t : t.ticked
        env = c.env; text = t
        if t.ticks != nil { tick() }
        let r = t.runs(c.env)
        if !new, r.map(\.text) != runs.map(\.text), let a = c.tx.animation, c.env.contentTransition != .identity, let laid {
            old = laid; mix = Moving(1); mix.arrive(from: 0, a, host.now)
        }
        runs = r
        paint.go(HierarchicalShapeStyle.primary._paint(c.env).paint, new ? nil : c.tx.animation, host.now)
    }
    private func shape(_ w: CGFloat?) -> TextShape { TextShape(width: max(0, w ?? .infinity), lines: env.lineLimit ?? 0, align: env.multilineTextAlignment, cut: env.truncationMode, spacing: env.lineSpacing) }
    /// Smaller only when it doesn't fit, and never smaller than asked.
    private func layout(_ w: CGFloat?) -> (TextLayout, [TextRun], TextShape) {
        let s = shape(w), l = TextCache.layout(runs, s)
        guard env.minimumScaleFactor < 1, l.truncated else { return (l, runs, s) }
        var best = env.minimumScaleFactor
        for k in stride(from: 0.96, through: env.minimumScaleFactor, by: -0.04) {
            let r = runs.map { r in var r = r; r.font.size *= k; r.tracking *= k; return r }
            if !TextCache.layout(r, s).truncated { best = k; break }
        }
        let r = runs.map { r in var r = r; r.font.size *= best; r.tracking *= best; return r }
        return (TextCache.layout(r, s), r, s)
    }
    override func fit(_ p: ProposedViewSize) -> CGSize {
        guard !runs.isEmpty else { return CGSize(width: 0, height: env.resolve().lineHeight) }
        let (l, _, _) = layout(p.width)
        var s = l.size
        if env.lineReserve, let n = env.lineLimit { s.height = max(s.height, env.resolve().lineHeight * CGFloat(n)) }
        return s
    }
    override func baseline(_ last: Bool, _ p: ProposedViewSize) -> CGFloat? { runs.isEmpty ? env.resolve().ascent : { let l = layout(p.width).0; return last ? l.last : l.first }() }
    override func arrange(_ p: ProposedViewSize) { if !runs.isEmpty { let l = layout(p.width); laid = (l.1, l.2) } }
    override func solid(_ p: CGPoint) -> Bool { bounds.contains(p) }
    override func paint(_ pen: Pen, _ s: CGSize) {
        guard let laid else { return }
        let look = paint.value(pen), now = TextCache.layout(laid.runs, laid.shape)
        func set(_ l: TextLayout, _ a: Double, _ dy: CGFloat) {
            guard a > 0.004 else { return }
            pen.save()
            if dy != 0 { pen.move(.init(x: 0, y: dy)) }
            let was = pen.alpha; pen.alpha *= a
            pen.text(l, look)
            pen.alpha = was
            pen.restore()
        }
        let m = mix.value(pen.now)
        guard mix.isMoving, let old else { self.old = nil; return set(now, 1, 0) }
        pen.moving = true
        let before = TextCache.layout(old.runs, old.shape)
        if case .numeric(let down) = env.contentTransition, old.runs.count == 1, laid.runs.count == 1 { return roll(before, old.runs[0], now, laid.runs[0], CGFloat(m), down, pen, look) }
        set(before, 1 - min(1, m * 1.6), 0); set(now, m, 0)
    }
    /// Only the digits that changed go: the old one up and out, the new one in from below.
    private func roll(_ a: TextLayout, _ x: TextRun, _ b: TextLayout, _ y: TextRun, _ m: CGFloat, _ down: Bool, _ pen: Pen, _ look: Paint) {
        let old = Array(x.text), new = Array(y.text), tall = b.size.height, dir: CGFloat = down ? -1 : 1, shift = new.count - old.count
        func one(_ c: Character, _ r: TextRun, _ at: CGFloat, _ alpha: Double, _ dy: CGFloat) {
            guard alpha > 0.01, c != " " else { return }
            var r = r; r.text = String(c)
            let l = TextCache.layout([r], TextShape(width: .infinity, lines: 1, align: .leading, cut: .tail, spacing: 0))
            pen.save(); pen.move(.init(x: at, y: dy)); let was = pen.alpha; pen.alpha *= alpha; pen.text(l, look); pen.alpha = was; pen.restore()
        }
        func offsets(_ s: [Character], _ l: TextLayout) -> [CGFloat] { var n = 0; return s.map { c in defer { n += String(c).utf16.count }; return l.caret(n).minX } }
        let from = offsets(old, a), to = offsets(new, b)
        for (i, c) in new.enumerated() {
            let j = i - shift
            if old.indices.contains(j), old[j] == c { one(c, y, from[j] + (to[i] - from[j]) * min(1, m), 1, 0) } else { one(c, y, to[i], Double(min(1, m)), (1 - m) * tall * 0.45 * dir) }
        }
        for (j, c) in old.enumerated() where !(new.indices.contains(j + shift) && new[j + shift] == c) { one(c, x, from[j], Double(1 - min(1, m * 1.4)), -m * tall * 0.45 * dir) }
    }
}

public struct ContentTransition: Equatable, Sendable {
    enum Kind: Equatable { case identity, opacity, interpolate, numeric(Bool) }
    let kind: Kind
    public static let identity = Self(kind: .identity), opacity = Self(kind: .opacity), interpolate = Self(kind: .interpolate), symbolEffect = Self(kind: .opacity)
    public static func numericText(countsDown: Bool = false) -> Self { .init(kind: .numeric(countsDown)) }
    public static func numericText(value: Double) -> Self { .init(kind: .numeric(false)) }
    static func ~= (a: Kind, b: Self) -> Bool { a == b.kind }
}
private struct ContentTransitionKey: EnvironmentKey { static let defaultValue = ContentTransition.Kind.opacity }
extension EnvironmentValues { var contentTransition: ContentTransition.Kind { get { self[ContentTransitionKey.self] } set { self[ContentTransitionKey.self] = newValue } } }

extension View {
    public func font(_ f: Font?) -> some View { told { $0.env.font = f } }
    public func fontWeight(_ w: Font.Weight?) -> some View { environment(\.weight, w) }
    public func fontWidth(_ w: Font.Width?) -> some View { environment(\.fontWidth, w) }
    public func fontDesign(_ d: Font.Design?) -> some View { environment(\.design, d) }
    public func bold(_ on: Bool = true) -> some View { environment(\.bold, on) }
    public func italic(_ on: Bool = true) -> some View { environment(\.italic, on) }
    public func monospacedDigit() -> some View { environment(\.monoDigits, true) }
    public func monospaced(_ on: Bool = true) -> some View { environment(\.design, on ? .monospaced : nil) }
    public func underline(_ on: Bool = true, color: Color? = nil) -> some View { environment(\.underline, on) }
    public func strikethrough(_ on: Bool = true, color: Color? = nil) -> some View { environment(\.strike, on) }
    public func tracking(_ t: CGFloat) -> some View { environment(\.tracking, t) }
    public func kerning(_ t: CGFloat) -> some View { environment(\.tracking, t) }
    public func lineLimit(_ n: Int?) -> some View { environment(\.lineLimit, n) }
    public func lineLimit(_ n: Int, reservesSpace: Bool) -> some View { told { $0.env.lineLimit = n; $0.env.lineReserve = reservesSpace } }
    public func lineLimit(_ r: ClosedRange<Int>) -> some View { environment(\.lineLimit, r.upperBound) }
    public func lineLimit(_ r: PartialRangeFrom<Int>) -> some View { environment(\.lineLimit, nil) }
    public func lineLimit(_ r: PartialRangeThrough<Int>) -> some View { environment(\.lineLimit, r.upperBound) }
    public func lineSpacing(_ s: CGFloat) -> some View { environment(\.lineSpacing, s) }
    public func minimumScaleFactor(_ s: CGFloat) -> some View { environment(\.minimumScaleFactor, s) }
    public func truncationMode(_ m: Text.TruncationMode) -> some View { environment(\.truncationMode, m) }
    public func multilineTextAlignment(_ a: TextAlignment) -> some View { environment(\.multilineTextAlignment, a) }
    public func textCase(_ c: Text.Case?) -> some View { environment(\.textCase, c) }
    public func contentTransition(_ t: ContentTransition) -> some View { environment(\.contentTransition, t.kind) }
    public func textSelection<S: TextSelectability>(_ s: S) -> some View { self }
    public func privacySensitive(_ on: Bool = true) -> some View { self }
    public func allowsTightening(_ on: Bool) -> some View { self }
}
public protocol TextSelectability {}
public struct EnabledTextSelectability: TextSelectability {}
public struct DisabledTextSelectability: TextSelectability {}
extension TextSelectability where Self == EnabledTextSelectability { public static var enabled: Self { .init() } }
extension TextSelectability where Self == DisabledTextSelectability { public static var disabled: Self { .init() } }

// MARK: Pictures

public struct Image: Equatable, @unchecked Sendable {
    public enum Scale: Sendable { case small, medium, large }
    public enum TemplateRenderingMode: Sendable { case template, original }
    public enum Interpolation: Sendable { case none, low, medium, high }
    public enum ResizingMode: Sendable { case tile, stretch }
    var symbol: String?, picture: Picture?, natural = CGSize.zero, resizes = false, template = false, smooth = true
    public init(systemName: String) { symbol = systemName }
    public init(systemName: String, variableValue: Double?) { symbol = systemName }
    public init(nsImage i: NSImage) { symbol = i.symbolName; picture = i.picture; natural = i.size; template = i.isTemplate }
    public init(decorative i: CGImage, scale: CGFloat, orientation: Orientation = .up) { picture = _Platform.picture(i); natural = CGSize(width: CGFloat(i.width) / scale, height: CGFloat(i.height) / scale) }
    public init(_ i: CGImage, scale: CGFloat, label: Text) { self.init(decorative: i, scale: scale) }
    public init(_ name: String) { symbol = name }
    public enum Orientation: Sendable { case up }
    public static func == (a: Image, b: Image) -> Bool { a.symbol == b.symbol && a.picture === b.picture && a.resizes == b.resizes }
    public func resizable(capInsets: EdgeInsets = .init(), resizingMode: ResizingMode = .stretch) -> Image { var i = self; i.resizes = true; return i }
    public func renderingMode(_ m: TemplateRenderingMode?) -> Image { var i = self; i.template = m == .template; return i }
    public func interpolation(_ q: Interpolation) -> Image { var i = self; i.smooth = q != .none; return i }
    public func antialiased(_ on: Bool) -> Image { self }
    public func symbolRenderingMode(_ m: SymbolRenderingMode?) -> Image { self }
}
public enum SymbolRenderingMode: Sendable { case monochrome, multicolor, hierarchical, palette }
extension Image: View {
    public var body: some View { Leaf(make: ImageNode.init) { n, c, new in n.image = self; n.paint.go(HierarchicalShapeStyle.primary._paint(c.env).paint, new ? nil : c.tx.animation, n.host.now); n.layers = c.env.foreground.count > 1 ? c.env.foreground.indices.map { HierarchicalShapeStyle(level: $0)._paint(c.env).paint } : [] } }
}
final class ImageNode: Node {
    var image = Image(systemName: ""), paint = MovingPaint()
    /// Several styles at once are for a symbol's layers, one each.
    var layers: [Paint] = []
    private var icon: (Icon, CGFloat, Int)? {
        guard let name = image.symbol, let i = Icons.find(name) else { return nil }
        let f = env.resolve()
        return (i, f.size * (env.imageScale == .small ? 0.8 : env.imageScale == .large ? 1.28 : 1), f.weight)
    }
    override func fit(_ p: ProposedViewSize) -> CGSize {
        if let (i, em, w) = icon { return image.resizes ? p.replacingUnspecifiedDimensions(by: i.size(em, w)) : i.size(em, w) }
        if image.symbol != nil, image.picture == nil { let s = env.resolve().size * 1.2; return .init(width: s, height: s) }
        return image.resizes ? p.replacingUnspecifiedDimensions(by: image.natural) : image.natural
    }
    override func baseline(_ last: Bool, _ p: ProposedViewSize) -> CGFloat? { icon.map { $0.0.baseline($0.1, $0.2) } }
    override func solid(_ p: CGPoint) -> Bool { bounds.contains(p) }
    override func paint(_ pen: Pen, _ s: CGSize) {
        if let (i, em, w) = icon {
            let own = i.size(em, w), look = paint.value(pen)
            pen.save()
            if image.resizes, own.width > 0 { pen.concat(CGAffineTransform(scaleX: s.width / own.width, y: s.height / own.height)) }
            i.draw(pen, em, w, look, many: env.multicolour, layers: layers, small: CGRect(origin: .zero, size: own))
            pen.restore()
        } else if let picture = image.picture { pen.picture(picture, CGRect(origin: .zero, size: s), tint: image.template ? paint.value(pen) : nil, smooth: image.smooth) }
    }
}
public enum AsyncImagePhase { case empty, success(Image), failure(Error); public var image: Image? { if case .success(let i) = self { i } else { nil } } }
public struct AsyncImage<C: View>: View {
    let url: URL?, content: (AsyncImagePhase) -> C
    @State private var phase = AsyncImagePhase.empty
    public init(url: URL?, scale: CGFloat = 1, transaction: Transaction = .init(), @ViewBuilder content: @escaping (AsyncImagePhase) -> C) { (self.url, self.content) = (url, content) }
    public init<I: View, P: View>(url: URL?, scale: CGFloat = 1, @ViewBuilder content: @escaping (Image) -> I, @ViewBuilder placeholder: @escaping () -> P) where C == _ConditionalContent<I, P> {
        self.init(url: url) { p in if let i = p.image { content(i) } else { placeholder() } }
    }
    public var body: some View {
        content(phase).task(id: url) {
            guard let url, let (data, _) = try? await URLSession.shared.data(from: url), let i = NSImage(data: data) else { return }
            phase = .success(Image(nsImage: i))
        }
    }
}
extension View {
    public func imageScale(_ s: Image.Scale) -> some View { environment(\.imageScale, s) }
    public func symbolRenderingMode(_ m: SymbolRenderingMode?) -> some View { environment(\.multicolour, m == .multicolor) }
    public func symbolVariant(_ v: SymbolVariants) -> some View { self }
    public func symbolEffect(_ e: SymbolEffect, options: SymbolEffectOptions = .default, isActive: Bool = true) -> some View { self }
    public func symbolEffect<V: Equatable>(_ e: SymbolEffect, options: SymbolEffectOptions = .default, value: V) -> some View { modifier(Bounces(value: value)) }
}
public enum SymbolVariants: Sendable { case none, fill, circle, slash }
public enum SymbolEffect: Sendable { case bounce, pulse, wiggle, breathe, rotate, variableColor, scale, appear, disappear, replace }
public struct SymbolEffectOptions: Sendable { public static let `default` = Self(), repeating = Self(), nonRepeating = Self(); public static func speed(_ s: Double) -> Self { .init() }; public static func `repeat`(_ n: Int) -> Self { .init() } }
private struct Bounces<V: Equatable>: ViewModifier {
    let value: V
    @State private var up = false
    func body(content: Content) -> some View {
        content.scaleEffect(up ? 1.16 : 1).animation(up ? .spring(duration: 0.14, bounce: 0) : .spring(duration: 0.4, bounce: 0.5), value: up)
            .onChange(of: value) { up = true; _Platform.later(0.12) { up = false } }
    }
}
