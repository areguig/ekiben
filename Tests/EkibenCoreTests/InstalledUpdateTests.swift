import Darwin
import EkibenCore
import Foundation
import Testing

/// #40: a newer Ekiben installed under the running one is noticed, and Restart leaves that version running.
struct InstalledUpdateTests {
    /// A bundle at `folder/Ekiben.app` whose executable writes the version in its Info.plist to `marker`.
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
        try Data("""
            #!/bin/sh
            echo "$(/usr/bin/plutil -extract CFBundleShortVersionString raw "${0%/MacOS/run}/Info.plist") $*" > '\(marker?.path ?? "/dev/null")'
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

    /// Through Launch Services, as Restart does: the app at that path opens only after the old process exits, and the
    /// version that runs is the one installed there now.
    @Test func restartOpensTheInstalledVersionOnceTheOldProcessHasExited() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let marker = folder.appending(path: "running-version")
        _ = try Self.app(in: folder, version: "1.2.1", marker: marker)
        let app = try Self.app(in: folder, version: "1.2.2", marker: marker)
        let old = Process()
        old.executableURL = URL(fileURLWithPath: "/bin/sleep")
        old.arguments = ["30"]
        try old.run()
        defer { if old.isRunning { old.terminate() } }

        try InstalledUpdate.relaunch(app, after: old.processIdentifier, arguments: ["--home", "/tmp/my data"])
        try await Task.sleep(for: .milliseconds(800))
        #expect(!FileManager.default.fileExists(atPath: marker.path), "opened while the old process still ran")
        old.terminate()
        let deadline = Date().addingTimeInterval(15)
        while !FileManager.default.fileExists(atPath: marker.path) || (try? String(contentsOf: marker, encoding: .utf8))?.isEmpty != false,
              Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
        #expect((try? String(contentsOf: marker, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) == "1.2.2 --home /tmp/my data")
    }
}
