import Foundation
import Testing
@testable import NookCore

struct FileTrayTests {
    @Test func trayRestoresOnlyCurrentReferencesAndSelection() throws {
        var tray = FileTray()
        let files = ["a", "b", "c"].map { URL(fileURLWithPath: "/tmp/" + $0) }
        tray.add(files)
        tray.select(files[1])
        tray.remove(files[2])
        func reload() throws -> FileTray {
            try JSONDecoder().decode(FileTray.self, from: JSONEncoder().encode(tray))
        }
        let restored = try reload()
        #expect(restored.files == Array(files.prefix(2)))
        #expect(restored.selected == files[1])
        #expect(!restored.canUndoRemoval)
        tray.clear()
        #expect(try reload().files.isEmpty)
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

@Test func sharingDoesNotOverwriteOrMoveTheOriginal() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let folder = root.appendingPathComponent("Shared")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let file = root.appendingPathComponent("Paper.pdf")
    try Data([1]).write(to: file)
    try SharedTray.copy(file, into: folder)
    try Data([2]).write(to: file)
    #expect(throws: Error.self) { try SharedTray.copy(file, into: folder) }
    #expect(try Data(contentsOf: file) == Data([2]))
    #expect(try Data(contentsOf: folder.appendingPathComponent("Paper.pdf")) == Data([1]))
    #expect(try fm.contentsOfDirectory(atPath: folder.path) == ["Paper.pdf"])
    let link = root.appendingPathComponent("Link")
    try fm.createSymbolicLink(at: link, withDestinationURL: file)
    #expect(throws: Error.self) { try SharedTray.copy(link, into: folder) }
    #expect(throws: Error.self) { try SharedTray.copy(file, into: root.appendingPathComponent("offline")) }
}
