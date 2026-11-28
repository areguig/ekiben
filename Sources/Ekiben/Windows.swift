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
        /// What happened the last time a widget fetched its data.
        case details(String)
    }

    private var open: [String: NSWindow] = [:]

    func show(_ kind: Kind) {
        let key: String
        let make: () -> NSWindow
        switch kind {
        case let .settings(tab):
            if let tab { nav.settingsTab = tab }
            key = "settings"
            make = { Self.window(SettingsView(model: self.model, nav: self.nav), title: "Ekiben Settings", size: NSSize(width: 620, height: 560), resizable: false, fullSize: false) }
        case let .library(category):
            nav.libraryCategory = category
            key = "library"
            make = { Self.window(LibraryView(model: self.model, nav: self.nav), title: "Add Widget", size: NSSize(width: 940, height: 620), resizable: true) }
        case let .edit(id):
            // One window per widget, so opening another never drops unsaved edits.
            key = "edit-\(id)"
            let title = model.widgets.first { $0.id == id }?.title ?? id
            make = { Self.window(EditView(model: self.model, id: id), title: "Edit “\(title)”", size: NSSize(width: 520, height: 620), resizable: true, fullSize: false) }
        case let .details(id):
            key = "details-\(id)"
            let title = model.widgets.first { $0.id == id }?.title ?? id
            make = { Self.window(DetailsView(model: self.model, id: id), title: "“\(title)” Details", size: NSSize(width: 540, height: 560), resizable: true, fullSize: false) }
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
        willShow()
        bringToFront(window)
    }

    /// Hides the panel, which floats above windows.
    var willShow: () -> Void = {}

    /// A menu bar app is not active and has no Dock icon, so macOS keeps its new windows behind the current app.
    /// Becoming a regular app takes a turn of the run loop; only then does activation succeed.
    private func bringToFront(_ window: NSWindow) {
        let wasAccessory = NSApp.activationPolicy() != .regular
        if wasAccessory { NSApp.setActivationPolicy(.regular) }
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + (wasAccessory ? 0.15 : 0)) {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
        }
    }

    func close(_ key: String) { open[key]?.performClose(nil) }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let key = window.identifier?.rawValue else { return }
        open[key] = nil
        if open.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }

    /// `fullSize` lets content run under the title bar, for split views; forms keep the plain title bar.
    private static func window(_ view: some View, title: String, size: NSSize, resizable: Bool, fullSize: Bool = true) -> NSWindow {
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable]
        if fullSize { window.styleMask.insert(.fullSizeContentView) }
        if resizable { window.styleMask.insert(.resizable) }
        window.setContentSize(size)
        if resizable { window.contentMinSize = NSSize(width: size.width * 0.8, height: size.height * 0.8) }
        window.isReleasedWhenClosed = false
        // Opens on the Space you're on, also over a full-screen app, instead of switching Spaces.
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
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
