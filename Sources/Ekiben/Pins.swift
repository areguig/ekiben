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

    /// Pins that were stale at the last look; checked again every few seconds, since data goes stale with no event.
    private var stale: Set<String> = []
    private var clock: Timer?

    private func observe() {
        withObservationTracking {
            stale = staleNow()
            update(model.pinned, samples: model.state.samples)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        if clock == nil {
            clock = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
        }
    }

    private func staleNow() -> Set<String> {
        let now = Date()
        return Set(model.pinned.map(\.id).filter { model.state.isStale($0, at: now) })
    }

    private func tick() {
        let now = staleNow()
        guard now != stale else { return }
        stale = now
        update(model.pinned, samples: model.state.samples)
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
            let look = Self.look(widget, samples[widget.id], stale: stale.contains(widget.id))
            item.button?.attributedTitle = Self.title(look)
            item.button?.toolTip = look.said.map { "\(widget.title): \($0)" } ?? widget.title
            item.button?.setAccessibilityLabel([widget.title, look.text, look.said].compactMap { $0 }.joined(separator: ", "))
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

    /// What a pinned widget shows: a symbol only when there is something worth seeing, and its short text.
    /// `stale` is `Engine.State.isStale` now, so a pin turns stale as time passes.
    nonisolated static func look(_ widget: Widget, _ sample: Sample?, stale: Bool = false) -> PinLook {
        switch sample {
        case let .output(out)?:
            let text = out.pinText ?? widget.title
            if stale { return PinLook(symbol: "clock.badge.exclamationmark", text: text, said: "Stale", dimmed: true) }
            guard let status = out.status else { return PinLook(symbol: nil, text: text, said: nil) }
            return PinLook(symbol: status.symbol, color: status == .warn || status == .error ? status.color : nil, text: text, said: status.name)
        case .needsApproval?:
            return PinLook(symbol: "lock.shield", color: Status.warn.color, text: widget.title, said: "Needs approval")
        case .failed?, .schemaError?:
            return PinLook(symbol: Status.error.symbol, color: Status.error.color, text: widget.title, said: Status.error.name)
        case .waiting?, nil:
            return PinLook(symbol: Status.muted.symbol, text: widget.title, said: "Waiting for its first update")
        }
    }

    /// "⚠ 28 tok/s": a symbol, coloured only when it needs you, and the text in the menu bar's own colour (dimmed when stale).
    static func title(_ look: PinLook) -> NSAttributedString {
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        let title = NSMutableAttributedString()
        let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        if let name = look.symbol,
           let symbol = NSImage(systemSymbolName: name, accessibilityDescription: look.said)?.withSymbolConfiguration(config) {
            let attachment = NSTextAttachment()
            if let color = look.color {
                attachment.image = symbol.withSymbolConfiguration(.init(paletteColors: [NSColor(color)]))
            } else {
                symbol.isTemplate = true
                attachment.image = symbol
            }
            title.append(NSAttributedString(attachment: attachment))
            title.append(NSAttributedString(string: " "))
        }
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .baselineOffset: 0]
        if look.dimmed { attributes[.foregroundColor] = NSColor.secondaryLabelColor }
        title.append(NSAttributedString(string: look.text, attributes: attributes))
        return title
    }
}

/// A pin's symbol (nil: text only), its colour (nil: the menu bar's own), its text, and what the symbol means in words.
struct PinLook: Equatable {
    var symbol: String?
    var color: Color?
    var text: String
    var said: String?
    var dimmed = false
}
