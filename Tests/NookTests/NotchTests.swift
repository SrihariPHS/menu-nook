import CoreGraphics
import Foundation
import Testing
@testable import NookCore

struct NotchTests {
    let display = CGRect(x: -1470, y: 70, width: 1470, height: 956)
    let left = CGRect(x: -1470, y: 994, width: 649, height: 32)
    let right = CGRect(x: -649, y: 994, width: 649, height: 32)

    @Test func cameraHoverIncludesScreenEdgeAndAvoidsTabs() {
        let gap = NotchLayout.cutout(screen: display, left: left, right: right, top: 32)!
        #expect(NotchLayout.hoverHit(CGPoint(x: gap.midX, y: display.maxY), in: gap))
        #expect(!NotchLayout.hoverHit(CGPoint(x: gap.maxX + 1, y: gap.midY), in: gap))
        #expect(!NotchLayout.hoverHit(CGPoint(x: gap.midX, y: gap.minY - 1), in: gap))
        #expect(!NotchLayout.hoverHit(.zero, in: nil))
    }

    @Test func onlyPhysicalCutoutInterceptsEvents() {
        let gap = NotchLayout.cutout(screen: display, left: left, right: right, top: 32)
        #expect(gap == CGRect(x: -821, y: 994, width: 172, height: 32))
        #expect(NotchLayout.cutout(screen: display, left: left, right: nil, top: 32) == nil)
        #expect(NotchLayout.cutout(screen: display, left: left, right: right, top: 0) == nil)
        #expect(NotchLayout.cutout(screen: display, left: right, right: left, top: 32) == nil)
        #expect(NotchLayout.cutout(screen: display, left: left, right: right.offsetBy(dx: 2000, dy: 0), top: 32) == nil)
    }

    @Test func theBlackReachesTheBottomOfTheRealCamera() {
        #expect(NotchLayout.depth(safe: 32, menuBar: 33) == 33)
        #expect(NotchLayout.depth(safe: 38, menuBar: 0) == 39)
        #expect(NotchLayout.depth(safe: 0, menuBar: 24) == 0)
    }

    @Test func islandSitsUnderTheMenuBarAndOnlyWhereItFits() throws {
        for visible in [CGRect(x: -1920, y: 20, width: 1920, height: 1056),
                        CGRect(x: 300, y: -1220, width: 1281, height: 878),
                        CGRect(x: 0, y: 0, width: 408, height: 207)] {
            let island = try #require(NotchLayout.island(in: visible))
            #expect(visible.contains(island))
            #expect(visible.maxY - island.maxY == 6)
            #expect(island.size == NotchLayout.islandSize)
        }
        #expect(NotchLayout.island(in: .zero) == nil)
        #expect(NotchLayout.island(in: CGRect(x: 40, y: -25, width: 80, height: 900)) == nil)
        #expect(NotchLayout.island(in: CGRect(x: 20, y: 300, width: 800, height: 90)) == nil)
    }

    @Test func cameraJoinsThePanelOnlyWhenItTouchesIt() {
        let camera = CGRect(x: 40, y: 138, width: 172, height: 32), visible = CGRect(x: 0, y: 20, width: 250, height: 118)
        #expect(NotchLayout.join(visible: visible, camera: camera, floating: true) == nil)
        #expect(NotchLayout.join(visible: visible, camera: camera, floating: false) == camera)
    }
}
