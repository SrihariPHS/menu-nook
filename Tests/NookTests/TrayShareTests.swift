import Foundation
import NookCore
import Testing

/// Plays the shelf on the other end: what ClipSync does with what it is told.
private final class Desk {
    var tray = FileTray(), share = TrayShare(), me: String
    let folder: String
    unowned let shelf: Shelf
    init(_ name: String, _ shelf: Shelf) { (me, folder, self.shelf) = (name, "/sync/\(name)/shelf", shelf) }

    /// Until there is nothing left to do. Never more than a few goes.
    func settle() -> Int {
        for turn in 0..<6 {
            let s = share.sync(files: tray.files, shelf: shelf.seen(by: self), me: me, folder: folder)
            if s.isEmpty { return turn }
            s.drop.forEach { tray.remove($0) }
            tray.add(s.show)
            for p in s.put { if p.hasSuffix(".folder") { share.refuse(p, "Only files") } else { shelf.add(p, from: me) } }
            s.takeOff.forEach { shelf.items.removeValue(forKey: $0) }
            for id in s.bringBack { if let old = shelf.gone[id] { shelf.add(old.name, from: old.from, source: old.source) } }
        }
        return 99
    }
    var names: [String] { tray.files.map(\.lastPathComponent).sorted() }
}
private final class Shelf {
    struct One { let name: String, from: String, source: String }
    var items: [String: One] = [:] { willSet { gone.merge(items) { $1 } } }
    var gone: [String: One] = [:], made = 0
    func add(_ path: String, from: String, source: String? = nil) {
        made += 1
        items["id\(made)"] = One(name: (path as NSString).lastPathComponent, from: from, source: source ?? path)
    }
    func seen(by d: Desk) -> [ShelfFile] {
        items.sorted { $0.key < $1.key }.compactMap { id, one in
            ShelfFile(["id": id, "name": one.name, "from": one.from, "size": 5, "got": 5, "here": true, "mine": one.from == d.me,
                       "path": "\(d.folder)/\(id)/\(one.name)", "source": one.from == d.me ? one.source : ""])
        }
    }
}

@Suite struct TrayShareTests {
    private let shelf = Shelf()
    private func file(_ name: String) -> URL { URL(fileURLWithPath: "/Users/me/\(name)") }

    @Test func aFileReachesTheOtherAndGoesFromBoth() {
        let a = Desk("a", shelf), b = Desk("b", shelf)
        a.tray.add([file("plan.pdf")])
        #expect(a.settle() == 1 && b.settle() == 1)
        #expect(a.tray.files == [file("plan.pdf")], "the original is shown, not the copy")
        #expect(b.names == ["plan.pdf"])
        // Nothing left to say.
        #expect(a.settle() == 0 && b.settle() == 0 && shelf.items.count == 1)
        b.tray.clear()
        _ = b.settle(); _ = a.settle()
        #expect(a.tray.files.isEmpty && shelf.items.isEmpty)
    }

    @Test func undoBringsItBackEverywhere() {
        let a = Desk("a", shelf), b = Desk("b", shelf)
        a.tray.add([file("one"), file("two")])
        _ = a.settle(); _ = b.settle()
        // Its own copy went with it, so this has to come back from ClipSync.
        b.tray.remove(b.tray.files.first { $0.lastPathComponent == "one" }!)
        _ = b.settle(); _ = a.settle()
        #expect(a.names == ["two"])
        b.tray.undoRemoval()
        #expect(b.settle() < 5 && a.settle() < 5)
        #expect(a.names == ["one", "two"] && b.names == ["one", "two"])
        // The original is still where it was, so this just goes on again.
        a.tray.remove(file("two")); _ = a.settle(); _ = b.settle()
        a.tray.undoRemoval(); _ = a.settle(); _ = b.settle()
        #expect(a.names == ["one", "two"] && b.names == ["one", "two"])
    }

    @Test func whatHappenedWhileAwayIsCaughtUp() throws {
        let a = Desk("a", shelf), b = Desk("b", shelf)
        a.tray.add([file("old"), file("kept")])
        _ = a.settle(); _ = b.settle()
        // Nook closed, opened again, with one taken out and one put in before ClipSync answered.
        b.share = try JSONDecoder().decode(TrayShare.self, from: JSONEncoder().encode(b.share))
        b.tray.remove(b.tray.files.first { $0.lastPathComponent == "old" }!)
        b.tray.add([file("new")])
        _ = b.settle(); _ = a.settle()
        #expect(a.names == ["kept", "new"] && b.names == ["kept", "new"])
    }

    @Test func aRemovalIsAskedForUntilItIsDone() {
        var share = TrayShare(), tray = [file("x")]
        let item = ShelfFile(["id": "1", "name": "x", "source": "/Users/me/x", "here": true, "path": "/s/1/x"])!
        #expect(share.sync(files: tray, shelf: [item], me: "a", folder: "/s").isEmpty)
        tray = []
        for _ in 0..<3 { #expect(share.sync(files: tray, shelf: [item], me: "a", folder: "/s").takeOff == ["1"]) }
        #expect(share.sync(files: tray, shelf: [], me: "a", folder: "/s").isEmpty)
    }

    @Test func joiningOthersDoesNotEmptyTheTray() {
        let a = Desk("a", shelf), b = Desk("b", shelf)
        a.tray.add([file("mine")]); b.tray.add([file("theirs")])
        _ = a.settle(); _ = b.settle(); _ = a.settle()
        #expect(a.names == ["mine", "theirs"])
        // Joined to another computer: a new name here, and an empty shelf.
        let other = Shelf(), joined = Desk("a2", other)
        (joined.tray, joined.share) = (a.tray, a.share)
        let steps = joined.share.sync(files: joined.tray.files, shelf: [], me: "a2", folder: a.folder)
        #expect(steps.put == [file("mine").path], "its own files go to the new ones")
        #expect(steps.drop.map(\.lastPathComponent) == ["theirs"], "the others' copies are gone")
    }

    @Test func whatCannotBeSharedStaysHere() {
        let a = Desk("a", shelf)
        a.tray.add([file("photos.folder"), file("ok")])
        _ = a.settle()
        #expect(a.names == ["ok", "photos.folder"] && shelf.items.count == 1)
        #expect(a.share.refused[file("photos.folder").path] == "Only files")
        #expect(a.settle() == 0)
        a.share.rest()
        #expect(a.share.sync(files: a.tray.files, shelf: shelf.seen(by: a), me: "a", folder: a.folder).put == [file("photos.folder").path])
    }

    @Test func aFileOnItsWayIsNotShownAsHere() {
        var share = TrayShare()
        let coming = ShelfFile(["id": "1", "name": "film.mov", "size": 200, "got": 50])!
        #expect(coming.part == 0.25)
        #expect(share.sync(files: [], shelf: [coming], me: "a", folder: "/s").isEmpty)
    }
}
