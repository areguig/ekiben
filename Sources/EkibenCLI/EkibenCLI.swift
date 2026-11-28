import Darwin
import Foundation
import EkibenCore

@main
struct EkibenCLI {
    static func main() async {
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            guard args.count >= 2, args[0] == "source" else { throw RecipeAdapters.Problem("Usage: ekiben-cli source <recipe> --name value") }
            var options: [String: String] = [:]
            var index = 2
            while index < args.count {
                let arg = args[index]
                guard arg.hasPrefix("--"), arg.count > 2 else { throw RecipeAdapters.Problem("Expected a named option") }
                let pair = String(arg.dropFirst(2)).split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let name = String(pair[0])
                guard options[name] == nil else { throw RecipeAdapters.Problem("Duplicate option") }
                if pair.count == 2 { options[name] = String(pair[1]); index += 1 }
                else {
                    guard index + 1 < args.count else { throw RecipeAdapters.Problem("Missing option value") }
                    options[name] = args[index + 1]; index += 2
                }
            }
            let output = try await RecipeAdapters().output(args[1], options: options)
            let data = try WidgetStore.encoder.encode(output)
            if case let .failure(errors) = Output.parse(data) { throw errors }
            FileHandle.standardOutput.write(data + Data("\n".utf8))
        } catch {
            FileHandle.standardError.write(Data("Unavailable: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}
