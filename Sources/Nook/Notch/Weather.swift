import NookCore
import SwiftUI

/// The weather for one place you choose. Nothing exists until then. After that it is fetched only
/// when the notch opens and the last reading is over half an hour old, never in the background.
/// Open-Meteo needs no account; it receives the place's coordinates, rounded to about a kilometre.
@Observable
final class WeatherStore {
    static let shared = WeatherStore()

    struct Saved: Codable { var place: WeatherPlace?, report: WeatherReport?, hidden: Bool? }
    private(set) var place: WeatherPlace?
    private(set) var report: WeatherReport?
    private(set) var loading = false
    private(set) var failed = false
    @ObservationIgnored private let store = JSONStore<Saved>.appSupport("weather")
    @ObservationIgnored private var job: Task<Void, Never>?

    private init() {
        let saved = store.load().value
        (place, report) = (saved?.place, saved?.report)
    }

    var scene: SkyScene {
        // A reading from hours ago says little about the sky now; its daylight still does.
        let fresh = report.map { Date.now.timeIntervalSince($0.fetched) < 4 * 3600 } ?? false
        return SkyScene.make(code: fresh ? report?.code : nil, at: .now, sunrise: report?.sunrise, sunset: report?.sunset)
    }

    /// Another day's sky, as it is in the early afternoon.
    func scene(on day: WeatherReport.Day) -> SkyScene {
        SkyScene.make(code: day.code, at: day.at.addingTimeInterval(14 * 3600), sunrise: day.sunrise, sunset: day.sunset, calendar: report?.calendar ?? .current)
    }

    /// The city in your time zone's name, offered as a first guess. It sends nothing.
    static var guess: String { TimeZone.current.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? "" }

    func refreshIfStale() {
        guard let place, report?.isStale(at: .now) != false, job == nil else { return }
        loading = true
        job = Task {
            let found = await Self.forecast(for: place)
            job = nil
            loading = false
            guard self.place == place else { return refreshIfStale() }
            failed = found == nil
            if let found { withAnimation(Motion.page) { report = found }; save() }
        }
    }

    func choose(_ place: WeatherPlace?) {
        withAnimation(Motion.page) { (self.place, report, failed) = (place, nil, false) }
        save()
        refreshIfStale()
    }

    private func save() { try? store.save(Saved(place: place, report: report, hidden: nil)) }

    private nonisolated static func get(_ base: String, _ query: [String: String]) async -> Data? {
        guard var parts = URLComponents(string: base) else { return nil }
        parts.queryItems = query.sorted { $0.key < $1.key }.map(URLQueryItem.init)
        guard let url = parts.url else { return nil }
        // Ephemeral: no cookies, no cache on disk, and it goes away with the request.
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(for: URLRequest(url: url, timeoutInterval: 12)),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count < 400_000 else { return nil }
        return data
    }

    @concurrent nonisolated static func search(_ name: String) async -> [WeatherPlace]? {
        await get("https://geocoding-api.open-meteo.com/v1/search", ["name": name, "count": "5", "format": "json"]).map(WeatherPlace.parse)
    }

    @concurrent nonisolated private static func forecast(for place: WeatherPlace) async -> WeatherReport? {
        let data = await get("https://api.open-meteo.com/v1/forecast", [
            "latitude": "\(place.latitude)", "longitude": "\(place.longitude)", "timezone": "auto", "timeformat": "unixtime", "forecast_days": "7",
            "current": "temperature_2m,weather_code,apparent_temperature,relative_humidity_2m,wind_speed_10m", "hourly": "temperature_2m,weather_code,precipitation_probability",
            "daily": "sunrise,sunset,temperature_2m_max,temperature_2m_min,weather_code,precipitation_probability_max,precipitation_sum,wind_speed_10m_max,uv_index_max"
        ])
        return data.flatMap { WeatherReport.parse($0, now: .now) }
    }

    /// Celsius or Fahrenheit, whichever this Mac uses.
    static func degrees(_ c: Double) -> String {
        let f = Locale.current.measurementSystem == .us
        return "\(Int((f ? c * 9 / 5 + 32 : c).rounded()))°"
    }
    static func gap(_ c: Double) -> String { "\(max(1, Int((Locale.current.measurementSystem == .us ? c * 9 / 5 : c).rounded())))°" }
    static func speed(_ kmh: Double) -> String {
        Locale.current.measurementSystem == .metric ? "\(Int(kmh.rounded())) km/h" : "\(Int((kmh / 1.609).rounded())) mph"
    }
    static func uv(_ index: Double) -> String {
        let n = Int(index.rounded())
        return "\(n) " + (n < 3 ? "low" : n < 6 ? "moderate" : n < 8 ? "high" : n < 11 ? "very high" : "extreme")
    }

    static func clock(_ d: Date, _ calendar: Calendar) -> String {
        var style = Date.FormatStyle.dateTime.hour()
        style.timeZone = calendar.timeZone
        return d.formatted(style)
    }
    static func words(_ outlook: WeatherReport.Outlook, _ calendar: Calendar) -> String {
        switch outlook {
        case .rainFrom(let d): "Rain likely from \(clock(d, calendar))"
        case .rainUntil(let d): "Rain easing around \(clock(d, calendar))"
        case .rainAllDay: "Rain for most of the day"
        case .rainAround(let d): "Rain most likely around \(clock(d, calendar))"
        case .warmer(let g): "\(gap(g)) warmer than today"
        case .cooler(let g): "\(gap(g)) cooler than today"
        case .same: "Much like today"
        case .dry: "No rain expected for now"
        }
    }
}

extension WeatherReport {
    func weekday(_ day: Day, short: Bool = true) -> String {
        var style = Date.FormatStyle.dateTime.weekday(short ? .abbreviated : .wide)
        style.timeZone = calendar.timeZone
        return day.at.formatted(style)
    }
}
