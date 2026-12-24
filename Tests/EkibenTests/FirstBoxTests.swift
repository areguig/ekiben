import EkibenCore
import Foundation
import Testing
@testable import Ekiben

@MainActor struct FirstBoxTests {
    private func widget(_ id: String, _ preset: String? = nil) -> Widget { Widget(id: id, title: id, source: .push, preset: preset) }

    @Test func offersClaudeCodeOnlyWhereItIsInstalled() {
        func offered(_ installed: Bool?, _ widgets: [Widget] = []) -> [Starter] { FirstBox(widgets, claudeInstalled: installed).offered }
        #expect(offered(true) == [.mac, .calendar, .weather, .claude])
        #expect(offered(false) == [.mac, .calendar, .weather, .reminders])
        #expect(offered(nil) == [.mac, .calendar, .weather])
        #expect(offered(true, [widget("r", "reminders")]).last == .reminders, "what is there stays, whatever is installed since")
        #expect(Starter.allCases.allSatisfy { Preset.named($0.rawValue) != nil })
    }

    @Test func aWidgetTakesItsPlaceAndTheOthersStay() {
        func ids(_ widgets: [Widget], grouped: [Widget] = []) -> [String] { FirstBox(widgets + grouped, claudeInstalled: true).ids(widgets) }
        #expect(ids([]) == ["place:system", "place:calendar", "place:weather", "place:claude-code"])
        #expect(ids([widget("weather", "weather")]) == ["place:system", "place:calendar", "weather", "place:claude-code"])
        #expect(ids([widget("a"), widget("weather", "weather"), widget("system", "system")])
            == ["a", "weather", "system", "place:calendar", "place:claude-code"], "the user's own order is kept")
        #expect(ids([widget("mine")]) == ["place:system", "place:calendar", "place:weather", "place:claude-code", "mine"])
        #expect(ids([widget("weather", "weather")], grouped: [widget("system", "system")])
            == ["place:calendar", "weather", "place:claude-code"], "This Mac is in a group: no place for a second one")
        #expect(Starter(place: "system") == nil && Starter(place: "place:system") == .mac)
    }

    @Test func knowsWhenItIsFull() {
        let all = ["system", "calendar", "weather", "reminders"].map { widget($0, $0) }
        #expect(FirstBox(all, claudeInstalled: nil).isFull && FirstBox(all, claudeInstalled: nil).holdsOnlyStarters)
        #expect(!FirstBox(Array(all.dropLast()), claudeInstalled: nil).isFull, "the fourth place isn't known yet")
        #expect(!FirstBox(all + [widget("mine")], claudeInstalled: true).holdsOnlyStarters)
    }

    @Test func thereIsAlwaysAWayToAnAgentOnceTheMacIsChecked() {
        func way(_ askable: Bool?, _ standings: [AgentHarness: AgentStanding], rest: AgentStanding = .notInstalled) -> AgentOffer.Way? {
            AgentOffer.Way.of(askable: askable, askName: "Claude Code") { standings[$0] ?? rest }
        }
        #expect(way(true, [:]) == .ask("Claude Code"))
        #expect(way(false, [.codex: .connected(seen: false)]) == .askThere(.codex))
        #expect(way(false, [.codex: .notSetUp]) == .connect)
        #expect(way(false, [:]) == .connect, "with no agent at all too")
        #expect(way(false, [.codex: .problem("x")]) == .connect)
        #expect(way(nil, [:]) == nil && way(false, [:], rest: .checking) == nil, "nothing flashes before it's known")
    }

    @Test func tappingTwiceBeforeTheReloadAddsOneWidget() async throws {
        let (model, paths) = try made()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        async let first = model.add(.mac), second = model.add(.mac)
        #expect(await [first, second] == [nil, nil])
        #expect(WidgetStore(folder: paths.widgets).load().widgets.map(\.id) == ["system"])
    }

    /// The city's answer comes after the user hid the places, or after they left the form (its task is cancelled).
    @Test(arguments: [true, false]) func anAnswerAfterLeavingAddsNothing(hides: Bool) async throws {
        let gate = Gate()
        let (model, paths) = try made(gate.fetch)
        defer { try? FileManager.default.removeItem(at: paths.root) }
        #expect(await model.add(.mac) == nil)
        for _ in 0..<3000 where model.widgets.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        let lookup = Task { await model.add(.weather, city: "Paris") }
        await gate.reached()
        if hides { model.hidePlaces() } else { lookup.cancel() }
        await gate.open()
        #expect(await lookup.value == nil)
        #expect(WidgetStore(folder: paths.widgets).load().widgets.map(\.id) == ["system"])
        #expect(model.packing == !hides)
        if !hides {
            #expect(await model.add(.weather, city: "Paris") == nil)
            #expect(WidgetStore(folder: paths.widgets).load().widgets.count == 2, "staying adds it")
        }
        await model.engine.suspend()
    }

    /// A click anywhere closes a menu bar panel; the city was already confirmed, so its widget is still added.
    @Test func closingThePanelKeepsAConfirmedCity() async throws {
        let gate = Gate()
        let (model, paths) = try made(gate.fetch)
        defer { try? FileManager.default.removeItem(at: paths.root) }
        model.panelShown = true
        let lookup = Task { await model.add(.weather, city: "Paris") }
        await gate.reached()
        model.panelShown = false
        await gate.open()
        #expect(await lookup.value == nil)
        #expect(WidgetStore(folder: paths.widgets).load().widgets.map(\.id) == ["weather"])
        await model.engine.suspend()
    }

    private func made(_ fetch: Fetch = Fetch(json: { _ in .unreachable })) throws -> (AppModel, Paths) {
        let paths = Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-box-\(UUID().uuidString)"))
        try paths.create()
        return (AppModel(paths: paths, serve: false, credentials: CredentialStore(service: "app.ekiben.tests"), fetch: fetch), paths)
    }

    /// Holds an answer back until the test opens it.
    private actor Gate {
        private var isOpen = false, asked = false
        private var held: [CheckedContinuation<Void, Never>] = [], watching: [CheckedContinuation<Void, Never>] = []
        /// Paris and its weather, once open.
        nonisolated var fetch: Fetch {
            Fetch(json: { url in
                await self.wait()
                let forecast: [String: Any] = ["current": ["time": "2026-12-24T14:15", "temperature_2m": 9.5, "weather_code": 3, "is_day": 1] as [String: Any]]
                let places: [String: Any] = ["results": [["name": "Paris", "latitude": 48.9, "longitude": 2.3] as [String: Any]]]
                return .ok(JSON(url.host() == "api.open-meteo.com" ? forecast : places))
            })
        }
        func wait() async {
            asked = true
            watching.forEach { $0.resume() }; watching = []
            if !isOpen { await withCheckedContinuation { held.append($0) } }
        }
        func reached() async { if !asked { await withCheckedContinuation { watching.append($0) } } }
        func open() { isOpen = true; held.forEach { $0.resume() }; held = [] }
    }

    @Test func addingFillsThePlacesAndHidingThemLasts() async throws {
        let paths = Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-box-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try paths.create()
        let model = AppModel(paths: paths, serve: false, credentials: CredentialStore(service: "app.ekiben.tests"))
        func saved(_ count: Int) async throws -> [Widget] {
            for _ in 0..<3000 where model.widgets.count != count { try await Task.sleep(for: .milliseconds(10)) }
            return model.widgets
        }
        #expect(model.packing)
        // The later place first: the first one still comes before it.
        #expect(await model.add(.reminders) == nil)
        _ = try await saved(1)
        #expect(await model.add(.mac) == nil)
        let widgets = try await saved(2)
        #expect(widgets.map(\.title) == ["This Mac", "Reminders"])
        #expect(model.packing && Settings.load(paths).packing == true)
        #expect(await model.add(.mac) == nil)
        #expect(WidgetStore(folder: paths.widgets).load().widgets.count == 2, "a second tap adds nothing")
        model.hidePlaces()
        #expect(!model.packing && Settings.load(paths).packing == nil)
        await model.engine.suspend()
    }
}
