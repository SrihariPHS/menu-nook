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
            return .spring(duration: duration, bounce: min(0.45, bounce))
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

    /// The same springs as numbers, for what Core Animation plays. Reduced Motion keeps a short fade.
    static func tuned(_ duration: Double, _ bounce: Double) -> Spring {
        switch mode {
        case .bouncy: Spring(duration: duration, bounce: min(0.45, bounce))
        case .calm: Spring(duration: duration, bounce: min(bounce, 0.08))
        case .reduced: Spring(duration: 0.14, bounce: 0)
        }
    }
    /// Opening and closing the notch, at the speeds set in it (1 is normal, 2 twice as fast).
    static var pour: Spring { NotchOpening.now == .pour ? tuned(0.48 / speed(Pref.notchOpenSpeed), 0.04) : tuned(0.4 / speed(Pref.notchOpenSpeed), 0.22) }
    static var drain: Spring { tuned(0.28 / speed(Pref.notchCloseSpeed), 0) }
    private static func speed(_ key: String) -> Double { min(2, max(0.5, Pref.double(key))) }

    // The notch: slow and damped to look at, but every value retargets, so a click never waits.
    static var notchOpen: Animation {
        guard moves else { return .easeOut(duration: 0.14) }
        return NotchOpening.current(Pref.notchOpening) == .pour ? spring(0.64, bounce: 0.04) : spring(0.48, bounce: 0.24)
    }
    static var notchClose: Animation { moves ? .spring(duration: 0.34, bounce: 0) : .easeOut(duration: 0.12) }
    /// One page becoming another, and Book's shelf sliding along.
    static var page: Animation { moves ? spring(0.46, bounce: 0.06) : .easeOut(duration: 0.12) }
    static var notchSection: Animation { page }
    /// What is being replaced, gone before its replacement can be read.
    static var leave: Animation { .easeOut(duration: 0.1) }
    /// A highlight or a word changing where it is. A spring's long tail can't be seen in a fade, but every frame of it is drawn.
    static var fade: Animation { .easeOut(duration: 0.14) }
    /// Something under the pointer waking up.
    static var hover: Animation { .spring(duration: 0.26, bounce: 0) }
    /// A pressed control letting go: a visible rebound with a soft landing.
    static var rebound: Animation { spring(0.42, bounce: 0.34) }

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
