import CoreGraphics
import Foundation

public enum NotchLayout {
    public static let islandSize = CGSize(width: 126, height: 32)

    public static let width: CGFloat = 664
    public static let compactWidth: CGFloat = 432
    public static let activityHeight: CGFloat = 28

    /// The pointer can stop at maxY, outside CGRect's half-open interval.
    public static func hoverHit(_ point: CGPoint, in rect: CGRect?) -> Bool {
        guard let rect, !rect.isEmpty else { return false }
        return (rect.minX...rect.maxX).contains(point.x) && (rect.minY...rect.maxY).contains(point.y)
    }

    public static func homeHeight(compact: Bool, active: Bool) -> CGFloat {
        preferredHeight(section: "Home", compact: compact)
    }

    /// Only the visible capsule receives clicks. Its top edge stays fixed as the panel expands.
    public static func island(in visible: CGRect) -> CGRect? {
        let size = islandSize
        guard visible.width >= size.width, visible.height >= preferredHeight(section: "Home", compact: true) + 6 else { return nil }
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

    public static let mediaWithPicker = "Media with video picker"
    public static func pickerHeight(compact: Bool) -> CGFloat { compact ? 44 : 50 }

    // Keep the camera and navigation fixed while each section sizes to its controls.
    private static func bands(_ section: String, compact: Bool) -> (header: CGFloat, timeline: CGFloat, body: CGFloat) {
        switch section {
        case "Home": (0, 0, compact ? 116 : 246)
        case "Entry": (0, 0, 88)
        case "Today": compact ? (52, 14, 80) : (58, 14, 174)
        case "Tray": compact ? (52, 14, 80) : (58, 14, 174)
        case "Media", mediaWithPicker:
            (56, 24, (compact ? 68 : 112) + (section == mediaWithPicker ? pickerHeight(compact: compact) : 0))
        default: (44, 12, compact ? 144 : 216)
        }
    }

    public static func preferredHeight(section: String, compact: Bool) -> CGFloat {
        let parts = bands(section, compact: compact)
        return (compact ? 68 : 78) + parts.header + parts.timeline + parts.body
    }

    public struct Content {
        public let inset: CGFloat
        public let top: CGFloat
        public let bottom: CGFloat
        public let header: CGFloat
        public let timeline: CGFloat
        public let tabs: CGFloat
        public let body: CGFloat
        public let columns: Int

        public let homeTray: CGRect?
        public let shortcutHeight: CGFloat

        public init(size: CGSize, compact: Bool, attached: Bool, home: Bool = false, section: String? = nil) {
            inset = min(compact ? 30 : 36, max(0, size.width - 180) / 3)
            let parts = NotchLayout.bands(section ?? (home ? "Home" : "All Tools"), compact: compact)
            top = min(size.height * 0.12, compact ? 16 : 18)
            bottom = min(size.height * 0.14, compact ? 18 : 22)
            tabs = min(size.height < 140 ? 30 : (compact ? 34 : 38), max(0, size.height - top - bottom))
            let remaining = max(0, size.height - top - bottom - tabs)
            let fits = remaining >= parts.header + parts.timeline + 44
            header = fits ? parts.header : 0
            timeline = fits ? parts.timeline : 0
            body = remaining - header - timeline
            let available = max(0, size.width - 2 * inset)
            if home && !compact && available >= 460 && body >= 240 {
                let x = size.width / 2 + 5
                homeTray = CGRect(x: x, y: top + tabs + 84 + 10 + 3,
                                  width: available / 2 - 9, height: 80)
                shortcutHeight = body - 84 - 86 - 20
            } else {
                homeTray = nil
                shortcutHeight = min(compact ? 44 : 48, max(0, body - (compact ? 72 : 92)))
            }
            columns = max(1, min(4, Int(available / 134)))
        }
    }

    /// A single spring drives the outline and the content in both directions.
    public struct Expansion {
        public let spread: CGFloat
        public let unfold: CGFloat

        public init(progress: CGFloat) {
            let p = min(1, max(0, progress))
            spread = p * (2 - p)
            unfold = spread - 0.08 * p * (1 - p)
        }

        public func depth(in height: CGFloat, collapsed: CGFloat) -> CGFloat {
            let start = min(height, collapsed)
            return start + (height - start) * unfold
        }

        public func cameraDepth(in height: CGFloat, fromActivity: Bool) -> CGFloat {
            depth(in: height, collapsed: fromActivity ? NotchLayout.activityHeight : 6)
        }

        /// Bring in the foreground at its settled size once the opening fits the controls.
        public var foregroundOpacity: CGFloat {
            let p = min(1, max(0, (unfold - 0.90) / 0.098))
            return p * p * (3 - 2 * p)
        }
    }

    /// The opening starts at the camera and widens along the same menu bar edge.
    public struct CameraShape {
        public let seam: ClosedRange<CGFloat>
        public let top: ClosedRange<CGFloat>
        public let sides: ClosedRange<CGFloat>
        public let leftFlareDepth: CGFloat
        public let rightFlareDepth: CGFloat
        public let bottom: CGFloat
        public let radius: CGFloat

        public init(bounds: CGRect, neck: CGFloat, offset: CGFloat, progress: CGFloat, fromActivity: Bool) {
            let expansion = Expansion(progress: progress)
            let spread = expansion.spread
            let center = min(bounds.maxX, max(bounds.minX, bounds.midX + offset))
            let half = min(max(0, neck / 2), center - bounds.minX, bounds.maxX - center)
            seam = (center - half)...(center + half)
            let left = seam.lowerBound + (bounds.minX - seam.lowerBound) * spread
            let right = seam.upperBound + (bounds.maxX - seam.upperBound) * spread
            top = left...right
            let depth = expansion.cameraDepth(in: bounds.height, fromActivity: fromActivity)
            // Keep each flare outside the camera and leave room for the bottom turn.
            let flare = min(13, 10 + max(0, bounds.width - 400) * 0.012) * spread
            let leftFlare = min(flare, seam.lowerBound - left, depth * 0.36)
            let rightFlare = min(flare, right - seam.upperBound, depth * 0.36)
            sides = (left + leftFlare)...(right - rightFlare)
            leftFlareDepth = leftFlare * 1.6
            rightFlareDepth = rightFlare * 1.6
            bottom = bounds.minY + depth
            radius = min(15 + 20 * expansion.unfold, depth * 0.58,
                         depth - max(leftFlareDepth, rightFlareDepth), (sides.upperBound - sides.lowerBound) / 2)
        }
    }

    public static func frame(visible: CGRect, cutout: CGRect?, compact: Bool, button: CGRect? = nil, homeActivity: Bool? = nil, section: String? = nil) -> CGRect {
        let width = min(compact ? compactWidth : Self.width, visible.width)
        let preferred = preferredHeight(section: section ?? (homeActivity == nil ? "All Tools" : "Home"), compact: compact)
        let gap = cutout == nil ? min(6, visible.height) : 0
        let height = max(0, min(preferred, (cutout?.minY ?? visible.maxY - gap) - visible.minY))
        let buttonX = button.flatMap { r in
            (visible.minX...visible.maxX).contains(r.midX) && abs(r.minY - visible.maxY) <= 48 ? r.midX : nil
        }
        let center = cutout?.midX ?? buttonX ?? visible.midX
        let x = min(max(visible.minX, center - width / 2), visible.maxX - width)
        let top = cutout?.minY ?? visible.maxY - gap
        return CGRect(x: x, y: top - height, width: width, height: height)
    }
}
