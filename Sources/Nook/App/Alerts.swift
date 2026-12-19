import AppKit
import SwiftUI

/// The in-app parts of an alert that any tool can use: a glow around the screen edge, and a card
/// with buttons. The card comes down from the notch, or sits mid-screen on a Mac without one.
/// Both exist only while showing.
enum Alerts {
    struct Action: Identifiable {
        let id: String
        let title: String
        var prominent = false
    }

    struct Card {
        var symbol: String
        var tint: Color
        var title: String
        var subtitle: String
        var actions: [Action]
        /// Who it is from, when it may need taking back.
        var tag: String?
    }

    private static var glowWindows: [NSWindow] = []

    // MARK: Screen-edge glow

    static func glow(_ color: Color) {
        glowWindows.forEach { $0.orderOut(nil) }
        glowWindows = NSScreen.screens.map { screen in
            let w = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.level = .screenSaver
            w.backgroundColor = .clear
            w.isOpaque = false
            w.hasShadow = false
            w.ignoresMouseEvents = true
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            w.contentView = NSHostingView(rootView: GlowView(color: color))
            w.orderFrontRegardless()
            return w
        }
        let windows = glowWindows
        DispatchQueue.main.asyncAfter(deadline: .now() + GlowView.duration + 0.1) {
            windows.forEach { $0.orderOut(nil) }
            glowWindows.removeAll { w in windows.contains { $0 === w } }
        }
    }

    // MARK: Card

    /// Takes back one that no longer needs an answer.
    static func clear(_ tag: String) {
        AppModel.shared.notch.withdraw(tag)
    }

    /// `act` gets the chosen action's id. A second one waits its turn.
    static func card(_ card: Card, act: @escaping (String) -> Void) {
        AppModel.shared.notch.alert(card, act: act)
    }
}

/// Soft coloured glow that pulses three times around the screen edge, then the window goes away.
struct GlowView: View {
    static let duration = 2.6
    let color: Color
    @State private var fired = false

    var body: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(color, lineWidth: 8)
            .blur(radius: 14)
            .padding(-4)
            .keyframeAnimator(initialValue: 0.0, trigger: fired) { content, opacity in
                content.opacity(opacity)
            } keyframes: { _ in
                KeyframeTrack {
                    CubicKeyframe(0.95, duration: 0.3)
                    CubicKeyframe(0.25, duration: 0.4)
                    CubicKeyframe(0.95, duration: 0.35)
                    CubicKeyframe(0.25, duration: 0.4)
                    CubicKeyframe(0.95, duration: 0.35)
                    CubicKeyframe(0, duration: 0.8)
                }
            }
            .onAppear { fired = true }
            .ignoresSafeArea()
    }
}
