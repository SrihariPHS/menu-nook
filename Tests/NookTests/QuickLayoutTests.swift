import Foundation
import Testing
@testable import NookCore

struct QuickLayoutTests {
    let ids = Set(QuickLayout.home + QuickLayout.extras)

    @Test func fixedSlotsSurviveBadDefaultsAndMissingApps() {
        #expect(QuickLayout.row("", available: ids) == QuickLayout.home)
        #expect(QuickLayout.row("timer,missing,feeds,,timer", available: ids) == ["timer", "float", "feeds", "book", "folder"])
        let apps = ids.union(["app.abc"])
        #expect(QuickLayout.row("folder,app.abc,feeds,book,timer", available: apps)[1] == "app.abc")
        #expect(QuickLayout.row("folder,app.abc,feeds,book,timer", available: ids) == QuickLayout.home)
        #expect(QuickLayout.row("folder,app.abc,feeds,book,timer", available: ["plan", "timer"]) == ["plan", "timer"])
        #expect(QuickLayout.row(QuickLayout.defaults, available: []).isEmpty)
    }

    @Test func choosingAnExistingToolSwapsItAndPreservesTheOthers() {
        let swapped = QuickLayout.replacing(QuickLayout.home, at: 0, with: "timer")
        #expect(swapped == "timer,float,feeds,book,folder")
        #expect(QuickLayout.replacing(QuickLayout.home, at: 2, with: "plan") == "folder,float,plan,book,timer")
        #expect(QuickLayout.replacing(QuickLayout.home, at: 12, with: "plan") == QuickLayout.defaults)
        #expect(QuickLayout.replacing(QuickLayout.home, at: 2, with: "plan,apps") == QuickLayout.defaults)
    }

    @Test func directoryIncludesEveryRegisteredToolAndGatesSavedAppTiles() {
        let registered = ["timer", "mirror", "inbox", "minicast", "awake", "menubar", "apps", "stats", "new-tool"]
        let enabled: Set<String> = ["timer", "inbox", "awake", "menubar", "new-tool"]
        let off = QuickLayout.directory(registered: registered, enabled: enabled, apps: ["app.saved"])
        #expect(off == ["folder", "timer", "inbox", "awake", "menubar", "new-tool", "mirror", "minicast", "apps", "stats"])
        let on = QuickLayout.directory(registered: registered, enabled: enabled.union(["apps"]), apps: ["app.saved"])
        #expect(on == ["folder", "timer", "inbox", "awake", "menubar", "apps", "new-tool", "app.saved", "mirror", "minicast", "stats"])
    }

    @Test func arrowsReachOverflowWithoutLosingHomeWrap() {
        let tools = ["folder", "timer", "book", "awake", "minicast", "stats", "apps", "app.saved"]
        #expect(QuickLayout.next(in: tools, after: "folder", direction: .left, columns: 5) == "app.saved")
        #expect(QuickLayout.next(in: tools, after: "book", direction: .down, columns: 3) == "stats")
        #expect(QuickLayout.next(in: tools, after: "stats", direction: .down, columns: 3) == "app.saved")
        #expect(QuickLayout.next(in: tools, after: "app.saved", direction: .right, columns: 3) == "folder")
        #expect(QuickLayout.next(in: tools, after: "removed", direction: .right, columns: 3) == "folder")
        #expect(QuickLayout.next(in: [], after: nil, direction: .down, columns: 3) == nil)
    }

    @Test func editingOneSlotPreservesAnUnavailableAppInAnother() {
        let saved = "folder,app.saved,feeds,book,timer"
        #expect(QuickLayout.replacing(saved, available: ids, at: 2, with: "plan") == "folder,app.saved,plan,book,timer")
        #expect(QuickLayout.replacing(saved, available: ids, at: 1, with: "plan") == "folder,plan,feeds,book,timer")
        #expect(QuickLayout.replacing(saved, available: ids, at: 0, with: "float") == "float,folder,feeds,book,timer")
    }

    @Test func toolSearchUsesLabelsAndAliasesWithoutChangingOrder() {
        let tools = ["timer", "inbox", "minicast", "app.123", "float"]
        let names = ["app.123": "Café", "timer": "Timer", "inbox": "Inbox"]
        func find(_ text: String) -> [String] { QuickLayout.matches(text, ids: tools, names: names) }
        #expect(find("   ") == tools)
        #expect(find("PHONE tandem") == ["minicast"])
        #expect(find("mail") == ["inbox"])
        #expect(find("YouTube") == ["float"])
        #expect(find("cafe") == ["app.123"])
        #expect(find("123").isEmpty)
        #expect(QuickLayout.matches("x", ids: ["inbox", "feeds"], names: ["inbox": "Inbox", "feeds": "X"]) == ["feeds", "inbox"])
    }

    @Test func trayRetainsOnlyLocalReferencesAndDeduplicates() throws {
        let a = URL(fileURLWithPath: "/tmp/Nook/reference.pdf")
        let b = URL(fileURLWithPath: "/tmp/Nook/another.pdf")
        let c = URL(fileURLWithPath: "/tmp/Nook/folder/../reference.pdf")
        var tray = FileTray()
        tray.add([a, b, c, try #require(URL(string: "https://example.org"))])
        #expect(tray.files == [a, b])
        tray.add([b])
        #expect(tray.files == [b, a])
        tray.remove(c)
        #expect(tray.files == [b])
        tray.clear()
        #expect(tray.files.isEmpty)
    }

    @Test func trayKeepsSelectionAcrossDropsAndMovesToANeighborAfterRemoval() {
        let a = URL(fileURLWithPath: "/tmp/Nook/a")
        let b = URL(fileURLWithPath: "/tmp/Nook/b")
        let c = URL(fileURLWithPath: "/tmp/Nook/c")
        var tray = FileTray()

        tray.add([a, b])
        #expect(tray.selected == a)
        tray.moveSelection(by: -1)
        #expect(tray.selected == b)
        tray.add([c, b])
        #expect(tray.files == [c, b, a])
        #expect(tray.selected == b)

        tray.remove(b)
        #expect(tray.selected == a)
        tray.remove(a)
        #expect(tray.selected == c)
        tray.undoRemoval()
        #expect(tray.files == [c, a])
        #expect(tray.selected == a)
        #expect(!tray.canUndoRemoval)
    }

    @Test func trayUndoRestoresAnItemInPlaceAfterANewDrop() {
        let a = URL(fileURLWithPath: "/tmp/Nook/a")
        let b = URL(fileURLWithPath: "/tmp/Nook/b")
        let c = URL(fileURLWithPath: "/tmp/Nook/c")
        let d = URL(fileURLWithPath: "/tmp/Nook/d")
        var tray = FileTray()

        tray.add([a, b, c])
        tray.select(b)
        tray.remove(b)
        tray.add([d])
        #expect(tray.selected == c)
        tray.undoRemoval()
        #expect(tray.files == [d, a, b, c])
        #expect(tray.selected == b)
    }

    @Test func trayUndoClearKeepsNewDropsAndSkipsReferencesAlreadyReadded() {
        let a = URL(fileURLWithPath: "/tmp/Nook/a")
        let b = URL(fileURLWithPath: "/tmp/Nook/b")
        let c = URL(fileURLWithPath: "/tmp/Nook/c")
        var tray = FileTray()

        tray.add([a, b])
        tray.select(b)
        tray.clear()
        tray.clear()
        #expect(tray.selected == nil)
        #expect(tray.canUndoRemoval)
        tray.add([c, a])
        tray.undoRemoval()
        #expect(tray.files == [c, a, b])
        #expect(tray.selected == b)

        tray.remove(b)
        tray.add([b])
        #expect(!tray.canUndoRemoval)
        let files = tray.files
        tray.undoRemoval()
        #expect(tray.files == files)
    }

}

struct NotchSwipeTests {
    @Test func onePagePerGesture() {
        var swipe = NotchSwipe()
        #expect(swipe.consume(x: -23, y: 2) == nil)
        #expect(swipe.consume(x: -20, y: 1) == 1)
        #expect(swipe.consume(x: -100, y: 0) == nil)
        #expect(swipe.consume(x: 160, y: 0) == nil)
        swipe = NotchSwipe()
        #expect(swipe.consume(x: 40, y: 4) == -1)
    }

    @Test func verticalScrollNeverChangesPages() {
        var swipe = NotchSwipe()
        #expect(swipe.consume(x: 5, y: 12) == nil)
        #expect(swipe.consume(x: 70, y: 1) == nil)
    }
}
