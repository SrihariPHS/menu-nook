// Typing: one line or many, with a caret, selection, and the keys people expect.

public protocol TextFieldStyle { associatedtype _Body: View; typealias _Label = Text; @ViewBuilder func _body(configuration: TextField<Text>) -> _Body }
public struct PlainTextFieldStyle: TextFieldStyle { public init() {}; public func _body(configuration: TextField<Text>) -> some View { configuration.bare } }
public struct RoundedBorderTextFieldStyle: TextFieldStyle { public init() {}; public func _body(configuration: TextField<Text>) -> some View { configuration.bare.padding(.horizontal, 7).padding(.vertical, 4).background(.white.opacity(0.1), in: .rect(cornerRadius: 6)) } }
extension TextFieldStyle where Self == PlainTextFieldStyle { public static var plain: Self { .init() }; public static var automatic: Self { .init() } }
extension TextFieldStyle where Self == RoundedBorderTextFieldStyle { public static var roundedBorder: Self { .init() } }
private struct FieldStyleKey: EnvironmentKey { static let defaultValue: any TextFieldStyle = PlainTextFieldStyle() }
extension EnvironmentValues { var field: any TextFieldStyle { get { self[FieldStyleKey.self] } set { self[FieldStyleKey.self] = newValue } } }
extension View { public func textFieldStyle<S: TextFieldStyle>(_ s: S) -> some View { environment(\.field, s) } }

public struct TextField<L: View>: View {
    let text: Binding<String>, prompt: String, axis: Axis
    @Environment(\.field) private var style
    init(text: Binding<String>, prompt: String, axis: Axis) { (self.text, self.prompt, self.axis) = (text, Here.say(prompt), axis) }
    public var body: some View { AnyView(one(style)) }
    private func one<S: TextFieldStyle>(_ s: S) -> any View { s._body(configuration: TextField<Text>(text: text, prompt: prompt, axis: axis)) }
    var bare: some View { Leaf(make: FieldNode.init) { [text, prompt, axis] n, c, _ in n.set(text, prompt, many: axis == .vertical, tall: false, secret: false, c) } }
}
extension TextField where L == Text {
    public init(_ t: LocalizedStringKey, text: Binding<String>, axis: Axis = .horizontal) { self.init(text: text, prompt: t.text, axis: axis) }
    @_disfavoredOverload public init<S: StringProtocol>(_ t: S, text: Binding<String>, axis: Axis = .horizontal) { self.init(text: text, prompt: String(t), axis: axis) }
    public init(_ t: LocalizedStringKey, text: Binding<String>, prompt: Text?, axis: Axis = .horizontal) { self.init(text: text, prompt: prompt?.string ?? t.text, axis: axis) }
}
public struct SecureField<L: View>: View { let text: Binding<String>, prompt: String; public var body: some View { Leaf(make: FieldNode.init) { [text, prompt] n, c, _ in n.set(text, prompt, many: false, tall: false, secret: true, c) } } }
extension SecureField where L == Text { public init(_ t: LocalizedStringKey, text: Binding<String>) { (self.text, prompt) = (text, t.text) } }
public struct TextEditor: View { let text: Binding<String>; public init(text: Binding<String>) { self.text = text }; public var body: some View { Leaf(make: FieldNode.init) { [text] n, c, _ in n.set(text, "", many: true, tall: true, secret: false, c) } } }

final class FieldNode: Node {
    private var binding: Binding<String>?, prompt = "", many = false, tall = false, secret = false
    private(set) var string = ""
    private(set) var from = 0, to = 0
    private var link: FocusLink?, submit: (() -> Void)?
    var focused = false, lit = true
    private var blink = 0, shift: CGFloat = 0, undo: [(String, Int)] = [], redo: [(String, Int)] = []
    private(set) var composing = ""
    private var laid: TextLayout?, wide: CGFloat = 0
    lazy var editor = FieldEditor(self)

    func set(_ b: Binding<String>, _ p: String, many: Bool, tall: Bool, secret: Bool, _ c: _Context) {
        (binding, prompt, self.many, self.tall, self.secret, link, submit) = (b, p, many, tall, secret, c.env.focus, c.env.submit)
        let now = b.wrappedValue
        if now != string { string = now; let n = string.utf16.count; if to > n || !focused { to = n; from = n } else { from = min(from, n) } }
    }
    private var look: TextRun { TextRun(text: "", font: env.resolve(), color: nil, tracking: env.tracking) }
    private func layout(_ s: String, _ w: CGFloat) -> TextLayout { var r = look; r.text = s.isEmpty ? " " : s; return TextCache.layout([r], TextShape(width: many ? w : .infinity, lines: many ? 0 : 1, align: .leading, cut: .tail, spacing: env.lineSpacing)) }
    private var seen: String { let s = secret ? String(repeating: "•", count: string.count) : string; guard !composing.isEmpty else { return s }; let i = s.utf16.index(s.startIndex, offsetBy: to); return s[..<i] + composing + s[i...] }
    override func fit(_ p: ProposedViewSize) -> CGSize {
        let w = p.width ?? (many ? 240 : 120)
        if tall { return .init(width: w, height: p.height ?? 80) }
        let l = layout(seen, w)
        var h = max(env.resolve().lineHeight, l.size.height)
        if many, let n = env.lineLimit, n > 0 { h = min(h, env.resolve().lineHeight * CGFloat(n)) }
        return .init(width: w, height: h)
    }
    override func baseline(_ last: Bool, _ p: ProposedViewSize) -> CGFloat? { env.resolve().ascent }
    override func arrange(_ p: ProposedViewSize) { wide = size.width; laid = layout(seen, wide); follow() }
    override func solid(_ p: CGPoint) -> Bool { bounds.contains(p) }
    /// Keeps the caret in view.
    private func follow() {
        guard let l = laid else { return }
        let c = l.caret(to + composing.utf16.count)
        if many { let h = l.size.height; shift = h <= size.height ? 0 : min(max(shift, c.maxY - size.height), c.minY, h - size.height) } else { let w = l.size.width + 2; shift = w <= size.width ? 0 : min(max(shift, c.minX + 2 - size.width), c.minX, w - size.width); shift = max(0, shift) }
    }
    override func paint(_ pen: Pen, _ s: CGSize) {
        guard let l = laid else { return }
        pen.save(); defer { pen.restore() }
        pen.clip(Path(CGRect(origin: .zero, size: s).insetBy(dx: -1.5, dy: many ? 0 : -3)))
        pen.move(many ? .init(x: 0, y: -shift) : .init(x: -shift, y: (s.height - l.size.height) / 2))
        let ink = HierarchicalShapeStyle.primary._paint(env).paint
        if focused, from != to { for r in l.rects(min(from, to)..<max(from, to)) { pen.fill(Path(roundedRect: r, cornerRadius: 2, style: .circular), Paint(_Platform.accent.faded(0.5)), in: r, eo: false) } }
        if string.isEmpty, composing.isEmpty { if !prompt.isEmpty { pen.text(layout(prompt, wide), ink.faded(0.8)) } } else { pen.text(l, ink) }
        if focused, lit, from == to { let c = l.caret(to + composing.utf16.count), r = CGRect(x: c.minX - 0.5, y: c.minY + 0.5, width: 1.6, height: c.height - 1); pen.fill(Path(roundedRect: r, cornerRadius: 0.8, style: .circular), Paint(_Platform.accent), in: r, eo: false) }
    }
    /// Where the caret is, for the window that offers characters while you compose them.
    var caretRect: CGRect { let c = laid?.caret(to) ?? .zero, o = globalPoint(.init(x: c.minX - (many ? 0 : shift), y: c.minY - (many ? shift : 0))); return CGRect(x: o.x, y: o.y, width: 1, height: c.height) }

    // Focus
    var wantsFocus: Bool { link?.want() == true }
    func focus(_ on: Bool) { guard on != focused else { return }; focused = on; composing = ""; if on { from = string.utf16.count; to = from; tick() }; link?.got(on); host.onDirty() }
    private func tick() {
        lit = true; blink += 1
        let n = blink
        func again() { _Platform.later(0.55) { [weak self] in guard let self, focused, blink == n else { return }; lit.toggle(); host.onDirty(); again() } }
        again()
        host.onDirty()
    }

    // The text
    private func put(_ s: String, _ caret: Int, keep: Bool = true) {
        if keep { undo.append((string, to)); redo = []; if undo.count > 200 { undo.removeFirst() } }
        string = s; to = caret; from = caret
        binding?.wrappedValue = s
        if let v = binding?.wrappedValue, v != s { string = v; to = min(to, v.utf16.count); from = to }
        laid = layout(seen, wide); follow(); tick()
        host.changedSize()
    }
    func insert(_ s: String) {
        composing = ""
        let t = many ? s : s.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        let a = min(from, to), b = max(from, to), u = Array(string.utf16)
        put(String(decoding: u[..<a] + Array(t.utf16) + u[b...], as: UTF16.self), a + t.utf16.count)
    }
    func compose(_ s: String) { composing = s; laid = layout(seen, wide); follow(); tick() }
    private var chars: [Int] { var out = [0], n = 0; for c in string { n += String(c).utf16.count; out.append(n) }; return out }
    private func step(_ i: Int, _ by: Int) -> Int { let c = chars, at = c.lastIndex { $0 <= i } ?? 0; return c[min(c.count - 1, max(0, at + by))] }
    private func word(_ i: Int, _ by: Int) -> Int {
        let u = Array(string.utf16); var j = i
        func space(_ k: Int) -> Bool { let s = Unicode.Scalar(u[k]); return s.map { !CharacterSet.alphanumerics.contains($0) } ?? false }
        if by < 0 { while j > 0, space(j - 1) { j -= 1 }; while j > 0, !space(j - 1) { j -= 1 } } else { while j < u.count, space(j) { j += 1 }; while j < u.count, !space(j) { j += 1 } }
        return j
    }
    private func move(_ i: Int, _ select: Bool) { to = i; if !select { from = i }; follow(); tick() }
    var selected: String { let a = min(from, to), b = max(from, to); return String(decoding: Array(string.utf16)[a..<b], as: UTF16.self) }
    func select(_ r: NSRange) { let n = string.utf16.count; from = min(n, r.location); to = min(n, r.location + r.length); tick() }
    func selectAll() { from = 0; to = string.utf16.count; tick() }

    func click(_ p: CGPoint, _ clicks: Int, drag: Bool = false) {
        let q = localPoint(p), i = laid?.index(at: .init(x: q.x + (many ? 0 : shift), y: many ? q.y + shift : 2)) ?? 0, at = min(i, string.utf16.count)
        if drag { to = at; follow(); tick(); return }
        if clicks == 2 { from = word(min(at + 1, string.utf16.count), -1); to = word(from, 1); tick() } else if clicks > 2 { selectAll() } else { move(at, false) }
    }
    /// Returns false for keys that are someone else's to answer.
    func key(_ e: NSEvent) -> Bool {
        let m = e.modifierFlags, cmd = m.contains(.command), alt = m.contains(.option), sel = m.contains(.shift), end = string.utf16.count
        switch e.keyCode {
        case 123: if from != to, !sel { move(min(from, to), false) } else { move(cmd ? lineEdge(-1) : alt ? word(to, -1) : step(to, -1), sel) }
        case 124: if from != to, !sel { move(max(from, to), false) } else { move(cmd ? lineEdge(1) : alt ? word(to, 1) : step(to, 1), sel) }
        case 126, 125:
            guard many, let l = laid else { return false }
            let c = l.caret(to), y = e.keyCode == 126 ? c.minY - 3 : c.maxY + 3
            if cmd || y < 0 || y > l.size.height { move(e.keyCode == 126 ? 0 : end, sel) } else { move(min(end, l.index(at: .init(x: c.minX, y: y))), sel) }
        case 115: move(lineEdge(-1), sel)
        case 119: move(lineEdge(1), sel)
        case 51: if from == to { from = cmd ? lineEdge(-1) : alt ? word(to, -1) : step(to, -1) }; if from != to { insert("") }
        case 117: if from == to { from = alt ? word(to, 1) : step(to, 1) }; if from != to { insert("") }
        case 36, 76: if tall || many && (sel || alt) { insert("\n") } else { submit?(); return submit != nil }
        case 48: if tall { insert("\t") } else { return false }
        case 53: return false
        default:
            if cmd {
                switch e.charactersIgnoringModifiers?.lowercased() {
                case "a": selectAll()
                case "c": if from != to, !secret { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(selected, forType: .string) } else { return false }
                case "x": if from != to, !secret { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(selected, forType: .string); insert("") }
                case "v": if let s = NSPasteboard.general.string(forType: .string) { insert(s) } else { return false }
                case "z": if sel { if let r = redo.popLast() { undo.append((string, to)); put(r.0, r.1, keep: false) } } else if let u = undo.popLast() { redo.append((string, to)); put(u.0, min(u.1, u.0.utf16.count), keep: false) }
                default: return false
                }
                return true
            }
            guard let s = e.characters, let f = s.unicodeScalars.first, f.value >= 32, f.value < 0xF700 || f.value > 0xF8FF, f.value != 127 else { return false }
            insert(s)
        }
        return true
    }
    private func lineEdge(_ d: Int) -> Int { guard many, let l = laid else { return d < 0 ? 0 : string.utf16.count }; let c = l.caret(to); return min(string.utf16.count, l.index(at: .init(x: d < 0 ? -10 : 1e6, y: c.midY))) }
}
extension ViewHost {
    /// Something grew or shrank by itself.
    func changedSize() { relayout() }
}
/// What the window has as its first responder while someone types.
public class NSTextView: NSView { public var string: String { get { "" } set {} } }
final class FieldEditor: NSTextView {
    weak var field: FieldNode?
    init(_ f: FieldNode) { field = f; super.init(frame: .zero) }
    required init?(coder: NSCoder) { nil }
    override var string: String { get { field?.string ?? "" } set { field?.selectAll(); field?.insert(newValue) } }
}
