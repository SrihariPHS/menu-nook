// Buttons, switches, menus and forms. Nook draws its own versions of nearly all of them; these are the plumbing.

public struct ButtonRole: Equatable, Sendable { let n: Int; public static let destructive = Self(n: 0), cancel = Self(n: 1), confirm = Self(n: 2), close = Self(n: 3) }
public struct ButtonStyleConfiguration { public let role: ButtonRole?, label: AnyView, isPressed: Bool; public typealias Label = AnyView }
public struct PrimitiveButtonStyleConfiguration { public let role: ButtonRole?, label: AnyView; let act: () -> Void; public func trigger() { act() } }
public protocol PrimitiveButtonStyle { associatedtype Body: View; typealias Configuration = PrimitiveButtonStyleConfiguration; @ViewBuilder func makeBody(configuration: Configuration) -> Body }
public protocol ButtonStyle: _KeepsState { associatedtype Body: View; typealias Configuration = ButtonStyleConfiguration; @ViewBuilder func makeBody(configuration: Configuration) -> Body }

public struct Button<Label: View>: View {
    let role: ButtonRole?, action: @MainActor () -> Void, label: Label
    public init(role: ButtonRole? = nil, action: @escaping @MainActor () -> Void, @ViewBuilder label: () -> Label) { (self.role, self.action, self.label) = (role, action, label()) }
    public init(action: @escaping @MainActor () -> Void, @ViewBuilder label: () -> Label) { self.init(role: nil, action: action, label: label) }
    @Environment(\.buttonStyle) private var style
    @Environment(\.menuing) private var menuing
    public var body: some View {
        if menuing { MenuLine(label: label, kind: .action(action, role == .destructive)) }
        else { AnyView(_styled(style ?? PlainPrimitive())) }
    }
    private func _styled(_ s: any PrimitiveButtonStyle) -> any View { one(s) }
    private func one<S: PrimitiveButtonStyle>(_ s: S) -> any View { s.makeBody(configuration: .init(role: role, label: AnyView(label), act: action)) }
}
extension Button where Label == Text {
    public init(_ t: LocalizedStringKey, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void) { self.init(role: role, action: action) { Text(t) } }
    @_disfavoredOverload public init<S: StringProtocol>(_ t: S, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void) { self.init(role: role, action: action) { Text(t) } }
}
extension Button where Label == PortUI.Label<Text, Image> {
    public init(_ t: LocalizedStringKey, systemImage: String, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void) { self.init(role: role, action: action) { PortUI.Label(t, systemImage: systemImage) } }
    @_disfavoredOverload public init<S: StringProtocol>(_ t: S, systemImage: String, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void) { self.init(role: role, action: action) { PortUI.Label(t, systemImage: systemImage) } }
}
/// Presses, lets go if you slide off, and tells a `ButtonStyle` which it is.
private struct Presser<S: ButtonStyle>: View {
    let style: S, config: PrimitiveButtonStyleConfiguration
    @GestureState private var down = false
    @State private var size = CGSize.zero
    @State private var again: Task<Void, Never>?
    @State private var repeated = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.buttonRepeatBehavior) private var repeats
    @Environment(\.shortcut) private var key
    var body: some View {
        let size = $size
        Styled(style: style, config: .init(role: config.role, label: config.label, isPressed: down))
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { size.wrappedValue = $0 }
            .gesture(DragGesture(minimumDistance: 0).updating($down) { v, d, _ in d = on(v) }.onEnded { v in if on(v), !repeated { config.act() }; repeated = false }, isEnabled: enabled)
            .onChange(of: down) { if repeats == .enabled { hold() } }
            .modifier(Shortcuts(key: key, on: enabled, act: config.act))
            .accessibilityAddTraits(.isButton)
    }
    private func on(_ v: DragGesture.Value) -> Bool { CGRect(origin: .zero, size: size).insetBy(dx: -8, dy: -8).contains(v.location) }
    private func hold() {
        again?.cancel()
        guard down else { return }
        again = Task { try? await Task.sleep(for: .seconds(0.4)); while !Task.isCancelled, enabled { repeated = true; config.act(); try? await Task.sleep(for: .seconds(0.08)) } }
    }
}
private struct Styled<S: ButtonStyle>: View { let style: S, config: ButtonStyleConfiguration; var body: some View { style.makeBody(configuration: config) } }
struct Wrapped<S: ButtonStyle>: PrimitiveButtonStyle { let style: S; func makeBody(configuration: Configuration) -> some View { Presser(style: style, config: configuration) } }
public struct PlainPrimitive: PrimitiveButtonStyle { public init() {}; public func makeBody(configuration: Configuration) -> some View { Presser(style: PlainLook(), config: configuration) } }
private struct PlainLook: ButtonStyle { func makeBody(configuration: Configuration) -> some View { configuration.label.contentShape(.rect).opacity(configuration.isPressed ? 0.7 : 1) } }
public struct PillPrimitive: PrimitiveButtonStyle { let strong: Bool; public func makeBody(configuration: Configuration) -> some View { Presser(style: PillLook(strong: strong), config: configuration) } }
private struct PillLook: ButtonStyle {
    let strong: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var control
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: control == .small ? 11.5 : 13, weight: .medium)).lineLimit(1).foregroundStyle(.white)
            .padding(.horizontal, control == .small ? 10 : 14).frame(minHeight: control == .large ? 32 : control == .small ? 22 : 26)
            .background(strong ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.white.opacity(0.16)), in: .capsule)
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.75 : 1)
    }
}
extension PrimitiveButtonStyle where Self == PlainPrimitive { public static var plain: Self { .init() }; public static var borderless: Self { .init() }; public static var automatic: Self { .init() }; public static var link: Self { .init() }; public static var accessoryBar: Self { .init() } }
extension PrimitiveButtonStyle where Self == PillPrimitive { public static var bordered: Self { .init(strong: false) }; public static var borderedProminent: Self { .init(strong: true) }; public static var glass: Self { .init(strong: false) }; public static var glassProminent: Self { .init(strong: true) } }

extension View {
    public func buttonStyle<S: ButtonStyle>(_ s: S) -> some View { environment(\.buttonStyle, Wrapped(style: s)) }
    public func buttonStyle<S: PrimitiveButtonStyle>(_ s: S) -> some View { environment(\.buttonStyle, s) }
    public func buttonRepeatBehavior(_ b: ButtonRepeatBehavior) -> some View { environment(\.buttonRepeatBehavior, b) }
    public func buttonBorderShape(_ s: ButtonBorderShape) -> some View { self }
    public func controlSize(_ s: ControlSize) -> some View { environment(\.controlSize, s) }
    public func keyboardShortcut(_ k: KeyEquivalent, modifiers: EventModifiers = .command) -> some View { environment(\.shortcut, KeyboardShortcut(k, modifiers: modifiers)) }
    public func keyboardShortcut(_ k: KeyboardShortcut?) -> some View { environment(\.shortcut, k) }
}
public enum ButtonBorderShape: Sendable { case automatic, capsule, roundedRectangle, circle }

// MARK: Keys

public struct KeyEquivalent: Hashable, Sendable, ExpressibleByExtendedGraphemeClusterLiteral {
    public var character: Character
    public init(_ c: Character) { character = c }
    public init(extendedGraphemeClusterLiteral c: Character) { character = c }
    public static let upArrow = Self("\u{F700}"), downArrow = Self("\u{F701}"), leftArrow = Self("\u{F702}"), rightArrow = Self("\u{F703}"), escape = Self("\u{1B}"), delete = Self("\u{7F}"), deleteForward = Self("\u{F728}"), home = Self("\u{F729}"), end = Self("\u{F72B}"), pageUp = Self("\u{F72C}"), pageDown = Self("\u{F72D}"), space = Self(" "), tab = Self("\t"), `return` = Self("\r")
}
public struct KeyboardShortcut: Hashable, Sendable {
    public var key: KeyEquivalent, modifiers: EventModifiers
    public init(_ k: KeyEquivalent, modifiers: EventModifiers = .command) { (key, self.modifiers) = (k, modifiers) }
    public static let defaultAction = Self(.return, modifiers: []), cancelAction = Self(.escape, modifiers: [])
    public static func == (a: Self, b: Self) -> Bool { a.key == b.key && a.modifiers == b.modifiers }
    public func hash(into h: inout Hasher) { h.combine(key); h.combine(modifiers.rawValue) }
}
private struct ShortcutKey: EnvironmentKey { static let defaultValue: KeyboardShortcut? = nil }
private struct MenuingKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var shortcut: KeyboardShortcut? { get { self[ShortcutKey.self] } set { self[ShortcutKey.self] = newValue } }
    var menuing: Bool { get { self[MenuingKey.self] } set { self[MenuingKey.self] = newValue } }
}
/// Something that answers a key while it is on screen.
final class KeyNode: Node { var shortcut: KeyboardShortcut?, on = true, act: (() -> Void)?, press: ((KeyPress) -> KeyPress.Result)?, wants: ((KeyPress) -> Bool)? }
private struct Shortcuts: ViewModifier {
    let key: KeyboardShortcut?, on: Bool, act: () -> Void
    func body(content: Content) -> some View { Around(content: content, make: KeyNode.init) { n, _, _ in (n.shortcut, n.on, n.act) = (key, on, act) } }
}
public struct KeyPress: Sendable {
    public enum Result: Sendable { case handled, ignored }
    public struct Phases: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let down = Self(rawValue: 1), `repeat` = Self(rawValue: 2), up = Self(rawValue: 4), all: Self = [.down, .repeat, .up] }
    public let phase: Phases, key: KeyEquivalent, characters: String, modifiers: EventModifiers
}
extension View {
    private func keys(_ wants: @escaping (KeyPress) -> Bool, _ f: @escaping (KeyPress) -> KeyPress.Result) -> some View { Around(content: self, make: KeyNode.init) { n, c, _ in n.wants = wants; n.press = f; n.on = c.env.isEnabled } }
    public func onKeyPress(_ k: KeyEquivalent, action: @escaping () -> KeyPress.Result) -> some View { keys({ $0.key == k }) { _ in action() } }
    public func onKeyPress(_ k: KeyEquivalent, phases: KeyPress.Phases, action: @escaping (KeyPress) -> KeyPress.Result) -> some View { keys({ $0.key == k && !phases.isDisjoint(with: $0.phase) }, action) }
    public func onKeyPress(keys k: Set<KeyEquivalent>, phases: KeyPress.Phases = [.down, .repeat], action: @escaping (KeyPress) -> KeyPress.Result) -> some View { keys({ k.contains($0.key) && !phases.isDisjoint(with: $0.phase) }, action) }
    public func onKeyPress(phases: KeyPress.Phases = [.down, .repeat], action: @escaping (KeyPress) -> KeyPress.Result) -> some View { keys({ !phases.isDisjoint(with: $0.phase) }, action) }
    public func onExitCommand(perform f: (() -> Void)?) -> some View { keys({ $0.key == .escape }) { _ in f?(); return f == nil ? .ignored : .handled } }
    public func onMoveCommand(perform f: ((MoveCommandDirection) -> Void)?) -> some View { self }
    public func focusable(_ on: Bool = true) -> some View { self }
    public func focusEffectDisabled(_ on: Bool = true) -> some View { self }
    public func focused(_ b: FocusState<Bool>.Binding) -> some View { focused(b, equals: true) }
    public func focused<V: Hashable>(_ b: FocusState<V>.Binding, equals v: V) -> some View {
        told { c in c.env.focus = .init(want: { b.wrappedValue == v }, got: { on in if on { if b.wrappedValue != v { b.wrappedValue = v } } else if b.wrappedValue == v, let box = b.state.box { b.wrappedValue = box.none } }) }
    }
    public func defaultFocus<V: Hashable>(_ b: FocusState<V>.Binding, _ v: V) -> some View { onAppear { b.wrappedValue = v } }
    public func onSubmit(_ f: @escaping () -> Void) -> some View { environment(\.submit, f) }
    public func submitLabel(_ l: SubmitLabel) -> some View { self }
}
public enum SubmitLabel: Sendable { case done, go, send, join, route, search, `return`, next, `continue` }
public enum MoveCommandDirection: Sendable { case up, down, left, right }
struct FocusLink { let want: () -> Bool, got: (Bool) -> Void }
private struct FocusLinkKey: EnvironmentKey { static let defaultValue: FocusLink? = nil }
extension EnvironmentValues { var focus: FocusLink? { get { self[FocusLinkKey.self] } set { self[FocusLinkKey.self] = newValue } } }

// MARK: Labels

public struct LabelStyleConfiguration { public let title: AnyView, icon: AnyView; public typealias Title = AnyView; public typealias Icon = AnyView }
public protocol LabelStyle: _KeepsState { associatedtype Body: View; typealias Configuration = LabelStyleConfiguration; @ViewBuilder func makeBody(configuration: Configuration) -> Body }
public struct Label<Title: View, Icon: View>: View {
    let title: Title, icon: Icon
    public init(@ViewBuilder title: () -> Title, @ViewBuilder icon: () -> Icon) { (self.title, self.icon) = (title(), icon()) }
    @Environment(\.labelStyle) private var style
    public var body: some View { let s: any LabelStyle = style ?? DefaultLabelStyle(); return AnyView(one(s)) }
    private func one<S: LabelStyle>(_ s: S) -> any View { s.makeBody(configuration: .init(title: AnyView(title), icon: AnyView(icon))) }
}
extension Label where Title == Text, Icon == Image {
    public init(_ t: LocalizedStringKey, systemImage: String) { self.init { Text(t) } icon: { Image(systemName: systemImage) } }
    @_disfavoredOverload public init<S: StringProtocol>(_ t: S, systemImage: String) { self.init { Text(t) } icon: { Image(systemName: systemImage) } }
}
public struct DefaultLabelStyle: LabelStyle { public init() {}; public func makeBody(configuration: Configuration) -> some View { HStack(spacing: 6) { configuration.icon; configuration.title } } }
public struct TitleOnlyLabelStyle: LabelStyle { public init() {}; public func makeBody(configuration: Configuration) -> some View { configuration.title } }
public struct IconOnlyLabelStyle: LabelStyle { public init() {}; public func makeBody(configuration: Configuration) -> some View { configuration.icon } }
extension LabelStyle where Self == DefaultLabelStyle { public static var automatic: Self { .init() }; public static var titleAndIcon: Self { .init() } }
extension LabelStyle where Self == TitleOnlyLabelStyle { public static var titleOnly: Self { .init() } }
extension LabelStyle where Self == IconOnlyLabelStyle { public static var iconOnly: Self { .init() } }
extension View { public func labelStyle<S: LabelStyle>(_ s: S) -> some View { environment(\.labelStyle, s) }; public func labelsHidden() -> some View { environment(\.labelsHidden, true) } }

public struct LabeledContentStyleConfiguration { public let label: AnyView, content: AnyView }
public protocol LabeledContentStyle: _KeepsState { associatedtype Body: View; typealias Configuration = LabeledContentStyleConfiguration; @ViewBuilder func makeBody(configuration: Configuration) -> Body }
public struct DefaultLabeledContentStyle: LabeledContentStyle { public func makeBody(configuration: Configuration) -> some View { HStack { configuration.label; Spacer(); configuration.content } } }
private struct LabeledKey: EnvironmentKey { static let defaultValue: any LabeledContentStyle = DefaultLabeledContentStyle() }
extension EnvironmentValues { var labeled: any LabeledContentStyle { get { self[LabeledKey.self] } set { self[LabeledKey.self] = newValue } } }
public struct LabeledContent<L: View, C: View>: View {
    let label: L, content: C
    public init(@ViewBuilder content: () -> C, @ViewBuilder label: () -> L) { (self.label, self.content) = (label(), content()) }
    @Environment(\.labeled) private var style
    public var body: some View { AnyView(one(style)) }
    private func one<S: LabeledContentStyle>(_ s: S) -> any View { s.makeBody(configuration: .init(label: AnyView(label), content: AnyView(content))) }
}
extension LabeledContent where L == Text {
    public init(_ t: LocalizedStringKey, @ViewBuilder content: () -> C) { self.init(content: content) { Text(t) } }
    @_disfavoredOverload public init<S: StringProtocol>(_ t: S, @ViewBuilder content: () -> C) { self.init(content: content) { Text(t) } }
}
extension LabeledContent where L == Text, C == Text {
    public init(_ t: LocalizedStringKey, value: String) { self.init { Text(value) } label: { Text(t) } }
    @_disfavoredOverload public init<S: StringProtocol, V: StringProtocol>(_ t: S, value: V) { self.init { Text(value) } label: { Text(t) } }
}
extension View { public func labeledContentStyle<S: LabeledContentStyle>(_ s: S) -> some View { environment(\.labeled, s) } }

// MARK: Switches, sliders, pickers

public struct ToggleStyleConfiguration { public let label: AnyView; @Binding public var isOn: Bool; public var isMixed: Bool { false }; init(label: AnyView, on: Binding<Bool>) { self.label = label; _isOn = on } }
public protocol ToggleStyle: _KeepsState { associatedtype Body: View; typealias Configuration = ToggleStyleConfiguration; @ViewBuilder func makeBody(configuration: Configuration) -> Body }
public struct SwitchToggleStyle: ToggleStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        Button { withAnimation(.spring(duration: 0.25)) { configuration.isOn = !configuration.isOn } } label: {
            HStack(spacing: 8) {
                configuration.label; Spacer(minLength: 4)
                Capsule().fill(configuration.isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.white.opacity(0.2))).frame(width: 36, height: 21).overlay(alignment: configuration.isOn ? .trailing : .leading) { Circle().fill(.white).padding(2.5) }
            }
        }.buttonStyle(.plain)
    }
}
extension ToggleStyle where Self == SwitchToggleStyle { public static var `switch`: Self { .init() }; public static var automatic: Self { .init() }; public static var checkbox: Self { .init() }; public static var button: Self { .init() } }
public struct Toggle<L: View>: View {
    let on: Binding<Bool>, label: L
    public init(isOn: Binding<Bool>, @ViewBuilder label: () -> L) { (on, self.label) = (isOn, label()) }
    @Environment(\.toggleStyle) private var style
    @Environment(\.menuing) private var menuing
    public var body: some View { if menuing { MenuLine(label: label, kind: .check(on)) } else { AnyView(Hosted(style: style ?? .automatic, on: on, label: AnyView(label))) } }
    private struct Hosted: View {
        let style: any ToggleStyle, on: Binding<Bool>, label: AnyView
        var body: some View { AnyView(one(style)) }
        private func one<S: ToggleStyle>(_ s: S) -> any View { StyledToggle(style: s, config: .init(label: label, on: on)) }
    }
}
private struct StyledToggle<S: ToggleStyle>: View { let style: S, config: ToggleStyleConfiguration; var body: some View { style.makeBody(configuration: config) } }
extension Toggle where L == Text {
    public init(_ t: LocalizedStringKey, isOn: Binding<Bool>) { self.init(isOn: isOn) { Text(t) } }
    @_disfavoredOverload public init<S: StringProtocol>(_ t: S, isOn: Binding<Bool>) { self.init(isOn: isOn) { Text(t) } }
}
extension Toggle where L == Label<Text, Image> { public init(_ t: LocalizedStringKey, systemImage: String, isOn: Binding<Bool>) { self.init(isOn: isOn) { Label(t, systemImage: systemImage) } } }
extension View { public func toggleStyle<S: ToggleStyle>(_ s: S) -> some View { environment(\.toggleStyle, s) } }

public struct Slider<L: View>: View {
    let value: Binding<Double>, range: ClosedRange<Double>, step: Double?, edit: (Bool) -> Void
    public init<V: BinaryFloatingPoint>(value: Binding<V>, in r: ClosedRange<V> = 0...1, onEditingChanged: @escaping (Bool) -> Void = { _ in }) where L == EmptyView { (self.value, range, step, edit) = (.init(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = V($0) }), Double(r.lowerBound)...Double(r.upperBound), nil, onEditingChanged) }
    public init<V: BinaryFloatingPoint>(value: Binding<V>, in r: ClosedRange<V>, step: V.Stride, onEditingChanged: @escaping (Bool) -> Void = { _ in }) where L == EmptyView, V.Stride: BinaryFloatingPoint { (self.value, range, self.step, edit) = (.init(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = V($0) }), Double(r.lowerBound)...Double(r.upperBound), Double(step), onEditingChanged) }
    public var body: some View {
        GeometryReader { g in
            let unit = (value.wrappedValue - range.lowerBound) / max(1e-9, range.upperBound - range.lowerBound), w = g.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.18)).frame(height: 4)
                Capsule().fill(.white.opacity(0.9)).frame(width: max(4, w * unit), height: 4)
                Circle().fill(.white).frame(width: 14, height: 14).offset(x: (w - 14) * unit)
            }
            .frame(maxHeight: .infinity).contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in edit(true); var n = range.lowerBound + min(1, max(0, (v.location.x - 7) / max(1, w - 14))) * (range.upperBound - range.lowerBound); if let step { n = range.lowerBound + ((n - range.lowerBound) / step).rounded() * step }; value.wrappedValue = n }.onEnded { _ in edit(false) })
        }.frame(height: 20)
    }
}

public struct PickerStyleKind: Sendable { let n: Int }
public protocol PickerStyle { var _kind: PickerStyleKind { get } }
public struct _PickerStyle: PickerStyle { public let _kind: PickerStyleKind }
extension PickerStyle where Self == _PickerStyle { public static var menu: Self { .init(_kind: .init(n: 0)) }; public static var automatic: Self { .init(_kind: .init(n: 0)) }; public static var segmented: Self { .init(_kind: .init(n: 1)) }; public static var inline: Self { .init(_kind: .init(n: 2)) }; public static var radioGroup: Self { .init(_kind: .init(n: 2)) }; public static var palette: Self { .init(_kind: .init(n: 1)) } }
extension View { public func pickerStyle<S: PickerStyle>(_ s: S) -> some View { let n = s._kind.n; return environment(\.pickerKind, n) } }
/// A choice: ticked lines in a menu, or a menu of them.
public struct Picker<L: View, V: Hashable, C: View>: View {
    let pick: Binding<V>, label: L, content: C
    public init(selection: Binding<V>, @ViewBuilder content: () -> C, @ViewBuilder label: () -> L) { (pick, self.label, self.content) = (selection, label(), content()) }
    @Environment(\.menuing) private var menuing
    public var body: some View {
        if menuing { Container(content: content, make: PickNode.init) { n, _, _ in n.chosen = AnyHashable(pick.wrappedValue); n.choose = { if let v = $0.base as? V { pick.wrappedValue = v } } } }
        else { LabeledContent { Menu { Picker<EmptyView, V, C>(selection: pick, content: { content }, label: { EmptyView() }) } label: { Container(content: content, make: ChosenNode.init) { n, _, _ in n.chosen = AnyHashable(pick.wrappedValue) } } } label: { label } }
    }
}
extension Picker where L == Text {
    public init(_ t: LocalizedStringKey, selection: Binding<V>, @ViewBuilder content: () -> C) { self.init(selection: selection, content: content) { Text(t) } }
    @_disfavoredOverload public init<S: StringProtocol>(_ t: S, selection: Binding<V>, @ViewBuilder content: () -> C) { self.init(selection: selection, content: content) { Text(t) } }
}
final class PickNode: Node { var chosen: AnyHashable?, choose: ((AnyHashable) -> Void)? }
final class ChosenNode: Node {
    var chosen: AnyHashable?
    private var one: Node? { children.first { $0.find { $0.tag } == chosen || $0.rowID == chosen } ?? children.first }
    override func fit(_ p: ProposedViewSize) -> CGSize { one?.size(p) ?? .zero }
    override func arrange(_ p: ProposedViewSize) { one?.put(.zero, p) }
    override func paint(_ pen: Pen, _ s: CGSize) { one?.draw(pen) }
}

public struct DatePickerComponents: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let date = Self(rawValue: 1), hourAndMinute = Self(rawValue: 2) }
public struct DatePicker<L: View>: View {
    public typealias Components = DatePickerComponents
    let date: Binding<Date>, parts: Components, label: L, low: Date?
    public init(selection: Binding<Date>, displayedComponents: Components = [.date, .hourAndMinute], @ViewBuilder label: () -> L) { (date, parts, self.label, low) = (selection, displayedComponents, label(), nil) }
    public init(selection: Binding<Date>, in r: PartialRangeFrom<Date>, displayedComponents: Components = [.date, .hourAndMinute], @ViewBuilder label: () -> L) { (date, parts, self.label, low) = (selection, displayedComponents, label(), r.lowerBound) }
    @Environment(\.labelsHidden) private var bare
    public var body: some View {
        if bare { fields } else { LabeledContent { fields } label: { label } }
    }
    private var fields: some View {
        HStack(spacing: 6) {
            if parts.contains(.date) { stepper(date.wrappedValue.formatted(.dateTime.day().month(.abbreviated).year()), .day, 1) }
            if parts.contains(.hourAndMinute) { stepper(date.wrappedValue.formatted(date: .omitted, time: .shortened), .minute, 5) }
        }
    }
    /// Scroll or press either side to change it.
    private func stepper(_ s: String, _ c: Calendar.Component, _ by: Int) -> some View {
        HStack(spacing: 4) {
            Button { move(c, -by) } label: { Image(systemName: "chevron.left").font(.system(size: 9, weight: .bold)).frame(width: 14, height: 22) }.buttonStyle(.plain)
            Text(s).font(.system(size: 12.5, weight: .medium)).monospacedDigit().fixedSize()
            Button { move(c, by) } label: { Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).frame(width: 14, height: 22) }.buttonStyle(.plain)
        }
        .buttonRepeatBehavior(.enabled).padding(.horizontal, 4).frame(height: 26).background(.white.opacity(0.12), in: .rect(cornerRadius: 8))
    }
    private func move(_ c: Calendar.Component, _ by: Int) { if let d = Calendar.current.date(byAdding: c, value: by, to: date.wrappedValue) { date.wrappedValue = max(low ?? d, d) } }
}
extension DatePicker where L == Text {
    public init(_ t: LocalizedStringKey, selection: Binding<Date>, displayedComponents: Components = [.date, .hourAndMinute]) { self.init(selection: selection, displayedComponents: displayedComponents) { Text(t) } }
    public init(_ t: LocalizedStringKey, selection: Binding<Date>, in r: PartialRangeFrom<Date>, displayedComponents: Components = [.date, .hourAndMinute]) { self.init(selection: selection, in: r, displayedComponents: displayedComponents) { Text(t) } }
}
public struct DatePickerKind { public static let compact = Self(), field = Self(), stepperField = Self(), graphical = Self(), automatic = Self() }
extension View { public func datePickerStyle(_ k: DatePickerKind) -> some View { self } }

public struct ProgressView<L: View>: View {
    let value: Double?, label: L
    public init() where L == EmptyView { (value, label) = (nil, EmptyView()) }
    public init<V: BinaryFloatingPoint>(value: V?, total: V = 1) where L == EmptyView { (self.value, label) = (value.map { Double($0 / total) }, EmptyView()) }
    public init(_ t: LocalizedStringKey) where L == Text { (value, label) = (nil, Text(t)) }
    @Environment(\.controlSize) private var control
    @State private var turning = false
    public var body: some View {
        if let value { GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(.white.opacity(0.16)); Capsule().fill(.white.opacity(0.9)).frame(width: g.size.width * min(1, max(0, value))) } }.frame(height: 4) }
        else {
            let s: CGFloat = control == .mini ? 10 : control == .small ? 16 : 24
            HStack(spacing: 8) { Circle().trim(from: 0, to: 0.72).stroke(.white.opacity(0.7), style: .init(lineWidth: s / 9, lineCap: .round)).frame(width: s - 3, height: s - 3).rotationEffect(.degrees(turning ? 360 : 0)).frame(width: s, height: s).onAppear { withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { turning = true } }; label }
        }
    }
}
public struct ProgressKind { public static let circular = Self(), linear = Self(), automatic = Self() }
extension View { public func progressViewStyle(_ k: ProgressKind) -> some View { self } }

public struct Link<L: View>: View {
    let url: URL, label: L
    public init(destination: URL, @ViewBuilder label: () -> L) { (url, self.label) = (destination, label()) }
    public init(_ t: LocalizedStringKey, destination: URL) where L == Text { (url, label) = (destination, Text(t)) }
    @Environment(\.openURL) private var open
    public var body: some View { Button { open(url) } label: { label }.buttonStyle(.plain).pointerStyle(.link) }
}

// MARK: Sections and forms

public struct Section<P: View, C: View, F: View>: Primitive {
    let header: P, content: C, footer: F
    public init(@ViewBuilder content: () -> C, @ViewBuilder header: () -> P, @ViewBuilder footer: () -> F) { (self.header, self.content, self.footer) = (header(), content(), footer()) }
    public init(@ViewBuilder content: () -> C, @ViewBuilder header: () -> P) where F == EmptyView { self.init(content: content, header: header) { EmptyView() } }
    public init(@ViewBuilder content: () -> C, @ViewBuilder footer: () -> F) where P == EmptyView { self.init(content: content, header: { EmptyView() }, footer: footer) }
    public init(@ViewBuilder content: () -> C) where P == EmptyView, F == EmptyView { self.init(content: content, header: { EmptyView() }, footer: { EmptyView() }) }
    public init(_ t: LocalizedStringKey, @ViewBuilder content: () -> C) where P == Text, F == EmptyView { self.init(content: content) { Text(t) } }
    @_disfavoredOverload public init<S: StringProtocol>(_ t: S, @ViewBuilder content: () -> C) where P == Text, F == EmptyView { self.init(content: content) { Text(t) } }
    private final class Slot: _Live<Section<P, C, F>>, Sectioned {
        var a: _Live<P>!, b: _Live<C>!, c0: _Live<F>!
        override init(_ v: Section<P, C, F>, _ c: _Context) { super.init(v, c); let u = c.under(self); a = P._make(v.header, u); b = C._make(v.content, u); c0 = F._make(v.footer, u) }
        override var kids: [Element] { a == nil ? [] : b == nil ? [a] : c0 == nil ? [a, b] : [a, b, c0] }
        override func update(_ v: Section<P, C, F>, _ c: _Context) { super.update(v, c); let u = c.under(self); a.update(v.header, u); b.update(v.content, u); c0.update(v.footer, u) }
        var parts: (Element, Element, Element) { (a, b, c0) }
    }
    public static func _make(_ v: Self, _ c: _Context) -> _Live<Self> { Slot(v, c) }
}
protocol Sectioned: Element { var parts: (Element, Element, Element) { get } }

/// A view already made elsewhere, shown here.
public struct Subview: Primitive, Identifiable {
    let node: Node
    /// What made it, when it should take on the look of where it is shown: a section's heading.
    var source: Element?
    public var id: ObjectIdentifier { ObjectIdentifier(node) }
    public var containerValues: ContainerValues { node.find { ($0 as? ValueNode)?.container } ?? .init() }
    private final class Slot: _Live<Subview> {
        override init(_ v: Subview, _ c: _Context) { super.init(v, c); v.source?.redress(c) }
        override func update(_ v: Subview, _ c: _Context) { super.update(v, c); v.source?.redress(c) }
        override func collect(_ out: inout [Node]) { out.append(view.node) }
    }
    public static func _make(_ v: Self, _ c: _Context) -> _Live<Self> { Slot(v, c) }
}
public struct SubviewsCollection: RandomAccessCollection, View {
    let list: [Subview]
    public var startIndex: Int { 0 }
    public var endIndex: Int { list.count }
    public subscript(i: Int) -> Subview { list[i] }
    public var body: some View { ForEach(list) { $0 } }
}
public struct SectionConfiguration: Identifiable { public let id: AnyHashable, header: SubviewsCollection, content: SubviewsCollection, footer: SubviewsCollection; public var containerValues: ContainerValues { .init() } }
public typealias SectionCollection = [SectionConfiguration]
/// Makes its content, sorts what came of it into sections, and hands those over to be laid out.
struct SectionReader<C: View, R: View>: Primitive {
    let content: C, build: (SectionCollection) -> R
    private final class Slot: _Live<SectionReader<C, R>> {
        var from: _Live<C>!, to: _Live<R>!, seen: [ObjectIdentifier] = [], last: _Context!
        override init(_ v: SectionReader<C, R>, _ c: _Context) { super.init(v, c); last = c; from = C._make(v.content, c.under(self)); from.settle(); let s = sections(); to = R._make(v.build(s), c.under(self)) }
        override var kids: [Element] { from == nil ? [] : to == nil ? [from] : [from, to] }
        override func collect(_ out: inout [Node]) { to.collect(&out) }
        override func update(_ v: SectionReader<C, R>, _ c: _Context) { super.update(v, c); last = c; from.update(v.content, c.under(self)); from.settle(); to.update(v.build(sections()), c.under(self)) }
        override func settle() { from.settle(); let was = seen, s = sections(); if seen != was { var c = last!; c.tx = host.tx; to.update(view.build(s), c.under(self)) }; to.settle() }
        override func transitions(_ out: inout [Transitioning]) {}
        private func sections() -> SectionCollection {
            var out: SectionCollection = [], loose: [Node] = []
            seen = []
            func list(_ e: Element, heading: Bool = false) -> SubviewsCollection { let n = e.nodes; seen += n.map(ObjectIdentifier.init); return .init(list: n.map { Subview(node: $0, source: heading && n.count == 1 ? e : nil) }) }
            func end() { guard !loose.isEmpty else { return }; seen += loose.map(ObjectIdentifier.init); out.append(.init(id: AnyHashable(ObjectIdentifier(loose[0])), header: .init(list: []), content: .init(list: loose.map { Subview(node: $0) }), footer: .init(list: []))); loose = [] }
            func walk(_ e: Element) {
                if let s = e as? any Sectioned { end(); let p = s.parts; seen.append(ObjectIdentifier(s)); out.append(.init(id: AnyHashable(ObjectIdentifier(s)), header: list(p.0, heading: true), content: list(p.1), footer: list(p.2))); return }
                if e.holdsSection { e.kids.forEach(walk) } else { loose += e.nodes }
            }
            walk(from); end()
            return out
        }
    }
    static func _make(_ v: Self, _ c: _Context) -> _Live<Self> { Slot(v, c) }
}
extension Element { var holdsSection: Bool { self is any Sectioned || kids.contains { $0.holdsSection } } }
extension Group { 
    public init<Base: View, R: View>(sections: Base, @ViewBuilder transform: @escaping (SectionCollection) -> R) where Content == _SectionsView<Base, R> { content = .init(base: sections, transform: transform) }
    public init<Base: View, R: View>(subviews: Base, @ViewBuilder transform: @escaping (SubviewsCollection) -> R) where Content == _SectionsView<Base, R> { content = .init(base: subviews) { s in transform(.init(list: s.flatMap { $0.header.list + $0.content.list + $0.footer.list })) } }
}
public struct _SectionsView<Base: View, R: View>: View { let base: Base, transform: (SectionCollection) -> R; public var body: some View { SectionReader(content: base, build: transform) } }

public struct FormStyleConfiguration { public let content: AnyView }
public protocol FormStyle: _KeepsState { associatedtype Body: View; typealias Configuration = FormStyleConfiguration; @ViewBuilder func makeBody(configuration: Configuration) -> Body }
public struct GroupedFormStyle: FormStyle { public init() {}; public func makeBody(configuration: Configuration) -> some View { ScrollView { VStack(alignment: .leading, spacing: 12) { configuration.content }.padding() } } }
extension FormStyle where Self == GroupedFormStyle { public static var grouped: Self { .init() }; public static var automatic: Self { .init() }; public static var columns: Self { .init() } }
private struct FormKey: EnvironmentKey { static let defaultValue: any FormStyle = GroupedFormStyle() }
extension EnvironmentValues { var form: any FormStyle { get { self[FormKey.self] } set { self[FormKey.self] = newValue } } }
public struct Form<C: View>: View {
    let content: C
    public init(@ViewBuilder content: () -> C) { self.content = content() }
    @Environment(\.form) private var style
    public var body: some View { AnyView(one(style)) }
    private func one<S: FormStyle>(_ s: S) -> any View { s.makeBody(configuration: .init(content: AnyView(content))) }
}
extension View { public func formStyle<S: FormStyle>(_ s: S) -> some View { environment(\.form, s) } }

public struct DisclosureGroupStyleConfiguration { public let label: AnyView, content: AnyView; let open: Binding<Bool>; public var isExpanded: Bool { get { open.wrappedValue } nonmutating set { open.wrappedValue = newValue } } }
public protocol DisclosureGroupStyle: _KeepsState { associatedtype Body: View; typealias Configuration = DisclosureGroupStyleConfiguration; @ViewBuilder func makeBody(configuration: Configuration) -> Body }
struct PlainDisclosure: DisclosureGroupStyle { func makeBody(configuration: Configuration) -> some View { VStack(alignment: .leading) { Button { withAnimation { configuration.isExpanded = !configuration.isExpanded } } label: { HStack { Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.right"); configuration.label } }.buttonStyle(.plain); if configuration.isExpanded { configuration.content } } } }
private struct DisclosureKey: EnvironmentKey { static let defaultValue: any DisclosureGroupStyle = PlainDisclosure() }
extension EnvironmentValues { var disclosure: any DisclosureGroupStyle { get { self[DisclosureKey.self] } set { self[DisclosureKey.self] = newValue } } }
public struct DisclosureGroup<L: View, C: View>: View {
    let given: Binding<Bool>?, label: L, content: () -> C
    @State private var own = false
    public init(isExpanded: Binding<Bool>? = nil, @ViewBuilder content: @escaping () -> C, @ViewBuilder label: () -> L) { (given, self.content, self.label) = (isExpanded, content, label()) }
    public init(_ t: LocalizedStringKey, isExpanded: Binding<Bool>? = nil, @ViewBuilder content: @escaping () -> C) where L == Text { self.init(isExpanded: isExpanded, content: content) { Text(t) } }
    @_disfavoredOverload public init<S: StringProtocol>(_ t: S, isExpanded: Binding<Bool>? = nil, @ViewBuilder content: @escaping () -> C) where L == Text { self.init(isExpanded: isExpanded, content: content) { Text(t) } }
    @Environment(\.disclosure) private var style
    public var body: some View { AnyView(one(style)) }
    private func one<S: DisclosureGroupStyle>(_ s: S) -> any View { let b = given ?? $own; return s.makeBody(configuration: .init(label: AnyView(label), content: AnyView(b.wrappedValue ? AnyView(content()) : AnyView(EmptyView())), open: b)) }
}
extension View { public func disclosureGroupStyle<S: DisclosureGroupStyle>(_ s: S) -> some View { environment(\.disclosure, s) } }

public struct GroupBox<L: View, C: View>: View { let label: L, content: C; public init(@ViewBuilder content: () -> C, @ViewBuilder label: () -> L) { (self.label, self.content) = (label(), content()) }; public init(@ViewBuilder content: () -> C) where L == EmptyView { (label, self.content) = (EmptyView(), content()) }; public var body: some View { VStack(alignment: .leading) { label; content }.padding(10).background(.white.opacity(0.06), in: .rect(cornerRadius: 10)) } }

/// Runs its content again as time passes, only while it is on screen.
public struct TimelineViewDefaultContext { public let date: Date }
public struct TimelineView<S: TimelineSchedule, C: View>: View {
    public typealias Context = TimelineViewDefaultContext
    let schedule: S, content: (Context) -> C
    @State private var now = Date()
    public init(_ s: S, @ViewBuilder content: @escaping (Context) -> C) { (schedule, self.content) = (s, content) }
    public var body: some View {
        content(.init(date: now)).task(id: 0) {
            for d in schedule.entries(from: .now, mode: .normal) {
                let wait = d.timeIntervalSinceNow
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                if Task.isCancelled { return }
                now = d
            }
        }
    }
}
public enum TimelineScheduleMode: Sendable { case normal, lowFrequency }
public protocol TimelineSchedule { associatedtype Entries: Sequence where Entries.Element == Date; func entries(from: Date, mode: TimelineScheduleMode) -> Entries }
public struct PeriodicTimelineSchedule: TimelineSchedule { let start: Date, by: Double; public func entries(from d: Date, mode: TimelineScheduleMode) -> UnfoldFirstSequence<Date> { let n = max(0, (d.timeIntervalSince(start) / by).rounded(.up)); return sequence(first: start.addingTimeInterval(n * by)) { $0.addingTimeInterval(by) } } }
public struct AnimationTimelineSchedule: TimelineSchedule { let by: Double, paused: Bool; public func entries(from d: Date, mode: TimelineScheduleMode) -> UnfoldFirstSequence<Date> { let by = by, p = paused; return sequence(first: d) { p ? nil : $0.addingTimeInterval(by) } } }
extension TimelineSchedule where Self == PeriodicTimelineSchedule { public static func periodic(from: Date, by: Double) -> Self { .init(start: from, by: by) }; public static var everyMinute: Self { .init(start: Calendar.current.dateInterval(of: .minute, for: .now)?.start ?? .now, by: 60) } }
extension TimelineSchedule where Self == AnimationTimelineSchedule { public static var animation: Self { .init(by: 1 / 60, paused: false) }; public static func animation(minimumInterval: Double? = nil, paused: Bool = false) -> Self { .init(by: minimumInterval ?? 1 / 60, paused: paused) } }

extension View {
    public func keyframeAnimator<V: VectorArithmetic, T: Equatable, C: View>(initialValue: V, trigger: T, @ViewBuilder content: @escaping (PlaceholderContentView<Self>, V) -> C, @KeyframesBuilder<V> keyframes: @escaping (V) -> KeyframeTrack<V>) -> some View {
        Keyed(from: initialValue, trigger: AnyHashable("\(trigger)"), content: { content(.init(view: self), $0) }, track: keyframes)
    }
}
/// Goes through its track once each time the trigger changes.
private struct Keyed<V: VectorArithmetic, C: View>: Primitive {
    let from: V, trigger: AnyHashable, content: (V) -> C, track: (V) -> KeyframeTrack<V>
    static func _make(_ v: Self, _ c: _Context) -> _Live<Self> { Slot(v, c) }
    private final class Slot: Wrapping<Keyed<V, C>, C> {
        var began: Double?, run: KeyframeTrack<V>?
        override init(_ v: Keyed<V, C>, _ c: _Context) { super.init(v, c); child = C._make(v.content(v.from), c.under(self)) }
        private var now: V { guard let began, let run else { return view.from }; return run.value(from: view.from, at: _Platform.clock() - began) }
        override func update(_ v: Keyed<V, C>, _ c: _Context) { let go = v.trigger != view.trigger; super.update(v, c); if go { began = _Platform.clock(); run = v.track(v.from) }; step(c) }
        override func refresh(_ tx: Transaction) { step(context(tx)) }
        private func step(_ c: _Context) { child.update(view.content(now), c.under(self)); if let began, let run, _Platform.clock() - began < run.length { host.everyFrame(self) } }
    }
}
public struct PlaceholderContentView<V: View>: View { let view: V; public var body: V { view } }
public struct CubicKeyframe<V: VectorArithmetic> { let to: V, long: Double; public init(_ v: V, duration: Double) { (to, long) = (v, duration) } }
public struct KeyframeTrack<V: VectorArithmetic> {
    let keys: [CubicKeyframe<V>]
    public init(@KeyframesBuilder<V> content: () -> KeyframeTrack<V>) { keys = content().keys }
    init(keys: [CubicKeyframe<V>]) { self.keys = keys }
    var length: Double { keys.reduce(0) { $0 + $1.long } }
    func value(from: V, at t: Double) -> V {
        var a = from, t = t
        for k in keys { if t < k.long { let u = max(0, t / k.long); return a + (k.to - a).scaled(by: u * u * (3 - 2 * u)) }; t -= k.long; a = k.to }
        return a
    }
}
@resultBuilder public enum KeyframesBuilder<V: VectorArithmetic> {
    public static func buildExpression(_ k: CubicKeyframe<V>) -> KeyframeTrack<V> { .init(keys: [k]) }
    public static func buildExpression(_ k: KeyframeTrack<V>) -> KeyframeTrack<V> { k }
    public static func buildBlock(_ k: KeyframeTrack<V>...) -> KeyframeTrack<V> { .init(keys: k.flatMap(\.keys)) }
}
