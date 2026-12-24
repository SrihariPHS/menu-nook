import AppKit
import NookCore
import SwiftUI

// The settings window's own controls: the notch's white on dark, in place of the system's forms.
// Pages stay ordinary `Form`s; `HoodForm` draws them.

private extension ContainerValues {
    /// Words about the row above, not a row of their own.
    var isNote: Bool { get { self[IsNote.self] } set { self[IsNote.self] = newValue } }
    private struct IsNote: ContainerValueKey { static let defaultValue = false }
}

/// Sections as quiet panels, each row with its name on the left and its control on the right.
struct HoodForm: FormStyle {
    var gap: CGFloat = 24
    /// Builds only the sections in view, for the settings window's long pages.
    var lazy = false
    func makeBody(configuration: Configuration) -> some View {
        Group {
            if lazy { LazyVStack(alignment: .leading, spacing: gap) { sections(configuration) } } else { VStack(alignment: .leading, spacing: gap) { sections(configuration) } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.system(size: 13, weight: .medium))
        .hoodControls()
        .disclosureGroupStyle(HoodDisclosure())
    }

    private func sections(_ configuration: Configuration) -> some View {
        Group(sections: configuration.content) { sections in
            ForEach(sections) { section in
                VStack(alignment: .leading, spacing: 8) {
                    if !section.header.isEmpty {
                        section.header.font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.78)).padding(.leading, 16)
                            .accessibilityAddTraits(.isHeader)
                    }
                    if !section.content.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(section.content) { row in
                                let note = row.containerValues.isNote, alone = section.content.count == 1
                                row.frame(maxWidth: .infinity, minHeight: note ? 0 : 42, alignment: .leading)
                                    .padding(.horizontal, 16).padding(.bottom, note ? 10 : 0).padding(.top, note ? (alone ? 9 : 1) : 0)
                                    .transition(.blurFade)
                            }
                        }
                        .padding(.vertical, 5)
                        .well(radius: 20)
                    }
                    if !section.footer.isEmpty { section.footer.padding(.horizontal, 16) }
                }
            }
        }
    }
}

extension View {
    func hoodControls() -> some View {
        labeledContentStyle(HoodRow()).toggleStyle(HoodRowSwitch()).buttonStyle(HoodCapsule()).textFieldStyle(HoodTextField())
    }
}

struct HoodRow: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) { configuration.label }
            Spacer(minLength: 8)
            configuration.content
        }
        .frame(minHeight: 42)
    }
}

struct HoodRowSwitch: ToggleStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        Press { withAnimation(Motion.spring(0.3, bounce: 0.2)) { configuration.isOn.toggle() } } label: {
            HStack(spacing: 12) {
                configuration.label.multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                SwitchMark(on: configuration.isOn)
            }
            .frame(minHeight: 42).contentShape(.rect)
        }
        .buttonStyle(SoftPress(scale: 0.99))
        .opacity(enabled ? 1 : 0.4)
        .accessibilityAddTraits(.isToggle).accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

struct SwitchMark: View {
    let on: Bool
    var body: some View {
        Capsule().fill(.white.opacity(on ? 0.92 : 0.2)).frame(width: 38, height: 23)
            .overlay(alignment: on ? .trailing : .leading) { Circle().fill(on ? .black : .white).padding(3.5) }
    }
}

struct HoodCapsule: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }
    private struct Face: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        @State private var over = false
        var body: some View {
            let warns = configuration.role == .destructive
            configuration.label.font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                .foregroundStyle(warns ? Color(red: 1, green: 0.5, blue: 0.46) : .white)
                .padding(.horizontal, 13).frame(height: 30)
                .background(.white.opacity(over ? 0.22 : 0.13), in: .capsule)
                .contentShape(.capsule)
                .scaleEffect(configuration.isPressed && Motion.moves ? 0.93 : 1)
                .animation(configuration.isPressed ? Motion.press : Motion.rebound, value: configuration.isPressed)
                .onHover { over = $0 }.animation(Motion.hover, value: over)
                .opacity(enabled ? 1 : 0.4)
        }
    }
}

struct HoodTextField: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration.textFieldStyle(.plain).font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 12).padding(.vertical, 7).background(.white.opacity(0.1), in: .rect(cornerRadius: 12, style: .continuous))
            .padding(.vertical, 5)
    }
}

private struct HoodDisclosure: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Press { withAnimation(Motion.layout) { configuration.isExpanded.toggle() } } label: {
                HStack {
                    configuration.label
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                }
                .frame(minHeight: 42).contentShape(.rect)
            }
            .buttonStyle(SoftPress(scale: 0.99))
            if configuration.isExpanded { configuration.content.padding(.bottom, 12).transition(.blurFade) }
        }
    }
}

struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            .containerValue(\.isNote, true)
    }
}

/// Why the row above is greyed out, in red so it isn't missed.
struct Why: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Color(red: 1, green: 0.5, blue: 0.46)).fixedSize(horizontal: false, vertical: true)
            .containerValue(\.isNote, true)
            .transition(.blurFade)
    }
}

// MARK: Choosing

/// One of a few things: side by side when they fit, a menu when they don't.
struct Choose<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, label: String)]
    var menu = false

    init(_ title: String, selection: Binding<Value>, menu: Bool = false, options: [(value: Value, label: String)]) {
        (self.title, self._selection, self.menu, self.options) = (title, selection, menu, options)
    }

    /// Every part is as wide as its longest word, so this is how much they want.
    private var wants: CGFloat {
        let widest = options.map { ($0.label as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: .semibold)]).width }.max() ?? 0
        return (widest + 24) * CGFloat(options.count) + 8
    }

    var body: some View {
        LabeledContent {
            if menu || wants > (title.isEmpty ? 300 : 380) {
                Menu {
                    Picker(title, selection: $selection) { ForEach(options, id: \.value) { Text($0.label).tag($0.value) } }.pickerStyle(.inline).labelsHidden()
                        // A menu's lines are the system's own. Drawn as our switches, macOS shows each as two lines you can't choose.
                        .toggleStyle(.automatic)
                } label: {
                    HStack(spacing: 7) {
                        Text(options.first { $0.value == selection }?.label ?? "Choose").contentTransition(.opacity)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.white.opacity(0.7))
                    }
                }
                .menuStyle(.button).menuIndicator(.hidden).buttonStyle(HoodCapsule()).fixedSize()
            } else {
                LensPicker(options: options, selection: Binding(get: { selection }, set: { if let v = $0 { selection = v } })).frame(width: wants)
            }
        } label: { if !title.isEmpty { Text(title) } }
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }
}

/// A picker for any `Choice` enum stored under `key`.
struct ChoicePicker<C: Choice>: View {
    let title: String
    var segmented = true
    @AppStorage private var raw: String

    init(_ title: String, key: String, _ type: C.Type, segmented: Bool = true) {
        self.title = title
        self.segmented = segmented
        _raw = AppStorage(wrappedValue: C.allCases[0].rawValue, key)
    }
    var body: some View { Choose(title, selection: $raw, menu: !segmented, options: C.allCases.map { ($0.rawValue, $0.label) }) }
}

/// A number to nudge up and down.
struct Nudge: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step = 1.0

    init(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double = 1) { (self.title, self._value, self.range, self.step) = (title, value, range, step) }
    init(_ title: String, value: Binding<Int>, in range: ClosedRange<Int>, step: Int = 1) {
        self.init(title, value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0) }), in: Double(range.lowerBound)...Double(range.upperBound), step: Double(step))
    }
    var body: some View {
        LabeledContent {
            HStack(spacing: 6) {
                HoodButton(title: "Less", symbol: "minus") { change(-1) }.opacity(value <= range.lowerBound ? 0.4 : 1).disabled(value <= range.lowerBound)
                HoodButton(title: "More", symbol: "plus") { change(1) }.opacity(value >= range.upperBound ? 0.4 : 1).disabled(value >= range.upperBound)
            }
            .buttonRepeatBehavior(.enabled)
        } label: { Text(title).monospacedDigit().contentTransition(.numericText()) }
        .animation(Motion.tick, value: value)
        .accessibilityElement(children: .ignore).accessibilityLabel(title)
        .accessibilityAdjustableAction { change($0 == .increment ? 1 : -1) }
    }
    private func change(_ by: Double) { value = min(range.upperBound, max(range.lowerBound, value + by * step)) }
}

/// Row of colour dots.
struct AccentPicker: View {
    let title: String
    @AppStorage private var raw: String

    init(_ title: String, key: String) {
        self.title = title
        _raw = AppStorage(wrappedValue: Accent.blue.rawValue, key)
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 10) {
                ForEach(Accent.allCases) { accent in
                    Press { raw = accent.rawValue } label: {
                        Circle().fill(accent.color).frame(width: 18, height: 18)
                            .overlay { Circle().strokeBorder(.white.opacity(raw == accent.rawValue ? 0.95 : 0), lineWidth: 2).padding(-4) }
                    }
                    .buttonStyle(SoftPress(scale: 0.86))
                    .help(accent.label)
                    .accessibilityLabel(accent.label)
                }
            }
            .animation(Motion.press, value: raw)
        }
    }
}
