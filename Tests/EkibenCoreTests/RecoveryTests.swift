import Foundation
import Testing
@testable import EkibenCore

private actor ReplySource {
    var healthy = true
    var calls = 0
    func reply() -> Data? {
        calls += 1
        return healthy ? Data(#"{"v":1,"value":"fresh"}"#.utf8) : nil
    }
    func fail() { healthy = false }
    func recover() { healthy = true }
}

@Suite struct RecoveryTests {
    @Test func failureRetainsLastGoodAndBackoffResetsAfterSuccess() async throws {
        let home = try TempHome()
        let source = ReplySource()
        let fetch = Fetch(json: { _ in .unreachable }, data: { _ in await source.reply() })
        try WidgetStore(folder: home.paths.widgets).save(Widget(id: "http", title: "HTTP", every: 60,
            source: .http(url: "http://127.0.0.1:3210", map: nil)))
        let engine = Engine(paths: home.paths, fetch: fetch)
        let published = Published()
        await engine.start(path: "/usr/bin:/bin") { published.set($0) }
        #expect(await published.wait { $0.lastSuccess["http"] != nil && !$0.refreshing.contains("http") })
        let success = await engine.current().lastSuccess["http"]
        await source.fail()
        await engine.refresh("http")
        await engine.refresh("http")
        let failed = await engine.current()
        #expect(failed.samples["http"]?.output == nil)
        #expect(failed.lastGood["http"]?.value == "fresh")
        #expect(failed.lastSuccess["http"] == success)
        #expect(failed.failures["http"] == 2)
        #expect(Engine.retryDelay(interval: 60, failures: 2) == 120)
        #expect(Engine.retryDelay(interval: 60, failures: 10) == 300)
        #expect(Engine.retryDelay(interval: 3600, failures: 10) == 3600)
        await source.recover()
        await engine.refresh("http")
        #expect(await engine.current().failures["http"] == nil)
        #expect(await engine.current().lastSuccess["http"]! > success!)
        await engine.stop()
    }

    @Test func sleepStopsSamplingAndWakeReadsCurrentDefinitionsOnce() async throws {
        let home = try TempHome()
        let source = ReplySource()
        let fetch = Fetch(json: { _ in .unreachable }, data: { _ in await source.reply() })
        var widget = Widget(id: "http", title: "HTTP", every: 60, source: .http(url: "http://127.0.0.1:3210", map: nil))
        let store = WidgetStore(folder: home.paths.widgets)
        try store.save(widget)
        let engine = Engine(paths: home.paths, fetch: fetch)
        let published = Published()
        await engine.start(path: "/usr/bin:/bin") { published.set($0) }
        #expect(await published.wait { $0.lastSuccess["http"] != nil && $0.refreshing.isEmpty })
        await engine.suspend()
        let calls = await source.calls
        let beforeWake = await engine.current().lastSuccess["http"]
        await engine.refresh("http")
        #expect(await source.calls == calls)
        #expect(await engine.current().nextRefresh.isEmpty)
        widget.title = "Renamed during sleep"
        try store.save(widget)
        await engine.resume()
        #expect(await published.wait { $0.widgets.first?.title == widget.title && $0.lastSuccess["http"] != beforeWake && $0.refreshing.isEmpty })
        #expect(await source.calls == calls + 1)
        await engine.stop()
    }

    @Test func networkRecoveryRetriesFailedSourcesWithoutResamplingHealthyOnes() async throws {
        let home = try TempHome()
        let failed = ReplySource(), healthy = ReplySource()
        await failed.fail()
        let fetch = Fetch(json: { _ in .unreachable }, data: { url in
            if url.path == "/failed" { return await failed.reply() }
            return await healthy.reply()
        })
        let store = WidgetStore(folder: home.paths.widgets)
        for name in ["failed", "healthy"] {
            try store.save(Widget(id: name, title: name, every: 60,
                source: .http(url: "http://127.0.0.1:3210/\(name)", map: nil)))
        }
        let engine = Engine(paths: home.paths, fetch: fetch)
        let published = Published()
        await engine.start(path: "/usr/bin:/bin") { published.set($0) }
        #expect(await published.wait { $0.samples.count == 2 && $0.refreshing.isEmpty })
        let goodCalls = await healthy.calls
        await failed.recover()
        await engine.networkRestored()
        #expect(await published.wait { $0.samples["failed"]?.output?.value == "fresh" })
        #expect(await healthy.calls == goodCalls)
        await engine.stop()
    }
}
