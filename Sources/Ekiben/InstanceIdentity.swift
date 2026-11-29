import EkibenCore
import Foundation

/// Test and development instances must be distinguishable from the owner's installed app.
struct InstanceIdentity: Sendable {
    let folder: URL
    let customHome: Bool
    let debug: Bool
    /// Off for `--snapshot`: the label tells live instances apart in the menu bar; snapshots picture the product.
    let labelled: Bool

    nonisolated init(root: URL, defaultRoot: URL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/ekiben"),
                     debug: Bool = Self.debugBuild, labelled: Bool = true) {
        folder = root.standardizedFileURL.resolvingSymlinksInPath()
        customHome = folder != defaultRoot.standardizedFileURL.resolvingSymlinksInPath()
        self.debug = debug
        self.labelled = labelled
    }

    nonisolated static var debugBuild: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    nonisolated var marker: String? {
        guard labelled, debug || customHome else { return nil }
        let name = folder.lastPathComponent.isEmpty ? folder.path : folder.lastPathComponent
        return debug ? (customHome ? "DEV \(name)" : "DEV") : name
    }

    nonisolated var panelLabel: String? {
        marker.map { customHome ? $0 : "\($0) · \(folder.lastPathComponent)" }
    }

    nonisolated var description: String {
        marker.map { "Ekiben (\($0)) · Data folder: \(folder.path)" } ?? "Ekiben"
    }
}
