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
    private static var cardPanel: FloatingPanel?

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
        if cardTag == tag { cardPanel?.orderOut(nil); cardPanel = nil; cardTag = nil }
    }
    private static var cardTag: String?

    /// `act` gets the chosen action's id. In the notch they wait their turn; on the old card a new
    /// one replaces the last.
    static func card(_ card: Card, act: @escaping (String) -> Void) {
        let notch = AppModel.shared.notch
        if notch.leads { return notch.alert(card, act: act) }
        cardPanel?.orderOut(nil)
        let panel = FloatingPanel()
        panel.level = .modalPanel
        let model = CardModel()
        let dismiss: () -> Void = { [weak panel] in
            withAnimation(Motion.exit) { model.visible = false }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                panel?.orderOut(nil)
                if cardPanel === panel { cardPanel = nil }
            }
        }
        panel.onEscape = dismiss
        panel.contentView = NSHostingView(rootView: CardView(card: card, model: model) { id in
            act(id)
            dismiss()
        })
        let size = NSSize(width: 400, height: 280)
        let screen = NSScreen.main?.visibleFrame ?? .zero
        panel.setFrame(NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2 + 80,
                              width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        panel.makeKey()
        cardPanel = panel
        cardTag = card.tag
        DispatchQueue.main.async { withAnimation(Motion.pop) { model.visible = true } }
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

@Observable
final class CardModel {
    var visible = false
}

private struct CardView: View {
    let card: Alerts.Card
    let model: CardModel
    let act: (String) -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: card.symbol)
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(card.tint)
                .symbolEffect(.bounce, value: model.visible)
            VStack(spacing: 4) {
                Text(card.title)
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                Text(card.subtitle)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: 8) {
                ForEach(card.actions) { a in
                    if a.prominent {
                        Button(a.title) { act(a.id) }
                            .keyboardShortcut(.defaultAction)
                            .buttonStyle(.glassProminent)
                    } else {
                        Button(a.title) { act(a.id) }
                    }
                }
            }
            .buttonStyle(.glass)
            .controlSize(.large)
        }
        .padding(26)
        .frame(width: 370)
        .nookSurface(radius: 28)
        // A modal isn't anchored to a trigger, so it scales from its centre (Emil).
        .scaleEffect(model.visible || !Motion.moves ? 1 : 0.94)
        .opacity(model.visible ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
