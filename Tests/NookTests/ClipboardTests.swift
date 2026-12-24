import Foundation
import Testing
@testable import NookCore

struct ClipboardTests {
    let t0 = Date(timeIntervalSince1970: 1_000)

    @Test func repeatsMoveToTopAndCount() {
        var h = ClipHistory()
        h.add(Clip(text: "a", app: "Safari", at: t0), keep: 10)
        h.add(Clip(text: "b", at: t0), keep: 10)
        h.add(Clip(text: "a", app: "Notes", at: t0.addingTimeInterval(5)), keep: 10)
        #expect(h.clips.map(\.text) == ["a", "b"])
        #expect(h.clips[0].count == 2)
        #expect(h.clips[0].app == "Safari")
        #expect(h.clips[0].last == t0.addingTimeInterval(5))
    }

    @Test func oldestUnpinnedGoFirstAndPinnedLead() {
        var h = ClipHistory()
        h.add(Clip(text: "old", at: t0), keep: 2)
        h.clips[0].pinned = true
        h.add(Clip(text: "x", at: t0), keep: 2)
        let dropped = h.add(Clip(text: "y", at: t0), keep: 2)
        #expect(dropped.map(\.text) == ["x"])
        #expect(h.ordered.map(\.text) == ["old", "y"])
        #expect(h.matching("Y").map(\.text) == ["y"])
        #expect(Clip(text: "one\ntwo", at: t0).title == "one ⏎ two")
    }

    @Test func missedCopiesGoInAtTheirOwnTime() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        var h = ClipHistory()
        h.add(Clip(text: "old", at: now), keep: 10); h.add(Clip(text: "new", at: now + 100), keep: 10)
        #expect(h.insert(Clip(text: "between", app: "MacBook Air", at: now + 50), keep: 10).isEmpty)
        #expect(h.clips.map(\.text) == ["new", "between", "old"])
        // Here already: neither moved nor counted again.
        let before = h
        h.insert(Clip(text: "old", app: "MacBook Air", at: now + 60), keep: 10)
        #expect(h == before)
        // Full: the oldest goes, which can be the one that came late.
        #expect(h.insert(Clip(text: "oldest", at: now - 50), keep: 3).map(\.text) == ["oldest"])
        #expect(h.clips.count == 3)
    }
}
