import AppKit
import EkibenCore
import SwiftUI

/// Pinned widgets as their own menu bar items: the card's symbol and its value. Clicking one opens a native menu: the
/// card's title, value and age, then Refresh Now, Show in Ekiben, Edit Widget… and Unpin.
@MainActor
final class Pins: NSObject {
    private var items: [String: NSStatusItem] = [:]
    /// What each pin shows now: setting a status item's title makes macOS redraw it, so only a change is set.
    private var shown: [String: Shown] = [:]
    private struct Shown: Equatable { let title: String; let look: PinLook }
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
            update(model.pinned, samples: model.latest.samples)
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
        return Set(model.pinned.map(\.id).filter { model.latest.isStale($0, at: now) })
    }

    private func tick() {
        let now = staleNow()
        guard now != stale else { return }
        stale = now
        update(model.pinned, samples: model.latest.samples)
    }

    private func update(_ pinned: [Widget], samples: [String: Sample]) {
        let ids = Set(pinned.map(\.id))
        for (id, item) in items where !ids.contains(id) {
            NSStatusBar.system.removeStatusItem(item)
            items[id] = nil
            shown[id] = nil
        }
        for widget in pinned.reversed() {
            let item = items[widget.id] ?? {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                item.autosaveName = "Ekiben.pin.\(widget.id)"
                return item
            }()
            items[widget.id] = item
            let look = Self.look(widget, samples[widget.id], stale: stale.contains(widget.id))
            if shown[widget.id] != Shown(title: widget.title, look: look) {
                shown[widget.id] = Shown(title: widget.title, look: look)
                item.button?.attributedTitle = Self.title(look)
                item.button?.toolTip = look.said.map { "\(widget.title): \($0)" } ?? widget.title
                item.button?.setAccessibilityLabel([widget.title, look.text, look.said].compactMap { $0 }.joined(separator: ", "))
            }
            if item.menu == nil {
                // Native items, built fresh each time the menu opens: arrow keys and VoiceOver reach every one.
                let menu = NSMenu()
                menu.autoenablesItems = false
                menu.delegate = self
                menu.identifier = NSUserInterfaceItemIdentifier(widget.id)
                item.menu = menu
            }
        }
    }

    /// What a pin's menu holds, in order: a failing card leads with Try Again and Details….
    enum MenuEntry: Equatable {
        case tryAgain, details, separator, refresh, show, edit, unpin

        nonisolated static func list(for sample: Sample?) -> [MenuEntry] {
            switch sample {
            case .failed?, .schemaError?: [.tryAgain, .details, .separator, .show, .edit, .separator, .unpin]
            default: [.refresh, .show, .edit, .separator, .unpin]
            }
        }
    }

    /// The header's second line: "+1.2 % · Failed · updated 2 min ago".
    nonisolated static func detail(_ sample: Sample?, alert: CardAlert?, updated: Date?, now: Date) -> String {
        var parts: [String] = []
        if let subtitle = sample?.output?.subtitle { parts.append(subtitle) }
        if let alert { parts.append(alert.word) }
        parts.append(updated.map { "updated \(TimeText.ago($0, now: now))" } ?? "no data yet")
        return parts.joined(separator: " · ")
    }

    fileprivate func fill(_ menu: NSMenu, for widget: Widget) {
        menu.removeAllItems()
        let sample = model.latest.sample(widget.id)
        let look = Self.look(widget, sample, stale: model.latest.isStale(widget.id))
        let header = NSMenuItem(title: widget.title, action: #selector(openPanel), keyEquivalent: "")
        header.target = self
        let text = NSMutableAttributedString(string: "\(widget.title)\t\(look.text)\n",
                                             attributes: [.font: NSFont.menuFont(ofSize: 0).withWeight(.semibold),
                                                          .paragraphStyle: Self.headerStyle])
        text.append(NSAttributedString(string: Self.detail(sample, alert: model.alert(widget, in: model.latest), updated: model.latest.lastSuccess[widget.id], now: Date()),
                                       attributes: [.font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize),
                                                    .foregroundColor: NSColor.secondaryLabelColor]))
        header.attributedTitle = text
        header.image = NSImage(systemSymbolName: look.symbol, accessibilityDescription: nil)
        header.setAccessibilityLabel([widget.title, look.text, look.said].compactMap { $0 }.joined(separator: ", "))
        menu.addItem(header)
        menu.addItem(.separator())
        for entry in MenuEntry.list(for: sample) {
            switch entry {
            case .tryAgain: menu.addItem(self.entry(title: "Try Again", action: #selector(refresh(_:)), id: widget.id))
            case .details: menu.addItem(self.entry(title: "Details…", action: #selector(details(_:)), id: widget.id))
            case .separator: menu.addItem(.separator())
            case .refresh:
                let item = self.entry(title: "Refresh Now", action: #selector(refresh(_:)), id: widget.id)
                item.isEnabled = !model.latest.refreshing.contains(widget.id)
                menu.addItem(item)
            case .show: menu.addItem(self.entry(title: "Show in Ekiben", action: #selector(openPanel), id: widget.id))
            case .edit: menu.addItem(self.entry(title: "Edit Widget…", action: #selector(edit(_:)), id: widget.id))
            case .unpin: menu.addItem(self.entry(title: "Unpin", action: #selector(unpin(_:)), id: widget.id))
            }
        }
    }

    /// Title left, value right-aligned on the first line of the header item.
    private static let headerStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.tabStops = [NSTextTab(textAlignment: .right, location: 240)]
        return style
    }()

    private func entry(title: String, action: Selector, id: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = id
        return item
    }

    @objc private func openPanel() { model.openPanel?() }

    @objc private func refresh(_ sender: NSMenuItem) {
        guard let widget = widget(sender) else { return }
        model.refresh(widget)
    }

    @objc private func details(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        Windows.shared.show(.details(id))
    }

    @objc private func edit(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        Windows.shared.show(.edit(id))
    }

    @objc private func unpin(_ sender: NSMenuItem) {
        guard let widget = widget(sender) else { return }
        model.togglePin(widget)
    }

    private func widget(_ sender: NSMenuItem) -> Widget? {
        guard let id = sender.representedObject as? String else { return nil }
        return model.widgets.first { $0.id == id }
    }

    /// What a pinned widget shows: its own symbol and the chosen value, or Automatic's attention-first choice.
    /// A mark before the value only when there is something to see. `stale` is
    /// `Engine.State.isStale` now, so a pin dims as time passes.
    nonisolated static func look(_ widget: Widget, _ sample: Sample?, stale: Bool = false) -> PinLook {
        let symbol = sample?.output?.icon ?? widget.symbol
        let label = shortLabel(widget.title)
        let presentation = WidgetPresentation(sample: sample, paused: widget.isPaused, stale: stale, alerts: widget.alertLevel)
        if presentation.kind == .paused {
            return PinLook(symbol: symbol, text: sample?.output.flatMap { PinValues.resolve($0, showing: widget.pinShows)?.text } ?? label, said: "Paused", dimmed: true)
        }
        switch sample {
        case let .output(out)?:
            let chosen = PinValues.resolve(out, showing: widget.pinShows)
            let text = chosen?.text ?? label
            var pinOutput = out
            pinOutput.status = chosen?.status ?? out.status
            if pinOutput.status != out.status { pinOutput.state = nil }
            let pinPresentation = WidgetPresentation(sample: .output(pinOutput), stale: stale, alerts: widget.alertLevel)
            if let alert = pinPresentation.alert {
                return PinLook(symbol: symbol, mark: alert.status.symbol, markColor: alert.status.color, text: text,
                               said: stale ? "\(alert.word), Stale" : alert.word, dimmed: stale)
            }
            if let status = pinOutput.status, status == .warn || status == .error {
                let word = CardAlert(.output(pinOutput))?.word ?? status.name
                return PinLook(symbol: symbol, mark: status.symbol, text: text,
                               said: stale ? "\(word), Stale" : word, dimmed: stale)
            }
            if stale { return PinLook(symbol: symbol, text: text, said: "Stale", dimmed: true) }
            switch pinOutput.status {
            case .busy?:
                return PinLook(symbol: symbol, mark: Status.busy.symbol, text: text, said: Status.busy.name)
            default:
                return PinLook(symbol: symbol, text: text, said: pinOutput.status?.name)
            }
        case .needsApproval?:
            return PinLook(symbol: symbol, mark: "lock.shield", markColor: Status.warn.color, text: "Needs OK", said: presentation.alert?.word)
        case .failed?, .schemaError?:
            return PinLook(symbol: symbol, mark: Status.error.symbol, markColor: Status.error.color, text: "Failed", said: presentation.alert?.word)
        case .waiting?, nil:
            return PinLook(symbol: symbol, text: label, said: "Waiting for its first update", dimmed: true)
        }
    }

    /// A pin holds about 10 characters: a longer title becomes "Kubernete…".
    nonisolated static func shortLabel(_ title: String) -> String {
        title.count <= 10 ? title : "\(title.prefix(9).trimmingCharacters(in: .whitespaces))…"
    }

    /// "􀫥 ⚠ 28 tok/s": the card's symbol as a template image, a status mark coloured only when it needs you, and the text
    /// in the menu bar's own colour (dimmed when stale or waiting).
    static func title(_ look: PinLook) -> NSAttributedString {
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        let title = NSMutableAttributedString()
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        func append(_ name: String, color: Color?) {
            guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return }
            let attachment = NSTextAttachment()
            if let color {
                attachment.image = image.withSymbolConfiguration(.init(paletteColors: [NSColor(color)]))
            } else {
                image.isTemplate = true
                attachment.image = image
            }
            title.append(NSAttributedString(attachment: attachment))
            title.append(NSAttributedString(string: " "))
        }
        append(look.symbol, color: nil)
        if let mark = look.mark { append(mark, color: look.markColor) }
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .baselineOffset: 0]
        if look.dimmed { attributes[.foregroundColor] = NSColor.secondaryLabelColor }
        title.append(NSAttributedString(string: look.text, attributes: attributes))
        return title
    }
}

/// A pin: the card's symbol, a status mark (nil: none) and its colour (nil: the menu bar's own), the text, and what the
/// mark means in words.
struct PinLook: Equatable {
    var symbol: String
    var mark: String?
    var markColor: Color?
    var text: String
    var said: String?
    var dimmed = false
}

extension Pins: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let id = menu.identifier?.rawValue, let widget = model.widgets.first(where: { $0.id == id }) else { return }
        fill(menu, for: widget)
    }
}

private extension NSFont {
    func withWeight(_ weight: NSFont.Weight) -> NSFont { .systemFont(ofSize: pointSize, weight: weight) }
}
