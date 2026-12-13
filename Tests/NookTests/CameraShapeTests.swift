import CoreGraphics
import Testing
@testable import NookCore

struct CameraShapeTests {
    @Test func expansionLeadsWithWidthAndSettlesInsideThePanel() {
        let bounds = CGRect(x: 21, y: 17, width: 664, height: 324)
        func geometry(_ progress: CGFloat) -> NotchLayout.CameraShape {
            NotchLayout.CameraShape(bounds: bounds, neck: 179, offset: 13,
                                    progress: progress, fromActivity: false)
        }

        let collapsed = geometry(0)
        let open = geometry(1)
        let early = geometry(0.2)
        let widthProgress = (early.right - early.left - 179) / (bounds.width - 179)
        let heightProgress = (early.bottom - collapsed.bottom) / (open.bottom - collapsed.bottom)
        #expect(widthProgress > 0.65)
        #expect(heightProgress < 0.12)
        #expect(early.leftShoulder > early.shoulder * 3)
        #expect(open.seam == collapsed.seam)
        #expect(open.seam == early.seam)
        #expect(open.left == bounds.minX)
        #expect(open.right == bounds.maxX)
        #expect(open.bottom == bounds.maxY)
        #expect(open.radius == 34)
        #expect(open.leftShoulder > open.shoulder)
        #expect(geometry(1.2).bottom == open.bottom)
        #expect(geometry(1.2).radius == open.radius)
        #expect(geometry(-0.2).bottom == collapsed.bottom)
    }

    @Test func navigationClearsTheFeatherBeforeThePanelFinishesOpening() {
        let height: CGFloat = 324
        let early = NotchLayout.Expansion(progress: 0.20)
        let navigation = NotchLayout.Expansion(progress: 0.42)
        let settled = NotchLayout.Expansion(progress: 1)

        #expect(early.foregroundOpacity == 0)
        #expect(navigation.spread > 0.93)
        #expect(navigation.foregroundOpacity > 0.50)
        let depth = navigation.cameraDepth(in: height, fromActivity: false)
        #expect(depth < height / 2)
        #expect(depth - navigation.feather > 56)
        #expect(depth - navigation.feather < depth)
        #expect(navigation.depth(in: height, collapsed: NotchLayout.islandSize.height) > depth)
        #expect(settled.foregroundOpacity == 1)
        #expect(settled.foregroundScale == 1)
        #expect(settled.feather == 0)
    }

    @Test func shouldersAndCornersFitShortNarrowAndOffCenterPanels() {
        for bounds in [CGRect(x: -3, y: 7, width: 1, height: 1),
                       CGRect(x: 40, y: 28, width: 180, height: 27),
                       CGRect(x: -120, y: 90, width: 408, height: 178)] {
            for offset in [-bounds.width / 2, -bounds.width * 0.22, 0, bounds.width * 0.22, bounds.width / 2] {
                for fromActivity in [false, true] {
                    let frames = (0...20).map {
                        NotchLayout.CameraShape(bounds: bounds, neck: 179, offset: offset,
                                                progress: CGFloat($0) / 20, fromActivity: fromActivity)
                    }
                    for frame in frames {
                        #expect(frame.seam == frames.first?.seam)
                        #expect(frame.leftShoulder + frame.leftCorner <= frame.seam.lowerBound - frame.left)
                        #expect(frame.rightShoulder + frame.rightCorner <= frame.right - frame.seam.upperBound)
                        #expect(bounds.minY + frame.shoulder + max(frame.leftCorner, frame.rightCorner) <= frame.bottom - frame.radius + 0.000001)
                        #expect(frame.left >= bounds.minX && frame.right <= bounds.maxX)
                        #expect(frame.bottom >= bounds.minY && frame.bottom <= bounds.maxY)
                    }
                    for (earlier, later) in zip(frames, frames.dropFirst()) {
                        #expect(earlier.left >= later.left && earlier.right <= later.right)
                        #expect(earlier.bottom <= later.bottom)
                    }
                }
            }
        }
    }
}
