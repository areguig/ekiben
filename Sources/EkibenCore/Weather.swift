import Foundation

/// The weather in one city from Open-Meteo, which needs no account or key. Only the city's name and then its rounded
/// position are sent. Its licence asks for a link beside the data: the card shows one.
public actor WeatherSource {
    public static let site = URL(string: "https://open-meteo.com/")!
    public static let maxCity = 80
    /// Open-Meteo updates every 15 minutes; asking more often than this returns the last answer.
    static let keep: TimeInterval = 300

    struct Place: Sendable, Equatable { let name: String, latitude: Double, longitude: Double }

    private var places: [String: Place] = [:]
    private var answers: [String: (output: Output, at: Date)] = [:]

    public init() {}

    public func sample(_ city: String, fetch: Fetch, now: Date = Date(), locale: Locale = .current) async -> Sample {
        let fahrenheit = UnitTemperature(forLocale: locale) == .fahrenheit
        let key = city.lowercased() + (fahrenheit ? "|F" : "|C")
        if let last = answers[key], (0..<Self.keep).contains(now.timeIntervalSince(last.at)) { return .output(last.output) }
        let place: Place
        if let known = places[city.lowercased()] { place = known } else {
            guard let url = Self.searchURL(city) else { return .failed(Self.unknown) }
            switch await fetch.json(url) {
            case .unreachable, .failed: return .failed("No answer from Open-Meteo")
            case let .ok(json):
                guard let found = Self.place(in: json.value, for: city) else { return .failed(Self.unknown) }
                place = found
            }
        }
        guard case let .ok(json) = await fetch.json(Self.forecastURL(place, fahrenheit: fahrenheit)),
              let output = Self.output(json.value, in: place, locale: locale) else { return .failed("No answer from Open-Meteo") }
        // A person has a few cities; typing in the library must not grow this forever.
        if places.count >= 20 { places = [:]; answers = [:] }
        places[city.lowercased()] = place
        answers[key] = (output, now)
        return .output(output)
    }

    /// A preview: a city still being typed is never sent.
    static let notAsked: Output = {
        var out = Output(); out.status = .muted; out.state = "Checked when added"
        out.subtitle = "The city goes to Open-Meteo.com when you click Add Widget, not before."
        return out
    }()

    /// Without the city's name: agents read why a widget fails even when its data isn't shared with them.
    static let unknown = "Open-Meteo.com doesn't know this city. Try the nearest large town"

    /// "Paris, Texas" → "Paris" and "Texas": Open-Meteo searches by name only, the rest picks among its answers.
    static func parts(_ city: String) -> (name: String, region: String?) {
        let parts = city.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        return (parts.first ?? "", parts.count > 1 ? parts[1].nonEmpty : nil)
    }

    static func searchURL(_ city: String) -> URL? {
        let (name, region) = parts(city)
        guard !name.isEmpty else { return nil }
        var url = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        url.queryItems = [URLQueryItem(name: "name", value: name), URLQueryItem(name: "count", value: region == nil ? "1" : "50"),
                          URLQueryItem(name: "language", value: "en"), URLQueryItem(name: "format", value: "json")]
        return url.url
    }

    static func forecastURL(_ place: Place, fahrenheit: Bool) -> URL {
        // Two decimals is about a kilometre: enough for the weather.
        func round(_ x: Double) -> String { String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), x) }
        var url = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        url.queryItems = [URLQueryItem(name: "latitude", value: round(place.latitude)), URLQueryItem(name: "longitude", value: round(place.longitude)),
                          URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day"),
                          URLQueryItem(name: "hourly", value: "weather_code"), URLQueryItem(name: "forecast_hours", value: "12"),
                          URLQueryItem(name: "timezone", value: "auto")]
        if fahrenheit { url.queryItems?.append(URLQueryItem(name: "temperature_unit", value: "fahrenheit")) }
        return url.url!
    }

    /// The largest match, or with a region ("Texas", "US") the largest one there.
    static func place(in json: Any, for city: String) -> Place? {
        guard let results = (json as? [String: Any])?["results"] as? [[String: Any]] else { return nil }
        let region = parts(city).region
        func same(_ a: String, _ b: String) -> Bool { a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        let match = results.first { result in
            guard let region else { return true }
            if let code = result["country_code"] as? String, same(code, region) { return true }
            return ["admin1", "admin2", "country"].contains { key in
                (result[key] as? String)?.range(of: region, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil
            }
        }
        guard let match, let name = match["name"] as? String, let latitude = match["latitude"] as? Double,
              let longitude = match["longitude"] as? Double else { return nil }
        // The region stays when it was asked for, so the card says which Paris.
        return Place(name: region.map { "\(name), \($0)" } ?? name, latitude: latitude, longitude: longitude)
    }

    /// "9° in Paris", and what the sky does: "Rain from 16:00", "Rain until 18:00", "Rain, then snow" or just "Cloudy".
    static func output(_ json: Any, in place: Place, locale: Locale) -> Output? {
        guard let json = json as? [String: Any], let current = json["current"] as? [String: Any],
              let temperature = current["temperature_2m"] as? Double, let code = current["weather_code"] as? Int,
              let now = current["time"] as? String else { return nil }
        let sky = Sky(code)
        let hourly = json["hourly"] as? [String: Any]
        let later = Array(zip(hourly?["time"] as? [String] ?? [], hourly?["weather_code"] as? [Int] ?? []))
            // The place's own times, all in one format, so text order is time order.
            .filter { $0.0 > now }.map { (time: $0.0, sky: Sky($0.1)) }
        var out = Output()
        out.status = .ok
        let degrees = "\(Int(temperature.rounded()))°"
        out.value = degrees
        out.unit = "in \(place.name)"
        out.pin = degrees
        out.icon = sky.symbol(day: (current["is_day"] as? Int) != 0)
        if let falls = sky.falls {
            // A drizzle that thickens is still the same rain; snow or a storm after it is news, and "until" would
            // promise a dry sky.
            if let change = later.first(where: { !$0.sky.isLike(sky) }) {
                if let next = change.sky.falls { out.state = "\(falls), then \(next.lowercased())" }
                else { out.state = clock(change.time, locale).map { "\(falls) until \($0)" } ?? falls }
            } else { out.state = falls }
        } else if let next = later.first(where: { $0.sky.falls != nil }), let time = clock(next.time, locale) {
            out.state = "\(next.sky.falls!) from \(time)"
        } else {
            out.state = sky.word(day: (current["is_day"] as? Int) != 0)
        }
        return out
    }

    /// "2026-12-24T16:00" → "16:00" or "4 PM", in the user's clock style. The time is the city's, not this Mac's.
    static func clock(_ time: String, _ locale: Locale) -> String? {
        let parts = time.split(separator: "T").last?.split(separator: ":").compactMap { Int($0) } ?? []
        guard parts.count >= 2 else { return nil }
        let date = Date(timeIntervalSince1970: Double(parts[0] * 3600 + parts[1] * 60))
        var style = Date.FormatStyle(locale: locale, timeZone: TimeZone(secondsFromGMT: 0)!).hour()
        // "16:00" in a 24-hour clock, "4 PM" in a 12-hour one: a bare "16" isn't a time.
        if ![Locale.HourCycle.oneToTwelve, .zeroToEleven].contains(locale.hourCycle) || parts[1] != 0 { style = style.minute() }
        return date.formatted(style)
    }

    /// A WMO weather code, as Open-Meteo sends it.
    enum Sky {
        case clear, mostlyClear, partlyCloudy, cloudy, fog, drizzle, rain, snow, storm

        init(_ code: Int) {
            self = switch code {
            case 0: .clear
            case 1: .mostlyClear
            case 2: .partlyCloudy
            case 45, 48: .fog
            case 51...57: .drizzle
            case 61...67, 80...82: .rain
            case 71...77, 85, 86: .snow
            case 95...99: .storm
            default: .cloudy
            }
        }

        /// What comes down, if anything.
        var falls: String? {
            switch self {
            case .drizzle: "Drizzle"
            case .rain: "Rain"
            case .snow: "Snow"
            case .storm: "Storm"
            default: nil
            }
        }

        func isLike(_ other: Sky) -> Bool {
            func kind(_ sky: Sky) -> String? { sky == .drizzle ? Sky.rain.falls : sky.falls }
            return kind(self) == kind(other)
        }

        func word(day: Bool) -> String {
            switch self {
            case .clear: day ? "Sunny" : "Clear"
            case .mostlyClear: day ? "Mostly sunny" : "Mostly clear"
            case .partlyCloudy: "Partly cloudy"
            case .fog: "Fog"
            default: falls ?? "Cloudy"
            }
        }

        func symbol(day: Bool) -> String {
            switch self {
            case .clear, .mostlyClear: day ? "sun.max.fill" : "moon.stars.fill"
            case .partlyCloudy: day ? "cloud.sun.fill" : "cloud.moon.fill"
            case .cloudy: "cloud.fill"
            case .fog: "cloud.fog.fill"
            case .drizzle: "cloud.drizzle.fill"
            case .rain: "cloud.rain.fill"
            case .snow: "cloud.snow.fill"
            case .storm: "cloud.bolt.rain.fill"
            }
        }
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
