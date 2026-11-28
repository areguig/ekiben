import Foundation
import Testing
@testable import EkibenCore

@Suite struct RunReportTests {
    let path = "/usr/bin:/bin"

    @Test func approvalAndExecutionProduceDifferentReportsAndCopyExcludesOutput() async throws {
        let home = try TempHome()
        let script = try home.script("report.sh", """
        echo 'api_key="pretend key"' >&2
        echo '{"v":1,"subtitle":"Bearer pretend-token","value":"done"}'
        """)
        let widget = Widget(id: "job", title: "Job", source: .command(argv: [script, "--token", "pretend-argument"], timeout: 5))
        let approvals = Approvals(file: home.paths.approvals)
        let sampler = Sampler(approvals: approvals, states: StateStore(folder: home.paths.state), path: path)
        let blocked = await sampler.run(widget)
        #expect(blocked.report.outcome == .needsApproval)
        #expect(blocked.report.approval == .required)
        #expect(blocked.report.exitCode == nil)
        try approvals.approve("job", command: [script, "--token", "pretend-argument"], path: path)
        let ran = await sampler.run(widget)
        #expect(ran.report.outcome == .success)
        #expect(ran.report.approval == .approved)
        #expect(ran.report.exitCode == 0)
        #expect(ran.report.command?.last == "<redacted>")
        #expect(!ran.report.stdout.contains("pretend-token"))
        #expect(!ran.report.stderr.contains("pretend key"))
        #expect(!ran.report.copyText().contains("stdout:"))
        #expect(ran.report.copyText(includeOutput: true).contains("stdout:"))
        #expect(ran.report.duration >= 0)
    }

    @Test func timeoutsAndMissingExecutablesHaveSpecificReasons() async throws {
        let home = try TempHome()
        let sampler = Sampler(approvals: Approvals(file: home.paths.approvals), states: StateStore(folder: home.paths.state), path: path)
        let missing = await sampler.run(Widget(id: "missing", title: "Missing", source: .command(argv: ["no-such-ekiben-program"], timeout: 1)))
        #expect(missing.report.approval == .executableMissing)
        #expect(missing.report.outcome == .failed)
        let script = try home.script("timeout.sh", "sleep 3")
        try Approvals(file: home.paths.approvals).approve("timeout", command: [script], path: path)
        let timed = await sampler.run(Widget(id: "timeout", title: "Timeout", source: .command(argv: [script], timeout: 0.5)))
        #expect(timed.report.outcome == .timedOut)
        #expect(timed.report.message?.contains("0.5") == true)
    }

    @Test func HTTPReportsCaptureBoundedOutputAndScrubEndpointCredentials() async throws {
        let home = try TempHome()
        let data = Data((String(repeating: " ", count: 9000) + #"{"v":1,"value":"ok"}"#).utf8)
        let sampler = Sampler(approvals: Approvals(file: home.paths.approvals), states: StateStore(folder: home.paths.state), path: path,
                              fetch: Fetch(json: { _ in .unreachable }, data: { _ in data }))
        let run = await sampler.run(Widget(id: "http", title: "HTTP", source: .http(url: "http://user:pass@127.0.0.1/data?token=pretend", map: nil)))
        #expect(run.sample.output?.value == "ok")
        #expect(run.report.stdout.count <= 8192)
        #expect(run.report.truncated)
        #expect(run.report.exitCode == nil)
        #expect(run.report.endpoint?.contains("user:pass") == false)
        #expect(run.report.endpoint?.contains("pretend") == false)
    }

    @Test func previewDoesNotOverwriteTheLiveReport() async throws {
        let home = try TempHome()
        let widget = Widget(id: "w", title: "W", source: .system(metric: "cpu"))
        try WidgetStore(folder: home.paths.widgets).save(widget)
        let engine = Engine(paths: home.paths)
        let published = Published()
        await engine.start(path: path) { published.set($0) }
        #expect(await published.wait { $0.reports["w"] != nil })
        let report = await engine.current().reports["w"]
        _ = await engine.preview(widget)
        #expect(await engine.current().reports["w"] == report)
        await engine.stop()
    }
}
