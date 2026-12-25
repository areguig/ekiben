import EkibenCore
import Foundation
import Testing
@testable import Ekiben

@MainActor struct FirstBoxTests {
    private func widget(_ id: String, _ preset: String? = nil) -> Widget { Widget(id: id, title: id, source: .push, preset: preset) }

    @Test func offersClaudeCodeOnlyWhereItIsInstalled() {
        func offered(_ installed: Bool?, _ widgets: [Widget] = []) -> [Starter] { FirstBox(widgets, claudeInstalled: installed).offered }
        #expect(offered(true) == [.mac, .calendar, .reminders, .claude])
        #expect(offered(false) == [.mac, .calendar, .reminders] && offered(nil) == offered(false))
        #expect(offered(false, [widget("c", "claude-code")]).last == .claude, "what is there stays")
        #expect(Starter.allCases.allSatisfy { Preset.named($0.rawValue) != nil })
    }

    @Test func aWidgetTakesItsPlaceAndTheOthersStay() {
        func ids(_ widgets: [Widget], grouped: [Widget] = []) -> [String] { FirstBox(widgets + grouped, claudeInstalled: true).ids(widgets) }
        #expect(ids([]) == ["place:system", "place:calendar", "place:reminders", "place:claude-code"])
        #expect(ids([widget("r", "reminders")]) == ["place:system", "place:calendar", "r", "place:claude-code"])
        #expect(ids([widget("a"), widget("r", "reminders"), widget("system", "system")])
            == ["a", "r", "system", "place:calendar", "place:claude-code"], "the user's own order is kept")
        #expect(ids([widget("mine")]) == ["place:system", "place:calendar", "place:reminders", "place:claude-code", "mine"])
        #expect(ids([widget("r", "reminders")], grouped: [widget("system", "system")])
            == ["place:calendar", "r", "place:claude-code"], "This Mac is in a group: no place for a second one")
        #expect(Starter(place: "system") == nil && Starter(place: "place:system") == .mac)
    }

    @Test func knowsWhenItIsFull() {
        let three = ["system", "calendar", "reminders"].map { widget($0, $0) }
        #expect(FirstBox(three, claudeInstalled: false).isFull && FirstBox(three, claudeInstalled: false).holdsOnlyStarters)
        #expect(!FirstBox(three, claudeInstalled: true).isFull && !FirstBox(three, claudeInstalled: nil).isFull, "Claude Code's place is empty, or not known yet")
        #expect(!FirstBox(three + [widget("mine")], claudeInstalled: true).holdsOnlyStarters)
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
        model.add(.reminders)
        _ = try await saved(1)
        model.add(.mac)
        model.add(.mac)
        #expect(WidgetStore(folder: paths.widgets).load().widgets.count == 2, "a second tap before the reload adds nothing")
        let widgets = try await saved(2)
        #expect(widgets.map(\.title) == ["This Mac", "Reminders"])
        #expect(model.packing && Settings.load(paths).packing == true)
        model.hidePlaces()
        #expect(!model.packing && Settings.load(paths).packing == nil)
        await model.engine.suspend()
    }
}
