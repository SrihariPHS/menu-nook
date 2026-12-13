import Foundation
import Testing
@testable import NookCore

struct AwakeTests {
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    func date(_ day: Int, _ h: Int, _ m: Int = 0) -> Date {
        // 2026-12-07 is a Monday (weekday 2).
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))!
    }

    @Test func workdaySchedule() {
        let s = AwakeSchedule(on: true, days: [2, 3, 4, 5, 6], from: 9 * 60, to: 17 * 60)
        #expect(s.isActive(at: date(7, 9), calendar: cal))
        #expect(!s.isActive(at: date(7, 17), calendar: cal))
        #expect(!s.isActive(at: date(7, 8, 59), calendar: cal))
        #expect(!s.isActive(at: date(6, 12), calendar: cal)) // Sunday
        #expect(s.nextChange(after: date(7, 10), calendar: cal) == date(7, 17))
        #expect(s.nextChange(after: date(7, 18), calendar: cal) == date(8, 9))
        #expect(!AwakeSchedule(on: false).isActive(at: date(7, 10), calendar: cal))
    }

    @Test func overnightScheduleBelongsToTheDayItStarted() {
        // Friday night 22:00 to 02:00.
        let s = AwakeSchedule(on: true, days: [6], from: 22 * 60, to: 2 * 60)
        #expect(s.isActive(at: date(11, 23), calendar: cal))     // Friday 23:00
        #expect(s.isActive(at: date(12, 1, 30), calendar: cal))  // Saturday 01:30, from Friday
        #expect(!s.isActive(at: date(12, 23), calendar: cal))    // Saturday 23:00
        #expect(!s.isActive(at: date(11, 1), calendar: cal))     // Friday 01:00 (Thursday wasn't on)
    }

    @Test func scheduleSkipsInactiveDays() {
        let s = AwakeSchedule(on: true, days: [2], from: 9 * 60, to: 17 * 60)
        #expect(s.nextChange(after: date(7, 17), calendar: cal) == date(14, 9))
        #expect(AwakeSchedule(on: true, days: []).nextChange(after: date(7, 9), calendar: cal) == nil)
    }

    @Test func overnightScheduleEndsOnTheFollowingDay() {
        let s = AwakeSchedule(on: true, days: [6], from: 22 * 60, to: 2 * 60)
        #expect(s.nextChange(after: date(11, 22), calendar: cal) == date(12, 2))
        #expect(s.nextChange(after: date(12, 2), calendar: cal) == date(18, 22))
    }

    @Test func movingClocksBackCanResumeAnActiveWindow() throws {
        var local = cal
        local.timeZone = try #require(TimeZone(identifier: "Australia/Sydney"))
        let iso = ISO8601DateFormatter()
        let now = try #require(iso.date(from: "2026-04-05T02:30:00+11:00"))
        let transition = try #require(iso.date(from: "2026-04-05T02:00:00+10:00"))
        let s = AwakeSchedule(on: true, days: [1], from: 90, to: 140)
        #expect(!s.isActive(at: now, calendar: local))
        #expect(s.isActive(at: transition, calendar: local))
        #expect(s.nextChange(after: now, calendar: local) == transition)
    }

    @Test func reasonsInOrderAndSessions() {
        let now = date(7, 10)
        var state = AwakeState(manual: AwakeSession(started: now, until: now.addingTimeInterval(60)), apps: ["a.b"])
        func reason(_ s: AwakeState, at t: Date, running: Set<String> = [], charging: Bool = false) -> AwakeReason? {
            AwakeRules.reason(state: s, now: t, runningApps: running, appNames: ["a.b": "Keynote"], charging: charging,
                              whileCharging: true, externalDisplay: false, whileDisplay: true, downloading: false, whileDownloading: false)
        }
        #expect(reason(state, at: now) == .manual(until: now.addingTimeInterval(60)))
        #expect(reason(state, at: now.addingTimeInterval(61), running: ["a.b"]) == .app("Keynote"))
        state.manual = nil
        #expect(reason(state, at: now) == nil)
        #expect(reason(state, at: now, charging: true) == .charging)
        #expect(AwakeSession(started: now, until: nil).isActive(at: .distantFuture))
    }

    @Test func batteryDownloadsAndBadges() {
        #expect(AwakeRules.batteryTooLow(percent: 15, onBattery: true, floor: 20))
        #expect(!AwakeRules.batteryTooLow(percent: 15, onBattery: false, floor: 20))
        #expect(!AwakeRules.batteryTooLow(percent: 15, onBattery: true, floor: 0))
        #expect(!AwakeRules.batteryTooLow(percent: nil, onBattery: true, floor: 20))
        #expect(AwakeRules.isPartialDownload("movie.mp4.crdownload"))
        #expect(AwakeRules.isPartialDownload("file.zip.download"))
        #expect(!AwakeRules.isPartialDownload("notes.txt"))
        let now = date(7, 10)
        #expect(AwakeRules.badge(until: nil, now: now) == "∞")
        #expect(AwakeRules.badge(until: now.addingTimeInterval(44 * 60 + 5), now: now) == "45m")
        #expect(AwakeRules.badge(until: now.addingTimeInterval(2 * 3600), now: now) == "2h")
    }

    @Test func pullingDownPicksALength() {
        #expect(AwakePull.value(dy: 3, pointsPerStep: 12) == nil)
        #expect(AwakePull.value(dy: 8, pointsPerStep: 12)?.seconds == 300)
        #expect(AwakePull.value(dy: 8 + 12 * 6, pointsPerStep: 12)?.seconds == 3600)
        #expect(AwakePull.value(dy: 5000, pointsPerStep: 12)?.seconds.isInfinite == true)
        #expect(AwakePull.label(5400) == "1.5 h")
        #expect(AwakePull.label(.infinity) == "∞")
        #expect(AwakePull.label(900) == "15 min")
    }
}
