import AppKit
import EkibenCore
import SwiftUI

/// Pinned widgets as their own menu bar items: a status symbol and a short text. Clicking one shows its card,
/// with a way to the full panel, its editor, or to unpin it.
@MainActor
final class Pins: NSObject {
    private var items: [String: NSStatusItem] = [:]
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
        super.init()
        observe()
    }

    private func observe() {
        withObservationTracking {
            update(model.pinned, samples: model.state.samples)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    private func update(_ pinned: [Widget], samples: [String: Sample]) {
        let ids = Set(pinned.map(\.id))
        for (id, item) in items where !ids.contains(id) {
            NSStatusBar.system.removeStatusItem(item)
            items[id] = nil
        }
        for widget in pinned.reversed() {
            let item = items[widget.id] ?? {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                item.autosaveName = "Ekiben.pin.\(widget.id)"
                return item
            }()
            items[widget.id] = item
            let (status, text) = Self.content(widget, samples[widget.id])
            item.button?.attributedTitle = Self.title(status, text)
            item.button?.toolTip = "\(widget.title): \(status.name)"
            item.button?.setAccessibilityLabel("\(widget.title), \(text), \(status.name)")
            let card = WidgetCard(model: model, widget: widget, sample: samples[widget.id]).padding(8).frame(width: Metrics.panelWidth)
            if let menu = item.menu, let host = menu.items.first?.view as? NSHostingView<AnyView> {
                host.rootView = AnyView(card)
                host.frame.size = host.fittingSize
            } else {
                let host = NSHostingView(rootView: AnyView(card))
                host.frame.size = host.fittingSize
                let cardItem = NSMenuItem()
                cardItem.view = host
                let menu = NSMenu()
                menu.addItem(cardItem)
                menu.addItem(.separator())
                menu.addItem(entry(title: "Open Ekiben", action: #selector(openPanel), id: widget.id))
                menu.addItem(entry(title: "Edit Widget…", action: #selector(edit(_:)), id: widget.id))
                menu.addItem(entry(title: "Unpin", action: #selector(unpin(_:)), id: widget.id))
                item.menu = menu
            }
        }
    }

    private func entry(title: String, action: Selector, id: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = id
        return item
    }

    @objc private func openPanel() { model.openPanel?() }

    @objc private func edit(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        Windows.shared.show(.edit(id))
    }

    @objc private func unpin(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let widget = model.widgets.first(where: { $0.id == id }) else { return }
        model.togglePin(widget)
    }

    /// The status and short text a pinned widget shows.
    static func content(_ widget: Widget, _ sample: Sample?) -> (Status, String) {
        switch sample {
        case let .output(out)?: (out.status ?? .ok, out.pinText ?? widget.title)
        case .needsApproval?: (.warn, widget.title)
        case .failed?, .schemaError?: (.error, widget.title)
        case .waiting?, nil: (.muted, widget.title)
        }
    }

    /// "✓ 28 tok/s": a status symbol, coloured only when it needs you, and the text in the menu bar's own colour.
    static func title(_ status: Status, _ text: String) -> NSAttributedString {
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        let title = NSMutableAttributedString()
        let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        if let symbol = NSImage(systemSymbolName: status.symbol, accessibilityDescription: status.name)?.withSymbolConfiguration(config) {
            let attachment = NSTextAttachment()
            if status == .warn || status == .error {
                attachment.image = symbol.withSymbolConfiguration(.init(paletteColors: [NSColor(status.color)]))
            } else {
                symbol.isTemplate = true
                attachment.image = symbol
            }
            title.append(NSAttributedString(attachment: attachment))
            title.append(NSAttributedString(string: " "))
        }
        title.append(NSAttributedString(string: text, attributes: [.font: font, .baselineOffset: 0]))
        return title
    }
}
