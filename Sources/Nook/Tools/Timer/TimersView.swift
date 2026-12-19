import NookCore
import SwiftUI

struct ChipStyle: ButtonStyle {
    var selected = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium, design: .rounded).monospacedDigit())
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .foregroundStyle(selected ? AnyShapeStyle(ToolInk(.white, notch: .black)) : AnyShapeStyle(.primary))
            .background(selected ? AnyShapeStyle(ToolInk(Accent.current, notch: .white.opacity(0.92))) : AnyShapeStyle(.primary.opacity((configuration.isPressed ? 1 : 0.6) * 0.17)), in: .capsule)
            .scaleEffect(configuration.isPressed && Motion.moves ? 0.94 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

/// Horizontal shake for rejected input.
struct Shake: GeometryEffect {
    var amount: CGFloat
    var animatableData: CGFloat {
        get { amount }
        set { amount = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: Motion.moves ? 6 * sin(amount * .pi * 4) : 0, y: 0))
    }
}
