import SwiftUI

/// Motion tokens (spec §4, tightened per Emil Kowalski: UI springs settle in ~300 ms,
/// exits are faster than entrances, nothing scales up from near zero).
/// Every SwiftUI spring retargets mid-flight, so all of these are interruptible.
enum Motion {
    static var mode: MotionMode {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .reduced : MotionMode.current(Pref.motion)
    }

    /// Transforms allowed? Reduced motion keeps fades only.
    static var moves: Bool { mode != .reduced }

    static func spring(_ duration: Double, bounce: Double) -> Animation {
        switch mode {
        case .bouncy:
            // The Animated style is deliberately a touch bouncier.
            let extra = AppStyle.current(Pref.style) == .animated ? 0.1 : 0
            return .spring(duration: duration, bounce: min(0.45, bounce + extra))
        case .calm: return .spring(duration: duration, bounce: min(bounce, 0.08))
        case .reduced: return .easeOut(duration: 0.15)
        }
    }

    /// Folder open, new timer row.
    static var pop: Animation { spring(0.34, bounce: 0.2) }
    /// Tool tiles splitting out of the folder, staggered.
    static var tile: Animation { spring(0.3, bounce: 0.22) }
    static var stagger: Double { moves ? 0.012 : 0 }
    /// Any close or dismiss.
    static var exit: Animation { moves ? .spring(duration: 0.2, bounce: 0) : .easeOut(duration: 0.12) }
    /// Press feedback.
    static var press: Animation { .spring(duration: 0.14, bounce: 0) }
    /// Book reader zoom.
    static var zoom: Animation { spring(0.4, bounce: 0.12) }
    /// Timer pill bump per step.
    static var tick: Animation { spring(0.12, bounce: 0.3) }
    /// Panel content resizing (timer list growing).
    static var layout: Animation { spring(0.3, bounce: 0.1) }

    // The camera join stays still while the body opens or changes sections.
    static var notchOpen: Animation { moves ? .spring(duration: 0.28, bounce: 0) : .easeOut(duration: 0.14) }
    private static let sectionDuration = 0.24
    static let notchSettle = sectionDuration + 0.08
    static var notchSection: Animation { moves ? .spring(duration: sectionDuration, bounce: 0) : .easeOut(duration: 0.12) }

    static var snapDuration: Double { moves ? 0.22 : 0 }

    /// Core Animation spring matching `spring(duration:bounce:)`, for AppKit layers.
    static func caSpring(_ keyPath: String, duration: Double, bounce: Double) -> CAAnimation {
        guard moves else {
            let a = CABasicAnimation(keyPath: keyPath)
            a.duration = 0.15
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            return a
        }
        let b = mode == .calm ? min(bounce, 0.08) : bounce
        let a = CASpringAnimation(perceptualDuration: duration, bounce: b)
        a.keyPath = keyPath
        return a
    }
}

/// Subtle press scale for anything clickable.
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.96
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(.rect)
            .scaleEffect(configuration.isPressed && Motion.moves ? scale : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}
