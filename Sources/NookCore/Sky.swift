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
    public var fetched: Date
    public var temperature: Double
    public var code: Int
    public var high: Double
    public var low: Double
    public var sunrise: Date?
    public var sunset: Date?
    public var hours: [Hour]

    public func isStale(at now: Date) -> Bool { now.timeIntervalSince(fetched) > 30 * 60 || fetched > now }

    private struct Reply: Decodable {
        struct Current: Decodable { var temperature_2m: Double, weather_code: Int }
        struct Hourly: Decodable { var time: [Double], temperature_2m: [Double], weather_code: [Int], precipitation_probability: [Int?]? }
        struct Daily: Decodable { var sunrise: [Double], sunset: [Double], temperature_2m_max: [Double], temperature_2m_min: [Double] }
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
        }.filter { $0.at > now.addingTimeInterval(-1800) }.prefix(12)
        return WeatherReport(fetched: now, temperature: r.current.temperature_2m, code: r.current.weather_code, high: high, low: low,
                             sunrise: r.daily.sunrise.first.map(Date.init(timeIntervalSince1970:)),
                             sunset: r.daily.sunset.first.map(Date.init(timeIntervalSince1970:)), hours: Array(hours))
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
