import Foundation
import EkibenCore

/// Offline schema-v1 validation for widget scripts and CI.
enum ValidateCommand {
    struct Result: Equatable, Sendable {
        let status: Int32
        let problems: [String]
        let warnings: [String]
    }

    static func run(arguments: [String], input: Data) -> Result {
        guard arguments.isEmpty else {
            return Result(status: 64, problems: [EkibenCLI.usage], warnings: [])
        }
        guard input.count <= Runner.stdoutLimit else {
            return Result(status: 65, problems: ["$: output is too large; maximum is \(Runner.stdoutLimit) bytes"], warnings: [])
        }
        switch Output.check(input) {
        case let .success(checked):
            return Result(status: 0, problems: [], warnings: checked.shortened)
        case let .failure(errors):
            return Result(status: 65, problems: errors.problems, warnings: [])
        }
    }
}
