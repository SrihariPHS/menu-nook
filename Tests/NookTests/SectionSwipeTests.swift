import Testing
import NookCore

@Test func swipeAcquiresAfterNeutralStartAndAllowsReversal() {
    var swipe = SectionSwipe()
    swipe.move(x: 0, y: 0)
    swipe.move(x: -8, y: 2)
    #expect(swipe.horizontal && swipe.step == 0)
    swipe.move(x: -26, y: 0)
    #expect(swipe.step == 1)
    swipe.move(x: 30, y: 1)
    #expect(swipe.step == 0)
    swipe.move(x: 44, y: 0)
    #expect(swipe.step == -1)
}

@Test func verticalListScrollingCannotSwitchSection() {
    var swipe = SectionSwipe()
    swipe.move(x: 1, y: 7)
    swipe.move(x: -66, y: 4)
    #expect(!swipe.horizontal && swipe.step == 0)
}
