import AppKit
import EkibenCore
import SwiftUI

/// The app's windows, made with AppKit so they open from anywhere (panel, menu, hotkey, link) and come to the front.
/// While one is open the app shows in the Dock and has its menu; when the last closes it goes back to the menu bar.
@MainActor
final class Windows: NSObject, NSWindowDelegate {
    static let shared = Windows()
    var model: AppModel!
    let nav = Navigation()

    enum Kind: Equatable {
        /// Settings, on a tab.
        case settings(SettingsTab?)
        /// The widget library, on a category.
        case library(String?)
        /// One widget's editor.
        case edit(String)
    }

    private var open: [String: NSWindow] = [:]

    func show(_ kind: Kind) {
        let key: String
        let make: () -> NSWindow
        switch kind {
        case let .settings(tab):
            if let tab { nav.settingsTab = tab }
            key = "settings"
            make = { Self.window(SettingsView(model: self.model, nav: self.nav), title: "Ekiben Settings", size: NSSize(width: 620, height: 500), resizable: false) }
        case let .library(category):
            nav.libraryCategory = category
            key = "library"
            make = { Self.window(LibraryView(model: self.model, nav: self.nav), title: "Add Widget", size: NSSize(width: 940, height: 620), resizable: true) }
        case let .edit(id):
            // One window per widget, so opening another never drops unsaved edits.
            key = "edit-\(id)"
            let title = model.widgets.first { $0.id == id }?.title ?? id
            make = { Self.window(EditView(model: self.model, id: id), title: "Edit “\(title)”", size: NSSize(width: 520, height: 620), resizable: true) }
        }
        let window = open[key] ?? {
            let window = make()
            window.delegate = self
            window.identifier = NSUserInterfaceItemIdentifier(key)
            window.center()
            window.setFrameAutosaveName("Ekiben.\(key)")
            open[key] = window
            return window
        }()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func close(_ key: String) { open[key]?.performClose(nil) }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let key = window.identifier?.rawValue else { return }
        open[key] = nil
        if open.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }

    private static func window(_ view: some View, title: String, size: NSSize, resizable: Bool) -> NSWindow {
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        if resizable { window.styleMask.insert(.resizable) }
        window.setContentSize(size)
        if resizable { window.contentMinSize = NSSize(width: size.width * 0.8, height: size.height * 0.8) }
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .unified
        return window
    }
}

/// Where the windows are: which settings tab, library category and widget, set by whoever opens them.
@MainActor @Observable
final class Navigation {
    var settingsTab: SettingsTab = .general
    var libraryCategory: String?
}
