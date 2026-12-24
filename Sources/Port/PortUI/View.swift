// Views, how they are put together, and the tree that keeps their state between one drawing and the next.

@MainActor @preconcurrency public protocol View {
    associatedtype Body: View
    @ViewBuilder var body: Body { get }
    static func _make(_ view: Self, _ c: _Context) -> _Live<Self>
}
extension View { public static func _make(_ view: Self, _ c: _Context) -> _Live<Self> { Composite(view, c) } }

extension Never: View { public var body: Never { fatalError() } }

/// Views that are drawn by the layer itself rather than made of others.
protocol Primitive: View where Body == Never {}
extension Primitive { public var body: Never { fatalError("\(Self.self) has no body") } }

@resultBuilder public enum ViewBuilder {
    public static func buildExpression<V: View>(_ v: V) -> V { v }
    public static func buildBlock() -> EmptyView { EmptyView() }
    public static func buildBlock<V: View>(_ v: V) -> V { v }
    @_disfavoredOverload public static func buildBlock<each V: View>(_ v: repeat each V) -> TupleView<(repeat each V)> { TupleView((repeat each v)) { v, c in var out: [Element] = []; func add<W: View>(_ w: W) { out.append(W._make(w, c)) }; repeat add(each v); return out } update: { v, live, c in var i = 0; func set<W: View>(_ w: W) { (live[i] as! _Live<W>).update(w, c); i += 1 }; repeat set(each v) } }
    public static func buildIf<V: View>(_ v: V?) -> V? { v }
    public static func buildEither<A: View, B: View>(first: A) -> _ConditionalContent<A, B> { .init(side: .first(first)) }
    public static func buildEither<A: View, B: View>(second: B) -> _ConditionalContent<A, B> { .init(side: .second(second)) }
    public static func buildLimitedAvailability<V: View>(_ v: V) -> AnyView { AnyView(v) }
}

// MARK: The tree

/// What a view is told when it is made or changed.
public struct _Context {
    unowned let host: ViewHost
    var parent: Element?
    var env: EnvironmentValues
    var tx: Transaction
    /// It is being put into something already on screen, so it comes in with its transition.
    var entering = false
    func under(_ e: Element) -> _Context { var c = self; c.parent = e; return c }
}

/// One place in the tree. It outlives the view values that pass through it.
public class Element {
    weak var parent: Element?
    unowned let host: ViewHost
    let depth: Int
    var env: EnvironmentValues
    var gone = false
    init(_ c: _Context) { (parent, host, env, depth) = (c.parent, c.host, c.env, (c.parent?.depth ?? 0) + 1) }

    var kids: [Element] { [] }
    /// The things to lay out that this stands for: none, one or several.
    func collect(_ out: inout [Node]) { kids.forEach { $0.collect(&out) } }
    /// Something it depends on changed.
    func refresh(_ tx: Transaction) {}
    /// Shown somewhere that looks different from where it was made.
    func redress(_ c: _Context) {}
    /// Taken out of the tree for good.
    func end() { guard !gone else { return }; gone = true; kids.forEach { $0.end() } }
    /// Everything below is up to date, so what is laid out can be gathered again.
    func settle() { kids.forEach { $0.settle() } }
    /// The transitions to play when this comes or goes, found without looking inside containers.
    func transitions(_ out: inout [Transitioning]) { kids.forEach { $0.transitions(&out) } }
    var nodes: [Node] { var out: [Node] = []; collect(&out); return out }
    func context(_ tx: Transaction) -> _Context { _Context(host: host, parent: self, env: env, tx: tx) }
}

public class _Live<V: View>: Element {
    var view: V
    init(_ v: V, _ c: _Context) { view = v; super.init(c) }
    func update(_ v: V, _ c: _Context) { view = v; env = c.env }
    override func redress(_ c: _Context) { guard let parent else { return }; update(view, c.under(parent)) }
}

/// A view made of other views: its body, asked for again whenever something it read changes.
final class Composite<V: View>: _Live<V> {
    private var child: _Live<V.Body>!
    private var slots: [AnyObject?]
    private let fields = Fields.of(V.self)
    private var motion: AnyObject?
    private var watch = 0

    override init(_ v: V, _ c: _Context) {
        slots = Array(repeating: nil, count: fields.list.count)
        super.init(v, c)
        child = V.Body._make(evaluate(c.tx), c.under(self))
    }
    override var kids: [Element] { child.map { [$0] } ?? [] }
    override func update(_ v: V, _ c: _Context) { super.update(v, c); child.update(evaluate(c.tx), c.under(self)) }
    override func refresh(_ tx: Transaction) { child.update(evaluate(tx), context(tx)) }

    private func evaluate(_ tx: Transaction) -> V.Body {
        var v = view
        fields.install(&v, &slots, self)
        if let a = v as? any Animatable, let moved = Self.move(a, &motion, tx, self) as? V { v = moved }
        watch += 1
        return host.watching(self, watch, { [weak self] in self?.watch ?? -1 }) { v.body }
    }
    /// A view that is itself a number on its way somewhere is made again for every step.
    static func move<A: Animatable>(_ a: A, _ motion: inout AnyObject?, _ tx: Transaction, _ e: Element) -> A {
        guard A.AnimatableData.self != EmptyAnimatableData.self else { return a }
        let m = motion as? Held<Moving<A.AnimatableData>> ?? Held(Moving(a.animatableData))
        motion = m
        m.value.go(a.animatableData, tx.animation, e.host.now)
        var out = a
        out.animatableData = m.value.value(e.host.now)
        if m.value.isMoving { e.host.everyFrame(e) }
        return out
    }
    override func end() { super.end(); slots = [] }
}
final class Held<T> { var value: T; init(_ v: T) { value = v } }

// MARK: State's plumbing

/// Something a view keeps or reads: `@State`, `@Environment` and so on. Given its place before each body.
public protocol DynamicProperty { mutating func _install(_ slot: inout AnyObject?, _ element: Element) }
extension DynamicProperty { public mutating func _install(_ slot: inout AnyObject?, _ element: Element) {} }

@_silgen_name("swift_reflectionMirror_recursiveCount") private func _fieldCount(_: Any.Type) -> Int
@_silgen_name("swift_reflectionMirror_recursiveChildOffset") private func _fieldOffset(_: Any.Type, index: Int) -> Int
private struct FieldInfo { var name: UnsafePointer<CChar>?; var free: (@convention(c) (UnsafePointer<CChar>?) -> Void)?; var strong = false; var isVar = false }
@_silgen_name("swift_reflectionMirror_recursiveChildMetadata") private func _fieldType(_: Any.Type, index: Int, fieldMetadata: UnsafeMutablePointer<FieldInfo>) -> Any.Type

/// Where a type keeps its dynamic properties, looked up once.
struct Fields {
    var list: [(offset: Int, type: any DynamicProperty.Type)] = []
    private static var known: [ObjectIdentifier: Fields] = [:]
    static func of(_ type: Any.Type) -> Fields {
        if let f = known[ObjectIdentifier(type)] { return f }
        var f = Fields()
        if type is AnyClass == false { f.look(type, 0) }
        known[ObjectIdentifier(type)] = f
        return f
    }
    private mutating func look(_ type: Any.Type, _ base: Int) {
        guard Self.isStruct(type) else { return }
        for i in 0..<_fieldCount(type) {
            var info = FieldInfo()
            let t = _fieldType(type, index: i, fieldMetadata: &info), at = base + _fieldOffset(type, index: i)
            info.free?(info.name)
            if let d = t as? any DynamicProperty.Type { list.append((at, d)) }
            // A style or a modifier keeps state of its own inside the view that holds it.
            else if t is any _KeepsState.Type { look(t, at) }
        }
    }
    private static func isStruct(_ t: Any.Type) -> Bool { unsafeBitCast(t, to: UnsafePointer<Int>.self).pointee == 0x200 }

    func install<V>(_ v: inout V, _ slots: inout [AnyObject?], _ e: Element) {
        guard !list.isEmpty else { return }
        withUnsafeMutablePointer(to: &v) { p in
            let raw = UnsafeMutableRawPointer(p)
            for (i, f) in list.enumerated() { Self.one(f.type, raw + f.offset, &slots[i], e) }
        }
    }
    private static func one<P: DynamicProperty>(_: P.Type, _ p: UnsafeMutableRawPointer, _ slot: inout AnyObject?, _ e: Element) {
        p.assumingMemoryBound(to: P.self).pointee._install(&slot, e)
    }
}
public protocol _KeepsState {}

@propertyWrapper public struct State<Value>: DynamicProperty {
    final class Box { var value: Value; weak var element: Element?; init(_ v: Value) { value = v } }
    private let first: Value
    private var box: Box?
    public init(wrappedValue: Value) { first = wrappedValue }
    public init(initialValue: Value) { first = initialValue }
    public var wrappedValue: Value {
        get { box?.value ?? first }
        nonmutating set {
            guard let box else { return }
            if let a = box.value as? any Equatable, same(a, newValue) { return }
            box.value = newValue
            box.element.map { $0.host.changed($0) }
        }
    }
    public var projectedValue: Binding<Value> { let me = self; return Binding(get: { me.wrappedValue }, set: { me.wrappedValue = $0 }) }
    public mutating func _install(_ slot: inout AnyObject?, _ e: Element) {
        let b = slot as? Box ?? Box(first)
        b.element = e; slot = b; box = b
    }
}
extension State where Value: ExpressibleByNilLiteral { public init() { self.init(initialValue: nil) } }
func same<A: Equatable>(_ a: A, _ b: Any) -> Bool { (b as? A).map { $0 == a } ?? false }

@propertyWrapper @dynamicMemberLookup public struct Binding<Value>: DynamicProperty {
    let get: () -> Value, set: (Value) -> Void
    var tx: Transaction?
    public init(get: @escaping () -> Value, set: @escaping (Value) -> Void) { (self.get, self.set) = (get, set) }
    public init(get: @escaping () -> Value, set: @escaping (Value, Transaction) -> Void) { self.get = get; self.set = { set($0, Transaction.current) } }
    public init(projectedValue: Binding<Value>) { self = projectedValue }
    public init<W>(_ b: Binding<W>) where Value == W? { self.init(get: { b.wrappedValue }, set: { if let v = $0 { b.wrappedValue = v } }) }
    public init?(_ b: Binding<Value?>) { guard let v = b.wrappedValue else { return nil }; self.init(get: { b.wrappedValue ?? v }, set: { b.wrappedValue = $0 }) }
    public static func constant(_ v: Value) -> Binding { .init(get: { v }, set: { _ in }) }
    public var wrappedValue: Value { get { get() } nonmutating set { if let tx { withTransaction(tx) { set(newValue) } } else { set(newValue) } } }
    public var projectedValue: Binding<Value> { self }
    public subscript<T>(dynamicMember path: WritableKeyPath<Value, T>) -> Binding<T> { .init(get: { wrappedValue[keyPath: path] }, set: { var v = wrappedValue; v[keyPath: path] = $0; wrappedValue = v }) }
    public func animation(_ a: Animation? = .default) -> Binding { var b = self; b.tx = Transaction(animation: a); return b }
}
extension Binding: Identifiable where Value: Identifiable { public var id: Value.ID { wrappedValue.id } }

@propertyWrapper @dynamicMemberLookup public struct Bindable<Value: AnyObject> {
    public var wrappedValue: Value
    public init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
    public init(_ v: Value) { wrappedValue = v }
    public var projectedValue: Bindable<Value> { self }
    public subscript<T>(dynamicMember path: ReferenceWritableKeyPath<Value, T>) -> Binding<T> { let v = wrappedValue; return .init(get: { v[keyPath: path] }, set: { v[keyPath: path] = $0 }) }
}

@propertyWrapper public struct Environment<Value>: DynamicProperty {
    private let read: (EnvironmentValues) -> Value
    private var now: Value?
    public init(_ path: KeyPath<EnvironmentValues, Value>) { read = { $0[keyPath: path] } }
    public init(_ type: Value.Type) where Value: AnyObject & Observable { read = { $0.objects[ObjectIdentifier(type)] as! Value } }
    public init<T: AnyObject & Observable>(_ type: T.Type) where Value == T? { read = { $0.objects[ObjectIdentifier(type)] as? T } }
    public var wrappedValue: Value { now ?? read(EnvironmentValues()) }
    public mutating func _install(_ slot: inout AnyObject?, _ e: Element) { now = read(e.env) }
}

@propertyWrapper public struct GestureState<Value>: DynamicProperty {
    final class Box { var value: Value, reset: Value; weak var element: Element?; init(_ v: Value) { (value, reset) = (v, v) }
        func set(_ v: Value, _ t: Transaction) { if let a = value as? any Equatable, same(a, v) { return }; value = v; element.map { e in withTransaction(t) { e.host.changed(e) } } } }
    private let first: Value
    var box: Box?
    public init(wrappedValue: Value) { first = wrappedValue }
    public init(initialValue: Value) { first = initialValue }
    public init() where Value: ExpressibleByNilLiteral { first = nil }
    public var wrappedValue: Value { box?.value ?? first }
    public var projectedValue: GestureState<Value> { self }
    public mutating func _install(_ slot: inout AnyObject?, _ e: Element) { let b = slot as? Box ?? Box(first); b.element = e; slot = b; box = b }
}

@propertyWrapper public struct Namespace: DynamicProperty {
    public struct ID: Hashable { let id: Int }
    private final class Box { static var last = 0; let id: Int; init() { Self.last += 1; id = Self.last } }
    private var id = 0
    public init() {}
    public var wrappedValue: ID { ID(id: id) }
    public mutating func _install(_ slot: inout AnyObject?, _ e: Element) { let b = slot as? Box ?? Box(); slot = b; id = b.id }
}

@propertyWrapper public struct FocusState<Value: Hashable>: DynamicProperty {
    final class Box { var value: Value; let none: Value; weak var element: Element?; init(_ v: Value) { (value, none) = (v, v) } }
    private let first: Value
    var box: Box?
    public init() where Value == Bool { first = false }
    public init<T: Hashable>() where Value == T? { first = nil }
    public var wrappedValue: Value {
        get { box?.value ?? first }
        nonmutating set { guard let box, box.value != newValue else { return }; box.value = newValue; box.element.map { $0.host.focusAsked = true; $0.host.changed($0) } }
    }
    public var projectedValue: Binding { Binding(state: self) }
    @propertyWrapper public struct Binding { let state: FocusState<Value>; public var wrappedValue: Value { get { state.wrappedValue } nonmutating set { state.wrappedValue = newValue } }; public var projectedValue: Binding { self } }
    public mutating func _install(_ slot: inout AnyObject?, _ e: Element) { let b = slot as? Box ?? Box(first); b.element = e; slot = b; box = b }
}

// MARK: Settings

/// Who is showing which setting, so a change made anywhere reaches them.
public enum _Defaults {
    final class Watcher { weak var element: Element?; let key: String; var last: NSObject?; init(_ e: Element, _ k: String, _ v: NSObject?) { (element, key, last) = (e, k, v) } }
    private static var watchers: [Watcher] = []
    private static var listening = false
    static func watch(_ e: Element, _ key: String, _ slot: inout AnyObject?) {
        if slot is Watcher { return }
        let w = Watcher(e, key, read(key))
        slot = w
        watchers.append(w)
        if !listening {
            listening = true
            NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { _ in
                let t = Transaction.current
                if Thread.isMainThread { MainActor.assumeIsolated { withTransaction(t) { look() } } } else { DispatchQueue.main.async { MainActor.assumeIsolated { look() } } }
            }
        }
    }
    #if canImport(Darwin)
    private static func read(_ key: String) -> NSObject? { UserDefaults.standard.object(forKey: key) as? NSObject }
    #else
    private static func read(_ key: String) -> NSObject? { UserDefaults.standard.mark(key) }
    #endif
    private static func look() {
        watchers.removeAll { $0.element == nil || $0.element?.gone == true }
        var seen: [String: NSObject?] = [:]
        for w in watchers {
            let v = seen[w.key] ?? read(w.key)
            seen[w.key] = v
            if v != w.last { w.last = v; w.element.map { $0.host.changed($0) } }
        }
    }
}

@propertyWrapper public struct AppStorage<Value>: DynamicProperty {
    private let key: String, get: (Any?) -> Value, put: (Value) -> Any?
    private init(key: String, get: @escaping (Any?) -> Value, put: @escaping (Value) -> Any?) { (self.key, self.get, self.put) = (key, get, put) }
    public var wrappedValue: Value {
        get { get(UserDefaults.standard.object(forKey: key)) }
        nonmutating set { UserDefaults.standard.set(put(newValue), forKey: key) }
    }
    public var projectedValue: Binding<Value> { let me = self; return Binding(get: { me.wrappedValue }, set: { me.wrappedValue = $0 }) }
    public mutating func _install(_ slot: inout AnyObject?, _ e: Element) { _Defaults.watch(e, key, &slot) }
}
extension AppStorage {
    public init(wrappedValue d: Value, _ key: String, store: UserDefaults? = nil) where Value == Bool { self.init(key: key, get: { ($0 as? Bool) ?? ($0 as? NSNumber)?.boolValue ?? ($0 as? String).map { ["1", "true", "YES", "yes"].contains($0) } ?? d }, put: { $0 }) }
    public init(wrappedValue d: Value, _ key: String, store: UserDefaults? = nil) where Value == Int { self.init(key: key, get: { ($0 as? Int) ?? ($0 as? NSNumber)?.intValue ?? ($0 as? String).flatMap(Int.init) ?? d }, put: { $0 }) }
    public init(wrappedValue d: Value, _ key: String, store: UserDefaults? = nil) where Value == Double { self.init(key: key, get: { ($0 as? Double) ?? ($0 as? NSNumber)?.doubleValue ?? ($0 as? String).flatMap(Double.init) ?? d }, put: { $0 }) }
    public init(wrappedValue d: Value, _ key: String, store: UserDefaults? = nil) where Value == String { self.init(key: key, get: { $0 as? String ?? d }, put: { $0 }) }
    public init(wrappedValue d: Value, _ key: String, store: UserDefaults? = nil) where Value == Data { self.init(key: key, get: { $0 as? Data ?? d }, put: { $0 }) }
    public init(wrappedValue d: Value, _ key: String, store: UserDefaults? = nil) where Value: RawRepresentable, Value.RawValue == String { self.init(key: key, get: { ($0 as? String).flatMap(Value.init(rawValue:)) ?? d }, put: { $0.rawValue }) }
    public init(wrappedValue d: Value, _ key: String, store: UserDefaults? = nil) where Value: RawRepresentable, Value.RawValue == Int { self.init(key: key, get: { (($0 as? NSNumber)?.intValue).flatMap(Value.init(rawValue:)) ?? d }, put: { $0.rawValue }) }
    public init(_ key: String, store: UserDefaults? = nil) where Value == String? { self.init(key: key, get: { $0 as? String }, put: { $0 }) }
    public init(_ key: String, store: UserDefaults? = nil) where Value == Double? { self.init(key: key, get: { ($0 as? NSNumber)?.doubleValue }, put: { $0 }) }
}

// MARK: Environment

public protocol EnvironmentKey { associatedtype Value; static var defaultValue: Value { get } }

public struct EnvironmentValues {
    private var values: [ObjectIdentifier: Any] = [:]
    var objects: [ObjectIdentifier: AnyObject] = [:]
    public init() {}
    public subscript<K: EnvironmentKey>(key: K.Type) -> K.Value { get { values[ObjectIdentifier(key)] as? K.Value ?? K.defaultValue } set { values[ObjectIdentifier(key)] = newValue } }

    public var font: Font?
    /// The styles around, and the one things are drawn in when it isn't the first of them.
    var foreground: [AnyShapeStyle] = [], current: AnyShapeStyle?
    var tint: AnyShapeStyle?
    var weight: Font.Weight?, fontWidth: Font.Width?, design: Font.Design?
    var bold = false, italic = false, monoDigits = false, underline = false, strike = false
    public var tracking: CGFloat = 0
    public var lineLimit: Int?
    var lineReserve = false
    public var lineSpacing: CGFloat = 0
    public var minimumScaleFactor: CGFloat = 1
    public var truncationMode = Text.TruncationMode.tail
    public var multilineTextAlignment = TextAlignment.leading
    public var textCase: Text.Case?
    public var isEnabled = true
    public var colorScheme = ColorScheme.dark
    public var colorSchemeContrast = ColorSchemeContrast.standard
    public var accessibilityReduceMotion = false, accessibilityReduceTransparency = false, accessibilityDifferentiateWithoutColor = false
    public var layoutDirection = LayoutDirection.leftToRight
    public var displayScale: CGFloat = 1
    public var pixelLength: CGFloat { 1 / displayScale }
    public var locale = Locale.current, calendar = Calendar.current, timeZone = TimeZone.current
    public var buttonRepeatBehavior = ButtonRepeatBehavior.automatic
    public var controlSize = ControlSize.regular
    public var backgroundStyle: AnyShapeStyle?
    public var openURL = OpenURLAction { _ in .systemAction }
    public var dismiss = DismissAction {}
    public var isFocused = false
    var labelStyle: (any LabelStyle)?, buttonStyle: (any PrimitiveButtonStyle)?, toggleStyle: (any ToggleStyle)?, menuStyle: (any MenuStyle)?
    var textFieldPlain = false, labelsHidden = false, scrollIndicators = true, menuIndicator = true, multicolour = false, pickerKind = 0, imageScale = Image.Scale.medium
    var submit: (() -> Void)?
    var redactPrivate = false
}
public enum ColorScheme: CaseIterable, Sendable { case light, dark }
public enum ColorSchemeContrast: CaseIterable, Sendable { case standard, increased }
public enum ButtonRepeatBehavior: Sendable { case automatic, enabled, disabled }
public enum ControlSize: CaseIterable, Sendable { case mini, small, regular, large, extraLarge }
public struct OpenURLAction {
    public enum Result { case handled, discarded, systemAction, systemAction2(URL); public static func systemAction(_ u: URL) -> Result { .systemAction2(u) } }
    let handler: (URL) -> Result
    public init(handler: @escaping (URL) -> Result) { self.handler = handler }
    public func callAsFunction(_ u: URL) { switch handler(u) { case .systemAction: _Platform.open(u); case .systemAction2(let v): _Platform.open(v); default: break } }
}
public struct DismissAction { let action: () -> Void; public func callAsFunction() { action() } }

// MARK: Putting views together

public struct EmptyView: Primitive {
    public init() {}
    public static func _make(_ v: EmptyView, _ c: _Context) -> _Live<EmptyView> { _Live(v, c) }
}

public struct TupleView<T>: Primitive {
    var value: T
    let make: (T, _Context) -> [Element], update: (T, [Element], _Context) -> Void
    init(_ v: T, make: @escaping (T, _Context) -> [Element], update: @escaping (T, [Element], _Context) -> Void) { (value, self.make, self.update) = (v, make, update) }
    private final class Row: _Live<TupleView<T>> {
        var items: [Element] = []
        override init(_ v: TupleView<T>, _ c: _Context) { super.init(v, c); items = v.make(v.value, c.under(self)) }
        override var kids: [Element] { items }
        override func update(_ v: TupleView<T>, _ c: _Context) { super.update(v, c); v.update(v.value, items, c.under(self)) }
    }
    public static func _make(_ v: TupleView<T>, _ c: _Context) -> _Live<TupleView<T>> { Row(v, c) }
}

/// Something that can hold one thing or another, or nothing. What goes stays on screen until its transition is over.
class Swapping<V: View>: _Live<V> {
    var now: Element?
    override var kids: [Element] { now.map { [$0] } ?? [] }
    func swap(_ c: _Context, _ make: (_Context) -> Element?) {
        now.map { host.leave($0, from: self, c.tx) }
        var c = c.under(self); c.entering = true
        now = make(c)
        now.map { host.enter($0, c.tx) }
    }
}
extension Optional: View where Wrapped: View {
    public var body: Never { fatalError() }
    private final class Slot: Swapping<Wrapped?> {
        override init(_ v: Wrapped?, _ c: _Context) { super.init(v, c); now = v.map { Wrapped._make($0, c.under(self)) } }
        override func update(_ v: Wrapped?, _ c: _Context) {
            super.update(v, c)
            if let v, let n = now as? _Live<Wrapped> { n.update(v, c.under(self)) } else if v != nil || now != nil { swap(c) { c in v.map { Wrapped._make($0, c) } } }
        }
    }
    public static func _make(_ v: Wrapped?, _ c: _Context) -> _Live<Wrapped?> { Slot(v, c) }
}
public struct _ConditionalContent<A: View, B: View>: Primitive {
    enum Side { case first(A), second(B) }
    var side: Side
    private final class Slot: Swapping<_ConditionalContent<A, B>> {
        private var first = true
        override init(_ v: _ConditionalContent, _ c: _Context) { super.init(v, c); now = make(v, c.under(self)) }
        private func make(_ v: _ConditionalContent, _ c: _Context) -> Element { switch v.side { case .first(let a): first = true; return A._make(a, c); case .second(let b): first = false; return B._make(b, c) } }
        override func update(_ v: _ConditionalContent, _ c: _Context) {
            super.update(v, c)
            switch v.side {
            case .first(let a) where first: (now as! _Live<A>).update(a, c.under(self))
            case .second(let b) where !first: (now as! _Live<B>).update(b, c.under(self))
            default: swap(c) { make(v, $0) }
            }
        }
    }
    public static func _make(_ v: Self, _ c: _Context) -> _Live<Self> { Slot(v, c) }
}
public struct AnyView: Primitive {
    let view: any View
    public init<V: View>(_ v: V) { view = (v as? AnyView)?.view ?? v }
    public init(erasing v: some View) { self.init(v) }
    private final class Slot: Swapping<AnyView> {
        override init(_ v: AnyView, _ c: _Context) { super.init(v, c); now = Self.make(v.view, c.under(self)) }
        static func make<V: View>(_ v: V, _ c: _Context) -> Element { V._make(v, c) }
        static func set<V: View>(_ v: V, _ e: Element?, _ c: _Context) -> Bool { guard let l = e as? _Live<V> else { return false }; l.update(v, c); return true }
        override func update(_ v: AnyView, _ c: _Context) { super.update(v, c); if !Self.set(v.view, now, c.under(self)) { swap(c) { Self.make(v.view, $0) } } }
    }
    public static func _make(_ v: AnyView, _ c: _Context) -> _Live<AnyView> { Slot(v, c) }
}

public struct Group<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: Content { content }
}

/// Keyed children: each keeps its place in the tree as the list around it changes.
public struct ForEach<Data: RandomAccessCollection, ID: Hashable, Content: View>: Primitive {
    let data: Data, id: (Data.Element) -> ID, content: (Data.Element) -> Content
    public init(_ d: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder content: @escaping (Data.Element) -> Content) { (data, self.id, self.content) = (d, { $0[keyPath: id] }, content) }
    public init(_ d: Data, @ViewBuilder content: @escaping (Data.Element) -> Content) where Data.Element: Identifiable, ID == Data.Element.ID { (data, id, self.content) = (d, { $0.id }, content) }
    public init(_ d: Data, @ViewBuilder content: @escaping (Data.Element) -> Content) where Data == Range<Int>, ID == Int { (data, id, self.content) = (d, { $0 }, content) }
    public init<C: MutableCollection & RandomAccessCollection>(_ d: Binding<C>, @ViewBuilder content: @escaping (Binding<C.Element>) -> Content) where Data == [Binding<C.Element>], C.Element: Identifiable, ID == C.Element.ID, C.Index: Hashable {
        self.init(d.wrappedValue.indices.map { i in Binding(get: { d.wrappedValue[i] }, set: { d.wrappedValue[i] = $0 }) }, id: \.wrappedValue.id, content: content)
    }

    private final class Rows: _Live<ForEach> {
        var rows: [(id: ID, live: _Live<Content>)] = []
        override init(_ v: ForEach, _ c: _Context) { super.init(v, c); for d in v.data { rows.append((v.id(d), Content._make(v.content(d), c.under(self)))) } }
        override var kids: [Element] { rows.map(\.live) }
        override func collect(_ out: inout [Node]) { for r in rows { let n = out.count; r.live.collect(&out); for i in n..<out.count { out[i].rowID = r.id } } }
        override func update(_ v: ForEach, _ c: _Context) {
            super.update(v, c)
            var old: [ID: _Live<Content>] = [:]
            for r in rows { if old[r.id] == nil { old[r.id] = r.live } else { r.live.end() } }
            let u = c.under(self)
            rows = v.data.map { d in
                let id = v.id(d)
                if let live = old.removeValue(forKey: id) { live.update(v.content(d), u); return (id, live) }
                var n = u; n.entering = true
                let live = Content._make(v.content(d), n)
                host.enter(live, c.tx)
                return (id, live)
            }
            for (_, live) in old { host.leave(live, from: self, c.tx) }
        }
    }
    public static func _make(_ v: ForEach, _ c: _Context) -> _Live<ForEach> { Rows(v, c) }
}

// MARK: Modifiers

public protocol ViewModifier: _KeepsState {
    associatedtype Body: View
    typealias Content = _ViewModifier_Content<Self>
    @ViewBuilder func body(content: Content) -> Body
}
/// Stands for whatever a modifier was put on, inside that modifier's body.
public struct _ViewModifier_Content<M: ViewModifier>: Primitive {
    let make: (_Context) -> Element, set: (Element, _Context) -> Void
    private final class Slot: _Live<_ViewModifier_Content<M>> {
        var child: Element!
        override init(_ v: _ViewModifier_Content<M>, _ c: _Context) { super.init(v, c); child = v.make(c.under(self)) }
        override var kids: [Element] { child.map { [$0] } ?? [] }
        override func update(_ v: _ViewModifier_Content<M>, _ c: _Context) { super.update(v, c); v.set(child, c.under(self)) }
    }
    public static func _make(_ v: Self, _ c: _Context) -> _Live<Self> { Slot(v, c) }
}
public struct ModifiedContent<Content, Modifier> { public var content: Content, modifier: Modifier; public init(content: Content, modifier: Modifier) { (self.content, self.modifier) = (content, modifier) } }
extension ModifiedContent: View where Content: View, Modifier: ViewModifier {
    public var body: Modifier.Body { modifier.body(content: .init(make: { Content._make(content, $0) }, set: { ($0 as! _Live<Content>).update(content, $1) })) }
}
public struct EmptyModifier: ViewModifier { public init() {}; public func body(content: Content) -> some View { content } }
extension View { public func modifier<M: ViewModifier>(_ m: M) -> ModifiedContent<Self, M> { .init(content: self, modifier: m) } }

/// A modifier the layer knows itself. It sees changes pass through on their way to its content.
class Wrapping<V: View, C: View>: _Live<V> {
    var child: _Live<C>!
    override var kids: [Element] { child.map { [$0] } ?? [] }
}

/// Changes what the content is told: its environment, or how it moves.
struct Told<C: View>: Primitive {
    let content: C
    let change: (inout _Context) -> Void
    private final class Slot: Wrapping<Told<C>, C> {
        override init(_ v: Told<C>, _ c: _Context) { super.init(v, c); var c = c.under(self); v.change(&c); child = C._make(v.content, c) }
        override func update(_ v: Told<C>, _ c: _Context) { super.update(v, c); var c = c.under(self); v.change(&c); child.update(v.content, c) }
    }
    static func _make(_ v: Self, _ c: _Context) -> _Live<Self> { Slot(v, c) }
}

/// Its content moves this way when a value changes.
struct Animates<C: View, Value: Equatable>: Primitive {
    let content: C, value: Value
    let change: (inout Transaction) -> Void
    private final class Slot: Wrapping<Animates<C, Value>, C> {
        override init(_ v: Animates, _ c: _Context) { super.init(v, c); child = C._make(v.content, c.under(self)) }
        override func update(_ v: Animates, _ c: _Context) {
            let changed = v.value != view.value
            super.update(v, c)
            var c = c.under(self)
            if changed { v.change(&c.tx) }
            child.update(v.content, c)
        }
    }
    static func _make(_ v: Self, _ c: _Context) -> _Live<Self> { Slot(v, c) }
}

struct Identified<C: View, ID: Hashable>: Primitive {
    let content: C, id: ID
    private final class Slot: Swapping<Identified<C, ID>> {
        override init(_ v: Identified, _ c: _Context) { super.init(v, c); now = C._make(v.content, c.under(self)) }
        override func collect(_ out: inout [Node]) { let n = out.count; super.collect(&out); for i in n..<out.count { out[i].viewID = view.id } }
        override func update(_ v: Identified, _ c: _Context) {
            let same = v.id == view.id
            super.update(v, c)
            if same { (now as! _Live<C>).update(v.content, c.under(self)) } else { swap(c) { C._make(v.content, $0) } }
        }
    }
    static func _make(_ v: Self, _ c: _Context) -> _Live<Self> { Slot(v, c) }
}

/// Things that happen around a view rather than to how it looks.
struct Happens<C: View>: Primitive {
    let content: C
    var appear: (() -> Void)?, disappear: (() -> Void)?
    /// Told of each change: the element's own memory, whether it is new, and the environment.
    var changed: ((inout Any?, Bool, Element) -> Void)?
    private final class Slot: Wrapping<Happens<C>, C> {
        var memory: Any?
        override init(_ v: Happens<C>, _ c: _Context) {
            super.init(v, c)
            v.changed?(&memory, true, self)
            child = C._make(v.content, c.under(self))
            if v.appear != nil { host.afterwards { [weak self] in guard let self, !gone else { return }; view.appear?() } }
        }
        override func update(_ v: Happens<C>, _ c: _Context) { super.update(v, c); v.changed?(&memory, false, self); child.update(v.content, c.under(self)) }
        override func end() { let was = gone; super.end(); if !was { if let d = view.disappear { host.afterwards(d) }; (memory as? any _Ends)?.finish() } }
    }
    static func _make(_ v: Self, _ c: _Context) -> _Live<Self> { Slot(v, c) }
}
protocol _Ends { func finish() }

extension View {
    func told(_ change: @escaping (inout _Context) -> Void) -> some View { Told(content: self, change: change) }
    public func environment<V>(_ path: WritableKeyPath<EnvironmentValues, V>, _ value: V) -> some View { told { $0.env[keyPath: path] = value } }
    public func environment<T: AnyObject & Observable>(_ object: T?) -> some View { told { $0.env.objects[ObjectIdentifier(T.self)] = object } }
    public func transformEnvironment<V>(_ path: WritableKeyPath<EnvironmentValues, V>, transform: @escaping (inout V) -> Void) -> some View { told { transform(&$0.env[keyPath: path]) } }
    public func animation<V: Equatable>(_ a: Animation?, value: V) -> some View { Animates(content: self, value: value) { $0.animation = $0.disablesAnimations ? nil : a } }
    public func animation(_ a: Animation?) -> some View { told { if !$0.tx.disablesAnimations { $0.tx.animation = a } } }
    public func transaction(_ change: @escaping (inout Transaction) -> Void) -> some View { told { change(&$0.tx) } }
    public func transaction<V: Equatable>(value: V, _ change: @escaping (inout Transaction) -> Void) -> some View { Animates(content: self, value: value, change: change) }
    public func id<ID: Hashable>(_ id: ID) -> some View { Identified(content: self, id: id) }
    public func tag<T: Hashable>(_ t: T, includeOptional: Bool = true) -> some View { Tagged(content: self, tag: AnyHashable(t)) }
    public func onAppear(perform a: (() -> Void)? = nil) -> some View { Happens(content: self, appear: a) }
    public func onDisappear(perform a: (() -> Void)? = nil) -> some View { Happens(content: self, disappear: a) }
    public func onChange<V: Equatable>(of v: V, initial: Bool = false, _ a: @escaping (V, V) -> Void) -> some View {
        Happens(content: self, changed: { memory, new, e in
            let old = memory as? V
            memory = v
            if new ? initial : old != v { let from = old ?? v; e.host.afterwards { a(from, v) } }
        })
    }
    public func onChange<V: Equatable>(of v: V, initial: Bool = false, _ a: @escaping () -> Void) -> some View { onChange(of: v, initial: initial) { _, _ in a() } }
    public func task(priority: TaskPriority = .userInitiated, _ a: @escaping @MainActor () async -> Void) -> some View { task(id: 0, priority: priority, a) }
    public func task<T: Equatable>(id: T, priority: TaskPriority = .userInitiated, _ a: @escaping @MainActor () async -> Void) -> some View {
        Happens(content: self, changed: { memory, new, e in
            let run = memory as? Running<T>
            guard new || run?.id != id else { return }
            run?.finish()
            let next = Running(id)
            memory = next
            e.host.afterwards { next.task = Task(priority: priority) { @MainActor in await a() } }
        })
    }
    public func onReceive<P: _Publisher>(_ p: P, perform: @escaping (P.Output) -> Void) -> some View {
        Happens(content: self, changed: { memory, new, _ in if new { memory = Listening(p.listen { v in perform(v) }) } })
    }
}
private final class Running<T>: _Ends { let id: T; var task: Task<Void, Never>?; init(_ id: T) { self.id = id }; func finish() { task?.cancel() } }
private final class Listening: _Ends { let stop: () -> Void; init(_ s: @escaping () -> Void) { stop = s }; func finish() { stop() } }

/// The little of Combine that views use: something that says when it happens.
public protocol _Publisher { associatedtype Output; func listen(_ f: @escaping @MainActor (Output) -> Void) -> () -> Void }
public struct _NotificationPublisher: _Publisher {
    let center: NotificationCenter, name: Notification.Name
    public func listen(_ f: @escaping @MainActor (Notification) -> Void) -> () -> Void {
        let t = center.addObserver(forName: name, object: nil, queue: .main) { n in nonisolated(unsafe) let n = n; MainActor.assumeIsolated { f(n) } }
        let c = center
        return { c.removeObserver(t) }
    }
}
#if !canImport(Darwin)
extension NotificationCenter { public func publisher(for name: Notification.Name, object: AnyObject? = nil) -> _NotificationPublisher { .init(center: self, name: name) } }
#endif

struct Tagged<C: View>: Primitive {
    let content: C, tag: AnyHashable
    private final class Slot: Wrapping<Tagged<C>, C> {
        override init(_ v: Tagged<C>, _ c: _Context) { super.init(v, c); child = C._make(v.content, c.under(self)) }
        override func update(_ v: Tagged<C>, _ c: _Context) { super.update(v, c); child.update(v.content, c.under(self)) }
        override func collect(_ out: inout [Node]) { let n = out.count; super.collect(&out); for i in n..<out.count { out[i].tag = view.tag } }
    }
    static func _make(_ v: Self, _ c: _Context) -> _Live<Self> { Slot(v, c) }
}
