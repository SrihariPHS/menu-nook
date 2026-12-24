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

    @Test func islandLivesInTheMenuBarWithoutACamera() throws {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900), visible = CGRect(x: 0, y: 70, width: 1440, height: 806)
        let dip = try #require(NotchLayout.island(screen: screen, visible: visible, form: .dip, camera: false))
        #expect(dip.maxY == screen.maxY && dip.height == 24 && dip.midX == screen.midX)
        let pill = try #require(NotchLayout.island(screen: screen, visible: visible, form: .pill, camera: false))
        #expect(pill.minY >= visible.maxY && pill.maxY < screen.maxY && pill.height == 21)
        // Under a camera, whatever the shape, it floats below the bar as before.
        let under = try #require(NotchLayout.island(screen: screen, visible: visible, form: .dip, camera: true))
        #expect(visible.maxY - under.maxY == 6 && under.height == NotchLayout.islandSize.height)
        // No menu bar: the pill floats just below the top, the dip still hangs from it.
        let full = CGRect(x: 0, y: 0, width: 1440, height: 900)
        #expect(try #require(NotchLayout.island(screen: screen, visible: full, form: .pill, camera: false)).maxY == 894)
        #expect(try #require(NotchLayout.island(screen: screen, visible: full, form: .dip, camera: false)).maxY == 900)
        #expect(NotchLayout.island(screen: screen, visible: CGRect(x: 0, y: 0, width: 300, height: 800), form: .pill, camera: false) == nil)
    }

    @Test func islandPositionAndShapes() throws {
        let screen = CGRect(x: -1440, y: 0, width: 1440, height: 900)
        let visible = CGRect(x: -1400, y: 0, width: 1400, height: 868)
        for camera in [true, false] {
            var resting = Set<CGFloat>()
            for form in IslandForm.allCases {
                let left = try #require(NotchLayout.island(screen: screen, visible: visible, form: form, camera: camera, position: -2))
                let right = try #require(NotchLayout.island(screen: screen, visible: visible, form: form, camera: camera, position: 2))
                #expect(left.minX == visible.minX && right.maxX == visible.maxX)
                if camera { #expect(left.maxY < visible.maxY) }
                resting.insert(IslandLook(form: form, window: left.size, content: nil).rect.width)
            }
            #expect(resting.count == IslandForm.allCases.count)
        }
    }

    @Test func islandRestsSmallAndGrowsForWhatIsInIt() {
        let window = CGSize(width: NotchLayout.islandReach, height: 21)
        let dot = IslandLook(form: .dot, window: window, content: nil)
        #expect(dot.rect.width == dot.rect.height && dot.rect.width < 15 && dot.rect.midY == 10.5 && !dot.live)
        let dip = IslandLook(form: .dip, window: window, content: nil)
        #expect(dip.rect.maxY == 21 && dip.sag > 0 && dip.rect.height < 5)
        for form in IslandForm.allCases {
            let live = IslandLook(form: form, window: window, content: 150)
            #expect(live.live && live.rect.height == 21 && live.rect.width == 150 && live.rect.midX == window.width / 2 && live.sag == 0)
            #expect(IslandLook(form: form, window: window, content: 900).rect.width == window.width)
            #expect(live.target(in: window).contains(live.rect))
        }
        #expect(dot.target(in: window).width == 72 && dot.target(in: window).height == 21)
    }
}
