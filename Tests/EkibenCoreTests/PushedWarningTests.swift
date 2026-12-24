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

    /// #32: a state file written by a script, an agent or by hand is read like pushed output.
    @Test func stateFilesOnDiskAreCheckedLikePushedOutput() async throws {
        let home = try TempHome()
        let widget = Widget(id: "job", title: "Job", source: .push)
        let states = StateStore(folder: home.paths.state)
        let sampler = Sampler(approvals: Approvals(file: home.paths.approvals), states: states, path: "/usr/bin:/bin")
        let file = home.paths.state.appending(path: "job.json")

        #expect(await sampler.run(widget).sample == .waiting)

        try Data(#"{"v": 1, "value": 4, "unit": "runners"}"#.utf8).write(to: file)
        let number = await sampler.run(widget).sample.output
        #expect(number?.value == "4" && number?.unit == "runners")

        try Data(#"{"value": "4"}"#.utf8).write(to: file)
        #expect(await sampler.run(widget).sample == .schemaError([#"state/job.json: $.v: missing; set "v": 1"#]))
        try Data("not json".utf8).write(to: file)
        guard case let .schemaError(notJSON) = await sampler.run(widget).sample else { Issue.record("not JSON was accepted"); return }
        #expect(notJSON.first?.hasPrefix("state/job.json: $: not JSON") == true)

        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        guard case let .failed(reason) = await sampler.run(widget).sample else { Issue.record("an unreadable file wasn't a read error"); return }
        #expect(reason.hasPrefix("state/job.json can't be read"))
    }

    @Test func savedOutputRoundTripsThroughTheChecker() throws {
        let home = try TempHome()
        let states = StateStore(folder: home.paths.state)
        let rich = try Output.check(Data("""
            {"v":1,"status":"warn","value":12.5,"unit":"GB","state":"Filling","title":"Disk","subtitle":"Macintosh HD",
             "icon":"internaldrive","progress":0.8,"spark":[{"t":1700000000,"v":1},{"t":1700000060,"v":2}],
             "rows":[{"label":"Free","value":3,"status":"ok"}],"tiles":[{"label":"Used","value":"80%"}],
             "gauges":[{"label":"Disk","value":0.8,"status":"warn"}]}
            """.utf8)).get()
        states.save("disk", rich.output)
        #expect(states.read("disk") == .output(CheckedOutput(output: rich.output, shortened: [])))
    }

    /// A reload keeps a push's shortening notes; a hand edit reports its own and never inherits the old ones.
    @Test func aHandEditReportsItsOwnShorteningOnly() throws {
        let home = try TempHome()
        let states = StateStore(folder: home.paths.state)
        let pushed = try Output.check(Data(#"{"v":1,"state":"\#(String(repeating: "x", count: 128))"}"#.utf8)).get()
        states.save("job", pushed.output, shortened: pushed.shortened)
        #expect(states.loadChecked("job")?.shortened == pushed.shortened)
        let edit = #"{"v":1,"title":"\#(String(repeating: "t", count: 80))"}"#
        try Data(edit.utf8).write(to: home.paths.state.appending(path: "job.json"))
        let reread = try #require(states.loadChecked("job"))
        #expect(reread.shortened == (try Output.check(Data(edit.utf8)).get().shortened))
        #expect(!reread.shortened.isEmpty && reread.shortened != pushed.shortened)
    }

    /// A number whose full text is longer than the field's limit reads the same after save and reload, with the same
    /// notes, whether it came from a push or from a hand-written file.
    @Test func aLongNumberIsStableAcrossSaveAndReload() throws {
        let home = try TempHome()
        let states = StateStore(folder: home.paths.state)
        for json in [#"{"v":1,"value":1e25}"#, #"{"v":1,"value":-123456789012345678901234567890.5,"rows":[{"label":"big","value":1e70}]}"#] {
            let pushed = try Output.check(Data(json.utf8)).get()
            states.save("big", pushed.output, shortened: pushed.shortened)
            let reread = try #require(states.loadChecked("big"))
            #expect(reread.output == pushed.output, "\(json)")
            #expect(reread.shortened == pushed.shortened && pushed.shortened.isEmpty, "\(json)")
            #expect(pushed.output.value?.count ?? 0 <= Limits.text("value") && pushed.output.value?.contains("…") == false)
            try Data(json.utf8).write(to: home.paths.state.appending(path: "big.json"))
            #expect(states.loadChecked("big") == pushed, "a hand-written file reads like the push")
        }
        #expect(try Output.check(Data(#"{"v":1,"value":1e25}"#.utf8)).get().output.value == "1e+25")
    }

    /// State an older Ekiben saved (a long number kept as a 26-character string, with its matching notes) reads
    /// unclipped on the first read after the upgrade, with no new push. A hand edit is still checked.
    @Test func stateSavedByAnOlderVersionReadsUnchangedAfterTheUpgrade() throws {
        let home = try TempHome()
        let states = StateStore(folder: home.paths.state)
        var legacy = Output(); legacy.v = 1; legacy.value = "10000000000000000000000000"
        states.save("big", legacy, shortened: ["an older note"]) // the same writer as before: bytes and their digest
        let bytes = try Data(contentsOf: home.paths.state.appending(path: "big.json"))
        #expect(String(decoding: bytes, as: UTF8.self).contains(#""10000000000000000000000000""#), "kept as text")
        let first = try #require(states.loadChecked("big"))
        #expect(first.output.value == "10000000000000000000000000" && first.shortened == ["an older note"])

        // The same text edited by hand no longer matches the notes: checked, shortened, and its own note only.
        try Data(String(decoding: bytes, as: UTF8.self).replacingOccurrences(of: "100000", with: "200000").utf8)
            .write(to: home.paths.state.appending(path: "big.json"))
        let edited = try #require(states.loadChecked("big"))
        #expect(edited.output.value?.hasSuffix("…") == true && edited.shortened.count == 1 && edited.shortened != ["an older note"])
    }

    @Test func olderStateWithoutItsNotesIsCheckedUntilTheNextPush() throws {
        let home = try TempHome()
        let states = StateStore(folder: home.paths.state)
        // What an older version left when writing its notes failed: the long number as text, and no notes file.
        try FileManager.default.createDirectory(at: home.paths.state, withIntermediateDirectories: true)
        try Data(#"{"v":1,"value":"10000000000000000905969664"}"#.utf8).write(to: home.paths.state.appending(path: "big.json"))
        #expect(!FileManager.default.fileExists(atPath: home.paths.state.appending(path: ".warnings/big.json").path))
        let first = try #require(states.loadChecked("big"))
        #expect(first.output.value?.hasSuffix("…") == true && first.shortened.count == 1, "can't be told from a hand-written file")

        // The next push saves it again, with its notes, and it reads in full from then on.
        guard case let .success(pushed) = Output.check(Data(#"{"v":1,"value":1e25}"#.utf8)) else { Issue.record("rejected"); return }
        states.save("big", pushed.output, shortened: pushed.shortened)
        let next = try #require(states.loadChecked("big"))
        #expect(next.output.value == "1e+25" && next.shortened.isEmpty)
    }


    /// Before 1.3 a blank value was saved as it came, whole or shortened.
    @Test(arguments: ["", String(repeating: " ", count: 23) + "…"])
    func anOldBlankValueIsDroppedWhenRestored(blank: String) throws {
        let home = try TempHome()
        let states = StateStore(folder: home.paths.state)
        var old = Output()
        old.status = .error; old.value = blank; old.unit = "%"; old.state = "Down"
        old.rows = [Row(label: "size", value: "1000000000000000000000000")]
        states.save("job", old, shortened: ["Shortened the title to 60 characters; only the shortened text is kept"])
        let checked = try #require(StateStore(folder: home.paths.state).loadChecked("job"))
        #expect(checked.output.value == nil && checked.output.state == "Down" && checked.output.rows == old.rows)
        #expect(checked.shortened.count == 1, "its notes are kept")
        #expect(PinValues.labels(checked.output) == ["size"])
        #expect(PinValues.resolve(checked.output, showing: "Main value")?.text == "Down")
        old.state = nil
        states.save("job", old)
        #expect(WidgetAttention(states.load("job").map(Sample.output))?.word == "Error")
    }
}
