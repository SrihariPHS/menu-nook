import CoreGraphics
import Testing
@testable import NookCore

struct CameraShapeTests {
    @Test func widthAndDepthExpandTogetherAndSettleWithinThePanel() {
        let bounds = CGRect(x: 21, y: 17, width: 664, height: 324)
        func geometry(_ progress: CGFloat) -> NotchLayout.CameraShape {
            NotchLayout.CameraShape(bounds: bounds, neck: 179, offset: 13,
                                    progress: progress, fromActivity: false)
        }

        let collapsed = geometry(0)
        let open = geometry(1)
        let early = geometry(0.2)
        let widthProgress = (early.top.upperBound - early.top.lowerBound - 179) / (bounds.width - 179)
        let heightProgress = (early.bottom - collapsed.bottom) / (open.bottom - collapsed.bottom)
        #expect(widthProgress > 0.30 && heightProgress > 0.30)
        #expect(abs(widthProgress - heightProgress) < 0.025)
        #expect(open.seam == collapsed.seam)
        #expect(open.seam == early.seam)
        #expect(collapsed.top == collapsed.seam && collapsed.sides == collapsed.seam)
        #expect(open.top == bounds.minX...bounds.maxX)
        #expect(open.sides.lowerBound > bounds.minX && open.sides.upperBound < bounds.maxX)
        #expect(open.bottom == bounds.maxY)
        #expect(open.radius == 35)
        #expect(open.leftFlareDepth > 20 && open.rightFlareDepth > 20)
        #expect(geometry(1.2).bottom == open.bottom)
        #expect(geometry(1.2).radius == open.radius)
        #expect(geometry(-0.2).bottom == collapsed.bottom)
    }

    @Test func controlsFadeInAfterTheShellHasRoomForTheLayout() {
        let height: CGFloat = 324
        let early = NotchLayout.Expansion(progress: 0.65)
        let navigation = NotchLayout.Expansion(progress: 0.90)
        let settled = NotchLayout.Expansion(progress: 1)

        #expect(early.foregroundOpacity == 0)
        #expect(NotchLayout.Expansion(progress: 0.8).foregroundOpacity > 0.25)
        #expect(navigation.spread > 0.98)
        #expect(navigation.foregroundOpacity > 0 && navigation.foregroundOpacity < 1)
        let depth = navigation.cameraDepth(in: height, fromActivity: false)
        #expect(depth > height - 8 && depth < height)
        #expect(navigation.depth(in: height, collapsed: NotchLayout.islandSize.height) > depth)
        #expect(settled.foregroundOpacity == 1)
    }

    @Test func flaresAndCornersFitShortNarrowAndOffCenterPanels() {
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
                        #expect(frame.top.lowerBound <= frame.sides.lowerBound && frame.sides.lowerBound <= frame.seam.lowerBound)
                        #expect(frame.top.upperBound >= frame.sides.upperBound && frame.sides.upperBound >= frame.seam.upperBound)
                        #expect(bounds.minY + max(frame.leftFlareDepth, frame.rightFlareDepth) <= frame.bottom - frame.radius + 0.000001)
                        #expect(frame.top.lowerBound >= bounds.minX && frame.top.upperBound <= bounds.maxX)
                        #expect(frame.bottom >= bounds.minY && frame.bottom <= bounds.maxY)
                    }
                    for (earlier, later) in zip(frames, frames.dropFirst()) {
                        #expect(earlier.top.lowerBound >= later.top.lowerBound && earlier.top.upperBound <= later.top.upperBound)
                        #expect(earlier.bottom <= later.bottom)
                    }
                }
            }
        }
    }
}
