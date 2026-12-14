import CoreGraphics
import Foundation

public enum NotchLayout {
    public static let islandSize = CGSize(width: 126, height: 32)

    public static let width: CGFloat = 500
    public static let height: CGFloat = 258
    public static let compactWidth: CGFloat = 408
    public static let compactHeight: CGFloat = 212
    public static let activityHeight: CGFloat = 28

    /// The pointer can stop at maxY, outside CGRect's half-open interval.
    public static func hoverHit(_ point: CGPoint, in rect: CGRect?) -> Bool {
        guard let rect, !rect.isEmpty else { return false }
        return (rect.minX...rect.maxX).contains(point.x) && (rect.minY...rect.maxY).contains(point.y)
    }

    public static func homeHeight(compact: Bool, active: Bool) -> CGFloat {
        compact ? compactHeight : height
    }

    /// Only the visible capsule receives clicks. Its top edge stays fixed as the panel expands.
    public static func island(in visible: CGRect) -> CGRect? {
        let size = islandSize
        guard visible.width >= size.width, visible.height >= 134 else { return nil }
        return CGRect(x: visible.midX - size.width / 2,
                      y: visible.maxY - size.height - 6, width: size.width, height: size.height)
    }

    /// Never place an invisible pointer target on top of a usable menu bar.
    public static func cutout(screen: CGRect, left: CGRect?, right: CGRect?, top: CGFloat) -> CGRect? {
        guard let left, let right, top > 0, top < screen.height, left.maxX < right.minX,
              left.maxX > screen.minX, right.minX < screen.maxX else { return nil }
        return CGRect(x: left.maxX, y: screen.maxY - top, width: right.minX - left.maxX, height: top)
    }

    public static func join(visible: CGRect, camera: CGRect?, floating: Bool) -> CGRect? {
        guard !floating, let camera, camera.minY > visible.minY,
              camera.minX >= visible.minX, camera.maxX <= visible.maxX else { return nil }
        return camera
    }

    public struct Content {
        public let inset: CGFloat
        public let top: CGFloat
        public let bottom: CGFloat
        public let tabs: CGFloat
        public let body: CGFloat

        public init(size: CGSize, compact: Bool, attached: Bool, cameraHeight: CGFloat = 0) {
            inset = min(compact ? 19 : 24, max(0, size.width - 180) / 3)
            top = attached ? 0 : min(size.height * 0.14, 13)
            bottom = min(compact ? 17 : 21, size.height * 0.12)
            tabs = min(attached ? max(34, cameraHeight) : 34, max(0, size.height - top - bottom - 48))
            body = max(0, size.height - top - bottom - tabs)
        }
    }

    /// Lead with width. Both camera wings unfold before the main surface gets tall.
    public static func expansion(_ progress: CGFloat) -> (width: CGFloat, height: CGFloat) {
        let p = max(0, min(1, progress))
        return (1 - (1 - p) * (1 - p), p * p)
    }

    /// The seam is the hardware exclusion zone. The outer edges expand around it.
    public struct CameraShape {
        public let seam: ClosedRange<CGFloat>
        public let left: CGFloat
        public let right: CGFloat
        public let shoulder: CGFloat
        public let bottom: CGFloat
        public let radius: CGFloat

        public init(bounds: CGRect, neck: CGFloat, offset: CGFloat, progress: CGFloat, cameraHeight: CGFloat) {
            let p = min(1, max(0, progress))
            let center = min(bounds.maxX, max(bounds.minX, bounds.midX + offset))
            let half = min(neck / 2, center - bounds.minX, bounds.maxX - center)
            seam = (center - half)...(center + half)
            let growth = NotchLayout.expansion(p)
            left = seam.lowerBound + (bounds.minX - seam.lowerBound) * growth.width
            right = seam.upperBound + (bounds.maxX - seam.upperBound) * growth.width
            shoulder = min(12 * p, bounds.height * 0.16,
                           seam.lowerBound - left, right - seam.upperBound)
            let initial = min(bounds.height, max(0, cameraHeight))
            bottom = bounds.minY + initial + (bounds.height - initial) * growth.height
            radius = min(16 + p * 12, (bottom - bounds.minY - shoulder) / 2, (right - left) / 2)
        }
    }

    public static func frame(visible: CGRect, cutout: CGRect?, compact: Bool, button: CGRect? = nil, homeActivity: Bool? = nil) -> CGRect {
        let width = min(compact ? compactWidth : Self.width, visible.width)
        let preferred = homeActivity.map { homeHeight(compact: compact, active: $0) } ?? (compact ? compactHeight : Self.height)
        let gap = cutout == nil ? min(6, visible.height) : 0
        let height = max(0, min(preferred, (cutout?.maxY ?? visible.maxY - gap) - visible.minY))
        let buttonX = button.flatMap { r in
            (visible.minX...visible.maxX).contains(r.midX) && abs(r.minY - visible.maxY) <= 48 ? r.midX : nil
        }
        let center = cutout?.midX ?? buttonX ?? visible.midX
        let x = min(max(visible.minX, center - width / 2), visible.maxX - width)
        let top = cutout?.maxY ?? visible.maxY - gap
        return CGRect(x: x, y: top - height, width: width, height: height)
    }
}

/// Consume a single trackpad gesture. Lock out vertical lists early and ignore overshoot.
public struct NotchSwipe {
    private var horizontal: CGFloat = 0
    private var vertical: CGFloat = 0
    private var resolved = false

    public init() {}

    public mutating func consume(x: CGFloat, y: CGFloat) -> Int? {
        guard !resolved else { return nil }
        horizontal += x
        vertical += abs(y)
        if vertical > 9 && vertical >= abs(horizontal) { resolved = true }
        guard !resolved, abs(horizontal) >= 36, abs(horizontal) > 2 * vertical else { return nil }
        resolved = true
        return horizontal < 0 ? 1 : -1
    }
}
