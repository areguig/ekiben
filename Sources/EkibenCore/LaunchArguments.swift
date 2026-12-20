import Foundation

/// The app's command line, parsed once at the entry point before AppKit or the model exist, so `--help`,
/// `--version` and a mistyped flag never start a second instance.
public enum LaunchCommand: Equatable, Sendable {
    case run(LaunchOptions)
    case help
    case version
    case usageError(String)
}

public struct LaunchOptions: Equatable, Sendable {
    public var home: String?
    public var port: Int?
    public var snapshot: String?
    public var noMenuBar = false

    public init(home: String? = nil, port: Int? = nil, snapshot: String? = nil, noMenuBar: Bool = false) {
        self.home = home
        self.port = port
        self.snapshot = snapshot
        self.noMenuBar = noMenuBar
    }
}

extension LaunchOptions {
    /// The arguments that start another instance on the same data folder and port, from any working directory: a
    /// relative `--home` is resolved against `directory`, where this instance resolved it. A snapshot run quits on its
    /// own and is never restarted, so `--snapshot` isn't passed on.
    public func relaunchArguments(from directory: URL) -> [String] {
        var arguments: [String] = []
        if let home { arguments += ["--home", URL(fileURLWithPath: home, relativeTo: directory).standardizedFileURL.path] }
        if let port { arguments += ["--port", String(port)] }
        if noMenuBar { arguments.append("--no-menu-bar") }
        return arguments
    }
}

public enum LaunchArguments {
    public static let usage = """
        Usage: Ekiben [--home <folder>] [--port <n>] [--snapshot <folder>] [--no-menu-bar]
               Ekiben --version | --help
          --home <folder>      use another data folder (default ~/.config/ekiben)
          --port <n>           serve agents on another port, 1–65535 (default 7650)
          --snapshot <folder>  save pictures of the app to the folder and quit
          --no-menu-bar        no menu bar item and no panel shortcut (tests, evaluations)
          --version            print the version and build, then quit
          --help               print this help, then quit
        """

    /// `arguments` excludes the program name. Single-dash arguments (`-AppleLanguages (fr)`,
    /// `-NSDocumentRevisionsDebugMode YES`) belong to macOS's defaults and are skipped with their value.
    public static func parse(_ arguments: [String]) -> LaunchCommand {
        var options = LaunchOptions()
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            index += 1
            if argument == "--help" || argument == "-h" { return .help }
            if argument == "--version" { return .version }
            guard argument.hasPrefix("--") else {
                guard argument.hasPrefix("-"), argument.count > 1 else { return .usageError("Unexpected argument: \(argument)") }
                if index < arguments.count, !arguments[index].hasPrefix("-") { index += 1 }
                continue
            }
            let parts = argument.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let flag = String(parts[0])
            if flag == "--no-menu-bar" {
                guard parts.count == 1 else { return .usageError("--no-menu-bar takes no value") }
                options.noMenuBar = true
                continue
            }
            guard ["--home", "--port", "--snapshot"].contains(flag) else { return .usageError("Unknown option: \(flag)") }
            let value: String
            if parts.count == 2 { value = String(parts[1]) }
            else {
                // An option where the value should be (`--home -h`, `--home --no-menu-bar`) means the value is missing.
                guard index < arguments.count, !arguments[index].hasPrefix("-") else { return .usageError("\(flag) needs a value") }
                value = arguments[index]
                index += 1
            }
            guard !value.isEmpty else { return .usageError("\(flag) needs a value") }
            switch flag {
            case "--home": options.home = value
            case "--snapshot": options.snapshot = value
            default:
                guard let port = Int(value), (1...65535).contains(port) else { return .usageError("Invalid port: \(value)") }
                options.port = port
            }
        }
        return .run(options)
    }
}

/// The version of the app bundle an executable sits in (`Contents/MacOS/<exe>` → `Contents/Info.plist`), read by
/// path so the app and `ekiben-cli` report the same metadata that `scripts/build-app.sh` stamped.
public enum AppVersion {
    public static let developmentBuild = "development build"

    public static func info(executable: URL) -> (version: String, build: String?)? {
        let plist = executable.resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let dictionary = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let version = dictionary["CFBundleShortVersionString"] as? String, !version.isEmpty
        else { return nil }
        return (version, dictionary["CFBundleVersion"] as? String)
    }

    /// "Ekiben 1.2.2 (297)", or "Ekiben development build" outside a packaged app.
    public static func line(executable: URL) -> String {
        guard let info = info(executable: executable) else { return "Ekiben \(developmentBuild)" }
        return "Ekiben \(info.version)" + (info.build.map { " (\($0))" } ?? "")
    }

    public static var running: URL {
        Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
    }
}
