import AppKit
import EkibenCore
import SwiftUI

/// SwiftUI has a Widget too; in this app a widget is always an Ekiben widget.
typealias Widget = EkibenCore.Widget

/// An AppKit lifecycle: the menu bar item, its panel and the windows are ours, so a hotkey, a URL or a notification
/// can open any of them, and the app gets a real menu (copy and paste, ⌘, and ⌘W) while a window is open.
@main
enum EkibenMain {
    static func main() {
        // Parsed before AppKit or the model exist: only a valid run reaches the app's lifecycle.
        switch LaunchArguments.parse(Array(CommandLine.arguments.dropFirst())) {
        case .help:
            print(LaunchArguments.usage)
            exit(0)
        case .version:
            print(AppVersion.line(executable: AppVersion.running))
            exit(0)
        case let .usageError(problem):
            FileHandle.standardError.write(Data("Ekiben: \(problem)\n\(LaunchArguments.usage)\n".utf8))
            exit(64)
        case let .run(options):
            Launch.options = options
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

/// Owns what lives for the whole run: the model, the menu bar item and its panel, the pins and the windows.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let model = AppModel(paths: Launch.paths, port: Launch.port, menuBarEnabled: !Launch.noMenuBar)
    private var pins: Pins?
    private var presenter: Presenter?
    private var lifecycle: Lifecycle?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let model = Self.model
        NSApp.mainMenu = MainMenu.make()
        Windows.shared.model = model
        if !Launch.noMenuBar {
            presenter = Presenter(model: model)
            pins = Pins(model: model)
        }
        lifecycle = Lifecycle(engine: model.engine, onWake: { [weak model] in model?.updateAfterWake() })
        model.openPanel = { [weak self] in self?.presenter?.show() }
        model.showWindow = { target in
            switch target {
            case .settings: Windows.shared.show(.settings(nil))
            case .add: Windows.shared.show(.library(nil))
            case let .edit(id): Windows.shared.show(.edit(id))
            case let .details(id): Windows.shared.show(.details(id))
            case .widgets: Windows.shared.show(.widgets)
            case .inbox: Windows.shared.show(.inbox(nil))
            }
        }
        model.openInboxItem = { id in Windows.shared.show(.inbox(id)) }
        Windows.shared.willShow = { [weak self] in self?.presenter?.hide() }
        if let folder = Launch.snapshot { Task { await Snapshot.take(model: model, to: folder) } }
        else { showPanelOnFirstLaunch() }
    }

    /// The very first launch opens the panel under its icon, so a crowded menu bar can't hide that Ekiben started.
    private func showPanelOnFirstLaunch() {
        let key = "shownPanelOnFirstLaunch"
        guard let presenter, !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        // The status item needs a moment to get its place in the menu bar.
        Task { try? await Task.sleep(for: .milliseconds(600)); presenter.show() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { _ = Self.model.handleURL(url) }
    }

    /// Opening Ekiben again (Spotlight, Finder, Launchpad) shows the panel: the way back when the menu bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { presenter?.show() }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @objc func showSettings(_ sender: Any?) { Windows.shared.show(.settings(nil)) }
    @objc func showLibrary(_ sender: Any?) { Windows.shared.show(.library(nil)) }
    @objc func togglePanel(_ sender: Any?) { presenter?.toggle() }
}

/// The app menu, shown while a window is open: what every Mac app has, so ⌘C, ⌘V, ⌘W and ⌘, work.
enum MainMenu {
    @MainActor static func make() -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.submenu = menu
            main.addItem(item)
        }
        func item(_ title: String, _ action: Selector?, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            return item
        }
        submenu("Ekiben", [
            item("About Ekiben", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item("Settings…", #selector(AppDelegate.showSettings(_:)), ","),
            .separator(),
            item("Hide Ekiben", #selector(NSApplication.hide(_:)), "h"),
            .separator(),
            item("Quit Ekiben", #selector(NSApplication.terminate(_:)), "q"),
        ])
        submenu("File", [
            item("Add Widget…", #selector(AppDelegate.showLibrary(_:)), "n"),
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
        ])
        submenu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        submenu("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Show Panel", #selector(AppDelegate.togglePanel(_:))),
        ])
        return main
    }
}

/// Command-line switches, for tests and screenshots (`LaunchArguments.usage`), set once by `EkibenMain` before
/// anything reads them.
enum Launch {
    nonisolated(unsafe) static var options = LaunchOptions()

    static var noMenuBar: Bool { options.noMenuBar }
    static var paths: Paths { options.home.map { Paths(root: URL(fileURLWithPath: $0)) } ?? .standard }
    static var port: Int { options.port ?? AppModel.defaultPort }
    static var snapshot: URL? { options.snapshot.map { URL(fileURLWithPath: $0) } }
}
