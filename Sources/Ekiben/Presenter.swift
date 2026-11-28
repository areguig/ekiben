import AppKit
import EkibenCore
import SwiftUI

/// The menu bar item and the panel under it. Click opens the panel, right-click opens a short menu.
/// Being ours (not a MenuBarExtra), the panel opens from a hotkey or a link too, and the icon can show a badge.
@MainActor
final class Presenter: NSObject, NSWindowDelegate {
    private let model: AppModel
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let layout = PanelLayout()
    private lazy var panel = PanelWindow(content: PanelView(model: model, layout: layout))
    private var attention = false

    init(model: AppModel) {
        self.model = model
        super.init()
        if let button = item.button {
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityTitle("Ekiben")
        }
        item.autosaveName = "Ekiben"
        drawIcon()
        observe()
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.hide() }
        NotificationCenter.default.addObserver(self, selector: #selector(placePanel), name: NSWindow.didResizeNotification, object: panel)
    }

    private func observe() {
        withObservationTracking {
            attention = model.needsAttention
            drawIcon()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    /// The bento, with a dot when a card needs the user. A template image, so it matches the menu bar.
    private func drawIcon() {
        guard let button = item.button else { return }
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        guard let symbol = NSImage(systemSymbolName: "takeoutbag.and.cup.and.straw", accessibilityDescription: "Ekiben")?
            .withSymbolConfiguration(config) else { return }
        let image: NSImage
        if attention {
            let size = NSSize(width: symbol.size.width + 4, height: max(symbol.size.height, 16))
            image = NSImage(size: size, flipped: false) { rect in
                symbol.draw(in: NSRect(x: 0, y: (rect.height - symbol.size.height) / 2, width: symbol.size.width, height: symbol.size.height))
                let dot = NSRect(x: rect.width - 7, y: rect.height - 7, width: 7, height: 7)
                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(ovalIn: dot.insetBy(dx: -1.5, dy: -1.5)).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                NSColor.black.setFill()
                NSBezierPath(ovalIn: dot).fill()
                return true
            }
        } else {
            image = symbol
        }
        image.isTemplate = true
        image.accessibilityDescription = attention ? "Ekiben, a widget needs you" : "Ekiben"
        button.image = image
        button.toolTip = attention ? "Ekiben: a widget needs you" : "Ekiben"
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

    func toggle() { panel.isVisible ? hide() : show() }

    func show() {
        if let button = item.button, let window = button.window, let screen = window.screen ?? NSScreen.main {
            let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
            layout.available = anchor.minY - screen.visibleFrame.minY - 16
        }
        placePanel()
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        item.button?.highlight(true)
    }

    func hide() {
        panel.orderOut(nil)
        item.button?.highlight(false)
    }

    /// Under the menu bar item, its top edge fixed while the content grows or shrinks.
    @objc private func placePanel() {
        guard let button = item.button, let window = button.window else { return }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = window.screen ?? NSScreen.main
        let size = panel.frame.size
        var x = anchor.midX - size.width / 2
        if let visible = screen?.visibleFrame {
            x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        }
        let origin = NSPoint(x: x.rounded(), y: (anchor.minY - 6 - size.height).rounded())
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
}
