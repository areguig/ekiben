@testable import EkibenCore
import Foundation
import Testing

struct WeatherTests {
    private let paris = WeatherSource.Place(name: "Paris", latitude: 48.85341, longitude: 2.3488)
    private let french = Locale(identifier: "fr_FR"), american = Locale(identifier: "en_US")

    private func forecast(_ now: Int, _ later: [Int], temperature: Double = 9.4, day: Int = 1) -> [String: Any] {
        ["current": ["time": "2026-12-24T14:15", "temperature_2m": temperature, "weather_code": now, "is_day": day] as [String: Any],
         "hourly": ["time": later.indices.map { String(format: "2026-12-24T%02d:00", 14 + $0) }, "weather_code": later] as [String: Any]]
    }

    @Test func saysWhenRainStartsAndStops() throws {
        func state(_ json: [String: Any], _ locale: Locale? = nil) -> String? {
            WeatherSource.output(json, in: paris, locale: locale ?? french)?.state
        }
        #expect(state(forecast(3, [3, 3, 61, 61])) == "Rain from 16:00")
        #expect(state(forecast(3, [3, 3, 61, 61]), american)?.replacingOccurrences(of: "\u{202F}", with: " ") == "Rain from 4 PM")
        #expect(state(forecast(61, [61, 61, 61, 3])) == "Rain until 17:00")
        #expect(state(forecast(61, [61, 61])) == "Rain", "no end in sight")
        #expect(state(forecast(61, [61, 61, 71, 71, 3])) == "Rain, then snow")
        #expect(state(forecast(71, [71, 61, 3])) == "Snow, then rain")
        #expect(state(forecast(51, [51, 61, 3])) == "Drizzle until 16:00", "drizzle and rain are the same wet")
        #expect(state(forecast(61, [61, 3, 71])) == "Rain until 15:00")
        #expect(state(forecast(0, [61, 0, 0])) == "Sunny", "the hour that has begun is not ahead")
        #expect(state(forecast(0, [0], day: 0)) == "Clear")
        #expect(state(forecast(3, [3, 71])) == "Snow from 15:00")
    }

    @Test func showsRoundedDegreesAndFitsHalfACard() throws {
        let out = try #require(WeatherSource.output(forecast(3, [3], temperature: -0.4), in: paris, locale: french))
        #expect(out.value == "0°" && out.valueText == "0° in Paris" && out.pinText == "0°")
        #expect(out.icon == "cloud.fill" && out.status == .ok)
        #expect(AutoSize.fitsHalf(out, halfWidth: 170, measure: nil))
        #expect(WeatherSource.output(["current": [:] as [String: Any]], in: paris, locale: french) == nil)
    }

    @Test func aRegionPicksAmongCitiesOfOneName() {
        let json: [String: Any] = ["results": [
            ["name": "Paris", "latitude": 48.9, "longitude": 2.3, "country": "France", "country_code": "FR", "admin1": "Île-de-France Region"],
            ["name": "Paris", "latitude": 33.7, "longitude": -95.6, "country": "United States", "country_code": "US", "admin1": "Texas"],
        ]]
        #expect(WeatherSource.place(in: json, for: "Paris")?.latitude == 48.9)
        #expect(WeatherSource.place(in: json, for: "paris, texas")?.latitude == 33.7)
        #expect(WeatherSource.place(in: json, for: "Paris, Texas")?.name == "Paris, Texas")
        #expect(WeatherSource.place(in: json, for: "Paris, US")?.latitude == 33.7)
        #expect(WeatherSource.place(in: json, for: "Paris, ile-de-france")?.latitude == 48.9)
        #expect(WeatherSource.place(in: json, for: "Paris, Japan") == nil)
        #expect(WeatherSource.place(in: ["generationtime_ms": 0.1], for: "Zzqx") == nil)
        #expect(WeatherSource.searchURL(" , Texas") == nil)
    }

    @Test func sendsOnlyTheCityAndARoundedPosition() throws {
        let search = try #require(WeatherSource.searchURL("São Paulo & co"))
        #expect(search.host() == "geocoding-api.open-meteo.com")
        #expect(URLComponents(url: search, resolvingAgainstBaseURL: false)?.queryItems?.first?.value == "São Paulo & co")
        let forecast = WeatherSource.forecastURL(paris, fahrenheit: true).absoluteString
        #expect(forecast.contains("latitude=48.85&longitude=2.35&") && forecast.hasSuffix("temperature_unit=fahrenheit"))
    }

    @Test func asksAgainOnlyAfterFiveMinutesAndFindsTheCityOnce() async {
        let asked = Asked()
        let answer = JSON(forecast(3, [3]))
        let fetch = Fetch(json: { url in
            await asked.add(url.host() ?? "")
            return url.host() == "api.open-meteo.com" ? .ok(answer)
                : .ok(JSON(["results": [["name": "Paris", "latitude": 48.9, "longitude": 2.3]]]))
        })
        let source = WeatherSource(), start = Date(timeIntervalSince1970: 1_797_000_000)
        for seconds in [0.0, 60, 299] { _ = await source.sample("Paris", fetch: fetch, now: start.addingTimeInterval(seconds)) }
        #expect(await asked.hosts == ["geocoding-api.open-meteo.com", "api.open-meteo.com"])
        _ = await source.sample("Paris", fetch: fetch, now: start.addingTimeInterval(301))
        #expect(await asked.hosts.count == 3, "a new forecast, the same place")
    }

    @Test func aPreviewSendsNothingAndAddingSendsTheCity() async throws {
        let asked = Asked()
        let fetch = Fetch(json: { url in await asked.add(url.absoluteString); return .ok(JSON(["generationtime_ms": 0.1])) })
        let engine = Engine(paths: Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-weather-\(UUID().uuidString)")), fetch: fetch)
        for draft in ["P", "Par", "Paris"] {
            #expect(await engine.preview(try Preset.weather.make(["city": draft])) == .output(WeatherSource.notAsked))
        }
        #expect(await asked.hosts.isEmpty, "nothing leaves while typing")
        #expect(await engine.problem(adding: try Preset.weather.make(["city": "Paris"])) != nil)
        let sent = await asked.hosts
        #expect(sent.count == 1 && sent[0].contains("name=Paris&"))
        #expect(await engine.problem(adding: Widget(id: "p", title: "P", source: .push)) == nil)
    }

    @Test func saysWhyThereIsNoWeather() async {
        let none = Fetch(json: { _ in .ok(JSON(["generationtime_ms": 0.1])) })
        #expect(await WeatherSource().sample("Zzqx", fetch: none) == .failed("No city called “Zzqx”. Try the nearest large town"))
        let offline = Fetch(json: { _ in .unreachable })
        #expect(await WeatherSource().sample("Paris", fetch: offline) == .failed("No answer from Open-Meteo"))
    }

    @Test func weatherWidgetsRoundTripAndStayPrivate() throws {
        let widget = try Preset.weather.make(["city": "Paris"])
        #expect(widget.source == .weather(city: "Paris") && !widget.sharedWithAgents)
        #expect(try JSONDecoder().decode(Widget.self, from: JSONEncoder().encode(widget)) == widget)
        #expect(throws: (any Error).self) { try Preset.weather.make([:]) }
        #expect(!Widget(id: "w", title: "W", source: .weather(city: " ")).problems().isEmpty)
    }

    private actor Asked {
        var hosts: [String] = []
        func add(_ host: String) { hosts.append(host) }
    }
}
