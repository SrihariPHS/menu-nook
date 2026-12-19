import Foundation
import Testing
@testable import NookCore

struct FirstDaysTests {
    private let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Australia/Sydney")!; return c }()
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))! }

    @Test func comesSoonThenDaily() {
        #expect(FirstDays.next(shown: 0, from: at(2, 9), calendar: calendar) == at(2, 11))
        #expect(FirstDays.next(shown: 1, from: at(2, 11), calendar: calendar) == at(2, 15))
        #expect(FirstDays.next(shown: 2, from: at(2, 15), calendar: calendar) == at(3, 15))
    }
    @Test func neverAtNight() {
        #expect(FirstDays.next(shown: 0, from: at(2, 19, 30), calendar: calendar) == at(3, 10))
        #expect(FirstDays.next(shown: 0, from: at(2, 23, 30), calendar: calendar) == at(3, 10))
        #expect(FirstDays.next(shown: 0, from: at(2, 18, 59), calendar: calendar) == at(2, 20, 59))
    }
    @Test func ends() {
        #expect(FirstDays.next(shown: FirstDays.most, from: at(2, 9), calendar: calendar) == nil)
        #expect(FirstDays.next(shown: -1, from: at(2, 9), calendar: calendar) == nil)
    }
}
