import Darwin
import Foundation
import EkibenCore

@main
struct EkibenCLI {
    static func main() async {
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            if args == ["--version"] {
                print(AppVersion.line(executable: AppVersion.running))
                return
            }
            if args == ["--help"] || args == ["-h"] {
                print(usage)
                return
            }
            if args == ["report", "--json", "-"] {
                let input = try readStandardInput(limit: Runner.stdoutLimit)
                guard input.count <= Runner.stdoutLimit else { throw CLIProblem("Report is too large") }
                let port = Int(ProcessInfo.processInfo.environment["EKIBEN_PORT"] ?? "7650") ?? 0
                let result = try await InboxClient.report(input, port: port)
                FileHandle.standardOutput.write(result)
                return
            }
            if args.first == "validate" {
                let arguments = Array(args.dropFirst())
                let input = arguments.isEmpty ? try readStandardInput(limit: Runner.stdoutLimit) : Data()
                let result = ValidateCommand.run(arguments: arguments, input: input)
                for warning in result.warnings {
                    FileHandle.standardError.write(Data("Warning: \(diagnosticLine(warning))\n".utf8))
                }
                for problem in result.problems {
                    let line = result.status == 65 ? diagnosticLine(problem) : problem
                    FileHandle.standardError.write(Data("\(line)\n".utf8))
                }
                if result.status != 0 { exit(result.status) }
                return
            }
            if args.first == "mcp" {
                let options = try namedOptions(Array(args.dropFirst()))
                guard Set(options.keys).isSubset(of: ["home", "port"]) else { throw CLIProblem("Unknown MCP option") }
                let paths = options["home"].map { Paths(root: URL(fileURLWithPath: Runner.expand($0))) } ?? .standard
                let port = Int(options["port"] ?? ProcessInfo.processInfo.environment["EKIBEN_PORT"] ?? "7650") ?? 0
                guard (1...65535).contains(port) else { throw CLIProblem("Invalid Ekiben port") }
                try await MCPBridge.run(paths: paths, port: port)
                return
            }
            if args.first == "source" { throw CLIProblem("This widget now uses editable templates. Open Ekiben to migrate it, then approve its script.") }
            FileHandle.standardError.write(Data("\(usage)\n".utf8))
            exit(64)
        } catch {
            FileHandle.standardError.write(Data("Unavailable: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    static let usage = """
        Usage: ekiben-cli report --json -    send a report (JSON on stdin) to Ekiben's inbox
               ekiben-cli validate < output.json    check schema-v1 output without running Ekiben
               ekiben-cli mcp [--home <folder>] [--port <n>]    the MCP bridge agents start
               ekiben-cli --version | --help
        """

    /// Escapes controls from untrusted schema text without changing the stored validation errors.
    private static func diagnosticLine(_ text: String) -> String {
        var line = ""
        for scalar in text.unicodeScalars {
            if scalar.value == 0x0A { line += #"\n"#; continue }
            if scalar.value == 0x0D { line += #"\r"#; continue }
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator:
                line += String(format: "\\u{%04X}", scalar.value)
            default:
                line.unicodeScalars.append(scalar)
            }
        }
        return line
    }

    /// Reads at most one chunk past the limit, then returns without waiting for EOF.
    static func readStandardInput(limit: Int, readChunk: (Int) throws -> Data? = { try FileHandle.standardInput.read(upToCount: $0) }) throws -> Data {
        var input = Data()
        while input.count <= limit, let chunk = try readChunk(8192), !chunk.isEmpty {
            input.append(chunk)
        }
        return input
    }

    static func namedOptions(_ args: [String]) throws -> [String: String] {
        var options: [String: String] = [:]
        var index = 0
        while index < args.count {
            let arg = args[index]
            guard arg.hasPrefix("--"), arg.count > 2 else { throw CLIProblem("Expected a named option") }
            let pair = String(arg.dropFirst(2)).split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let name = String(pair[0])
            guard !name.isEmpty, options[name] == nil else { throw CLIProblem("Empty or duplicate option") }
            if pair.count == 2 { options[name] = String(pair[1]); index += 1 }
            else {
                guard index + 1 < args.count else { throw CLIProblem("Missing option value") }
                options[name] = args[index + 1]; index += 2
            }
        }
        return options
    }
}

private struct CLIProblem: Error, LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
