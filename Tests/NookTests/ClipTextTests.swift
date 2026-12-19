import Foundation
import Testing
@testable import NookCore

struct ClipTextTests {
    @Test func styles() {
        #expect(TextStyle.upper.apply("a b") == "A B" && TextStyle.lower.apply("A B") == "a b")
        #expect(TextStyle.title.apply("don’t ask  NASA") == "Don’t Ask  NASA")
        #expect(TextStyle.line.apply("one\n  two\tthree ") == "one two three")
    }
    @Test func picturesAndApps() throws {
        let now = TimeInputTests.now
        var picture = Clip(image: "a.png", app: "Preview", bundle: "p", at: now + 2); picture.words = "Invoice 42"
        let h = ClipHistory(clips: [picture, Clip(text: "second", app: "Notes", bundle: "n", at: now + 1), Clip(text: "first", app: "Notes", bundle: "n", at: now)])
        #expect(h.matching("invoice").map(\.id) == [picture.id])
        #expect(h.apps.map(\.bundle) == ["n", "p"])
        #expect(h.joined(Set(h.clips.map(\.id))) == "first\nsecond\nInvoice 42")
        #expect(h.joined([]) == nil)
        // Histories saved before pictures were read still open.
        let old = #"{"clips":[{"id":"7C5C8A2E-3E4E-4C0E-9A63-0B8B6C3D1C11","text":"x","first":0,"last":0,"count":1,"pinned":false}]}"#
        #expect(try JSONDecoder().decode(ClipHistory.self, from: Data(old.utf8)).clips[0].words == nil)
    }
}
