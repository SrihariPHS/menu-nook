import Foundation
import Testing
@testable import NookCore

@Suite struct ShelfStripTests {
    let ids = (0..<4).map { _ in UUID() }

    func strip(at index: Int) -> ShelfStrip {
        var s = ShelfStrip()
        s.land(on: ids[index], in: ids)
        return s
    }

    @Test func firstBookLandsInPlace() {
        let s = strip(at: 2)
        #expect(s.slot == 0)
        #expect(s.id(at: 0, in: ids) == ids[2])
        #expect(s.id(at: 1, in: ids) == ids[3])
        #expect(s.id(at: -1, in: ids) == ids[1])
        #expect(s.id(at: 2, in: ids) == ids[0]) // wraps
    }

    @Test func stepsTravelTheWayAsked() {
        var s = strip(at: 3)
        #expect(s.land(on: ids[0], in: ids, direction: 1) == 1)   // wraps forwards, not back three
        #expect(s.land(on: ids[3], in: ids, direction: -1) == -1)
        #expect(s.land(on: ids[1], in: ids, direction: -1) == -2)
        #expect(s.id(at: s.slot, in: ids) == ids[1])
    }

    @Test func quickRunsKeepCounting() {
        var s = strip(at: 0)
        for k in 1...9 { s.land(on: ids[k % 4], in: ids, direction: 1) }
        #expect(s.slot == 9)
        #expect(s.id(at: s.slot, in: ids) == ids[1])
        #expect(s.id(at: s.slot - 1, in: ids) == ids[0]) // the book that just left is still beside it
        #expect(s.window(at: 6.4) == 5...7) // the spring can still be crossing slot six
    }

    @Test func jumpsTakeTheShortWay() {
        var s = strip(at: 0)
        #expect(s.land(on: ids[3], in: ids) == -1)
        #expect(s.land(on: ids[1], in: ids) == 2) // a tie goes forwards
        #expect(s.land(on: ids[1], in: ids) == 0)
    }

    @Test func reorderingKeepsTheShownBook() {
        let s = strip(at: 1)
        let reordered = [ids[1], ids[3], ids[0], ids[2]]
        #expect(s.id(at: 0, in: reordered) == ids[1])
        #expect(s.id(at: 1, in: reordered) == ids[3])
        #expect(s.id(at: 0, in: [ids[0], ids[2]]) == nil) // shown book left the shelf
    }

    @Test func bookOffTheShelfReplacesInPlace() {
        var s = strip(at: 1)
        let stranger = UUID()
        #expect(s.land(on: stranger, in: ids, direction: 1) == 0)
        #expect(s.shown == stranger)
        #expect(s.land(on: ids[2], in: ids, direction: 1) == 0)
        #expect(s.shown == ids[2])
    }

    @Test func followsInputExactlyBeforeResistance() {
        #expect(ShelfStrip.follow(4, width: 100) == 4)
        #expect(ShelfStrip.follow(-50, width: 100) == -50)
        #expect(ShelfStrip.follow(-500, width: 100) > -88)
        #expect(ShelfStrip.follow(80, width: 100) > ShelfStrip.follow(60, width: 100))
        #expect(ShelfStrip.follow(10, width: 0) == 0)
    }

    @Test func releaseMovesFromDragTowardTheAlreadyVisibleBook() {
        let original = strip(at: 3)
        let position = original.position(drag: -42, width: 100)
        let target = original.landing(on: ids[0], in: ids, direction: 1)
        #expect(position == 0.42)
        #expect(original.window(at: position).contains(target.slot))
        #expect(original.id(at: target.slot, in: ids) == target.id(at: target.slot, in: ids))
        #expect(target.position(drag: 0, width: 100) == 1)
    }
}
