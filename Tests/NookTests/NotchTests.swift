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

    @Test func homeKeepsTheCameraAndControlsStillWhenActivityChanges() {
        for compact in [true, false] {
            for camera in [nil, NotchLayout.cutout(screen: display, left: left, right: right, top: 32)] {
                let idle = NotchLayout.frame(visible: display, cutout: camera, compact: compact, homeActivity: false)
                let active = NotchLayout.frame(visible: display, cutout: camera, compact: compact, homeActivity: true)
                #expect(idle.maxY == active.maxY && idle.midX == active.midX)
                #expect(idle.height == (compact ? 184 : 324) && idle == active)
                for frame in [idle, active] {
                    let layout = NotchLayout.Content(size: frame.size, compact: compact, attached: camera != nil, home: true)
                    #expect(layout.tabs == (compact ? 34 : 38) && layout.body == (compact ? 116 : 246))
                    #expect(layout.header == 0)
                }
            }
        }
    }

    @Test func homeTrayTracksTheVisibleWellOnly() {
        for width: CGFloat in [432, 520, 664] {
            for compact in [false, true] {
                let size = CGSize(width: width, height: NotchLayout.homeHeight(compact: compact, active: false))
                let home = NotchLayout.Content(size: size, compact: compact, attached: true, home: true)
                if width == 664 && !compact {
                    #expect(home.homeTray == CGRect(x: 337, y: 153, width: 287, height: 80))
                    #expect(home.shortcutHeight == 56)
                    #expect(home.columns == 4)
                } else { #expect(home.homeTray == nil) }
                #expect(NotchLayout.Content(size: size, compact: compact, attached: true).homeTray == nil)
            }
        }
    }

    @Test func videoPickerAddsOnlyItsRowAndKeepsPlaybackControlsStill() {
        for compact in [false, true] {
            func layout(_ section: String) -> NotchLayout.Content {
                let frame = NotchLayout.frame(visible: display, cutout: nil, compact: compact, section: section)
                return NotchLayout.Content(size: frame.size, compact: compact, attached: false, section: section)
            }
            let single = layout("Media")
            let many = layout(NotchLayout.mediaWithPicker)
            #expect(single.body == (compact ? 68 : 112))
            #expect(many.body == single.body + (compact ? 44 : 50))
            #expect(many.top == single.top && many.tabs == single.tabs)
            #expect(many.header == single.header && many.timeline == single.timeline)
        }
    }

    @Test func expandingSectionsKeepTheTopStripFixedAndFitTheirContent() {
        let camera = NotchLayout.cutout(screen: display, left: left, right: right, top: 32)
        for compact in [false, true] {
            for (section, minimum) in [("Entry", 88), ("Today", 80), ("Tray", 80), ("Media", 68), ("All Tools", 144)] {
                let frame = NotchLayout.frame(visible: display, cutout: camera, compact: compact, section: section)
                let content = NotchLayout.Content(size: frame.size, compact: compact, attached: true, section: section)
                #expect(frame.maxY == camera?.minY && frame.midX == display.midX)
                #expect(content.top == (compact ? 16 : 18) && content.tabs == (compact ? 34 : 38))
                #expect(content.body >= CGFloat(minimum))
                #expect(content.header + content.timeline + content.body + content.tabs + content.top + content.bottom == frame.height)
            }
        }
    }

    @Test func onlyPhysicalCutoutInterceptsEvents() {
        let gap = NotchLayout.cutout(screen: display, left: left, right: right, top: 32)
        #expect(gap == CGRect(x: -821, y: 994, width: 172, height: 32))
        #expect(NotchLayout.cutout(screen: display, left: left, right: nil, top: 32) == nil)
        #expect(NotchLayout.cutout(screen: display, left: left, right: right, top: 0) == nil)
        #expect(NotchLayout.cutout(screen: display, left: right, right: left, top: 32) == nil)
        #expect(NotchLayout.cutout(screen: display, left: left, right: right.offsetBy(dx: 2000, dy: 0), top: 32) == nil)
    }

    @Test func opensBelowCameraOrMenubarOnTheIntendedScreen() {
        let gap = NotchLayout.cutout(screen: display, left: left, right: right, top: 32)
        let full = NotchLayout.frame(visible: display, cutout: gap, compact: false)
        #expect(full.maxY == 994)
        #expect(full.midX == -735)
        #expect(display.contains(full))
        let compact = NotchLayout.frame(visible: display, cutout: gap, compact: true)
        #expect(compact.height < full.height)
        #expect(compact.maxY == full.maxY)
        let regular = CGRect(x: 500, y: -700, width: 1280, height: 720)
        let manual = NotchLayout.frame(visible: regular, cutout: nil, compact: false)
        #expect(regular.contains(manual))
        #expect(manual.midX == regular.midX)
        #expect(manual.maxY < regular.maxY)
    }

    @Test func regularAndCompactUseDistinctSizes() {
        let normal = NotchLayout.frame(visible: display, cutout: nil, compact: false)
        let compact = NotchLayout.frame(visible: display, cutout: nil, compact: true)
        #expect(normal.size == CGSize(width: 664, height: 350))
        #expect(compact.size == CGSize(width: 432, height: 268))
        #expect(normal.maxY == compact.maxY)
    }

    @Test func shortAndNarrowDisplaysKeepTheCameraJoinAndTabSpace() throws {
        let camera = CGRect(x: 40, y: 138, width: 172, height: 32)
        let visible = CGRect(x: 0, y: 20, width: 250, height: 118)
        let frame = NotchLayout.frame(visible: visible, cutout: camera, compact: false)
        #expect(frame == visible)
        #expect(frame.maxY == camera.minY)
        let layout = NotchLayout.Content(size: frame.size, compact: false, attached: true)
        #expect(layout.header == 0)
        #expect(layout.tabs == 30)
        #expect(layout.body >= 44)
        #expect(layout.columns == 1)
        #expect(NotchLayout.join(visible: visible, camera: camera, floating: true) == nil)
        #expect(NotchLayout.join(visible: visible, camera: camera, floating: false) == camera)
    }

    @Test func motionKeepsTheFullCameraWidthAtTheTopOnEveryFrame() {
        for progress: CGFloat in [-0.1, 0, 0.25, 0.8, 1, 1.07] {
            let geometry = NotchLayout.CameraShape(
                bounds: CGRect(x: 0, y: 0, width: 476, height: 274),
                neck: 179, offset: 17, progress: progress, fromActivity: true
            )
            #expect(geometry.seam == 165.5...344.5)
            #expect(geometry.top.lowerBound <= geometry.seam.lowerBound)
            #expect(geometry.top.upperBound >= geometry.seam.upperBound)
            #expect(geometry.bottom <= 274)
            if progress <= 0 { #expect(geometry.bottom == NotchLayout.activityHeight) }
        }
    }

    @Test func unnotchedScreensFollowTheirOwnMenuButtonAndRespectEdges() {
        let display = CGRect(x: 1500, y: 100, width: 1280, height: 700)
        let button = CGRect(x: 2375, y: 800, width: 30, height: 24)
        let normal = NotchLayout.frame(visible: display, cutout: nil, compact: false, button: button)
        #expect(normal.midX == button.midX)
        #expect(normal.maxY < display.maxY)
        let edge = NotchLayout.frame(visible: display, cutout: nil, compact: false, button: button.offsetBy(dx: 370, dy: 0))
        #expect(edge.maxX == display.maxX)
        let other = NotchLayout.frame(visible: display, cutout: nil, compact: true, button: button.offsetBy(dx: -1500, dy: 0))
        #expect(other.midX == display.midX)
        let above = NotchLayout.frame(visible: display, cutout: nil, compact: true, button: button.offsetBy(dx: 0, dy: 800))
        #expect(above.midX == display.midX)
    }

    @Test func islandSharesItsTopEdgeWithQuickActionsWithoutTakingMenuSpace() throws {
        for visible in [CGRect(x: -1920, y: 20, width: 1920, height: 1056),
                        CGRect(x: 300, y: -1220, width: 1281, height: 878),
                        CGRect(x: 0, y: 0, width: 408, height: 207)] {
            let island = try #require(NotchLayout.island(in: visible))
            #expect(visible.contains(island))
            #expect(visible.maxY - island.maxY == 6)
            #expect(island.size == NotchLayout.islandSize)
            for compact in [true, false] {
                let expanded = NotchLayout.frame(visible: visible, cutout: nil, compact: compact)
                #expect(island.maxY == expanded.maxY)
                #expect(abs(island.midX - expanded.midX) <= 0.5)
                #expect(expanded.contains(island))
            }
        }
        #expect(NotchLayout.island(in: .zero) == nil)
        #expect(NotchLayout.island(in: CGRect(x: 40, y: -25, width: 80, height: 900)) == nil)
        #expect(NotchLayout.island(in: CGRect(x: 20, y: 300, width: 800, height: 90)) == nil)
    }

    @Test func cameraWinsOverAnOffCentreMenuIcon() {
        let gap = NotchLayout.cutout(screen: display, left: left, right: right, top: 32)!
        let panel = NotchLayout.frame(visible: display, cutout: gap, compact: false,
                                      button: CGRect(x: -140, y: 994, width: 40, height: 32))
        #expect(panel.midX == gap.midX && panel.maxY == gap.minY)
    }
}
