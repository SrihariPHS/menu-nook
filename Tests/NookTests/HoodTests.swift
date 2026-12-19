import CoreGraphics
import Foundation
import Testing
@testable import NookCore

struct HoodTests {
    let rest = CGSize(width: 179, height: 32), open = CGSize(width: 780, height: 220)

    @Test func startsAsTheCameraAndEndsAsThePage() {
        let closed = Hood.at(0, rest: rest, open: open), full = Hood.at(1, rest: rest, open: open)
        #expect(closed.width == 179 && closed.height == 32)
        #expect(abs(full.width - 780) < 0.01 && abs(full.height - 220) < 0.01)
        #expect(Hood.contentOpacity(0.45) == 0 && Hood.contentOpacity(1) == 1)
    }

    @Test func growsWithoutReversingAndNeverFolds() {
        var last = Hood.at(0, rest: rest, open: open)
        for i in 1...200 {
            let h = Hood.at(CGFloat(i) / 200, rest: rest, open: open)
            #expect(h.width >= last.width && h.height >= last.height)
            #expect(h.radius + h.flare <= h.height + 0.001 && h.radius * 2 <= h.width)
            last = h
        }
        let past = Hood.at(1.05, rest: rest, open: open)
        #expect(past.height > 220 && abs(past.width - 780) < 0.01)
    }

    @Test func bothOpeningsLandOnTheSamePageWithEverythingShown() {
        for way in Hood.Opening.allCases {
            let full = Hood.at(1, rest: rest, open: open, opening: way)
            #expect(abs(full.width - 780) < 0.01 && abs(full.height - 220) < 0.01 && full.sag < 0.01)
            #expect(Hood.at(0, rest: rest, open: open, opening: way).sag == 0)
            for order in 0...3 { #expect(Hood.contentOpacity(1, order: order, opening: way) == 1) }
        }
        #expect(Hood.at(0.5, rest: rest, open: open).sag > 20)
        #expect(Hood.contentOpacity(0.7, order: 3) < Hood.contentOpacity(0.7, order: 0))
    }

    @Test func dialCoastsAndStaysInRange() {
        #expect(DialScale.landing(12, velocity: 0) == 12)
        #expect(DialScale.landing(12, velocity: 30) > 14)
        #expect(DialScale.landing(2, velocity: -400) == 0)
        #expect(DialScale.landing(20, velocity: 400) == DialScale.minutes.count - 1)
        #expect(DialScale.rubber(-100) > -1.7 && DialScale.rubber(5) == 5)
        #expect(DialScale.minutes[DialScale.index(of: 25)] == 25)
    }
}

struct QuickCommandTests {
    let tools = [("timer", "timer"), ("clipboard", "clipboard"), ("float", "float")].map { (name: $0.0, id: $0.1) }
    func parse(_ s: String) -> QuickCommand? { QuickCommand.parse(s, tools: tools, now: Date(timeIntervalSince1970: 1_797_000_000)) }

    @Test func readsWhatYouMeant() {
        #expect(parse("25m tea") == .timer(.duration(1500), name: "tea"))
        #expect(parse("25") == .timer(.duration(1500), name: ""))
        #expect(parse("timer 10") == .timer(.duration(600), name: ""))
        #expect(parse("clip") == .tool("clipboard"))
        #expect(parse("timer") == .tool("timer"))
        #expect(parse("note Spanish verbs") == .note("Spanish verbs"))
        #expect(parse("  ") == nil)
        guard case .link? = parse("https://x.com/home") else { Issue.record("link"); return }
    }

    @Test func sentencesBecomeTodos() {
        #expect(parse("3 eggs") == .todo(title: "3 eggs", at: nil))
        #expect(parse("float idea for essay") == .todo(title: "float idea for essay", at: nil))
        guard case .todo(let title, let at?)? = parse("call mum tomorrow 4pm") else { Issue.record("todo"); return }
        #expect(title == "call mum" && at > Date(timeIntervalSince1970: 1_797_000_000))
    }
}

struct SkyTests {
    var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = .gmt; return c }
    func at(_ hour: Double) -> Date { utc.startOfDay(for: Date(timeIntervalSince1970: 1_797_000_000)).addingTimeInterval(hour * 3600) }

    @Test func sunFollowsTheDay() {
        #expect(SkyScene.light(at: at(12.5), sunrise: nil, sunset: nil, calendar: utc).sun > 0.95)
        #expect(SkyScene.light(at: at(0.5), sunrise: nil, sunset: nil, calendar: utc).sun < -0.95)
        #expect(abs(SkyScene.light(at: at(6.25), sunrise: nil, sunset: nil, calendar: utc).sun) < 0.01)
        #expect(SkyScene.make(code: 95, at: at(12), sunrise: nil, sunset: nil, calendar: utc).storm)
    }

    @Test func readsTheForecastAndRejectsOtherShapes() throws {
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        let json = #"{"current":{"temperature_2m":24.3,"weather_code":2},"hourly":{"time":[1796990000,1797000000,1797003600],"temperature_2m":[20,24,25],"weather_code":[0,2,3],"precipitation_probability":[0,null,40]},"daily":{"sunrise":[1796980000],"sunset":[1797030000],"temperature_2m_max":[27.1],"temperature_2m_min":[18.2]}}"#
        let r = try #require(WeatherReport.parse(Data(json.utf8), now: now))
        #expect(r.temperature == 24.3 && r.hours.count == 2 && r.hours[1].rain == 40)
        #expect(!r.isStale(at: now.addingTimeInterval(600)) && r.isStale(at: now.addingTimeInterval(3600)))
        #expect(WeatherReport.parse(Data("{}".utf8), now: now) == nil)
        #expect(WeatherPlace.parse(Data(#"{"results":[{"name":"Sydney","latitude":-33.86785,"longitude":151.20732,"country":"Australia","admin1":"New South Wales"}]}"#.utf8)).first?.latitude == -33.87)
    }

    /// Three days from midnight in a place ten hours ahead, wet only where `rain` says.
    func report(code: Int = 2, now: Double, rain: (Int) -> Int = { _ in 0 }, highs: [Double] = [20, 25, 19]) throws -> WeatherReport {
        let start = 1_797_084_000.0  // 2026-12-13 00:00 at +10
        let n = 0..<72
        let json: [String: Any] = [
            "utc_offset_seconds": 36000,
            "current": ["temperature_2m": 18, "weather_code": code, "apparent_temperature": 17.2, "relative_humidity_2m": 80, "wind_speed_10m": 9.5],
            "hourly": ["time": n.map { start + Double($0) * 3600 }, "temperature_2m": n.map { _ in 18 }, "weather_code": n.map { _ in 2 }, "precipitation_probability": n.map(rain)],
            "daily": ["time": (0..<3).map { start + Double($0) * 86400 }, "weather_code": [2, 3, 61], "sunrise": [start, start, start], "sunset": [start, start, start],
                      "temperature_2m_max": highs, "temperature_2m_min": [10, 11, 12], "precipitation_probability_max": [10, NSNull(), 80]]
        ]
        return try #require(WeatherReport.parse(JSONSerialization.data(withJSONObject: json), now: Date(timeIntervalSince1970: start + now * 3600)))
    }
    func time(_ hour: Double) -> Date { Date(timeIntervalSince1970: 1_797_084_000 + hour * 3600) }

    @Test func daysAreThePlacesOwn() throws {
        let r = try report(now: 23.5)
        #expect(r.calendar.component(.hour, from: time(0)) == 0 && r.feels == 17.2 && r.humidity == 80)
        #expect(r.week(at: time(23.5)).count == 3 && r.week(at: time(24.5)).count == 2)
        #expect(r.days?[1].rain == nil && r.days?[2].rain == 80)
        let tomorrow = r.hours(on: r.days?[1], at: time(23.5))
        #expect(tomorrow.count == 10 && tomorrow.first?.at == time(30) && tomorrow.last?.at == time(48))
        #expect(r.hours(on: nil, at: time(23.5)).first?.at == time(23))
        var old = r; old.days = nil
        #expect(old.isStale(at: old.fetched) && !r.isStale(at: r.fetched))
    }

    @Test func saysWhatsComing() throws {
        #expect(try report(now: 8).outlook(on: nil, at: time(8)) == .dry)
        #expect(try report(now: 8, rain: { $0 == 11 ? 70 : 0 }).outlook(on: nil, at: time(8)) == .rainFrom(time(11)))
        #expect(try report(code: 61, now: 8, rain: { $0 < 12 ? 70 : 0 }).outlook(on: nil, at: time(8)) == .rainUntil(time(12)))
        let r = try report(now: 8, rain: { $0 == 63 ? 90 : $0 == 60 ? 60 : 0 })
        #expect(r.outlook(on: r.days?[1], at: time(8)) == .warmer(5) && r.outlook(on: r.days?[2], at: time(8)) == .rainAround(time(63)))
        let even = try report(now: 8, highs: [20, 21, 15])
        #expect(even.outlook(on: even.days?[1], at: time(8)) == .same && even.outlook(on: even.days?[2], at: time(8)) == .cooler(5))
    }

    @Test func rainThatWontComeIsntDrawn() throws {
        // It rained this morning; by the evening that is over.
        let r = try report(now: 20, rain: { $0 < 10 ? 90 : 5 })
        let today = try #require(r.days?[0]), last = try #require(r.days?[2])
        #expect(r.ahead(today, at: time(20)).rain == 5)
        #expect(r.ahead(last, at: time(20)) == (80, 61))
        var unlikely = last; unlikely.rain = 20
        #expect(r.ahead(unlikely, at: time(20)) == (20, 2))
    }
}

struct HoodClosingTests {
    private let rest = CGSize(width: 180, height: 32), open = CGSize(width: 900, height: 300)
    /// Closing, it must never be a long strip along the menu bar: wide only while it is also deep.
    @Test func gathersAsItCloses() {
        for i in 0...50 {
            let p = CGFloat(i) / 50, h = Hood.at(p, rest: rest, open: open, gather: 1)
            let wide = (h.width - rest.width) / (open.width - rest.width), deep = (h.height - rest.height) / (open.height - rest.height)
            #expect(abs(wide - deep) < 0.02, "at \(p): \(wide) wide, \(deep) deep")
        }
        let end = Hood.at(0, rest: rest, open: open, gather: 1)
        #expect(end.width == rest.width && end.height == rest.height)
    }
}
