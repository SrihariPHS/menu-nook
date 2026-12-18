import Testing
@testable import NookCore

struct StatusClickChoiceTests {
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
