import Foundation
import Testing
import EkibenCore
@testable import Ekiben

typealias Widget = EkibenCore.Widget

@MainActor
@Suite(.serialized) struct UXTests {
    func home() throws -> Paths {
        let paths = Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-ux-tests-\(UUID().uuidString)"))
        try paths.create()
        return paths
    }

    func wait(_ seconds: Double = 30, until condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(condition())
    }

    func agent(_ paths: Paths, body: String) throws {
        let script = paths.scripts.appending(path: "test-agent.sh")
        try Data(("#!/bin/sh\n" + body).utf8).write(to: script)
        try Settings(agent: Agent(name: "Test Agent", command: ["/bin/sh", script.path]), hotkey: HotkeySettings(enabled: false)).save(paths)
    }

    @Test func askKeepsFullAnswersAndHistoryAndUndoPreservesLaterEdits() async throws {
        let paths = try home()
        let widgetFile = paths.widgets.appending(path: "job.json")
        let longAnswer = String(repeating: "answer ", count: 120)
        try agent(paths, body: """
        printf '%s' '{"id":"job","title":"Job","source":{"type":"push"}}' > '\(widgetFile.path)'
        printf '%s' '\(longAnswer)'
        """)
        let asker = Asker(paths: paths, port: 7650)
        asker.ask("Add a job")
        try await wait { !asker.busy }
        guard case let .answered(answer) = asker.phase else { Issue.record("Expected answer"); return }
        #expect(answer.count > 400)
        #expect(asker.history.first?.request == "Add a job")
        #expect(asker.touched == ["job"])
        #expect(asker.canUndo)
        #expect(asker.changeSummary?.contains("Added 1") == true)
        try WidgetStore(folder: paths.widgets).save(Widget(id: "job", title: "Edited later", source: .push))
        asker.undoChanges()
        #expect(WidgetStore(folder: paths.widgets).get("job")?.title == "Edited later")
        #expect(asker.undoProblem?.contains("edited since") == true)
        #expect(asker.touched.isEmpty)
        asker.ask("Try again")
        try await wait { !asker.busy }
        #expect(asker.history.map(\.request) == ["Try again", "Add a job"])
        asker.dismiss()
        #expect(asker.touched.isEmpty)
    }

    @Test func cancelledRequestsStillOfferUndoForPartialChanges() async throws {
        let paths = try home()
        let widgetFile = paths.widgets.appending(path: "partial.json")
        try agent(paths, body: """
        printf '%s' '{"id":"partial","title":"Partial","source":{"type":"push"}}' > '\(widgetFile.path)'
        sleep 30
        """)
        let asker = Asker(paths: paths, port: 7650)
        asker.ask("Start then cancel")
        try await wait { FileManager.default.fileExists(atPath: widgetFile.path) }
        asker.cancel()
        try await wait { !asker.busy }
        #expect(asker.phase == .cancelled)
        #expect(asker.canUndo)
        asker.undoChanges()
        #expect(!FileManager.default.fileExists(atPath: widgetFile.path))
    }

    @Test func widgetManagementReordersDuplicatesAndUndoesRemoval() async throws {
        let paths = try home()
        let store = WidgetStore(folder: paths.widgets)
        try store.save(Widget(id: "a", title: "A", source: .push, order: 0))
        try store.save(Widget(id: "b", title: "B", source: .push, order: 1))
        let model = AppModel(paths: paths, serve: false)
        try await wait { model.widgets.count == 2 }
        let a = try #require(store.get("a"))
        model.move(a, by: 1)
        #expect(store.load().widgets.map(\.id) == ["b", "a"])
        #expect(model.duplicate(a) == nil)
        #expect(store.get("a-2")?.pinned != true)
        model.togglePause(a)
        #expect(store.get("a")?.paused == true)
        model.remove(a)
        #expect(store.get("a") == nil)
        #expect(model.undoLabel != nil)
        model.undo()
        #expect(store.get("a") != nil)
        await model.engine.stop()
    }

    @Test func theAddFormFallsBackToThePresetsOwnAccentAndInterval() async throws {
        let model = AppModel(paths: try home(), serve: false)
        let system = try #require(model.presets.first { $0.id == "system" })
        #expect(system.defaults().accent == .green && system.defaults().every == 5)
        // Required fields still empty don't hide the defaults: JSON from a URL is teal and reads every 30 s.
        let json = try #require(model.presets.first { $0.id == "json-url" })
        #expect(json.defaults().accent == .teal && json.defaults().every == 30)
        #expect(json.defaults(["title": "Stars"]).title == "Stars")
        await model.engine.stop()
    }

    @Test func urlsOnlyOpenOrRefreshAndSettingsPreserveOtherFields() async throws {
        let paths = try home()
        try Settings(notificationsEnabled: false, hotkey: HotkeySettings(enabled: false)).save(paths)
        let store = WidgetStore(folder: paths.widgets)
        try store.save(Widget(id: "w", title: "W", source: .push))
        let model = AppModel(paths: paths, serve: false)
        try await wait { model.widgets.count == 1 }
        var opened = 0
        model.openPanel = { opened += 1 }
        #expect(model.handleURL(URL(string: "ekiben://open")!))
        #expect(opened == 1)
        #expect(model.handleURL(URL(string: "ekiben://refresh/w")!))
        #expect(!model.handleURL(URL(string: "ekiben://run/w")!))
        #expect(!model.handleURL(URL(string: "ekiben://refresh/missing")!))
        #expect(!model.handleURL(URL(string: "ekiben://open?command=bad")!))
        var settings = model.settings
        settings.agent = Agent(name: "Test", command: ["/bin/echo", "{prompt}"])
        model.settings = settings
        #expect(Settings.load(paths).hotkey?.enabled == false)
        await model.checkAgent()
        #expect(model.agentAvailable == true)
        #expect(model.connected.isEmpty)
        await model.engine.stop()
    }
    @Test func navigationLinksAreOpenOnlyAndRejectMalformedRoutes() async throws {
        let paths = try home()
        let store = WidgetStore(folder: paths.widgets)
        let widget = Widget(id: "w", title: "W", source: .push)
        try store.save(widget)
        let model = AppModel(paths: paths, serve: false)
        try await wait { model.widgets.count == 1 }
        var windows: [AppModel.LinkWindow] = []
        model.showWindow = { windows.append($0) }
        for route in ["settings", "add", "edit/w", "details/w", "widgets", "inbox"] {
            #expect(model.handleURL(URL(string: "ekiben://" + route)!))
        }
        let expected: [AppModel.LinkWindow] = [.settings, .add, .edit("w"), .details("w"), .widgets, .inbox]
        #expect(windows == expected)
        for text in ["https://settings", "ekiben://user@settings", "ekiben://settings:7650",
                     "ekiben://settings/extra", "ekiben://add?src=https://example.com/recipe", "ekiben://add#run",
                     "ekiben://edit", "ekiben://edit/missing", "ekiben://edit/w/action", "ekiben://run/w",
                     "ekiben://details/missing", "ekiben://inbox/extra", "ekiben://widgets?x=1"] {
            #expect(!model.handleURL(URL(string: text)!))
        }
        #expect(windows == expected)
        #expect(store.get("w") == widget)
        await model.engine.stop()
    }

    @Test func brokenCardsOfferAgentFixOnlyWithAnAgentAndCanBeRemovedWithUndo() async throws {
        let paths = try home()
        try Settings(agent: Agent(name: "Missing", command: ["ekiben-no-such-agent-\(UUID().uuidString)"]),
                     hotkey: HotkeySettings(enabled: false)).save(paths)
        let file = paths.widgets.appending(path: "bad.json")
        try Data("{ not json".utf8).write(to: file)
        let model = AppModel(paths: paths, serve: false)
        try await wait { model.state.broken.map(\.file) == ["bad.json"] }
        await model.checkAgent()
        #expect(!model.canAskAgent)
        model.removeBroken("bad.json")
        #expect(!FileManager.default.fileExists(atPath: file.path))
        try await wait { model.state.broken.isEmpty }
        #expect(model.undoLabel == "Removed bad.json")
        model.undo()
        #expect(FileManager.default.fileExists(atPath: file.path))
        var settings = model.settings
        settings.agent = Agent(name: "Test", command: ["/bin/echo", "{prompt}"])
        model.settings = settings
        await model.checkAgent()
        #expect(model.canAskAgent)
        await model.engine.stop()
    }
}
