import AppKit
import NookCore
import SwiftUI

nonisolated enum Lettering: String, Choice {
    case plain, rounded, wide, serif
    var label: String { rawValue.capitalized }
    var design: Font.Design { self == .rounded ? .rounded : self == .serif ? .serif : .default }
}

nonisolated enum LetterWeight: String, Choice {
    case light, medium, bold
    var label: String { rawValue.capitalized }
    var weight: Font.Weight { [.light, .medium, .bold][Self.allCases.firstIndex(of: self)!] }
}

nonisolated enum HomeTile: String, Choice {
    case sky, timer, book, next, tray
    var label: String { ["Day", "Timer", "Book", "Next", "Tray"][Self.allCases.firstIndex(of: self)!] }
    var symbol: String { ["sun.horizon.fill", "timer", "book.closed.fill", "checklist", "tray.fill"][Self.allCases.firstIndex(of: self)!] }
}

/// The notch's big type, in the lettering chosen on the Look page.
struct Lettered: ViewModifier {
    let size: CGFloat
    let key: String
    @AppStorage private var raw: String
    @AppStorage(Pref.notchWeight) private var weight = LetterWeight.medium.rawValue

    init(size: CGFloat, key: String) {
        (self.size, self.key) = (size, key)
        _raw = AppStorage(wrappedValue: Lettering.plain.rawValue, key)
    }

    func body(content: Content) -> some View {
        let style = Lettering(rawValue: raw) ?? .plain
        content
            .font(.system(size: size * (style == .wide ? 0.92 : 1), weight: (LetterWeight(rawValue: weight) ?? .medium).weight, design: style.design))
            .fontWidth(style == .wide ? .expanded : .standard)
            .tracking(style == .wide ? 0 : -size * 0.022)
    }
}

/// Names and titles follow the lettering's shape but never stretch.
struct Titled: ViewModifier {
    let size: CGFloat
    @AppStorage(Pref.notchNumbers) private var raw = Lettering.plain.rawValue
    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: .semibold, design: (Lettering(rawValue: raw) ?? .plain).design))
    }
}

extension View {
    func lettered(_ size: CGFloat, key: String = Pref.notchNumbers) -> some View { modifier(Lettered(size: size, key: key)) }
    func titled(_ size: CGFloat) -> some View { modifier(Titled(size: size)) }
}

/// Lays its content out at its own size, then takes the room it fills once scaled.
struct Scaled: ViewModifier {
    let scale: CGFloat
    func body(content: Content) -> some View {
        Room(scale: scale) { content.fixedSize().scaleEffect(scale, anchor: .topLeading) }
    }
    private struct Room: Layout {
        let scale: CGFloat
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let s = subviews.first?.sizeThatFits(.unspecified) ?? .zero
            return CGSize(width: s.width * scale, height: s.height * scale)
        }
        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, proposal: .unspecified)
        }
    }
}

/// The notch's lower corners: pull one and the whole thing grows or shrinks, ticking as it goes.
struct CornerPull: View {
    let state: NotchController.State
    @State private var start: (scale: CGFloat, width: CGFloat)?

    var body: some View {
        HStack {
            corner(-1)
            Spacer(minLength: 0)
            corner(1)
        }
        .accessibilityHidden(true)
    }

    private func corner(_ side: CGFloat) -> some View {
        Color.clear.frame(width: 24, height: 24).contentShape(.rect)
            .pointerStyle(.frameResize(position: side > 0 ? .bottomTrailing : .bottomLeading))
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { v in
                    let from = start ?? (state.scale, max(200, (state.size.width - 40) / state.scale))
                    if start == nil { start = from; AppModel.shared.notch.pin() }
                    // Both sides move, so a point of travel is two of width.
                    AppModel.shared.notch.resize(to: from.scale + 2 * v.translation.width * side / from.width, live: true)
                }
                .onEnded { _ in start = nil; AppModel.shared.notch.resize(to: state.scale, live: false) })
            .help("Drag to resize")
    }
}

/// A slider in the dial's lines: the crest is wherever your hand is.
struct LineSlider: View {
    let name: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var detents = 20
    @State private var last = -1

    var body: some View {
        let unit = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
        GeometryReader { g in
            LevelLines(value: unit, count: 34, tall: 30)
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in set(v.location.x / max(1, g.size.width)) }.onEnded { _ in last = -1 })
        }
        .frame(height: 30)
        .animation(Motion.tick, value: unit)
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityValue("\(Int(unit * 100)) percent")
        .accessibilityAdjustableAction { set(unit + ($0 == .increment ? 0.1 : -0.1)) }
    }

    private func set(_ unit: Double) {
        let stop = Int((min(1, max(0, unit)) * Double(detents)).rounded())
        guard stop != last else { return }
        if last >= 0 { Haptic.tick(major: stop == 0 || stop == detents) }
        last = stop
        value = range.lowerBound + (range.upperBound - range.lowerBound) * Double(stop) / Double(detents)
    }
}

/// How the notch looks, changed while you watch it change.
struct LookPage: View {
    let state: NotchController.State
    @AppStorage(Pref.notchNumbers) private var numbers = Lettering.plain.rawValue
    @AppStorage(Pref.notchCalendar) private var calendar = Lettering.wide.rawValue
    @AppStorage(Pref.notchWeight) private var weight = LetterWeight.medium.rawValue
    @AppStorage(Pref.notchGlass) private var glass = 0.7
    @AppStorage(Pref.notchOpening) private var opening = NotchOpening.pour.rawValue
    @AppStorage(Pref.notchHidden) private var hidden = ""

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(Date.now, format: .dateTime.day()).lettered(54, key: Pref.notchCalendar).contentTransition(.interpolate)
                Text(Date.now, format: .dateTime.weekday(.wide)).titled(14)
                Spacer(minLength: 10)
                Text("25:00").lettered(40).monospacedDigit()
                Text("37%").lettered(30).monospacedDigit().padding(.top, 2)
                LevelLines(value: 0.37).padding(.top, 8)
            }
            .padding(16)
            .frame(width: 176).frame(maxHeight: .infinity, alignment: .leading)
            .well(radius: 22)
            .animation(Motion.page, value: numbers + calendar + weight)

            VStack(spacing: 9) {
                row("Numbers") { picker($numbers, Lettering.self) }
                row("Calendar") { picker($calendar, Lettering.self) }
                row("Weight") { picker($weight, LetterWeight.self) }
                row("Size") { LineSlider(name: "Size", value: Binding(get: { state.scale }, set: { AppModel.shared.notch.resize(to: $0, live: false) }), range: 0.85...1.2, detents: 14) }
                row("Clear glass") { LineSlider(name: "Clear glass", value: $glass, range: 0.2...1) }
                row("Opening") { picker($opening, NotchOpening.self) }
                row("Home") {
                    HStack(spacing: 6) {
                        ForEach(HomeTile.allCases) { tile in
                            let on = !hidden.split(separator: ",").contains(Substring(tile.rawValue))
                            HoodButton(title: tile.label, symbol: tile.symbol, filled: on) { toggle(tile) }
                        }
                        Spacer(minLength: 0)
                        HoodButton(title: "Start again", symbol: "arrow.counterclockwise", action: reset)
                    }
                }
            }
            .frame(width: 400)
        }
        .fixedSize()
    }

    private func row<C: View>(_ title: String, @ViewBuilder _ control: () -> C) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white.opacity(0.78)).frame(width: 76, alignment: .leading)
            control().frame(maxWidth: .infinity)
        }
        .frame(height: 36)
    }

    private func picker<C: Choice>(_ raw: Binding<String>, _ type: C.Type) -> some View {
        LensPicker(options: C.allCases.map { ($0.rawValue, $0.label) }, selection: Binding(get: { raw.wrappedValue }, set: { raw.wrappedValue = $0 ?? raw.wrappedValue }))
    }

    private func toggle(_ tile: HomeTile) {
        var off = Set(hidden.split(separator: ",").map(String.init))
        if off.remove(tile.rawValue) == nil { off.insert(tile.rawValue) }
        // Home always keeps something on it.
        if off.count < HomeTile.allCases.count { hidden = off.sorted().joined(separator: ",") }
    }

    private func reset() {
        for key in [Pref.notchNumbers, Pref.notchCalendar, Pref.notchWeight, Pref.notchGlass, Pref.notchOpening, Pref.notchHidden] { UserDefaults.standard.removeObject(forKey: key) }
        AppModel.shared.notch.resize(to: 1, live: false)
    }
}
