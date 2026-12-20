import Darwin
@testable import EkibenCore
import Foundation
import Testing

/// #40: a newer Ekiben installed under the running one is noticed, and Restart leaves that version running.
@Suite(.serialized) struct InstalledUpdateTests {
    /// A bundle at `folder/Ekiben.app` whose executable writes the version in its Info.plist and its arguments to `marker`;
    /// started with `--stay`, it keeps running (its pid in `marker.pid`).
    static func app(in folder: URL, version: String, marker: URL? = nil) throws -> URL {
        let app = folder.appending(path: "Ekiben.app")
        try? FileManager.default.removeItem(at: app)
        let macOS = app.appending(path: "Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleShortVersionString": version, "CFBundleExecutable": "run",
                                   "CFBundleIdentifier": "app.ekiben.tests.relaunch-\(UUID().uuidString)",
                                   "CFBundlePackageType": "APPL", "LSUIElement": true]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appending(path: "Contents/Info.plist"))
        let script = macOS.appending(path: "run")
        // The version, then each argument on its own line, so argument boundaries show.
        let body = marker.map { """
            { /usr/bin/plutil -extract CFBundleShortVersionString raw "${0%/MacOS/run}/Info.plist"; printf '%s\\n' "$@"; } > '\($0.path).part'
            mv '\($0.path).part' '\($0.path)'
            if [ "$1" = "--stay" ]; then echo $$ > '\($0.path).pid'; exec sleep 30; fi
            """ } ?? "true"
        try Data("""
            #!/bin/sh
            \(body)
            """.utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return app
    }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "installed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func onlyAStrictlyNewerInstalledVersionCounts() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        var app = try Self.app(in: folder, version: "1.2.1")
        #expect(InstalledUpdate.version(of: app, newerThan: "1.2.1") == nil)
        #expect(InstalledUpdate.version(of: app, newerThan: "1.2.2") == nil)
        #expect(InstalledUpdate.version(of: app, newerThan: "dev") == nil)
        // The whole bundle replaced, as Homebrew and a copy over the app do.
        app = try Self.app(in: folder, version: "1.2.2")
        #expect(InstalledUpdate.version(of: app, newerThan: "1.2.1") == "1.2.2")
        #expect(InstalledUpdate.version(of: app, newerThan: "1.1.1") == "1.2.2")
    }

    @Test func aMissingOrMalformedPlistSaysNothing() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = try Self.app(in: folder, version: "1.2.2")
        let plist = app.appending(path: "Contents/Info.plist")
        try Data("half written".utf8).write(to: plist)
        #expect(InstalledUpdate.version(of: app, newerThan: "1.2.1") == nil)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": "1.3-beta"], format: .xml, options: 0).write(to: plist)
        #expect(InstalledUpdate.version(of: app, newerThan: "1.2.1") == nil)
        try FileManager.default.removeItem(at: plist)
        #expect(InstalledUpdate.version(of: app, newerThan: "1.2.1") == nil)
        #expect(InstalledUpdate.version(of: folder.appending(path: "Gone.app"), newerThan: "1.2.1") == nil)
    }

    /// Through Launch Services, as Restart does: the old app starts the helper with its own pid and quits. The helper
    /// outlives it, opens the app at that path only once it has exited, and the version installed there now runs with
    /// the same arguments, one for one.
    @Test func restartOpensTheInstalledVersionOnceTheOldProcessHasExited() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let marker = folder.appending(path: "running")
        _ = try Self.app(in: folder, version: "1.2.1", marker: marker)
        let app = try Self.app(in: folder, version: "1.2.2", marker: marker)
        let arguments = ["--home", "/tmp/my data", "--port", "7651"]
        let helper = InstalledUpdate.relaunchArguments(app, after: "PID", arguments: arguments, open: "/usr/bin/open")

        // Stands in for the running app: starts the helper with its own pid, keeps running a moment, then exits.
        let old = Process()
        old.executableURL = URL(fileURLWithPath: "/bin/sh")
        old.arguments = ["-c", #"s=$1; shift 3; /bin/sh -c "$s" relaunch $$ "$@" </dev/null >/dev/null 2>&1 & sleep 1.5; exit 0"#,
                         "old"] + helper.dropFirst()
        try old.run()
        try await Task.sleep(for: .milliseconds(1000))
        #expect(old.isRunning && !FileManager.default.fileExists(atPath: marker.path), "opened while the old process still ran")
        old.waitUntilExit()
        #expect(old.terminationStatus == 0)

        let deadline = Date().addingTimeInterval(15)
        while !FileManager.default.fileExists(atPath: marker.path), Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
        let lines = (try? String(contentsOf: marker, encoding: .utf8))?.split(separator: "\n", omittingEmptySubsequences: false).dropLast()
        #expect(lines.map(Array.init) == ["1.2.2"] + arguments.map { Substring($0) })
    }

    /// The Restart action itself: it starts the helper for the process it quits, and quits. Without the helper nothing
    /// opens; without quitting, the helper keeps waiting and nothing opens either.
    @Test func restartStartsTheHelperThenQuits() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let marker = folder.appending(path: "running")
        let app = try Self.app(in: folder, version: "1.2.2", marker: marker)
        let running = Process() // stands in for the app being restarted
        running.executableURL = URL(fileURLWithPath: "/bin/sleep")
        running.arguments = ["30"]
        try running.run()
        defer { if running.isRunning { running.terminate() } }

        try InstalledUpdate.restart(app, arguments: ["--home", "/tmp/my data"], pid: running.processIdentifier) {
            running.terminate()
        }
        let deadline = Date().addingTimeInterval(15)
        while !FileManager.default.fileExists(atPath: marker.path), Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
        #expect((try? String(contentsOf: marker, encoding: .utf8)) == "1.2.2\n--home\n/tmp/my data\n")
    }

    /// Another instance of the same app keeps running (another data folder): Restart still starts a new process,
    /// with the restarted instance's arguments, instead of bringing that one forward.
    @Test func restartLaunchesANewInstanceBesideAnotherOneOfTheSameApp() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let marker = folder.appending(path: "running")
        let app = try Self.app(in: folder, version: "1.2.2", marker: marker)
        let other = Process()
        other.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        other.arguments = ["-n", app.path, "--args", "--stay"]
        try other.run()
        let pidFile = URL(fileURLWithPath: marker.path + ".pid")
        var deadline = Date().addingTimeInterval(15)
        while (try? String(contentsOf: pidFile, encoding: .utf8)) == nil, Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
        let otherPID = try #require((try? String(contentsOf: pidFile, encoding: .utf8)).flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) })
        defer { kill(otherPID, SIGTERM) }
        try FileManager.default.removeItem(at: marker)

        let running = Process()
        running.executableURL = URL(fileURLWithPath: "/bin/sleep")
        running.arguments = ["30"]
        try running.run()
        defer { if running.isRunning { running.terminate() } }
        try InstalledUpdate.restart(app, arguments: ["--home", "/tmp/my data"], pid: running.processIdentifier) { running.terminate() }
        deadline = Date().addingTimeInterval(15)
        while !FileManager.default.fileExists(atPath: marker.path), Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
        #expect((try? String(contentsOf: marker, encoding: .utf8)) == "1.2.2\n--home\n/tmp/my data\n")
        #expect(kill(otherPID, 0) == 0, "the other instance keeps running")
    }

    /// A quit that failed: the old process still runs at the deadline, so nothing opens beside it.
    @Test func nothingOpensWhileTheOldProcessStillRunsAtTheDeadline() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let marker = folder.appending(path: "running")
        let app = try Self.app(in: folder, version: "1.2.2", marker: marker)
        let stuck = Process()
        stuck.executableURL = URL(fileURLWithPath: "/bin/sleep")
        stuck.arguments = ["30"]
        try stuck.run()
        defer { stuck.terminate() }
        try InstalledUpdate.restart(app, arguments: [], pid: stuck.processIdentifier, wait: 0.5) {}
        try await Task.sleep(for: .milliseconds(2500))
        stuck.terminate()
        try await Task.sleep(for: .milliseconds(1000))
        #expect(!FileManager.default.fileExists(atPath: marker.path), "opened beside a process that didn't quit")
    }
}
