import Foundation
import Testing
@testable import EkibenCore

@Suite struct FreshnessTests {
    @Test func repeatedSuccessAdvancesFreshnessWithoutChangingOutputTime() async throws {
        let home = try TempHome()
        let widget = Widget(id: "cpu", title: "CPU", source: .system(metric: "disk"))
        try WidgetStore(folder: home.paths.widgets).save(widget)
        let engine = Engine(paths: home.paths)
        let published = Published()
        await engine.start(path: "/usr/bin:/bin") { published.set($0) }
        #expect(await published.wait { $0.lastSuccess["cpu"] != nil && $0.refreshing.isEmpty })
        let before = await engine.current()
        await engine.refresh("cpu")
        let after = await engine.current()
        #expect(after.lastSuccess["cpu"]! > before.lastSuccess["cpu"]!)
        if after.samples["cpu"] == before.samples["cpu"] {
            #expect(after.updated["cpu"] == before.updated["cpu"])
        }
        await engine.stop()
    }

    @Test func pausedWidgetsOnlySampleManuallyAndPushKeepsItsOriginalAge() async throws {
        let home = try TempHome()
        let widget = Widget(id: "job", title: "Job", source: .push, paused: true)
        try WidgetStore(folder: home.paths.widgets).save(widget)
        var output = Output(); output.status = .ok
        StateStore(folder: home.paths.state).save("job", output)
        let old = Date(timeIntervalSince1970: 1000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: home.paths.state.appending(path: "job.json").path)
        let engine = Engine(paths: home.paths)
        await engine.start(path: "/usr/bin:/bin") { _ in }
        #expect(await engine.current().samples.isEmpty)
        await engine.refresh("job")
        let state = await engine.current()
        #expect(state.lastSuccess["job"] == old)
        #expect(!state.isStale("job"))
        await engine.stop()
    }

    @Test func stalePoliciesAndOldSettingsRemainCompatible() throws {
        var state = Engine.State()
        state.widgets = [Widget(id: "poll", title: "Poll", every: 10, source: .system(metric: "cpu")),
                         Widget(id: "push", title: "Push", source: .push)]
        let then = Date(timeIntervalSince1970: 1000)
        state.lastSuccess = ["poll": then, "push": then]
        #expect(state.isStale("poll", at: then.addingTimeInterval(31)))
        #expect(!state.isStale("push", at: then.addingTimeInterval(10000)))
        state.widgets[1].staleAfter = 5
        #expect(state.isStale("push", at: then.addingTimeInterval(6)))
        state.widgets[1].paused = true
        #expect(!state.isStale("push", at: then.addingTimeInterval(6)))
        let settings = try JSONDecoder().decode(Settings.self, from: Data("{}".utf8))
        #expect(settings.notificationsEnabled != true)
        #expect(settings.hotkey == nil)
        #expect(!Widget(id: "bad", title: "Bad", source: .push, staleAfter: -1).problems().isEmpty)
    }
}
