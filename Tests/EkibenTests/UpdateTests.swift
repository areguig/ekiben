import Foundation
import Testing
import EkibenCore
@testable import Ekiben

@MainActor @Suite struct UpdateTests {
    /// A data folder given relative to where Ekiben started (`EKIBEN_HOME=./data`, no `--home`) comes back as the
    /// same absolute folder, with the same port, for the replacement started elsewhere.
    @Test func restartPassesTheFolderAndPortThisInstanceOpened() throws {
        let started = FileManager.default.temporaryDirectory.appending(path: "ekiben-restart-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: started) }
        let paths = Paths(root: URL(fileURLWithPath: "./data", relativeTo: started))
        let model = AppModel(paths: paths, port: 7651, serve: false, menuBarEnabled: false)
        let folder = started.appending(path: "data").standardizedFileURL.path
        #expect(model.restartArguments.prefix(4) == ["--home", folder, "--port", "7651"])
        guard case let .run(again) = LaunchArguments.parse(model.restartArguments) else { Issue.record("rejected"); return }
        #expect(again.home == folder && again.port == 7651)
    }

    @Test func noticesArePersistedOnceAndNeverRaiseWidgetAttention() async throws {
        let paths = Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-update-tests-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        var settings = Settings(notificationsEnabled: true)
        settings.checkForUpdates = false
        try settings.save(paths)
        let checker = UpdateChecker { request in
            (Data(#"{"tag_name":"v1.1","html_url":"https://github.com/areguig/ekiben/releases/tag/v1.1","name":"New"}"#.utf8),
             HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        var sent = 0
        let model = AppModel(paths: paths, serve: false, updateChecker: checker,
                             updateNotification: { _ in sent += 1; return true }, appVersion: "1.0")
        await model.checkForUpdates()
        await model.checkForUpdates()
        #expect(sent == 1)
        #expect(model.availableUpdate?.version == "1.1")
        #expect(model.glance.words == nil)
        #expect(Settings.load(paths).updateLastCheck != nil)
        #expect(Settings.load(paths).updateLastNotified == "1.1")
        let restarted = AppModel(paths: paths, serve: false, updateChecker: checker,
                                 updateNotification: { _ in sent += 1; return true }, appVersion: "1.0")
        await restarted.checkForUpdates()
        #expect(sent == 1)
        var off = restarted.settings
        off.notificationsEnabled = false
        off.updateLastNotified = nil
        restarted.settings = off
        await restarted.checkForUpdates()
        #expect(sent == 1)
        #expect(restarted.availableUpdate != nil)
    }

    @Test func missingReleaseRecordsAttemptWithoutAnError() async throws {
        let paths = Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-update-tests-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let checker = UpdateChecker { request in
            (Data(), HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!)
        }
        let model = AppModel(paths: paths, serve: false, updateChecker: checker, appVersion: "1.0")
        await model.checkForUpdates()
        #expect(model.availableUpdate == nil)
        #expect(model.problem == nil)
        #expect(model.notificationProblem == nil)
        #expect(Settings.load(paths).updateLastCheck != nil)
    }
    /// #40: the panel's update spot offers Restart for a newer installed version, ahead of a release to download.
    @Test func aNewerInstalledVersionOffersRestartAheadOfTheDownload() throws {
        let release = AppRelease(version: "1.3.0", url: URL(string: "https://github.com/areguig/ekiben/releases/tag/v1.3.0")!, name: "1.3.0")
        #expect(UpdateBanner.of(installed: "1.2.2", available: release) == .restart("1.2.2"))
        #expect(UpdateBanner.of(installed: nil, available: release) == .update(release))
        #expect(UpdateBanner.of(installed: nil, available: nil) == nil)

        let root = FileManager.default.temporaryDirectory.appending(path: "ekiben-installed-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = Paths(root: root.appending(path: "data"))
        var settings = Settings(); settings.checkForUpdates = false
        try settings.save(paths)
        let app = root.appending(path: "Ekiben.app")
        func install(_ version: String) throws {
            try? FileManager.default.removeItem(at: app)
            try FileManager.default.createDirectory(at: app.appending(path: "Contents"), withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": version], format: .xml, options: 0)
                .write(to: app.appending(path: "Contents/Info.plist"))
        }
        try install("1.2.1")
        let model = AppModel(paths: paths, serve: false, appVersion: "1.2.1", appBundle: app)
        model.checkInstalledVersion()
        #expect(model.updateBanner == nil)
        try install("1.2.2")
        model.checkInstalledVersion()
        #expect(model.updateBanner == .restart("1.2.2"))
        try FileManager.default.removeItem(at: app.appending(path: "Contents/Info.plist"))
        model.checkInstalledVersion()
        #expect(model.updateBanner == nil, "a bundle being replaced leaves the normal notice")
    }

}

@Suite struct UpdaterTests {
    @Test func installsInPlaceOnlyWithAFeedAndAPublicKey() {
        let key = Data(repeating: 7, count: 32).base64EncodedString()
        let feed = "https://github.com/areguig/ekiben/releases/latest/download/appcast.xml"
        #expect(Updater.isConfigured(["SUFeedURL": feed, "SUPublicEDKey": key]))
        #expect(Updater.isConfigured(["SUFeedURL": "http://127.0.0.1:8765/appcast.xml", "SUPublicEDKey": key]))
        #expect(!Updater.isConfigured(["SUFeedURL": feed]))
        #expect(!Updater.isConfigured(["SUFeedURL": feed, "SUPublicEDKey": "not a key"]))
        #expect(!Updater.isConfigured(["SUFeedURL": "http://example.com/appcast.xml", "SUPublicEDKey": key]))
        #expect(!Updater.isConfigured([:]))
    }
}
