import AppKit
import EkibenCore
import SwiftUI

/// Pinned widgets as their own menu bar items: a status dot and a short text. Clicking one shows its card.
@MainActor
final class Pins {
    private var items: [String: NSStatusItem] = [:]
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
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
            let item = items[widget.id] ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            items[widget.id] = item
            item.button?.attributedTitle = Self.title(widget, samples[widget.id])
            item.button?.toolTip = widget.title
            let card = WidgetCard(model: model, widget: widget, sample: samples[widget.id]).padding(8).frame(width: Metrics.panelWidth)
            if let menu = item.menu, let host = menu.items.first?.view as? NSHostingView<AnyView> {
                host.rootView = AnyView(card)
                host.frame.size = host.fittingSize
            } else {
                let host = NSHostingView(rootView: AnyView(card))
                host.frame.size = host.fittingSize
                let entry = NSMenuItem()
                entry.view = host
                let menu = NSMenu()
                menu.addItem(entry)
                item.menu = menu
            }
        }
    }

    /// "● 28 tok/s": the dot in the status colour, the text in the menu bar's own colour.
    static func title(_ widget: Widget, _ sample: Sample?) -> NSAttributedString {
        let (status, text): (Status, String) = switch sample {
        case let .output(out)?: (out.status ?? .ok, out.pinText ?? widget.title)
        case .needsApproval?, .schemaError?: (.warn, widget.title)
        case .failed?: (.error, widget.title)
        case .waiting?, nil: (.muted, widget.title)
        }
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        let title = NSMutableAttributedString(string: "● ", attributes: [.foregroundColor: NSColor(status.color), .font: NSFont.systemFont(ofSize: 9)])
        title.append(NSAttributedString(string: text, attributes: [.font: font]))
        return title
    }
}
