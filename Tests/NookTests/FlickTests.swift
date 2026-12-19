import Foundation
import NookCore
import Testing

@Suite struct FlickTests {
    private func state(_ json: String) throws -> FlickState {
        FlickState(try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]))
    }

    @Test func readsWhatFlickSends() throws {
        let s = try state(#"{"phase":"Opening Mail","busy":true,"started":1000.5,"queue":2,"models":[{"id":"a","name":"A"},{"id":"b"}],"new":"later"}"#)
        #expect(s.phase == "Opening Mail" && s.busy && s.working && s.active && s.queue == 2)
        #expect(s.started == Date(timeIntervalSince1970: 1000.5) && s.callStarted == nil)
        #expect(s.models == [.init(id: "a", name: "A")])
        #expect(s.voiceUnmute && s.tuck && !s.call)
    }

    @Test func nothingSentIsIdle() {
        #expect(FlickState([:]) == FlickState())
        #expect(!FlickState([:]).active)
    }

    @Test func permissionNeedsItsKey() throws {
        #expect(try state(#"{"access":"Allow Flick to use Mail?"}"#).access.isEmpty)
        #expect(try state(#"{"access":"Allow Flick to use Mail?","accessKey":"7"}"#).active)
    }

    @Test func wordsTypedSinceAreKept() throws {
        let sent = try state(#"{"draft":"","draftNumber":4}"#)
        #expect(sent.box(holding: "open mail", number: 4) == "")
        #expect(sent.box(holding: "open mail and", number: 5) == nil)
        #expect(sent.box(holding: "", number: 4) == nil)
        #expect(try state(#"{"draft":"try again","draftNumber":4}"#).box(holding: "", number: 4) == "try again")
    }

    @Test func linesArriveInPieces() {
        var r = LineReader(limit: 8)
        #expect(r.add(Data("ab".utf8)) == [])
        #expect(r.add(Data("c\n\nde\nf".utf8)) == [Data("abc".utf8), Data("de".utf8)])
        #expect(r.add(Data("g\n".utf8)) == [Data("fg".utf8)])
        #expect(r.add(Data("123456789".utf8)) == nil)
    }
}
