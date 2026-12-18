import NookCore
import Testing

@Test func dialLabelsNeverCrowd() {
    let labelled = DialScale.minutes.enumerated().filter { DialScale.labelled($0.element) }
    #expect(labelled.map(\.element) == [5, 15, 30, 45, 60, 90, 120, 150, 180])
    // At 17 pt a stop, two numbers need at least two stops between them.
    for (a, b) in zip(labelled, labelled.dropFirst()) { #expect(b.offset - a.offset >= 2) }
}

@Test func shortFlickTurnsThePage() {
    var swipe = SectionSwipe()
    swipe.move(x: -12, y: 3)
    swipe.move(x: -8, y: 2)
    #expect(swipe.horizontal && swipe.step == 1)
}

@Test func slightlyCrookedSwipeStillCounts() {
    var swipe = SectionSwipe()
    swipe.move(x: 5, y: 5)
    swipe.move(x: 20, y: 6)
    #expect(swipe.horizontal && swipe.step == -1)
}

@Test func loweringTheClipLimitKeepsPinnedOnes() {
    var history = ClipHistory()
    for i in 0..<30 { history.add(Clip(text: "clip \(i)", app: nil, bundle: nil, at: .now), keep: 50) }
    history.clips[29].pinned = true
    let dropped = history.add(Clip(text: "new", app: nil, bundle: nil, at: .now), keep: 10)
    #expect(history.clips.count == 10 && history.clips.contains { $0.text == "clip 0" })
    #expect(history.clips.first?.text == "new" && dropped.count == 21)
}
