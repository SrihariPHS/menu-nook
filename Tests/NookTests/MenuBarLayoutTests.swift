import Testing
@testable import NookCore

struct MenuBarLayoutTests {
    // [a][always ‖][b][hidden |][c] Nook
    let a = BarSlot(key: "a", minX: 900, width: 30)
    let always = BarSlot(key: "always", minX: 940, width: 14)
    let b = BarSlot(key: "b", minX: 960, width: 30)
    let hidden = BarSlot(key: "hidden", minX: 1000, width: 14)
    let c = BarSlot(key: "c", minX: 1020, width: 30)

    @Test func sectionsFollowTheDividers() {
        #expect(MenuBarLayout.section(of: a, hidden: hidden, always: always) == .alwaysHidden)
        #expect(MenuBarLayout.section(of: b, hidden: hidden, always: always) == .hidden)
        #expect(MenuBarLayout.section(of: c, hidden: hidden, always: always) == .shown)
        // No always-hidden divider: everything left of the divider is just hidden.
        #expect(MenuBarLayout.section(of: a, hidden: hidden, always: nil) == .hidden)
    }

    @Test func nothingIsHiddenUntilYouHideSomething() {
        #expect(!MenuBarLayout.hides([:]))
        #expect(!MenuBarLayout.hides(["a": .shown]))
        #expect(MenuBarLayout.hides(["a": .shown, "b": .hidden]))
        // Hiding one moves the rest out from behind the divider.
        let wanted = MenuBarLayout.settled(["a": .hidden], items: ["a", "b", "c"])
        #expect(wanted == ["a": .hidden, "b": .shown, "c": .shown])
        #expect(MenuBarLayout.moves(items: [a, b, c], hidden: hidden, always: nil, wanted: wanted, fallback: nil).map(\.key) == ["b"])
    }

    @Test func onlyIconsYouMoveChangeYourChoices() {
        let wanted: [String: BarSection] = ["a": .hidden, "b": .shown]
        // b stands left of the divider without you having put it there, and c has only just appeared.
        let before: [String: BarSection] = ["a": .hidden, "b": .hidden]
        #expect(MenuBarLayout.learned(wanted, before: before, now: ["a": .hidden, "b": .hidden, "c": .hidden]) == wanted)
        #expect(MenuBarLayout.learned(wanted, before: before, now: ["a": .shown, "b": .hidden]) == ["a": .shown, "b": .shown])
    }

    @Test func onlyMisplacedIconsMoveClosestFirst() {
        let moves = MenuBarLayout.moves(items: [a, b, c], hidden: hidden, always: always,
                                        wanted: ["a": .shown, "b": .hidden, "c": .hidden], fallback: nil)
        #expect(moves.map(\.key) == ["c", "a"])
        #expect(moves.map(\.to) == [.hidden, .shown])
    }

    @Test func newIconsFollowTheFallbackAndAlwaysHiddenNeedsItsDivider() {
        let moves = MenuBarLayout.moves(items: [a, b, c], hidden: hidden, always: nil,
                                        wanted: ["c": .alwaysHidden], fallback: .shown)
        // c wants always hidden, which is off: hidden instead. a and b are new: shown.
        #expect(Set(moves.map(\.key)) == ["a", "b", "c"])
        #expect(moves.first { $0.key == "c" }?.to == .hidden)
        #expect(MenuBarLayout.moves(items: [a], hidden: nil, always: nil, wanted: ["a": .shown], fallback: nil).isEmpty)
        #expect(MenuBarLayout.moves(items: [a], hidden: hidden, always: always, wanted: [:], fallback: nil).isEmpty)
    }

    @Test func dropPointsAndKeys() {
        #expect(MenuBarLayout.dropX(for: .hidden, hidden: hidden, always: always, nookMinX: 1060) == 997)
        #expect(MenuBarLayout.dropX(for: .alwaysHidden, hidden: hidden, always: always, nookMinX: 1060) == 937)
        #expect(MenuBarLayout.dropX(for: .shown, hidden: hidden, always: always, nookMinX: 1060) == 1057)
        #expect(MenuBarLayout.key(bundleID: "x.y", index: 0) == "x.y")
        #expect(MenuBarLayout.key(bundleID: "x.y", index: 1) == "x.y#2")
        #expect(MenuBarLayout.bundleID(ofKey: "x.y#2") == "x.y")
    }

    @Test func rehideWaitsForMenusAndThePointer() {
        #expect(!RehidePolicy.mayRehide(policy: .smart, pointerInBar: true, menuOpen: false, mouseDown: false, shownFor: 9, delay: 5))
        #expect(RehidePolicy.mayRehide(policy: .smart, pointerInBar: false, menuOpen: false, mouseDown: false, shownFor: 0, delay: 5))
        #expect(!RehidePolicy.mayRehide(policy: .smart, pointerInBar: false, menuOpen: true, mouseDown: false, shownFor: 9, delay: 5))
        #expect(!RehidePolicy.mayRehide(policy: .timed, pointerInBar: false, menuOpen: false, mouseDown: false, shownFor: 2, delay: 5))
        #expect(RehidePolicy.mayRehide(policy: .timed, pointerInBar: false, menuOpen: false, mouseDown: false, shownFor: 6, delay: 5))
        #expect(!RehidePolicy.mayRehide(policy: .manual, pointerInBar: false, menuOpen: false, mouseDown: false, shownFor: 99, delay: 5))
    }
}
