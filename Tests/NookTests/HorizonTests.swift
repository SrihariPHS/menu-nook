import NookCore
import Testing

struct HorizonTests {
    @Test func roundTripStops() {
        for minute in Horizon.stops { #expect(Horizon.minutes(at: Horizon.position(minute)) == minute) }
        #expect(Horizon.minutes(at: -1) == 1)
        #expect(Horizon.minutes(at: 2) == 120)
        #expect(Horizon.minutes(at: .nan) == 25)
    }

    @Test func precisionRuler() {
        #expect(Horizon.scrub(from: 25, translation: -20, width: 520) == 27)
        #expect(Horizon.scrub(from: 25, translation: 400, width: 408) == 1)
        #expect(Horizon.scrub(from: 90, translation: -600, width: 408) == 120)
        #expect(Horizon.scrub(from: 50, translation: 1, width: 0) == 50)
    }

    @Test func draftsRequireAnExplicitVerbAndBody() {
        #expect(QuickDraft("note a new idea") == .note("a new idea"))
        #expect(QuickDraft("Task Review at 4pm") == .task("Review at 4pm"))
        #expect(QuickDraft("timer 25m coffee") == .timer("25m coffee"))
        for query in ["timer", "note ", "task", "timer coffee", "25m", "8 * 12", "notebook"] {
            #expect(QuickDraft(query) == nil)
        }
    }
}
