import Foundation
import Testing
@testable import NookCore

struct SaverTests {
    @Test func cpuIsPercentOfOneCore() {
        #expect(SaverMath.cpuPercent(before: 0, after: 500_000_000, seconds: 1) == 50)
        #expect(SaverMath.cpuPercent(before: 0, after: 4_000_000_000, seconds: 2) == 200)
        #expect(SaverMath.cpuPercent(before: 9, after: 3, seconds: 1) == 0)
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
