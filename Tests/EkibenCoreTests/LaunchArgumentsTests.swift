import EkibenCore
import Foundation
import Testing

/// #34: `--version`, `--help` and mistakes never reach the app's lifecycle, so they can't start a second instance.
struct LaunchArgumentsTests {
    @Test func versionAndHelpWinWhereverTheyAre() {
        #expect(LaunchArguments.parse(["--version"]) == .version)
        #expect(LaunchArguments.parse(["--help"]) == .help)
        #expect(LaunchArguments.parse(["-h"]) == .help)
        #expect(LaunchArguments.parse(["--home", "/tmp/e", "--version"]) == .version)
    }

    @Test func supportedFlagsRun() {
        #expect(LaunchArguments.parse([]) == .run(LaunchOptions()))
        #expect(LaunchArguments.parse(["--home", "/tmp/e", "--port", "7651", "--snapshot", "/tmp/s", "--no-menu-bar"])
            == .run(LaunchOptions(home: "/tmp/e", port: 7651, snapshot: "/tmp/s", noMenuBar: true)))
        #expect(LaunchArguments.parse(["--port=7652"]) == .run(LaunchOptions(port: 7652)))
    }

    @Test func macOSDefaultsArgumentsAreSkipped() {
        #expect(LaunchArguments.parse(["-NSDocumentRevisionsDebugMode", "YES", "--no-menu-bar"])
            == .run(LaunchOptions(noMenuBar: true)))
        #expect(LaunchArguments.parse(["-psn_0_12345"]) == .run(LaunchOptions()))
    }

    @Test func mistakesAreUsageErrors() {
        #expect(LaunchArguments.parse(["--bogus"]) == .usageError("Unknown option: --bogus"))
        #expect(LaunchArguments.parse(["--home", "--no-menu-bar"]) == .usageError("--home needs a value"))
        #expect(LaunchArguments.parse(["--home"]) == .usageError("--home needs a value"))
        #expect(LaunchArguments.parse(["--home", "-h"]) == .usageError("--home needs a value"))
        #expect(LaunchArguments.parse(["--snapshot", "-h"]) == .usageError("--snapshot needs a value"))
        #expect(LaunchArguments.parse(["--port", "-5"]) == .usageError("--port needs a value"))
        #expect(LaunchArguments.parse(["--home="]) == .usageError("--home needs a value"))
        #expect(LaunchArguments.parse(["--port", "seventy"]) == .usageError("Invalid port: seventy"))
        #expect(LaunchArguments.parse(["--port", "0"]) == .usageError("Invalid port: 0"))
        #expect(LaunchArguments.parse(["--port", "70000"]) == .usageError("Invalid port: 70000"))
        #expect(LaunchArguments.parse(["--no-menu-bar=yes"]) == .usageError("--no-menu-bar takes no value"))
        #expect(LaunchArguments.parse(["stray"]) == .usageError("Unexpected argument: stray"))
    }

    @Test func versionComesFromTheBundleTheExecutableIsIn() throws {
        let app = try Self.bundle(version: "9.8.7", build: "654")
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        let executable = app.appending(path: "Contents/MacOS/Ekiben")
        #expect(AppVersion.line(executable: executable) == "Ekiben 9.8.7 (654)")
        #expect(AppVersion.line(executable: URL(fileURLWithPath: "/nonexistent/Ekiben")) == "Ekiben development build")
        let bad = app.appending(path: "Contents/Info.plist")
        try Data("not a plist".utf8).write(to: bad)
        #expect(AppVersion.line(executable: executable) == "Ekiben development build")
    }

    /// A temporary `Ekiben.app` with only its Info.plist.
    static func bundle(version: String, build: String, in parent: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let folder = parent.appending(path: "launch-\(UUID().uuidString)")
        let app = folder.appending(path: "Ekiben.app")
        try FileManager.default.createDirectory(at: app.appending(path: "Contents/MacOS"), withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleShortVersionString": version, "CFBundleVersion": build]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appending(path: "Contents/Info.plist"))
        return app
    }

    /// Restart passes on this instance's folder and port, resolved where it was started, so the replacement started
    /// from another working directory reads the same ones back.
    @Test func relaunchArgumentsKeepTheSameFolderAndPortFromAnyDirectory() throws {
        let started = URL(fileURLWithPath: "/tmp/work/here", isDirectory: true)
        for given in [["--home", "./data", "--port", "7651"], ["--home=../data", "--port=7651", "--no-menu-bar", "-AppleLanguages", "(fr)"]] {
            guard case let .run(options) = LaunchArguments.parse(given) else { Issue.record("rejected \(given)"); continue }
            let passed = options.relaunchArguments(from: started)
            guard case let .run(again) = LaunchArguments.parse(passed) else { Issue.record("rejected \(passed)"); continue }
            let folder = URL(fileURLWithPath: options.home!, relativeTo: started).standardizedFileURL.path
            #expect(again.home == folder && again.home!.hasPrefix("/"), "\(passed)")
            #expect(again.port == 7651 && again.noMenuBar == options.noMenuBar)
        }
        #expect(LaunchOptions(home: "/Users/me/data", snapshot: "/tmp/shots").relaunchArguments(from: started) == ["--home", "/Users/me/data"])
        #expect(LaunchOptions().relaunchArguments(from: started).isEmpty)
    }
}

/// The real executables, as a person or an agent runs them, in a temporary bundle with its own Info.plist.
/// Every run has a timeout and an isolated `--home`, so a regression that launches the app fails here instead of
/// touching the real data folder.
@Suite(.serialized) struct LaunchSmokeTests {
    struct Run { let status: Int32; let out: String; let err: String }

    /// The products folder this test bundle was built into (`…/Debug/EkibenCoreTests.xctest/Contents/MacOS/…`).
    private static var binaries: URL? {
        var info = Dl_info()
        guard dladdr(#dsohandle, &info) != 0, let path = info.dli_fname else { return nil }
        var url = URL(fileURLWithPath: String(cString: path)).resolvingSymlinksInPath()
        while url.pathExtension != "xctest", url.path != "/" { url.deleteLastPathComponent() }
        return url.path == "/" ? nil : url.deletingLastPathComponent()
    }

    /// Every child gets a throwaway data folder through EKIBEN_HOME and a throwaway working directory, whatever its
    /// arguments, so a parsing regression that starts the app can't reach the real ~/.config/ekiben or write a
    /// folder named after an option where the test runs.
    private func run(_ executable: URL, _ arguments: [String], isolation: URL, input: Data? = nil) async throws -> Run {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(
            ["EKIBEN_HOME": isolation.appending(path: "env-home").path, "EKIBEN_PORT": "1"]) { $1 }
        process.currentDirectoryURL = isolation.appending(path: "cwd")
        let out = Pipe(), err = Pipe(), standardInput = Pipe()
        process.standardOutput = out
        process.standardError = err
        if input != nil { process.standardInput = standardInput }
        try process.run()
        let output = Task.detached { out.fileHandleForReading.readDataToEndOfFile() }
        let errors = Task.detached { err.fileHandleForReading.readDataToEndOfFile() }
        let inputWrite = Task.detached { () -> String? in
            guard let input else {
                try? standardInput.fileHandleForWriting.close()
                return nil
            }
            do {
                try standardInput.fileHandleForWriting.write(contentsOf: input)
            } catch {
                try? standardInput.fileHandleForWriting.close()
                return error.localizedDescription
            }
            try? standardInput.fileHandleForWriting.close()
            return nil
        }
        let deadline = Date().addingTimeInterval(20)
        while process.isRunning, Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
            Issue.record("\(executable.lastPathComponent) \(arguments) was still running after 20 s")
        }
        let outputData = await output.value
        let errorData = await errors.value
        let writeProblem = await inputWrite.value
        if let writeProblem, process.terminationStatus == 0 {
            Issue.record("stdin write failed: \(writeProblem)")
        }
        let text = { (data: Data) in String(decoding: data, as: UTF8.self) }
        return Run(status: process.terminationStatus, out: text(outputData), err: text(errorData))
    }

    @Test func argumentCommandsExitWithoutLaunching() async throws {
        let built = try #require(Self.binaries)
        // Beside the products, so the hard links stay on their volume.
        let app = try LaunchArgumentsTests.bundle(version: "9.8.7", build: "654", in: built)
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        let home = app.deletingLastPathComponent().appending(path: "home").path
        let macOS = app.appending(path: "Contents/MacOS")
        for name in ["Ekiben", "ekiben-cli"] {
            let source = built.appending(path: name)
            try #require(FileManager.default.isExecutableFile(atPath: source.path), "build \(name) first")
            // A hard link, not a copy: macOS scans a new 100 MB executable on its first launch, which stalls the
            // other tests' processes.
            try FileManager.default.linkItem(at: source, to: macOS.appending(path: name))
        }
        // The app links Sparkle from beside its executable (`@loader_path`), as a debug build does.
        for framework in try FileManager.default.contentsOfDirectory(atPath: built.path) where framework.hasSuffix(".framework") {
            try FileManager.default.createSymbolicLink(at: macOS.appending(path: framework), withDestinationURL: built.appending(path: framework))
        }
        let ekiben = macOS.appending(path: "Ekiben"), cli = macOS.appending(path: "ekiben-cli")
        let isolation = app.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: isolation.appending(path: "cwd"), withIntermediateDirectories: true)
        let run = { (exe: URL, args: [String]) in try await self.run(exe, args, isolation: isolation) }

        let version = try await run(ekiben, ["--home", home, "--version"])
        #expect(version.status == 0 && version.out == "Ekiben 9.8.7 (654)\n" && version.err.isEmpty)
        let help = try await run(ekiben, ["--home", home, "--help"])
        #expect(help.status == 0 && help.out.contains("--no-menu-bar") && help.err.isEmpty)
        let unknown = try await run(ekiben, ["--home", home, "--bogus"])
        #expect(unknown.status == 64 && unknown.out.isEmpty && unknown.err.contains("Unknown option: --bogus"))
        let missing = try await run(ekiben, ["--home", "--no-menu-bar"])
        #expect(missing.status == 64 && missing.err.contains("--home needs a value"))
        let swallowed = try await run(ekiben, ["--home", "-h"])
        #expect(swallowed.status == 64 && swallowed.err.contains("--home needs a value"))

        let cliVersion = try await run(cli, ["--version"])
        #expect(cliVersion.status == 0 && cliVersion.out == "Ekiben 9.8.7 (654)\n")
        let cliHelp = try await run(cli, ["--help"])
        #expect(cliHelp.status == 0 && cliHelp.out.contains("ekiben-cli mcp") && cliHelp.out.contains("ekiben-cli validate"))
        let cliUnknown = try await run(cli, ["--bogus"])
        #expect(cliUnknown.status == 64 && cliUnknown.err.contains("Usage: ekiben-cli"))
        let valid = try await self.run(cli, ["validate"], isolation: isolation, input: Data(#"{"v":1,"value":42}"#.utf8))
        #expect(valid.status == 0 && valid.out.isEmpty && valid.err.isEmpty)
        let invalid = try await self.run(cli, ["validate"], isolation: isolation, input: Data(#"{"v":2,"status":"green"}"#.utf8))
        #expect(invalid.status == 65 && invalid.out.isEmpty)
        #expect(invalid.err.contains("$.v: must be 1\n") && invalid.err.contains("$.status:"))
        let newlineKey = try await self.run(cli, ["validate"], isolation: isolation,
                                            input: Data(#"{"v":1,"bad\nkey":true}"#.utf8))
        #expect(newlineKey.status == 65 && newlineKey.out.isEmpty)
        #expect(newlineKey.err.split(separator: "\n").count == 1)
        #expect(newlineKey.err.contains(#"$.bad\nkey: unknown field"#) && newlineKey.err.hasSuffix("\n"))
        let controlKey = "bad\r\u{1B}\u{2028}\u{202E}\u{2029}key"
        let controlObject: [String: Any] = ["v": 1, controlKey: true]
        let controlInput = try JSONSerialization.data(withJSONObject: controlObject)
        let controlDiagnostic = try await self.run(cli, ["validate"], isolation: isolation, input: controlInput)
        #expect(controlDiagnostic.status == 65 && controlDiagnostic.out.isEmpty)
        #expect(controlDiagnostic.err.split(separator: "\n").count == 1)
        #expect(controlDiagnostic.err.contains(#"$.bad\r\u{001B}\u{2028}\u{202E}\u{2029}key: unknown field"#))
        #expect(!controlDiagnostic.err.contains("\r"))
        #expect(!controlDiagnostic.err.contains("\u{1B}") && !controlDiagnostic.err.contains("\u{2028}"))
        #expect(!controlDiagnostic.err.contains("\u{202E}") && !controlDiagnostic.err.contains("\u{2029}"))
        let shortened = try await self.run(cli, ["validate"], isolation: isolation,
                                      input: Data(#"{"v":1,"title":"\#(String(repeating: "t", count: 70))"}"#.utf8))
        #expect(shortened.status == 0 && shortened.out.isEmpty && shortened.err.hasPrefix("Warning: Shortened the title"))
        let badArguments = try await run(cli, ["validate", "--size", "small"])
        #expect(badArguments.status == 64 && badArguments.out.isEmpty && badArguments.err.contains("Usage: ekiben-cli"))
        var atLimit = Data(#"{"v":1,"value":42}"#.utf8)
        atLimit.append(Data(repeating: 0x20, count: Runner.stdoutLimit - atLimit.count))
        let exactLimit = try await self.run(cli, ["validate"], isolation: isolation, input: atLimit)
        #expect(exactLimit.status == 0 && exactLimit.out.isEmpty && exactLimit.err.isEmpty)
        var overLimit = atLimit
        overLimit.append(0x20)
        let beyondLimit = try await self.run(cli, ["validate"], isolation: isolation, input: overLimit)
        #expect(beyondLimit.status == 65 && beyondLimit.out.isEmpty)
        #expect(beyondLimit.err == "$: output is too large; maximum is \(Runner.stdoutLimit) bytes\n")
        let reportBeyondLimit = try await self.run(cli, ["report", "--json", "-"], isolation: isolation, input: overLimit)
        #expect(reportBeyondLimit.status == 1 && reportBeyondLimit.err.contains("Report is too large"))

        let development = try await run(built.appending(path: "Ekiben"), ["--home", home, "--version"])
        #expect(development.status == 0 && development.out == "Ekiben development build\n")
        #expect(!FileManager.default.fileExists(atPath: home), "a version or usage run created the data folder")
        #expect(!FileManager.default.fileExists(atPath: isolation.appending(path: "env-home").path), "a run started the app on EKIBEN_HOME")
        #expect(try FileManager.default.contentsOfDirectory(atPath: isolation.appending(path: "cwd").path).isEmpty,
                "a run wrote into its working directory")
    }
}
