import AppKit
import Sparkle

/// Installs a release in place. Ekiben's own daily check finds releases and says so; Sparkle only acts on a click,
/// so its automatic checks stay off (SUEnableAutomaticChecks is false) and it never asks at launch.
@MainActor final class Updater {
    private let controller: SPUStandardUpdaterController?

    init(info: [String: Any] = Bundle.main.infoDictionary ?? [:]) {
        controller = Self.isConfigured(info)
            ? SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
            : nil
    }

    /// A build without a feed and a public key (swift run, ad hoc builds) links to the release page instead.
    var canInstall: Bool { controller != nil }

    /// Shows Sparkle's window: release notes, then Install and Relaunch. Nothing installs without that click.
    func install() {
        NSApp.activate()
        controller?.checkForUpdates(nil)
    }

    nonisolated static func isConfigured(_ info: [String: Any]) -> Bool {
        // Plain http is accepted only from this Mac, for update tests; archives are still signature-checked.
        guard let feed = (info["SUFeedURL"] as? String).flatMap(URL.init(string:)),
              feed.scheme == "https" || (feed.scheme == "http" && feed.host == "127.0.0.1"),
              let key = info["SUPublicEDKey"] as? String, Data(base64Encoded: key)?.count == 32 else { return false }
        return true
    }
}
