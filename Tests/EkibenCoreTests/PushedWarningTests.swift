import Foundation
import Testing
@testable import EkibenCore

struct PushedWarningTests {
    @Test func warningsSurviveSamplingAndRestartUntilTheNextOutput() async throws {
        let home = try TempHome()
        let widget = Widget(id: "job", title: "Job", source: .push)
        let states = StateStore(folder: home.paths.state)
        let checked = try Output.check(Data(#"{"v":1,"state":"\#(String(repeating: "x", count: 128))"}"#.utf8)).get()
        #expect(checked.shortened.first?.contains("only the shortened text is kept") == true)
        states.save(widget.id, checked.output, shortened: checked.shortened)
        let restarted = StateStore(folder: home.paths.state)
        let sampler = Sampler(approvals: Approvals(file: home.paths.approvals), states: restarted, path: "/usr/bin:/bin")
        let first = await sampler.run(widget)
        let again = await sampler.run(widget)
        #expect(first.report.shortened == checked.shortened && again.report.shortened == checked.shortened)
        #expect(first.report.copyText().contains("only the shortened text is kept"))
        #expect(first.sample.output?.state?.count == 60)
        states.save(widget.id, checked.output) // An explicit fresh output clears notes, even with equal content.
        #expect(await sampler.run(widget).report.shortened.isEmpty)
        states.save(widget.id, checked.output, shortened: checked.shortened)
        var edited = Output(); edited.value = "New hand edit"
        try JSONEncoder().encode(edited).write(to: home.paths.state.appending(path: "job.json"), options: .atomic)
        #expect(await sampler.run(widget).report.shortened.isEmpty)
    }
    @Test func unavailableDiagnosticStorageDoesNotBlockPushedData() throws {
        let home = try TempHome()
        try Data("blocked metadata directory".utf8).write(to: home.paths.state.appending(path: ".warnings"))
        var output = Output(); output.value = "still saved"
        let states = StateStore(folder: home.paths.state)
        states.save("job", output, shortened: ["a note"])
        #expect(states.load("job") == output)
    }

}
