import Foundation
import NookCore
import Testing

@Suite struct FlickTests {
    @Test func connectedIsOnlySaidOnceTheyHaveSpoken() {
        let shown = [FlickStage.missing, .off, .opening, .old, .stuck, .asking, .refused, .on].map { FlickConnectionState($0, settingUp: false) }
        #expect(shown == [.closed, .closed, .opening, .old, .stuck, .waiting, .refused, .on])
        #expect(FlickConnectionState(.opening, settingUp: true) == .waiting)
    }

    @Test func aSlowStartIsWaitedForAndAnOldOneIsnt() {
        #expect(FlickReach.wait(after: 0, outdated: false) == 0.15 && FlickReach.wait(after: 7, outdated: false) == nil)
        #expect((0..<7).compactMap { FlickReach.wait(after: $0, outdated: false) }.reduce(0, +) > 12)
        #expect(FlickReach.wait(after: 4, outdated: true) != nil && FlickReach.wait(after: 5, outdated: true) == nil)
    }

    @Test func anOlderFlickIsKnownByItsVersion() {
        #expect(FlickReach.outdated(nil, than: "1.0.0") && FlickReach.outdated("0.9.9", than: "1.0") && FlickReach.outdated("1.9", than: "1.10"))
        #expect(!FlickReach.outdated("1.0.0", than: "1.0") && !FlickReach.outdated("1.1", than: "1.0.9") && !FlickReach.outdated(nil, than: nil))
    }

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

    @Test func theRowIsReadInOrder() throws {
        let s = try state(#"{"title":"Working…","note":"Added · up next","words":"","row":[{"id":"a","hue":2,"working":true,"alert":true},{"id":"b","open":true},{"id":"c","hue":9,"call":true},{"title":"no id"}]}"#)
        #expect(s.several && s.before.map(\.id) == ["a"] && s.after.map(\.id) == ["c"] && s.hue == 0)
        #expect(s.before[0].asks && s.after[0].hue == 4)
        #expect(s.title == "Working…" && s.note == "Added · up next")
        // Another one still at work keeps the pill out.
        #expect(!s.underway && s.active)
    }

    /// Windows can't do everything a Mac can yet, and says so.
    @Test func whatItLacksIsntOffered() throws {
        #expect(try state(#"{"title":"Ready","lacks":["capture","pin"]}"#).lacks == ["capture", "pin"])
        #expect(try state(#"{"title":"Ready"}"#).lacks.isEmpty)
    }

    @Test func anOlderFlickStillReads() throws {
        let busy = try state(#"{"phase":"Opening Mail","busy":true,"question":"open mail","ready":true}"#)
        #expect(!busy.knowsRow && busy.title == "Working…" && busy.words.isEmpty && !busy.takes)
        let done = try state(#"{"answer":"Opened Mail.","question":"open mail","ready":true,"canSubmit":true}"#)
        #expect(done.title == "Done" && done.words == "Opened Mail." && done.note == "open mail" && done.takes)
        #expect(try state(#"{"access":"Use Mail?","accessKey":"1"}"#).title == "Needs approval")
        #expect(try state(#"{"title":"Working…","busy":true,"row":[{"id":"a","open":true}]}"#).takes)
    }

    @Test func permissionNeedsItsKey() throws {
        #expect(try state(#"{"access":"Allow Flick to use Mail?"}"#).access.isEmpty)
        #expect(try state(#"{"access":"Allow Flick to use Mail?","accessKey":"7"}"#).active)
        #expect(try state(#"{"access":"Allow Flick to use Mail?","accessKey":"7"}"#).accessLines.isEmpty)
        #expect(try state(#"{"access":"Move 2 copies?","accessKey":"7","accessLines":["a.jpg","b.jpg"]}"#).accessLines == ["a.jpg", "b.jpg"])
        #expect(try state(#"{"accessLines":["a.jpg"]}"#).accessLines.isEmpty)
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

    @Test func takesFlickInOnlyWhenPushedIntoTheNotch() {
        // A 1512 × 982 screen with a 185-wide camera and a 37-point menu bar.
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 945), camera = CGRect(x: 663, y: 945, width: 185, height: 37)
        let home = CGRect(x: 513, y: 869, width: 486, height: 76)
        func push(to after: CGRect, pointer: CGPoint, from before: CGRect = CGRect(x: 500, y: 600, width: 486, height: 76)) -> Bool {
            FlickDocking.pushedIn(before: before, after: after, pointer: pointer, visible: visible, camera: camera)
        }
        // Up against the menu bar with the pointer in it, or the window over it.
        #expect(push(to: home, pointer: CGPoint(x: 760, y: 960)))
        #expect(push(to: CGRect(x: 520, y: 900, width: 486, height: 76), pointer: CGPoint(x: 760, y: 940)))
        // Not moved: a click on it where it always sits.
        #expect(!push(to: home, pointer: CGPoint(x: 760, y: 960), from: home))
        // Let go under the menu bar, far to the side, or a small window.
        #expect(!push(to: CGRect(x: 513, y: 700, width: 486, height: 76), pointer: CGPoint(x: 760, y: 740)))
        #expect(!push(to: CGRect(x: 1020, y: 869, width: 486, height: 76), pointer: CGPoint(x: 1260, y: 960)))
        #expect(!push(to: CGRect(x: 700, y: 900, width: 120, height: 76), pointer: CGPoint(x: 760, y: 960)))
        #expect(FlickDocking.pulledOut(90) && !FlickDocking.pulledOut(30) && !FlickDocking.pulledOut(-80))
    }
}
