import Foundation
import Testing
@testable import NookCore

@Suite struct ShelfTests {
    func library(_ n: Int) -> BookState {
        var s = BookState()
        for i in 0..<n {
            s.records.append(BookRecord(title: "Book \(i)", path: "/b\(i).pdf", pageCount: 10,
                                        lastOpened: Date(timeIntervalSince1970: Double(1000 + i))))
        }
        s.currentID = s.records.first?.id
        return s
    }

    @Test func startsAsRecentBooks() {
        let s = library(8)
        #expect(s.shelfIDs.count == 6)
        #expect(s.shelfIDs.first == s.records[7].id) // most recent first
    }

    @Test func stepsWrapRound() {
        var s = library(3)
        s.shelf = s.records.map(\.id)
        #expect(s.stepped(1) == s.records[1].id)
        #expect(s.stepped(-1) == s.records[2].id)
        s.currentID = s.records[2].id
        #expect(s.stepped(1) == s.records[0].id)
        #expect(library(1).stepped(1) == nil)
    }

    @Test func stepsEnterAtShelfBoundaryWhenNoBookIsSelected() {
        var s = library(3)
        s.shelf = s.records.map(\.id)
        s.currentID = nil
        #expect(s.stepped(1) == s.records[0].id)
        #expect(s.stepped(-1) == s.records[2].id)
    }

    @Test func fullShelfDropsTheLongestUnopenedButNeverTheCurrent() {
        var s = library(7)
        s.shelf = Array(s.records.prefix(6).map(\.id))
        s.currentID = s.records[0].id // the oldest, but being read
        s.shelve(s.records[6].id)
        #expect(s.shelfIDs.count == 6)
        #expect(s.shelfIDs.contains(s.records[0].id))
        #expect(!s.shelfIDs.contains(s.records[1].id))
        #expect(s.shelfIDs[1] == s.records[6].id) // takes its place, order kept
    }

    @Test func reorderAndRemove() {
        var s = library(3)
        s.shelf = s.records.map(\.id)
        s.move(s.records[2].id, to: 0)
        #expect(s.shelfIDs == [s.records[2].id, s.records[0].id, s.records[1].id])
        s.unshelve(s.records[0].id)
        #expect(s.shelfIDs == [s.records[2].id, s.records[1].id])
        let gone = s.records[1].id, kept = s.records[2].id
        s.records.removeAll { $0.id == gone }
        #expect(s.shelfIDs == [kept]) // gone from the library, gone from the shelf
    }

    @Test func oldFilesDecode() throws {
        let json = #"{"records":[],"locked":false}"#
        let s = try JSONDecoder().decode(BookState.self, from: Data(json.utf8))
        #expect(s.shelf == nil)
    }

    @Test func movingOntoAnotherRowOnlyChangesShelfOrder() {
        var s = library(3)
        s.shelf = s.records.map(\.id)
        s.records[0].pageIndex = 6
        s.records[0].pointY = 200
        let records = s.records
        let selected = s.currentID
        s.move(records[0].id, to: 2)
        #expect(s.shelfIDs == [records[1].id, records[2].id, records[0].id])
        s.move(UUID(), to: 1)
        #expect(s.shelfIDs == [records[1].id, records[2].id, records[0].id])
        #expect(s.records == records)
        #expect(s.currentID == selected)
    }
}
