import CoreGraphics
import Foundation

public enum NotchLayout {
    public static let islandSize = CGSize(width: 126, height: 32)

    public static let activityHeight: CGFloat = 28

    /// The pointer can stop at maxY, outside CGRect's half-open interval.
    public static func hoverHit(_ point: CGPoint, in rect: CGRect?) -> Bool {
        guard let rect, !rect.isEmpty else { return false }
        return (rect.minX...rect.maxX).contains(point.x) && (rect.minY...rect.maxY).contains(point.y)
    }

    /// Only the visible capsule receives clicks. Its top edge stays fixed as the panel expands.
    public static func island(in visible: CGRect) -> CGRect? {
        let size = islandSize
        guard visible.width >= size.width, visible.height >= 190 else { return nil }
        return CGRect(x: visible.midX - size.width / 2,
                      y: visible.maxY - size.height - 6, width: size.width, height: size.height)
    }

    /// The widest an island grows. Its window is this wide; only what is drawn in the middle shows or takes clicks
    /// (the window server lets clicks through wherever a window is clear).
    public static let islandReach: CGFloat = 320

    /// The island's window. On a screen without a camera it lives in the menu bar: the dip hangs from the top edge,
    /// the pill and the dot sit in the middle of the bar. Under a camera, or with no menu bar, the pill floats just
    /// below the top. As tall as the island gets and `islandReach` wide.
    public static func island(screen: CGRect, visible: CGRect, form: IslandForm, camera: Bool, position: Double = 0) -> CGRect? {
        guard visible.width >= islandReach, visible.height >= 190 else { return nil }
        let bar = screen.maxY - visible.maxY
        let travel = (visible.width - islandReach) / 2
        let x = (visible.minX + travel * (1 + min(1, max(-1, position)))).rounded()
        if !camera, form.attached {
            let h = bar >= 20 ? bar : 24
            return CGRect(x: x, y: screen.maxY - h, width: islandReach, height: h)
        }
        if !camera, bar >= 20 {
            let h = min(islandSize.height, (bar - 3).rounded(.down)), top = screen.maxY - ((bar - h) / 2).rounded(.down)
            return CGRect(x: x, y: top - h, width: islandReach, height: h)
        }
        return CGRect(x: x, y: visible.maxY - islandSize.height - 6, width: islandReach, height: islandSize.height)
    }

    /// Never place an invisible pointer target on top of a usable menu bar.
    public static func cutout(screen: CGRect, left: CGRect?, right: CGRect?, top: CGFloat) -> CGRect? {
        guard let left, let right, top > 0, top < screen.height, left.maxX < right.minX,
              left.maxX > screen.minX, right.minX < screen.maxX else { return nil }
        return CGRect(x: left.maxX, y: screen.maxY - top, width: right.minX - left.maxX, height: top)
    }

    /// How deep the camera's black really goes. macOS gives the safe area, which stops a point short
    /// of it; the menu bar reaches its bottom edge. With the menu bar hidden, that point is added.
    public static func depth(safe: CGFloat, menuBar: CGFloat) -> CGFloat {
        guard safe > 0 else { return 0 }
        return menuBar > safe && menuBar <= safe + 3 ? menuBar : safe + 1
    }

    public static func join(visible: CGRect, camera: CGRect?, floating: Bool) -> CGRect? {
        guard !floating, let camera, camera.minY > visible.minY,
              camera.minX >= visible.minX, camera.maxX <= visible.maxX else { return nil }
        return camera
    }
}

/// How the island looks on a screen without a camera.
public enum IslandForm: String, CaseIterable, Sendable {
    /// The top edge of the screen bends down a little in the middle, like a notch only just begun.
    case dip
    /// A pill in the middle of the menu bar, like the iPhone's.
    case pill
    /// A small round dot, like a camera's lens.
    case dot
    case dynamic
    case notch

    public var attached: Bool { self == .dip || self == .notch }
}

/// What the island draws inside its window, in the window's own points (origin at the bottom left).
public struct IslandLook: Equatable, Sendable {
    public var form: IslandForm
    /// The shape's bounds. A dip's middle hangs `sag` further down.
    public var rect: CGRect
    public var sag: CGFloat
    /// Whether something is showing in it.
    public var live: Bool

    /// Resting with nothing in it, or `content` wide with something.
    public init(form: IslandForm, window: CGSize, content: CGFloat?) {
        let w = window.width, h = window.height, mid = w / 2
        self.form = form
        live = content != nil
        sag = 0
        if let content {
            let width = min(w, max(content, (h * 3.6).rounded()))
            rect = CGRect(x: (mid - width / 2).rounded(), y: 0, width: width.rounded(), height: h)
            return
        }
        switch form {
        case .pill, .dynamic, .notch:
            let width = min(w, (h * (form == .pill ? 3.6 : form == .dynamic ? 5.6 : 7)).rounded())
            rect = CGRect(x: (mid - width / 2).rounded(), y: 0, width: width, height: h)
        case .dot:
            let d = min(h, max(10, (h * 0.55).rounded()))
            rect = CGRect(x: mid - d / 2, y: (h - d) / 2, width: d, height: d)
        case .dip:
            let width: CGFloat = 176, depth: CGFloat = 2
            rect = CGRect(x: mid - width / 2, y: h - depth, width: width, height: depth)
            sag = 6
        }
    }

    /// Part of the top edge of the screen, rather than a shape of its own under it.
    public func hangs(in window: CGSize) -> Bool { form.attached && (!live || rect.maxY >= window.height) }

    /// Where the pointer opens it: never narrower than a fingertip's worth, and the whole height of its window.
    public func target(in window: CGSize) -> CGRect {
        let width = min(window.width, max(rect.width, 72))
        return CGRect(x: (window.width - width) / 2, y: 0, width: width, height: window.height)
    }
}
