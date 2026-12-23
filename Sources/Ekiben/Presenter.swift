import AppKit
import EkibenCore
import SwiftUI

/// The menu bar item and the panel under it. Click opens the panel, right-click opens a short menu.
/// Being ours (not a MenuBarExtra), the panel opens from a hotkey or a link too, and the icon can show what needs you.
@MainActor
final class Presenter: NSObject, NSWindowDelegate {
    private let model: AppModel
    let item: NSStatusItem
    private let layout = PanelLayout()
    private lazy var panel = PanelWindow(content: PanelView(model: model, layout: layout))
    /// What the icon shows and says.
    private var glance = Glance()
    let animator = IconAnimator()
    /// Whether this Mac and the icon's place allow movement; a test says so itself, since its icon may not be on screen.
    private let surroundings: (() -> Bool)?

    init(model: AppModel, surroundings: (() -> Bool)? = nil) {
        self.model = model
        self.surroundings = surroundings
        item = NSStatusBar.system.statusItem(withLength: model.instanceIdentity.marker == nil ? NSStatusItem.squareLength : NSStatusItem.variableLength)
        super.init()
        if let button = item.button {
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityTitle(model.instanceIdentity.description)
            if let marker = model.instanceIdentity.marker {
                button.title = " " + String(marker.prefix(24))
                button.imagePosition = .imageLeading
                button.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
            }
        }
        item.autosaveName = model.instanceIdentity.marker == nil ? "Ekiben" : "Ekiben." + model.engine.paths.root.path
        drawIcon(from: .calm)
        observe()
        panel.delegate = self
        // A snapshot renders the panel itself, without opening it.
        if Launch.snapshot == nil { setShown(false) }
        panel.onCancel = { [weak self] in self?.hide() }
        NotificationCenter.default.addObserver(self, selector: #selector(placePanel), name: NSWindow.didResizeNotification, object: panel)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // Turned off in the middle of a movement, it stops there. These may be posted from any thread.
        for (center, name) in [(NSWorkspace.shared.notificationCenter, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification),
                               (NotificationCenter.default, Notification.Name.NSProcessInfoPowerStateDidChange)] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.settleIfUnwelcome() }
            }
        }
    }

    /// Movement is welcome (the setting, Reduce Motion, Low Power Mode), and the icon is where it can be seen.
    private var mayMove: Bool {
        if let surroundings { return model.settings.animateIcon != false && surroundings() }
        return IconAnimator.allowed(setting: model.settings.animateIcon ?? true,
                                    reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                                    lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, visible: seen != nil)
    }

    private func settleIfUnwelcome() { if animator.isPlaying, !mayMove { animator.settle() } }

    private func observe() {
        withObservationTracking {
            let now = model.glance
            // Setting the image makes macOS redraw the item, so only when the icon or its words change.
            if now != glance { let before = glance.icon; glance = now; drawIcon(from: before) }
            // Read on every pass, so switching it off is noticed too.
            if model.settings.animateIcon == false { settleIfUnwelcome() }
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    private func drawIcon(from before: IconState) {
        guard let button = item.button else { return }
        let name = model.instanceIdentity.description
        let image = TileGlyph.image(glance.icon)
        image.accessibilityDescription = glance.words.map { "\(name), \($0)" } ?? name
        button.toolTip = glance.words.map { "\(name): \($0)" } ?? name
        animator.update(to: glance.icon, from: before, image: image, on: button, allowed: mayMove)
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
        } else {
            toggle()
        }
    }

    private func showMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: "Show Panel", action: #selector(AppDelegate.togglePanel(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Add Widget…", action: #selector(AppDelegate.showLibrary(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(AppDelegate.showSettings(_:)), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Ekiben", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    private func setShown(_ shown: Bool) {
        model.panelShown = shown
        if layout.onScreen != shown { layout.onScreen = shown }
    }

    func toggle() { panel.isVisible ? hide() : show() }

    /// Where this presentation hangs from, fixed while it's shown so content changes never move it to another display.
    private var current: (screen: NSScreen, midX: CGFloat?, top: CGFloat)?

    func show() {
        // The panel is reused: each opening looks whether a newer Ekiben was installed under this one.
        model.checkInstalledVersion()
        setShown(true)
        current = nil
        let place = placement()
        current = place
        layout.available = place.top - place.screen.visibleFrame.minY - 16
        placePanel()
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        item.button?.highlight(true)
    }

    /// A display was added, removed or rearranged: place the open panel again, with the room its screen has.
    @objc private func screensChanged() { if panel.isVisible { show() } }

    func hide() {
        current = nil
        panel.orderOut(nil)
        setShown(false)
        item.button?.highlight(false)
    }

    /// Where the panel hangs from: under the menu bar item when it can be seen, otherwise (hidden behind the notch,
    /// pushed out by other items, or removed) at the top right of the screen with the pointer, so the hotkey and
    /// links still work.
    private func placement() -> (screen: NSScreen, midX: CGFloat?, top: CGFloat) {
        if let current, current.midX == nil, NSScreen.screens.contains(current.screen) { return current }
        if let seen { return (seen.screen, seen.anchor.midX, seen.anchor.minY - 6) }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        return (screen, nil, screen.visibleFrame.maxY - 6)
    }

    /// Where the menu bar item is, while it can be seen. Its window alone doesn't say: it can be there, and count as
    /// visible, with the item off the screen or behind the notch.
    private var seen: (screen: NSScreen, anchor: NSRect)? {
        guard let button = item.button, let window = button.window, let screen = window.screen else { return nil }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        // Items that don't fit beside the notch are drawn behind it.
        var notch: ClosedRange<CGFloat>?
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea, left.maxX < right.minX { notch = left.maxX...right.minX }
        return Self.isSeen(anchor, on: screen.frame, notch: notch, itemVisible: item.isVisible,
                           windowVisible: window.occlusionState.contains(.visible)) ? (screen, anchor) : nil
    }

    static func isSeen(_ anchor: NSRect, on screen: NSRect, notch: ClosedRange<CGFloat>?, itemVisible: Bool, windowVisible: Bool) -> Bool {
        itemVisible && windowVisible && screen.contains(NSPoint(x: anchor.midX, y: anchor.midY)) && notch?.contains(anchor.midX) != true
    }

    /// Its top edge stays put while the content grows or shrinks.
    @objc private func placePanel() {
        let place = placement()
        let size = panel.frame.size
        let visible = place.screen.visibleFrame
        var x = (place.midX ?? visible.maxX) - size.width / 2
        if place.midX == nil { x = visible.maxX - size.width - 8 }
        x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        let origin = NSPoint(x: x.rounded(), y: (place.top - size.height).rounded())
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
    }

    func windowDidResignKey(_ notification: Notification) {
        // A sheet or menu of the panel itself keeps it open; anything else closes it, like a menu.
        if panel.attachedSheet == nil { hide() }
    }
}

/// A borderless, floating panel on the system's popover material, sized by its SwiftUI content.
final class PanelWindow: NSPanel {
    var onCancel: () -> Void = {}

    init(content: some View) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Metrics.panelWidth, height: 400),
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .utilityWindow
        let shape = RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous)
        let controller = NSHostingController(rootView: AnyView(
            content
                .background(VisualEffect(material: .popover))
                .clipShape(shape)
                .overlay(shape.strokeBorder(.white.opacity(0.12)))
        ))
        controller.sizingOptions = .preferredContentSize
        contentViewController = controller
    }

    override var canBecomeKey: Bool { true }

    /// Escape closes the panel, as it closes a menu.
    override func cancelOperation(_ sender: Any?) { onCancel() }
}

/// The system material behind the window, as menus and popovers use.
struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) { view.material = material }
}

/// How tall the panel may be on the screen it opens on: the room between the menu bar item and the Dock.
@MainActor @Observable
final class PanelLayout {
    var available: CGFloat = 900
    /// Set by the Presenter; a panel drawn without one (snapshots, tests) is always on screen.
    var onScreen = true
}
