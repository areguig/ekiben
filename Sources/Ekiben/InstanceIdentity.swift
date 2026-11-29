import EkibenCore
import Foundation

/// Test and development instances must be distinguishable from the owner's installed app.
struct InstanceIdentity: Sendable {
    let folder: URL
    let customHome: Bool
    let debug: Bool

    nonisolated init(root: URL, defaultRoot: URL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/ekiben"),
                     debug: Bool = Self.debugBuild) {
        folder = root.standardizedFileURL.resolvingSymlinksInPath()
        customHome = folder != defaultRoot.standardizedFileURL.resolvingSymlinksInPath()
        self.debug = debug
    }

    nonisolated static var debugBuild: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    nonisolated var marker: String? {
        guard debug || customHome else { return nil }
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
