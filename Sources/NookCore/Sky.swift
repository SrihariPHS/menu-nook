import Foundation

/// The weather as drawn: how much cloud, rain, snow and light there is.
public struct SkyScene: Equatable, Sendable {
    public var cloud: Double
    public var rain: Double
    public var snow: Double
    public var storm: Bool
    /// -1 (middle of the night) to 1 (midday): the sun's height.
    public var sun: Double
    /// 0 at sunrise, 1 at sunset (or across the night, for the moon).
    public var travel: Double

    public init(cloud: Double = 0.2, rain: Double = 0, snow: Double = 0, storm: Bool = false, sun: Double = 1, travel: Double = 0.5) {
        (self.cloud, self.rain, self.snow, self.storm, self.sun, self.travel) = (cloud, rain, snow, storm, sun, travel)
    }

    /// Sunrise and sunset when known, else 6:15 and 18:45.
    public static func light(at now: Date, sunrise: Date?, sunset: Date?, calendar: Calendar = .current) -> (sun: Double, travel: Double) {
        let day = calendar.startOfDay(for: now)
        func clock(_ d: Date?, _ fallback: Double) -> Double {
            guard let d else { return fallback }
            let c = calendar.dateComponents([.hour, .minute], from: d)
            return Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60
        }
        let rise = clock(sunrise, 6.25), set = max(clock(sunset, 18.75), rise + 1)
        let hour = now.timeIntervalSince(day) / 3600
        if hour >= rise, hour <= set {
            let t = (hour - rise) / (set - rise)
            return (sin(t * .pi), t)
        }
        let night = 24 - (set - rise)
        let t = (hour > set ? hour - set : hour + 24 - set) / night
        return (-sin(t * .pi), t)
    }

    public static func make(code: Int?, at now: Date, sunrise: Date?, sunset: Date?, calendar: Calendar = .current) -> SkyScene {
        let l = light(at: now, sunrise: sunrise, sunset: sunset, calendar: calendar)
        var s = SkyScene(sun: l.sun, travel: l.travel)
        switch code {
        case 0: s.cloud = 0.08
        case 1: s.cloud = 0.25
        case 2: s.cloud = 0.5
        case 3: s.cloud = 0.85
        case 45, 48: s.cloud = 0.95
        case 51, 53, 55, 56, 57: (s.cloud, s.rain) = (0.8, 0.35)
        case 61, 80: (s.cloud, s.rain) = (0.8, 0.5)
        case 63, 66, 81: (s.cloud, s.rain) = (0.9, 0.75)
        case 65, 67, 82: (s.cloud, s.rain) = (1, 1)
        case 71, 73, 75, 77, 85, 86: (s.cloud, s.snow) = (0.85, 0.8)
        case 95, 96, 99: (s.cloud, s.rain, s.storm) = (1, 0.9, true)
        default: break
        }
        return s
    }

    public static func words(_ code: Int) -> String {
        switch code {
        case 0: "Clear"
        case 1: "Mostly clear"
        case 2: "Partly cloudy"
        case 3: "Cloudy"
        case 45, 48: "Fog"
        case 51...57: "Drizzle"
        case 61, 63, 65, 66, 67: "Rain"
        case 71...77, 85, 86: "Snow"
        case 80...82: "Showers"
        case 95...99: "Storms"
        default: "Weather"
        }
    }

    public static func symbol(_ code: Int, night: Bool) -> String {
        switch code {
        case 0, 1: night ? "moon.stars.fill" : "sun.max.fill"
        case 2: night ? "cloud.moon.fill" : "cloud.sun.fill"
        case 3: "cloud.fill"
        case 45, 48: "cloud.fog.fill"
        case 51...57: "cloud.drizzle.fill"
        case 61...67, 80...82: "cloud.rain.fill"
        case 71...77, 85, 86: "cloud.snow.fill"
        case 95...99: "cloud.bolt.rain.fill"
        default: "cloud.fill"
        }
    }
}

/// Open-Meteo's reply, kept so the notch opens with the last reading at once.
public struct WeatherReport: Codable, Equatable, Sendable {
    public struct Hour: Codable, Equatable, Sendable, Identifiable {
        public var at: Date, temperature: Double, code: Int, rain: Int?
        public var id: Date { at }
    }
    public struct Day: Codable, Equatable, Sendable, Identifiable {
        /// Midnight where the place is.
        public var at: Date, code: Int, high: Double, low: Double
        /// Chance in percent, then millimetres.
        public var rain: Int?, amount: Double?
        /// The day's strongest wind in km/h, and its highest UV index.
        public var wind: Double?, uv: Double?
        public var sunrise: Date?, sunset: Date?
        public var id: Date { at }
    }
    /// What the next while is like, for one plain sentence.
    public enum Outlook: Equatable, Sendable {
        case rainFrom(Date), rainUntil(Date), rainAllDay, rainAround(Date), warmer(Double), cooler(Double), same, dry
    }
    public var fetched: Date
    public var temperature: Double
    public var code: Int
    public var high: Double
    public var low: Double
    public var sunrise: Date?
    public var sunset: Date?
    public var hours: [Hour]
    // Optional, so a reading saved by an older Nook still opens.
    public var days: [Day]?
    public var feels: Double?
    public var humidity: Int?
    public var wind: Double?
    /// Seconds from GMT where the place is.
    public var offset: Int?

    public func isStale(at now: Date) -> Bool { days == nil || now.timeIntervalSince(fetched) > 30 * 60 || fetched > now }

    /// Days and hours are the place's own, wherever this Mac is.
    public var calendar: Calendar {
        var c = Calendar.current
        if let offset, let zone = TimeZone(secondsFromGMT: offset) { c.timeZone = zone }
        return c
    }

    /// Today and the days after it, dropping any that have passed since the reading.
    public func week(at now: Date) -> [Day] {
        let today = calendar.startOfDay(for: now)
        return (days ?? []).filter { calendar.startOfDay(for: $0.at) >= today }
    }

    /// How likely rain still is that day, and what to draw for it. Rain that has already fallen today, or that
    /// probably won't come, isn't what you want to know.
    public func ahead(_ day: Day, at now: Date) -> (rain: Int, code: Int) {
        var rain = day.rain ?? (day.code >= 51 ? 100 : 0), code = day.code
        if calendar.isDate(day.at, inSameDayAs: now) {
            let left = hours.filter { $0.at > now.addingTimeInterval(-3600) && calendar.isDate($0.at, inSameDayAs: day.at) }
            if !left.isEmpty { rain = left.compactMap(\.rain).max() ?? 0; code = rain >= 30 ? left.max { ($0.rain ?? 0) < ($1.rain ?? 0) }!.code : self.code }
        }
        if code >= 51, rain < 30 { code = 2 }
        return (rain, code)
    }

    /// From now on when it's today, else every second hour from 6 am.
    public func hours(on day: Day?, at now: Date, count: Int = 10) -> [Hour] {
        guard let day, !calendar.isDate(day.at, inSameDayAs: now) else {
            return Array(hours.filter { $0.at > now.addingTimeInterval(-3600) }.prefix(count))
        }
        let from = day.at.addingTimeInterval(6 * 3600)
        return Array(hours.filter { $0.at >= from && calendar.component(.hour, from: $0.at) % 2 == 0 }.prefix(count))
    }

    public func outlook(on day: Day?, at now: Date) -> Outlook {
        func wet(_ h: Hour) -> Bool { (h.rain ?? (h.code >= 51 ? 100 : 0)) >= 50 }
        let week = week(at: now)
        guard let today = week.first else { return .dry }
        if let day, day.at != today.at {
            let wetHours = hours.filter { calendar.isDate($0.at, inSameDayAs: day.at) && wet($0) }
            if wetHours.count >= 12 { return .rainAllDay }
            if let worst = wetHours.max(by: { ($0.rain ?? 0) < ($1.rain ?? 0) }) { return .rainAround(worst.at) }
            return Self.compare(day.high, with: today.high)
        }
        let ahead = hours.filter { $0.at > now.addingTimeInterval(-3600) }.prefix(13)
        if code >= 51 {
            return ahead.dropFirst().first { !wet($0) }.map { .rainUntil($0.at) } ?? .rainAllDay
        }
        if let first = ahead.first(where: { wet($0) && $0.at > now }) { return .rainFrom(first.at) }
        return .dry
    }

    private static func compare(_ high: Double, with today: Double) -> Outlook {
        let gap = high - today
        return abs(gap) < 2 ? .same : gap > 0 ? .warmer(gap) : .cooler(-gap)
    }

    private struct Reply: Decodable {
        struct Current: Decodable { var temperature_2m: Double, weather_code: Int, apparent_temperature: Double?, relative_humidity_2m: Double?, wind_speed_10m: Double? }
        struct Hourly: Decodable { var time: [Double], temperature_2m: [Double], weather_code: [Int], precipitation_probability: [Int?]? }
        struct Daily: Decodable {
            var sunrise: [Double], sunset: [Double], temperature_2m_max: [Double], temperature_2m_min: [Double]
            var time: [Double]?, weather_code: [Int]?
            var precipitation_probability_max: [Double?]?, precipitation_sum: [Double?]?, wind_speed_10m_max: [Double?]?, uv_index_max: [Double?]?
        }
        var utc_offset_seconds: Int?
        var current: Current, hourly: Hourly, daily: Daily
    }

    /// `timeformat=unixtime` replies only. Nil when the shape isn't the one asked for.
    public static func parse(_ data: Data, now: Date) -> WeatherReport? {
        guard let r = try? JSONDecoder().decode(Reply.self, from: data),
              let high = r.daily.temperature_2m_max.first, let low = r.daily.temperature_2m_min.first else { return nil }
        let n = min(r.hourly.time.count, r.hourly.temperature_2m.count, r.hourly.weather_code.count)
        let hours = (0..<n).map { i in
            Hour(at: Date(timeIntervalSince1970: r.hourly.time[i]), temperature: r.hourly.temperature_2m[i], code: r.hourly.weather_code[i],
                 rain: r.hourly.precipitation_probability.flatMap { $0.indices.contains(i) ? $0[i] : nil })
        }.filter { $0.at > now.addingTimeInterval(-3600) }
        func pick(_ list: [Double?]?, _ i: Int) -> Double? { list.flatMap { $0.indices.contains(i) ? $0[i] : nil } }
        let d = r.daily, times = d.time ?? [], codes = d.weather_code ?? []
        let days = (0..<min(times.count, codes.count, d.temperature_2m_max.count, d.temperature_2m_min.count)).map { i in
            Day(at: Date(timeIntervalSince1970: times[i]), code: codes[i], high: d.temperature_2m_max[i], low: d.temperature_2m_min[i],
                rain: pick(d.precipitation_probability_max, i).map { Int($0) }, amount: pick(d.precipitation_sum, i),
                wind: pick(d.wind_speed_10m_max, i), uv: pick(d.uv_index_max, i),
                sunrise: pick(d.sunrise, i).map(Date.init(timeIntervalSince1970:)), sunset: pick(d.sunset, i).map(Date.init(timeIntervalSince1970:)))
        }
        return WeatherReport(fetched: now, temperature: r.current.temperature_2m, code: r.current.weather_code, high: high, low: low,
                             sunrise: r.daily.sunrise.first.map(Date.init(timeIntervalSince1970:)),
                             sunset: r.daily.sunset.first.map(Date.init(timeIntervalSince1970:)), hours: hours, days: days, feels: r.current.apparent_temperature,
                             humidity: r.current.relative_humidity_2m.map { Int($0) }, wind: r.current.wind_speed_10m, offset: r.utc_offset_seconds)
    }
}

public struct WeatherPlace: Codable, Equatable, Sendable, Identifiable {
    public var name: String, region: String, latitude: Double, longitude: Double
    public var id: String { "\(name)|\(region)|\(latitude)|\(longitude)" }

    public init(name: String, region: String, latitude: Double, longitude: Double) {
        // Two decimals is about a kilometre: enough for a forecast, and no more than it needs.
        func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
        (self.name, self.region, self.latitude, self.longitude) = (name, region, round2(latitude), round2(longitude))
    }

    public static func parse(_ data: Data) -> [WeatherPlace] {
        struct Reply: Decodable {
            struct Place: Decodable { var name: String, latitude: Double, longitude: Double, country: String?, admin1: String? }
            var results: [Place]?
        }
        let found = (try? JSONDecoder().decode(Reply.self, from: data))?.results ?? []
        return found.map { WeatherPlace(name: $0.name, region: [$0.admin1, $0.country].compactMap(\.self).joined(separator: ", "),
                                        latitude: $0.latitude, longitude: $0.longitude) }
    }
}
