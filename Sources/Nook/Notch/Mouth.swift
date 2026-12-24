import AppKit
import NookCore

/// What things come out of at the top of a screen: the camera, or on a screen without one, the island there. The timer
/// pulled down and Flick's pill both hang from it.
struct Mouth: Equatable {
    enum Kind { case camera, hanging, capsule }
    /// On the screen, as far down as it is drawn.
    var frame: NSRect
    var kind = Kind.camera
    /// How much of its depth is the bend of the dip.
    var sag: CGFloat = 0
    /// Something is written in it, so nothing may be drawn over it.
    var busy = false

    static func on(_ screen: NSScreen) -> Mouth? {
        if let seam = screen.nookConnection { return Mouth(frame: seam) }
        if let island = AppModel.shared.notch.islands?.mouth(on: screen) { return island }
        // No island and no menu bar, as on Windows with the island off: the edge of the screen itself.
        guard screen.visibleFrame.maxY >= screen.frame.maxY else { return nil }
        return Mouth(frame: NSRect(x: screen.frame.midX - 80, y: screen.frame.maxY, width: 160, height: 0), kind: .hanging)
    }
}
