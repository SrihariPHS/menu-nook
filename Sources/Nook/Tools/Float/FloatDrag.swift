import AppKit
import NookCore
import SwiftUI

/// Own the drag through mouse-up. A Window Server drag can swallow the release event.
struct FloatDragArea: NSViewRepresentable {
    let controller: FloatController
    var playsOnClick = false

    func makeNSView(context: Context) -> Area { Area() }

    func updateNSView(_ view: Area, context: Context) {
        view.controller = controller
        view.playsOnClick = playsOnClick
    }

    final class Area: NSView {
        weak var controller: FloatController?
        var playsOnClick = false
        private var down: NSPoint?
        private var moved = false

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.makeKey()
            if playsOnClick { window?.makeFirstResponder(nil) }
            down = window?.convertPoint(toScreen: event.locationInWindow)
            moved = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard let down, let p = window?.convertPoint(toScreen: event.locationInWindow) else { return }
            if !moved {
                guard hypot(p.x - down.x, p.y - down.y) > 3 else { return }
                moved = true
                controller?.beginMove()
            }
            controller?.move(by: CGSize(width: p.x - down.x, height: p.y - down.y), flags: event.modifierFlags)
        }

        override func mouseUp(with event: NSEvent) {
            if moved { controller?.endMove(flags: event.modifierFlags) }
            else if down != nil && playsOnClick { controller?.togglePlay() }
            down = nil
            moved = false
        }
    }
}

struct SnapHint: View {
    let radius: CGFloat
    var body: some View {
        let outline = RoundedRectangle(cornerRadius: radius, style: .continuous)
        outline.fill(.blue.opacity(0.14))
            .overlay(outline.strokeBorder(.white.opacity(0.92), lineWidth: 2))
            .overlay(outline.inset(by: 2).strokeBorder(.blue.opacity(0.8), lineWidth: 1))
            .overlay {
                Label("Snap  ·  ⌥ to move freely", systemImage: "rectangle.inset.filled")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .nookSurface(radius: 16)
            }
            .allowsHitTesting(false)
    }
}
