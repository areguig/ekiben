import AppKit
import EkibenCore
import SwiftUI

/// The Ekiben window, made with AppKit so it opens from anywhere (panel, menu, hotkey, link) and comes to the front.
/// One window with a sidebar holds everything beyond the panel: widgets, the library, the inbox and settings.
/// While it is open the app shows in the Dock and has its menu; when it closes it goes back to the menu bar.
@MainActor
final class Windows: NSObject, NSWindowDelegate {
    static let shared = Windows()
    var model: AppModel!
    let nav = Navigation()

    /// Places in the Ekiben window, as callers name them.
    enum Kind: Equatable {
        /// Settings, on a page.
        case settings(SettingsTab?)
        /// The widget library, on a category.
        case library(String?)
        /// One widget's editor.
        case edit(String)
        /// What happened the last time a widget fetched its data.
        case details(String)
        /// All widgets.
        case widgets
        /// The inbox, on an item.
        case inbox(UUID?)
    }

    private var window: NSWindow?

    func show(_ kind: Kind) {
        switch kind {
        case let .settings(tab): nav.destination = (tab ?? .general).destination
        case let .library(category): nav.destination = .add(category)
        case let .edit(id): nav.select(id, pane: .edit)
        case let .details(id): nav.select(id, pane: .details)
        case .widgets: nav.destination = .widgets
        case let .inbox(id): nav.destination = .inbox; nav.inboxFocus = id
        }
        let window = self.window ?? {
            let window = Self.window(MainView(model: model, nav: nav), title: "Ekiben", size: NSSize(width: 1080, height: 700))
            window.delegate = self
            window.center()
            window.setFrameAutosaveName("Ekiben.main")
            self.window = window
            return window
        }()
        // The window takes focus first; hiding the panel before that would leave no key window and hand focus
        // back to the previous app.
        bringToFront(window)
        willShow()
    }

    /// Hides the panel, which floats above windows.
    var willShow: () -> Void = {}

    /// A menu bar app is not active and has no Dock icon, so macOS keeps its new windows behind the current app.
    /// Becoming a regular app takes a turn of the run loop; only then does activation succeed.
    private func bringToFront(_ window: NSWindow) {
        // Activate first, while the click or key press that opened the window is still the current event and while
        // Ekiben is still a menu bar app: switching to a Dock app first makes macOS drop this activation request.
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        if NSApp.activationPolicy() != .regular {
            DispatchQueue.main.async { NSApp.setActivationPolicy(.regular) }
        }
        activate(window, attempt: 0, delay: 0.15)
    }

    /// macOS may refuse an activation it didn't see the user ask for, mostly just after launch: the window then
    /// shows but typing still goes to the other app. Check, and ask again a few times.
    private func activate(_ window: NSWindow, attempt: Int, delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                guard !NSApp.isActive || !window.isKeyWindow, attempt < 3, window.isVisible else { return }
                // Opening the app through Launch Services is what a click in the Dock or Spotlight does, and macOS
                // brings it forward; the reopen handler sees a visible window and leaves the panel closed.
                let bundle = Bundle.main.bundleURL
                if bundle.pathExtension == "app" {
                    let configuration = NSWorkspace.OpenConfiguration()
                    configuration.activates = true
                    NSWorkspace.shared.openApplication(at: bundle, configuration: configuration)
                }
                self?.activate(window, attempt: attempt + 1, delay: 0.25)
            }
        }
    }

    func close() { window?.performClose(nil) }

    /// Unsaved edits stay while you move around the window; closing it asks first.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        let titles = nav.drafts.keys.compactMap { id in model.widgets.first { $0.id == id }?.title }
        guard !titles.isEmpty else { return true }
        let alert = NSAlert()
        alert.messageText = "Discard unsaved changes?"
        alert.informativeText = "Your changes to \(titles.formatted(.list(type: .and))) aren't saved."
        alert.addButton(withTitle: "Keep Editing")
        alert.addButton(withTitle: "Discard Changes").hasDestructiveAction = true
        alert.beginSheetModal(for: sender) { [weak self] response in
            guard response == .alertSecondButtonReturn, let self else { return }
            nav.drafts = [:]
            sender.close()
        }
        return false
    }

    /// Opening a card's details adds the inspector beside the cards, and macOS widens the window for it, past the
    /// screen's edge when the window sits near it. Slide it back (and narrow it only if it can't fit).
    func windowDidResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, !window.styleMask.contains(.fullScreen),
              let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        let frame = Self.onScreen(window.frame, in: visible)
        if frame != window.frame { window.setFrame(frame, display: true) }
    }

    nonisolated static func onScreen(_ frame: NSRect, in visible: NSRect) -> NSRect {
        guard !visible.contains(frame) else { return frame }
        var frame = frame
        frame.size.width = min(frame.width, visible.width)
        frame.size.height = min(frame.height, visible.height)
        frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
        frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        return frame
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        NSApp.setActivationPolicy(.accessory)
    }

    private static func window(_ view: some View, title: String, size: NSSize) -> NSWindow {
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.setContentSize(size)
        window.contentMinSize = NSSize(width: 820, height: 520)
        window.isReleasedWhenClosed = false
        // Opens on the Space you're on, also over a full-screen app, instead of switching Spaces.
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.toolbarStyle = .unified
        return window
    }
}

/// Where the Ekiben window is: the sidebar destination, the selected widget and its pane, and unsaved edits.
@MainActor @Observable
final class Navigation {
    enum Destination: Hashable {
        case widgets, inbox, add(String?), general, keys, agents
    }

    enum Pane: String, CaseIterable {
        case edit, details
        var title: String { self == .edit ? "Edit" : "Details" }
    }

    var destination: Destination = .widgets
    var selectedWidget: String?
    var pane: Pane = .edit
    var inboxFocus: UUID?
    /// Edited but unsaved widgets, by id: kept while you look elsewhere.
    var drafts: [String: EditorDraft] = [:]

    func select(_ id: String, pane: Pane) {
        destination = .widgets
        selectedWidget = id
        self.pane = pane
    }

    var libraryCategory: String? {
        if case let .add(category) = destination { category } else { nil }
    }
}

/// An editor's unsaved state: the form's widget and the JSON text, which may not parse yet.
struct EditorDraft: Equatable {
    var widget: Widget
    var json: String
}

extension SettingsTab {
    var destination: Navigation.Destination {
        switch self {
        case .general: .general
        case .credentials: .keys
        case .agents: .agents
        }
    }
}
