// Menus, made from the same views as everything else and shown as one.

open class NSMenuItem: NSObject {
    public var title: String, attributedTitle: AttributedString?, image: NSImage?, state = NSControl.StateValue.off, isEnabled = true, submenu: NSMenu?, tag = 0, representedObject: Any?, isHidden = false, toolTip: String?
    public weak var target: AnyObject?
    public var action: Selector?, keyEquivalent: String, keyEquivalentModifierMask: NSEvent.ModifierFlags = .command
    public var subtitle: String?
    public var _symbol: String? { get { symbol } set { symbol = newValue } }
    public var _run: (() -> Void)? { get { run } set { run = newValue } }
    var symbol: String?, run: (() -> Void)?, isHeader = false, warns = false
    public private(set) var isSeparatorItem = false
    public init(title: String, action: Selector?, keyEquivalent: String) { (self.title, self.action, self.keyEquivalent) = (title, action, keyEquivalent) }
    convenience init(_ t: String, run: @escaping () -> Void) { self.init(title: t, action: nil, keyEquivalent: ""); self.run = run }
    public override convenience init() { self.init(title: "", action: nil, keyEquivalent: "") }
    public func _choose() { if let run { run() } else if let a = action, let t = target ?? NSApp.delegate as AnyObject? { _Platform.perform(t, a, self) } }
    public static func separator() -> NSMenuItem { let i = NSMenuItem(); i.isSeparatorItem = true; return i }
    public static func sectionHeader(title: String) -> NSMenuItem { let i = NSMenuItem(title: title, action: nil, keyEquivalent: ""); i.isHeader = true; i.isEnabled = false; return i }
}
public class NSMenu: NSObject {
    public var title: String, items: [NSMenuItem] = [], autoenablesItems = true
    public weak var delegate: NSMenuDelegate?
    public init(title: String) { self.title = title }
    public override convenience init() { self.init(title: "") }
    public var numberOfItems: Int { items.count }
    public func addItem(_ i: NSMenuItem) { items.append(i) }
    @discardableResult public func addItem(withTitle t: String, action: Selector?, keyEquivalent: String) -> NSMenuItem { let i = NSMenuItem(title: t, action: action, keyEquivalent: keyEquivalent); addItem(i); return i }
    public func insertItem(_ i: NSMenuItem, at n: Int) { items.insert(i, at: n) }
    public func removeAllItems() { items = [] }
    public func item(at n: Int) -> NSMenuItem? { items.indices.contains(n) ? items[n] : nil }
    public static func popUpContextMenu(_ m: NSMenu, with e: NSEvent, for v: NSView) { m.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil) }
    @discardableResult public func popUp(positioning i: NSMenuItem?, at p: NSPoint, in v: NSView?) -> Bool {
        delegate?.menuNeedsUpdate(self); delegate?.menuWillOpen(self)
        var at = p
        if let v, let w = v.window { at = w.convertPoint(toScreen: v.convert(p, to: nil)) }
        _Platform.menu(self, at) { [weak self] picked in
            guard let self else { return }
            delegate?.menuDidClose(self)
            if let picked { picked._choose() }
        }
        return true
    }
    public func cancelTracking() { _Platform.closeMenus() }
}
public protocol NSMenuDelegate: AnyObject { func menuNeedsUpdate(_ m: NSMenu); func menuWillOpen(_ m: NSMenu); func menuDidClose(_ m: NSMenu) }
extension NSMenuDelegate { public func menuNeedsUpdate(_ m: NSMenu) {}; public func menuWillOpen(_ m: NSMenu) {}; public func menuDidClose(_ m: NSMenu) {} }

/// One line of a menu as its views describe it.
enum LineKind { case action(() -> Void, Bool), check(Binding<Bool>), menu, words }
final class LineNode: Node { var kind = LineKind.words, enabled = true }
struct MenuLine<L: View>: View { let label: L, kind: LineKind; var body: some View { Container(content: label, make: LineNode.init) { n, c, _ in n.kind = kind; n.enabled = c.env.isEnabled } } }

extension NSMenu {
    /// Builds the menu some views describe.
    convenience init<V: View>(views: V) {
        self.init(title: "")
        var env = EnvironmentValues(); env.menuing = true
        let h = ViewHost(MenuRoot(content: views), env: env)
        kept = h
        items = Self.lines(h.root)
        while items.first?.isSeparatorItem == true { items.removeFirst() }
        while items.last?.isSeparatorItem == true { items.removeLast() }
    }
    private static func words(_ n: Node) -> (String, String?, NSImage?, [String]) {
        var t: [String] = [], s: String?, i: NSImage?
        n.each { if let x = $0 as? TextNode { t.append(x.string) } else if let x = $0 as? ImageNode { s = x.image.symbol; if let p = x.image.picture { i = NSImage(picture: p, size: x.image.natural) } } }
        return (t.first ?? "", s, i, Array(t.dropFirst()))
    }
    private static func lines(_ e: Element) -> [NSMenuItem] {
        if let s = e as? any Sectioned {
            let p = s.parts, head = p.0.nodes.map { words($0).0 }.joined()
            var out: [NSMenuItem] = [.separator()]
            if !head.isEmpty { out.append(.sectionHeader(title: head)) }
            return out + lines(p.1) + [.separator()]
        }
        if e.holdsSection { return tidy(e.kids.flatMap(lines)) }
        return tidy(e.nodes.flatMap(line))
    }
    private static func tidy(_ l: [NSMenuItem]) -> [NSMenuItem] { l.enumerated().filter { i, x in !(x.isSeparatorItem && i > 0 && l[i - 1].isSeparatorItem) }.map(\.element) }
    private static func line(_ n: Node) -> [NSMenuItem] {
        if n is DividerNode { return [.separator()] }
        if let p = n as? PickNode {
            return p.children.map { c in
                let w = words(c), tag = c.find { $0.tag } ?? c.rowID, i = NSMenuItem(w.0) { if let tag { p.choose?(tag) } }
                i.symbol = w.1; i.image = w.2; i.state = tag != nil && tag == p.chosen ? .on : .off
                return i
            }
        }
        if let l = n as? LineNode {
            let w = words(l), i = NSMenuItem(w.0) {}
            (i.symbol, i.image, i.isEnabled, i.subtitle) = (w.1, w.2, l.enabled, w.3.first)
            switch l.kind {
            case .action(let f, let warns): i.run = f; i.warns = warns
            case .check(let b): i.state = b.wrappedValue ? .on : .off; i.run = { b.wrappedValue.toggle() }
            case .menu: if let s = l.find({ ($0 as? SubmenuNode)?.make }) { i.submenu = s() }; i.title = l.children.first { !($0 is SubmenuNode) }.map { words($0).0 } ?? i.title
            case .words: i.isEnabled = false
            }
            return [i]
        }
        if let t = n as? TextNode { let i = NSMenuItem(t.string) {}; i.isEnabled = false; return [i] }
        return n.children.flatMap(line)
    }
}
private struct MenuRoot<C: View>: View { let content: C; var body: some View { content } }
nonisolated(unsafe) private var hostKey = 0
extension NSMenu { var kept: AnyObject? { get { _Kept.of(self) } set { _Kept.set(self, newValue) } } }
/// Things kept alive as long as something else is.
enum _Kept {
    private final class Pair { weak var owner: AnyObject?; let value: AnyObject; init(_ o: AnyObject, _ v: AnyObject) { (owner, value) = (o, v) } }
    private static var all: [ObjectIdentifier: Pair] = [:]
    static func set(_ o: AnyObject, _ v: AnyObject?) { all = all.filter { $0.value.owner != nil }; all[ObjectIdentifier(o)] = v.map { Pair(o, $0) } }
    static func of(_ o: AnyObject) -> AnyObject? { all[ObjectIdentifier(o)].flatMap { $0.owner === o ? $0.value : nil } }
}
final class SubmenuNode: Node { var make: (() -> NSMenu)? }

public struct Menu<L: View, C: View>: View {
    let label: L, content: C, primary: (() -> Void)?
    public init(@ViewBuilder content: () -> C, @ViewBuilder label: () -> L) { (self.label, self.content, primary) = (label(), content(), nil) }
    public init(@ViewBuilder content: () -> C, @ViewBuilder label: () -> L, primaryAction: @escaping () -> Void) { (self.label, self.content, primary) = (label(), content(), primaryAction) }
    @Environment(\.menuing) private var menuing
    @Environment(\.buttonStyle) private var style
    @State private var at = Held<Node?>(nil)
    public var body: some View {
        if menuing { MenuLine(label: TupleViewOf(a: label, b: Leaf(make: SubmenuNode.init) { n, _, _ in n.make = { NSMenu(views: content) } }), kind: .menu) }
        else {
            let at = at
            Around(content: Button { open() } label: { label }, make: BoxNode.init) { n, _, _ in at.value = n }
        }
    }
    private func open() {
        guard let n = at.value, let w = n.host.view else { return }
        let r = n.globalFrame, m = NSMenu(views: content)
        m.popUp(positioning: nil, at: .init(x: r.minX, y: r.maxY + 4), in: w)
    }
}
struct TupleViewOf<A: View, B: View>: View { let a: A, b: B; var body: some View { a; b } }
extension Menu where L == Text {
    public init(_ t: LocalizedStringKey, @ViewBuilder content: @escaping () -> C) { self.init(content: content) { Text(t) } }
    @_disfavoredOverload public init<S: StringProtocol>(_ t: S, @ViewBuilder content: @escaping () -> C) { self.init(content: content) { Text(t) } }
}
extension Menu where L == Label<Text, Image> { public init(_ t: LocalizedStringKey, systemImage: String, @ViewBuilder content: @escaping () -> C) { self.init(content: content) { Label(t, systemImage: systemImage) } }; @_disfavoredOverload public init<S: StringProtocol>(_ t: S, systemImage: String, @ViewBuilder content: @escaping () -> C) { self.init(content: content) { Label(t, systemImage: systemImage) } } }
public protocol MenuStyle {}
public struct _MenuStyle: MenuStyle {}
extension MenuStyle where Self == _MenuStyle { public static var button: Self { .init() }; public static var borderlessButton: Self { .init() }; public static var automatic: Self { .init() } }

final class ContextNode: Node { var make: (() -> NSMenu?)? }
extension View {
    public func menuStyle<S: MenuStyle>(_ s: S) -> some View { self }
    public func menuIndicator(_ v: Visibility) -> some View { self }
    public func menuOrder(_ o: MenuOrder) -> some View { self }
    public func contextMenu<M: View>(@ViewBuilder menuItems: @escaping () -> M) -> some View { Around(content: self, make: ContextNode.init) { n, _, _ in n.make = { let m = NSMenu(views: menuItems()); return m.items.isEmpty ? nil : m } } }
    public func popover<P: View>(isPresented: Binding<Bool>, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds), arrowEdge: Edge = .top, @ViewBuilder content: @escaping () -> P) -> some View { modifier(Popped(on: isPresented, content: content)) }
    public func confirmationDialog<A: View>(_ t: LocalizedStringKey, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: @escaping () -> A) -> some View { modifier(Asked(title: t.text, words: "", on: isPresented, actions: actions)) }
    public func confirmationDialog<A: View, M: View>(_ t: LocalizedStringKey, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: @escaping () -> A, @ViewBuilder message: @escaping () -> M) -> some View { modifier(Asked(title: t.text, words: "", on: isPresented, actions: actions)) }
    public func onDrag(_ f: @escaping () -> NSItemProvider) -> some View { Around(content: self, make: DragNode.init) { n, _, _ in n.make = f } }
    public func onDrag<P: View>(_ f: @escaping () -> NSItemProvider, @ViewBuilder preview: () -> P) -> some View { onDrag(f) }
    public func dropDestination<T>(for: T.Type, action: @escaping ([T], CGPoint) -> Bool, isTargeted: @escaping (Bool) -> Void = { _ in }) -> some View { Around(content: self, make: DropNode.init) { n, _, _ in n.take = { files, _, at in let l = files.compactMap { $0 as? T }; return !l.isEmpty && action(l, at) }; n.over = isTargeted } }
    public func onDrop(of types: [String], isTargeted: Binding<Bool>?, perform f: @escaping ([NSItemProvider]) -> Bool) -> some View { onDrop(of: types.map { UTType(exportedAs: $0) }, isTargeted: isTargeted, perform: f) }
    public func onDrop(of types: [UTType], isTargeted: Binding<Bool>?, perform f: @escaping ([NSItemProvider]) -> Bool) -> some View { Around(content: self, make: DropNode.init) { n, _, _ in n.take = { _, given, _ in f(given) }; n.over = { isTargeted?.wrappedValue = $0 } } }
}
public enum MenuOrder: Sendable { case automatic, fixed, priority }
public enum PopoverAttachmentAnchor { case rect(Where), point(UnitPoint); public enum Where { case bounds } }
final class DragNode: Node { var make: (() -> NSItemProvider)? }
final class DropNode: Node { var take: (([URL], [NSItemProvider], CGPoint) -> Bool)?, over: ((Bool) -> Void)? }
/// A question over the page it was asked from.
private struct Asked<A: View>: ViewModifier {
    let title: String, words: String, on: Binding<Bool>, actions: () -> A
    func body(content: Content) -> some View {
        content.onChange(of: on.wrappedValue) {
            guard on.wrappedValue else { return }
            on.wrappedValue = false
            let m = NSMenu(views: actions())
            m.insertItem(.sectionHeader(title: title), at: 0)
            m.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
    }
}
private struct Popped<P: View>: ViewModifier {
    let on: Binding<Bool>, content: () -> P
    func body(content c: Content) -> some View { c.overlay(alignment: .top) { if on.wrappedValue { content().padding(12).background(Color(white: 0.14), in: .rect(cornerRadius: 16)).fixedSize().transition(.opacity) } } }
}
