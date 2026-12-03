import Foundation
import Testing
@testable import NookCore

struct SpeakTests {
    @Test func rotatesThroughUnaskedFirst() {
        var rng = SystemRandomNumberGenerator()
        var asked: [String: Date] = [:]
        let topic: Set<SpeakTopic> = [.composure]
        let count = Speak.prompts.count { $0.topic == .composure }
        var seen: Set<String> = []
        for i in 0..<count {
            let p = Speak.next(topics: topic, asked: asked, using: &rng)
            #expect(p.topic == .composure)
            seen.insert(p.id)
            asked[p.id] = Date(timeIntervalSince1970: Double(i))
        }
        #expect(seen.count == count) // every question once before any repeats
        #expect(Speak.next(topics: topic, asked: asked, using: &rng).id == asked.min { $0.value < $1.value }!.key)
    }

    @Test func emptyTopicsFallBackToAll() {
        var rng = SystemRandomNumberGenerator()
        #expect(Speak.prompts.contains(Speak.next(topics: [], asked: [:], using: &rng)))
    }

    @Test func activeHours() {
        let cal = TimeInputTests.utc
        func at(_ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: h, minute: m))! }
        #expect(Speak.within(at(9), from: 9 * 60, to: 21 * 60, calendar: cal))
        #expect(!Speak.within(at(21), from: 9 * 60, to: 21 * 60, calendar: cal))
        #expect(!Speak.within(at(8, 59), from: 9 * 60, to: 21 * 60, calendar: cal))
        #expect(Speak.within(at(23), from: 22 * 60, to: 2 * 60, calendar: cal))   // crosses midnight
        #expect(Speak.within(at(1), from: 22 * 60, to: 2 * 60, calendar: cal))
        #expect(!Speak.within(at(12), from: 22 * 60, to: 2 * 60, calendar: cal))
    }

    @Test func historyCaps() {
        var s = SpeakState()
        let p = Speak.prompts[0]
        for i in 0..<(SpeakState.historyLimit + 5) { s.record(SpeakAnswer(prompt: p, answer: "\(i)", date: .now)) }
        #expect(s.history.count == SpeakState.historyLimit)
        #expect(s.history.first?.answer == "\(SpeakState.historyLimit + 4)")
    }

    @Test func everyTopicHasQuestions() {
        #expect(SpeakTopic.allCases.allSatisfy { t in Speak.prompts.contains { $0.topic == t } })
        #expect(Speak.prompts.count { $0.topic == .wisdom } >= 20)
    }

    @Test func uniqueIDs() {
        #expect(Set(Speak.prompts.map(\.id)).count == Speak.prompts.count)
        #expect(Speak.prompts.allSatisfy { !$0.phrases.isEmpty })
    }
}
