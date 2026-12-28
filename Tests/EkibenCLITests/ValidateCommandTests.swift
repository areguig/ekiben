import EkibenCore
import Foundation
import Testing
@testable import EkibenCLI

@Suite struct ValidateCommandTests {
    @Test func acceptsValidOutputWithoutTheApp() {
        let input = Data(#"{"v":1,"status":"busy","state":"Generating","value":28.364,"unit":"tok/s","rows":[{"label":"Context","value":50836}]}"#.utf8)
        let result = ValidateCommand.run(arguments: [], input: input)
        #expect(result == ValidateCommand.Result(status: 0, problems: [], warnings: []))
    }

    @Test func reportsEverySchemaProblemAndExits65() {
        let input = Data(#"{"v":2,"status":"green","colour":"red","progress":3,"rows":[{"value":1}]}"#.utf8)
        let result = ValidateCommand.run(arguments: [], input: input)
        #expect(result.status == 65)
        #expect(result.warnings.isEmpty)
        #expect(result.problems.contains { $0.hasPrefix("$.v:") })
        #expect(result.problems.contains { $0.hasPrefix("$.status:") })
        #expect(result.problems.contains { $0.hasPrefix("$.colour: unknown field") })
        #expect(result.problems.contains { $0.hasPrefix("$.progress:") })
        #expect(result.problems.contains { $0.hasPrefix("$.rows[0].label") })
        #expect(result.problems.allSatisfy { !$0.contains("\n") })
    }

    @Test func shortenedOutputExitsZeroWithWarnings() {
        let json = #"{"v":1,"title":"\#(String(repeating: "t", count: 70))"}"#
        let result = ValidateCommand.run(arguments: [], input: Data(json.utf8))
        #expect(result.status == 0)
        #expect(result.problems.isEmpty)
        #expect(result.warnings == ["Shortened the title to 60 characters; only the shortened text is kept"])
    }

    @Test func rejectsEmptyAndNonJSONInput() {
        for input in [Data("  \n".utf8), Data("Temperature: 61C".utf8)] {
            let result = ValidateCommand.run(arguments: [], input: input)
            #expect(result.status == 65)
            #expect(result.problems.count == 1)
            #expect(result.warnings.isEmpty)
        }
    }

    @Test func rejectsArgumentsAsUsageErrors() {
        for arguments in [["output.json"], ["--size", "small"], ["--help"]] {
            let result = ValidateCommand.run(arguments: arguments, input: Data())
            #expect(result.status == 64)
            #expect(result.problems == [EkibenCLI.usage])
            #expect(result.warnings.isEmpty)
        }
    }

    @Test func rejectsInputBeyondTheRunnerLimit() {
        let input = Data(repeating: 0x20, count: Runner.stdoutLimit + 1)
        let result = ValidateCommand.run(arguments: [], input: input)
        #expect(result.status == 65)
        #expect(result.problems == ["$: output is too large; maximum is \(Runner.stdoutLimit) bytes"])
        #expect(result.warnings.isEmpty)
    }

    @Test func readerStopsAfterLimitBeforeEOF() throws {
        let bytes = Data("abcdefghij".utf8)
        var offset = 0, reads = 0
        let result = try EkibenCLI.readStandardInput(limit: 4) { requested in
            reads += 1
            guard offset < bytes.count else { return Data() }
            let end = min(offset + min(requested, 2), bytes.count)
            let chunk = bytes.subdata(in: offset..<end)
            offset = end
            return chunk
        }
        #expect(result == Data("abcdef".utf8))
        #expect(reads == 3)
        #expect(offset == 6, "the reader consumed input after exceeding the limit")
    }
}
