import EkibenCore
import SwiftUI

/// When widgets don't fit, the panel ends on a whole row and lists the rest as chips, so no card is ever cut.
enum PanelOverflow {
    static let space = "panel.cards"
    /// The strip's share of the panel: its chips plus the gap above them.
    static let stripHeight: CGFloat = 44

    /// The cards' height: all of them when they fit, else down to the last card bottom that leaves room for the strip.
    nonisolated static func height(content: CGFloat, budget: CGFloat, bottoms: [CGFloat]) -> (height: CGFloat, overflows: Bool) {
        guard content > budget else { return (content, false) }
        let room = budget - stripHeight
        // A card taller than the room keeps the room: better a scrollable tall card than an empty panel.
        return (bottoms.filter { $0 <= room + 0.5 }.max() ?? room, true)
    }

    /// The cards not wholly in view, in panel order.
    nonisolated static func hidden(_ ids: [String], frames: [String: CGRect], visibleBottom: CGFloat) -> [String] {
        ids.filter { id in frames[id].map { $0.maxY > visibleBottom + 1 } ?? false }
    }

    /// The ones that need you first, so folding the strip never hides them.
    nonisolated static func ordered(_ ids: [String], needing: Set<String>) -> [String] {
        ids.filter(needing.contains) + ids.filter { !needing.contains($0) }
    }
}

/// The widgets below the fold as their pins look: symbol and chosen value. A click scrolls to the widget.
struct OverflowStrip: View {
    let model: AppModel
    let ids: [String]
    let open: (String) -> Void

    var body: some View {
        let all = ids.compactMap { id in model.widgets.first { $0.id == id } }
        let needing = Set(all.filter { WidgetAttention(model.card($0).sample, alerts: $0.alertLevel) != nil }.map(\.id))
        let widgets = PanelOverflow.ordered(all.map(\.id), needing: needing).compactMap { id in all.first { $0.id == id } }
        HStack(spacing: 6) {
            Text("Below").font(.caption).foregroundStyle(.secondary)
            // As many chips as fit, then "+n" for the rest; the ones that need you come first, so they stay.
            ViewThatFits(in: .horizontal) {
                ForEach(Array(stride(from: widgets.count, through: 1, by: -1)), id: \.self) { shown in
                    HStack(spacing: 6) {
                        ForEach(widgets.prefix(shown)) { widget in chip(widget) }
                        if shown < widgets.count, let next = widgets.dropFirst(shown).first {
                            Button("+\(widgets.count - shown)") { open(next.id) }
                                .buttonStyle(ChipStyle())
                                .help(widgets.dropFirst(shown).map(\.title).joined(separator: ", "))
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(height: 28)
        .padding(.top, 8)
        .overlay(alignment: .top) { Divider() }
        .padding(.top, PanelOverflow.stripHeight - 36)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Widgets below")
    }

    private func chip(_ widget: Widget) -> some View {
        let look = Pins.look(widget, model.card(widget).sample, stale: model.state.isStale(widget.id))
        return Button { open(widget.id) } label: {
            HStack(spacing: 4) {
                Image(systemName: look.symbol).foregroundStyle(widget.tint).imageScale(.small).accessibilityHidden(true)
                if let mark = look.mark {
                    Image(systemName: mark).foregroundStyle(look.markColor.map(AnyShapeStyle.init) ?? AnyShapeStyle(.primary))
                        .imageScale(.small).accessibilityHidden(true)
                }
                Text(look.text).monospacedDigit().foregroundStyle(look.dimmed ? .secondary : .primary)
            }
        }
        .buttonStyle(ChipStyle())
        .help(widget.title)
        .accessibilityLabel([widget.title, look.text, look.said].compactMap { $0 }.joined(separator: ", "))
    }
}

private struct ChipStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.caption.weight(.medium))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(.fill.tertiary.opacity(configuration.isPressed ? 1 : 0.7), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
    }
}
