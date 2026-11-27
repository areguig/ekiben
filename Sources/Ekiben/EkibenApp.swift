import AppKit
import EkibenCore
import SwiftUI

@main
struct EkibenApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    private let model = AppDelegate.model

    var body: some Scene {
        MenuBarExtra {
            PanelView(model: model)
        } label: {
            Image(systemName: model.needsAttention ? "takeoutbag.and.cup.and.straw.fill" : "takeoutbag.and.cup.and.straw")
        }
        .menuBarExtraStyle(.window)

        Window("Add Widget", id: "add") { AddWidgetView(model: model) }
            .windowResizability(.contentSize)
            .defaultPosition(.center)

        Window("Ekiben Settings", id: "settings") { SettingsView(model: model) }
            .windowResizability(.contentSize)
            .defaultPosition(.center)
    }
}

/// Owns what lives for the whole run: the model and the pinned items.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let model = AppModel(paths: Launch.paths, port: Launch.port)
    private var pins: Pins?

    func applicationDidFinishLaunching(_ notification: Notification) {
        pins = Pins(model: Self.model)
        if let folder = Launch.snapshot { Task { await Snapshot.take(model: Self.model, to: folder) } }
    }
}

/// Command-line switches, for tests and screenshots:
/// `--home <folder>` uses another data folder, `--port <n>` another port, `--snapshot <folder>` saves pictures and quits.
enum Launch {
    static func value(_ flag: String) -> String? {
        let arguments = CommandLine.arguments
        guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count else { return nil }
        return arguments[i + 1]
    }

    static let paths = value("--home").map { Paths(root: URL(fileURLWithPath: $0)) } ?? .standard
    static let port = value("--port").flatMap(Int.init) ?? AppModel.defaultPort
    static let snapshot = value("--snapshot").map { URL(fileURLWithPath: $0) }
}
