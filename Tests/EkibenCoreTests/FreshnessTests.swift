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

@Suite struct ReloadTests {
    @Test func metadataChangesDoNotRestartAnActiveCommand() async throws {
        let home = try TempHome()
        let marker = home.paths.root.appending(path: "launches")
        let release = home.paths.root.appending(path: "release")
        // Runs until the test has reloaded (4 s at most), so the reload always meets an active command.
        let script = try home.script("slow.sh", """
        echo started >> '\(marker.path)'
        for i in $(seq 80); do [ -f '\(release.path)' ] && break; sleep 0.05; done
        [ -f '\(release.path)' ] || exit 1
        echo '{"v":1,"value":"ready"}'
        """)
        var widget = Widget(id: "slow", title: "Slow", every: 60, source: .command(argv: [script], timeout: 5))
        let store = WidgetStore(folder: home.paths.widgets)
        try store.save(widget)
        try Approvals(file: home.paths.approvals).approve("slow", command: [script], path: "/usr/bin:/bin")
        let engine = Engine(paths: home.paths)
        let published = Published()
        await engine.start(path: "/usr/bin:/bin") { published.set($0) }
        // Generous deadlines: a loaded machine (CI, mutation testing) can take seconds to launch the script.
        #expect(await published.wait(30) { _ in FileManager.default.fileExists(atPath: marker.path) })
        widget.pinned = true; widget.title = "Renamed"
        try store.save(widget)
        await engine.reload()
        try Data().write(to: release)
        #expect(await published.wait(30) { $0.samples["slow"]?.output?.value == "ready" })
        let launches = try String(contentsOf: marker, encoding: .utf8).split(separator: "\n")
        #expect(launches.count == 1)
        await engine.stop()
    }

    @Test func changingSourceDropsThePreviousSourcesSample() async throws {
        let home = try TempHome()
        let store = WidgetStore(folder: home.paths.widgets)
        var widget = Widget(id: "w", title: "W", source: .push, paused: true)
        try store.save(widget)
        StateStore(folder: home.paths.state).save("w", Output())
        let engine = Engine(paths: home.paths)
        await engine.start(path: "/usr/bin:/bin") { _ in }
        await engine.refresh("w")
        #expect(await engine.current().lastSuccess["w"] != nil)
        widget.source = .system(metric: "cpu")
        try store.save(widget)
        await engine.reload()
        #expect(await engine.current().samples["w"] == nil)
        #expect(await engine.current().lastSuccess["w"] == nil)
        await engine.stop()
    }
}
