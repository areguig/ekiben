import Foundation
import Testing
@testable import EkibenCore

/// Collects what the engine publishes, to wait for a state.
final class Published: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Engine.State()

    func set(_ state: Engine.State) { lock.lock(); last = state; lock.unlock() }

    var state: Engine.State { lock.lock(); defer { lock.unlock() }; return last }

    func wait(_ seconds: Double = 5, until done: (Engine.State) -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if done(state) { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return done(state)
    }
}

@Suite(.serialized) struct EngineTests {
    let path = "/usr/bin:/bin"

    func started(_ home: TempHome) async -> (Engine, Published) {
        let engine = Engine(paths: home.paths)
        let published = Published()
        await engine.start(path: path) { published.set($0) }
        return (engine, published)
    }

    @Test func picksUpWidgetFilesWrittenByHand() async throws {
        let home = try TempHome()
        let (engine, published) = await started(home)
        defer { Task { await engine.stop() } }
        try WidgetStore(folder: home.paths.widgets).save(Widget(id: "sys", title: "System", source: .system(metric: "cpu")))
        #expect(await published.wait { $0.samples["sys"]?.output?.unit == "%" })
        try WidgetStore(folder: home.paths.widgets).delete("sys")
        #expect(await published.wait { $0.widgets.isEmpty && $0.samples.isEmpty })
    }

    @Test func approvingACommandRunsIt() async throws {
        let home = try TempHome()
        let script = try home.script("v.sh", #"echo '{"v":1,"value":"up"}'"#)
        try WidgetStore(folder: home.paths.widgets).save(Widget(id: "v", title: "V", source: .command(argv: [script], timeout: nil)))
        let (engine, published) = await started(home)
        defer { Task { await engine.stop() } }
        #expect(await published.wait { $0.samples["v"] == .needsApproval(command: [script], changed: false) })
        try await engine.approve(widget: "v")
        #expect(await published.wait { $0.samples["v"]?.output?.value == "up" })
    }

    @Test func actionsRunOnlyOnceApproved() async throws {
        let home = try TempHome()
        let marker = home.paths.root.appending(path: "ran")
        let script = try home.script("act.sh", "touch '\(marker.path)'")
        try WidgetStore(folder: home.paths.widgets).save(Widget(id: "w", title: "W", source: .push,
                                                                actions: [Action(id: "go", label: "Go", command: [script])]))
        let (engine, published) = await started(home)
        defer { Task { await engine.stop() } }
        #expect(await published.wait { !$0.widgets.isEmpty })

        let refused = await engine.run(widget: "w", action: "go")
        #expect(refused.isError)
        #expect(!FileManager.default.fileExists(atPath: marker.path))

        try await engine.approve(widget: "w", action: "go")
        #expect(await engine.actionVerdict(widget: "w", action: "go") == .approved)
        let done = await engine.run(widget: "w", action: "go")
        #expect(!done.isError)
        #expect(FileManager.default.fileExists(atPath: marker.path))
    }

    @Test func unknownActionIsAnError() async throws {
        let home = try TempHome()
        let (engine, _) = await started(home)
        defer { Task { await engine.stop() } }
        #expect(await engine.run(widget: "nope", action: "x").isError)
    }
}
