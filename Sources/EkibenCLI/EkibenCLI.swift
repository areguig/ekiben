import Darwin
import Foundation
import EkibenCore

@main
struct EkibenCLI {
    static func main() async {
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            if args == ["report", "--json", "-"] {
                var input = Data()
                while let chunk = try FileHandle.standardInput.read(upToCount: 8192), !chunk.isEmpty {
                    input.append(chunk)
                    guard input.count <= 1 << 20 else { throw RecipeAdapters.Problem("Report is too large") }
                }
                let port = Int(ProcessInfo.processInfo.environment["EKIBEN_PORT"] ?? "7650") ?? 0
                let result = try await InboxClient.report(input, port: port)
                FileHandle.standardOutput.write(result)
                return
            }
            if args.first == "mcp" {
                let options = try namedOptions(Array(args.dropFirst()))
                guard Set(options.keys).isSubset(of: ["home", "port"]) else { throw RecipeAdapters.Problem("Unknown MCP option") }
                let paths = options["home"].map { Paths(root: URL(fileURLWithPath: Runner.expand($0))) } ?? .standard
                let port = Int(options["port"] ?? ProcessInfo.processInfo.environment["EKIBEN_PORT"] ?? "7650") ?? 0
                guard (1...65535).contains(port) else { throw RecipeAdapters.Problem("Invalid Ekiben port") }
                try await MCPBridge.run(paths: paths, port: port)
                return
            }
            guard args.count >= 2, args[0] == "source" else { throw RecipeAdapters.Problem("Usage: ekiben-cli report --json - OR mcp OR source <recipe> --name value") }
            let options = try namedOptions(Array(args.dropFirst(2)))
            let output = try await RecipeAdapters().output(args[1], options: options)
            let data = try WidgetStore.encoder.encode(output)
            if case let .failure(errors) = Output.parse(data) { throw errors }
            FileHandle.standardOutput.write(data + Data("\n".utf8))
        } catch {
            FileHandle.standardError.write(Data("Unavailable: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    private static func namedOptions(_ args: [String]) throws -> [String: String] {
        var options: [String: String] = [:]
        var index = 0
        while index < args.count {
            let arg = args[index]
            guard arg.hasPrefix("--"), arg.count > 2 else { throw RecipeAdapters.Problem("Expected a named option") }
            let pair = String(arg.dropFirst(2)).split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let name = String(pair[0])
            guard !name.isEmpty, options[name] == nil else { throw RecipeAdapters.Problem("Empty or duplicate option") }
            if pair.count == 2 { options[name] = String(pair[1]); index += 1 }
            else {
                guard index + 1 < args.count else { throw RecipeAdapters.Problem("Missing option value") }
                options[name] = args[index + 1]; index += 2
            }
        }
        return options
    }
}
