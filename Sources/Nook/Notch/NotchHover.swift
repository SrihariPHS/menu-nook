import AppKit
import SwiftUI

extension View {
    /// SwiftUI hover can go quiet while a nonactivating panel belongs to a background app.
    func notchHover(_ action: @escaping @MainActor (Bool) -> Void) -> some View {
        background { NotchPointerRegion(action: action).accessibilityHidden(true) }
    }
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
        override func mouseEntered(with event: NSEvent) { action?(true) }
        override func mouseExited(with event: NSEvent) { action?(false) }
    }
}
