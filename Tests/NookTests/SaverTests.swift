import Foundation
import Testing
@testable import NookCore

struct SaverTests {
    @Test func cpuIsPercentOfOneCore() {
        #expect(SaverMath.cpuPercent(before: 0, after: 500_000_000, seconds: 1) == 50)
        #expect(SaverMath.cpuPercent(before: 0, after: 4_000_000_000, seconds: 2) == 200)
        #expect(SaverMath.cpuPercent(before: 9, after: 3, seconds: 1) == 0)
    }

    @Test func runawayNeedsSustainedUse() {
        #expect(SaverMath.runaway([120, 130], limit: 100))
        #expect(!SaverMath.runaway([120, 90], limit: 100))
        #expect(!SaverMath.runaway([150], limit: 100))
        #expect(SaverMath.runaway([10, 200, 250], limit: 100))
    }

    @Test func tallyStartsFreshEachDay() {
        var s = SaverState()
        s.tally(on: "2026-12-05") { $0.paused += 1; $0.freed += 500 }
        s.tally(on: "2026-12-05") { $0.paused += 1 }
        #expect(s.today?.paused == 2)
        #expect(s.today?.freed == 500)
        s.tally(on: "2026-12-06") { $0.quit += 1 }
        #expect(s.today == { var d = SaverDay(day: "2026-12-06"); d.quit = 1; return d }())
    }

    @Test func stateRoundTripsAndDefaultsToLeave() throws {
        var s = SaverState()
        s.rules["com.apple.Safari"] = .unload
        s.paused = [SaverPaused(app: 10, pid: 11, start: 123, bundle: "x")]
        let back = try JSONDecoder().decode(SaverState.self, from: JSONEncoder().encode(s))
        #expect(back == s)
        #expect(back.rule("com.apple.Safari") == .unload)
        #expect(back.rule("other") == .leave)
        #expect(back.rule(nil) == .leave)
        #expect(back.isPaused(app: 10))
        #expect(SaverMath.next([Date(timeIntervalSince1970: 5), Date(timeIntervalSince1970: 2)]) == Date(timeIntervalSince1970: 2))
    }
}
