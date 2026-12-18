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
    let side: CGFloat
    @State private var start: (scale: CGFloat, width: CGFloat)?

    var body: some View {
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
            .accessibilityHidden(true)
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
        let at = min(1, max(0, unit)) * Double(detents), stop = Int(at.rounded())
        // A still finger between two stops picks one and keeps it.
        guard stop != last, last < 0 || abs(at - Double(last)) > 0.64 else { return }
        if last >= 0 { Haptic.tick(major: stop == 0 || stop == detents) }
        last = stop
        value = range.lowerBound + (range.upperBound - range.lowerBound) * Double(stop) / Double(detents)
    }
}

