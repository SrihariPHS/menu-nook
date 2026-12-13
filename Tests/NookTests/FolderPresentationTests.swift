import Foundation
import Testing
@testable import NookCore

struct FolderPresentationTests {
    @Test func physicalSeamUsesCapturedCutoutOnOffsetDisplay() {
        let visible = CGRect(x: -1600, y: 220, width: 1600, height: 960)
        let cutout = CGRect(x: -867, y: 1180, width: 174, height: 36)
        let frame = FolderPresentation.frame(size: CGSize(width: 440, height: 300), visible: visible, connection: cutout)
        #expect(frame.midX == cutout.midX)
        #expect(frame.maxY == cutout.minY)
    }

    @Test func floatingFolderStartsBelowMenuBar() {
        let visible = CGRect(x: 1728, y: -120, width: 1920, height: 1052)
        let frame = FolderPresentation.frame(size: CGSize(width: 440, height: 300), visible: visible, connection: nil)
        #expect(frame.midX == visible.midX)
        #expect(frame.maxY == visible.maxY - 8)
    }

    @Test func quickActionsDefaultAndSavedClickChoicesKeepTheirAlternates() {
        #expect(StatusClickChoice(stored: nil).action(hiding: false) == .quick)
        #expect(StatusClickChoice(stored: nil).action(hiding: true, shift: true) == .folder)
        #expect(StatusClickChoice(stored: "both").action(hiding: true) == .folder)
        #expect(StatusClickChoice(stored: "folder").action(hiding: true, shift: true) == .quick)
        #expect(StatusClickChoice(stored: "icons").action(hiding: false) == .folder)
        #expect(StatusClickChoice(stored: "icons").action(hiding: true) == .icons)
        #expect(StatusClickChoice(stored: "quick").action(hiding: true, shift: true, option: true) == .allIcons)
    }
}
