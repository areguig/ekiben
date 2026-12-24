import EkibenCore
import Foundation
import Testing
@testable import Ekiben

@MainActor struct FirstBoxTests {
    private func widget(_ id: String, _ preset: String? = nil) -> Widget { Widget(id: id, title: id, source: .push, preset: preset) }

    @Test func offersClaudeCodeOnlyWhereItIsInstalled() {
        #expect(Starter.offered(claudeInstalled: true) == [.mac, .calendar, .weather, .claude])
        #expect(Starter.offered(claudeInstalled: false) == [.mac, .calendar, .weather, .reminders])
        #expect(Starter.offered(claudeInstalled: nil) == [.mac, .calendar, .weather])
        #expect(Starter.allCases.allSatisfy { Preset.named($0.rawValue) != nil })
    }

    @Test func aWidgetTakesItsPlaceAndTheOthersStay() {
        let offered = Starter.offered(claudeInstalled: true)
        #expect(Starter.fill([], with: offered) == ["place:system", "place:calendar", "place:weather", "place:claude-code"])
        #expect(Starter.fill([widget("weather", "weather")], with: offered) == ["place:system", "place:calendar", "weather", "place:claude-code"])
        #expect(Starter.fill([widget("a"), widget("weather", "weather"), widget("system", "system")], with: offered)
            == ["a", "weather", "system", "place:calendar", "place:claude-code"], "the user's own order is kept")
        #expect(Starter.fill([widget("mine")], with: [.mac]) == ["place:system", "mine"])
        #expect(Starter(place: "system") == nil && Starter(place: "place:system") == .mac)
    }

    @Test func thereIsAlwaysAWayToAnAgentOnceTheMacIsChecked() {
        func way(_ askable: Bool?, _ standings: [AgentHarness: AgentStanding], rest: AgentStanding = .notInstalled) -> AgentRow.Way? {
            AgentRow.Way.of(askable: askable, askName: "Claude Code") { standings[$0] ?? rest }
        }
        #expect(way(true, [:]) == .ask("Claude Code"))
        #expect(way(false, [.codex: .connected(seen: false)]) == .askThere(.codex))
        #expect(way(false, [.codex: .notSetUp]) == .connect)
        #expect(way(false, [:]) == .connect, "with no agent at all too")
        #expect(way(false, [.codex: .problem("x")]) == .connect)
        #expect(way(nil, [:]) == nil && way(false, [:], rest: .checking) == nil, "nothing flashes before it's known")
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
        #expect(model.add(.reminders) == nil)
        _ = try await saved(1)
        #expect(model.add(.mac) == nil)
        let widgets = try await saved(2)
        #expect(widgets.map(\.title) == ["This Mac", "Reminders"])
        #expect(model.packing && Settings.load(paths).packing == true)
        #expect(model.add(.mac) == nil && WidgetStore(folder: paths.widgets).load().widgets.count == 2, "a second tap adds nothing")
        model.hidePlaces()
        #expect(!model.packing && Settings.load(paths).packing == nil)
        await model.engine.suspend()
    }
}
