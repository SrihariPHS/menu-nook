import AppKit
import SwiftUI

extension View {
    /// SwiftUI hover can go quiet while a nonactivating panel belongs to a background app.
    func notchHover(_ action: @escaping @MainActor (Bool) -> Void) -> some View {
        background { NotchPointerRegion(action: action).accessibilityHidden(true) }
    }
    /// For a list that Return picks from: the pointer chooses a row by moving to it. One that turns up under a pointer left lying there
    /// while you type is not a choice, and Return must still take the best answer.
    func notchPicks(_ pick: @escaping @MainActor () -> Void) -> some View { notchHover { if $0, Lying.moved { pick() } } }
}

/// Where the pointer lay at the last key press.
@MainActor enum Lying {
    private static var at: NSPoint?
    static func typed() { at = NSEvent.mouseLocation }
    static var moved: Bool { NSEvent.mouseLocation != at }
}

private struct NotchPointerRegion: NSViewRepresentable {
    let action: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> Region {
        let region = Region()
        region.addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
                                               owner: region, userInfo: nil))
        return region
    }

    func updateNSView(_ view: Region, context: Context) { view.action = action }

    final class Region: NSView {
        var action: (@MainActor (Bool) -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func mouseEntered(with event: NSEvent) {
            // Tracking areas hear the pointer through whatever is in front of the window.
            if let window, NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) != window.windowNumber { return }
            action?(true)
        }
        override func mouseExited(with event: NSEvent) { action?(false) }
    }
}
