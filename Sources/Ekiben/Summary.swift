import EkibenCore
import SwiftUI

/// The one line on top of the panel and the Widgets page: what needs you, by name, then honest counts.
/// "Fine" means live, current and without a warning; waiting, paused and out-of-date cards are counted apart.
struct Summary: Equatable {
    /// The owner-filtered classification used by widget edges and every attention count.
    typealias Kind = WidgetPresentation.Kind

    /// One card as the summary sees it.
    struct Card {
        let id: String
        let title: String
        let sample: Sample?
        var stale = false
        var paused = false
        var hidden = false
        var alerts: AlertLevel = .all
    }

    /// A card named in the line: "Build failed", "Disk 91 %".
    struct Item: Equatable, Identifiable {
        let id: String
        let name: String
        let detail: String
        let status: Status
    }

    var items: [Item] = []
    /// Needs-you cards in hidden groups: counted, never named or shown.
    var hiddenNeeding = 0
    var hiddenQuiet = 0
    var hidden = 0
    var fine = 0
    var quiet = 0
    var running = 0
    var outOfDate = 0
    var paused = 0
    var waiting = 0

    nonisolated static func kind(_ card: Card) -> Kind {
        WidgetPresentation(sample: card.sample, paused: card.paused, stale: card.stale, alerts: card.alerts).kind
    }

    nonisolated static func make(_ cards: [Card]) -> Summary {
        var summary = Summary()
        var errors: [Item] = [], warnings: [Item] = []
        for card in cards {
            let kind = kind(card)
            if card.hidden {
                summary.hidden += 1
                if case .needsYou = kind { summary.hiddenNeeding += 1 }
                if kind == .quiet { summary.hiddenQuiet += 1 }
                continue
            }
            switch kind {
            case let .needsYou(alert):
                let item = Item(id: card.id, name: card.title, detail: detail(card.sample, alert: alert), status: alert.status)
                if alert.status == .error { errors.append(item) } else { warnings.append(item) }
            case .running: summary.running += 1
            case .fine: summary.fine += 1
            case .quiet: summary.quiet += 1
            case .outOfDate: summary.outOfDate += 1
            case .paused: summary.paused += 1
            case .waiting: summary.waiting += 1
            }
        }
        // Errors before warnings; within each, the user's own card order.
        summary.items = errors + warnings
        return summary
    }

    /// What follows a card's name: its value for a warning or error ("91%"), else what went wrong.
    nonisolated static func detail(_ sample: Sample?, alert: CardAlert) -> String {
        switch sample {
        case .failed?: return "failed"
        case .schemaError?: return "can't be read"
        case let .needsApproval(_, changed, _)?: return changed ? "changed, needs approval" : "needs approval"
        case let .output(out)?:
            if let value = out.valueText { return value }
            return out.state ?? alert.word.lowercased()
        default: return alert.word.lowercased()
        }
    }

    var worst: Status? { items.first?.status ?? (hiddenNeeding > 0 ? .warn : nil) }
    var visibleCount: Int { items.count + fine + quiet + running + outOfDate + paused + waiting }

    /// The named items the line shows: two with what's wrong ("Build failed · Disk 91 %"), or past two, names only
    /// ("Build, Disk and 2 more").
    var shown: [Item] { Array(items.prefix(2)) }
    var more: Int { items.count - shown.count }
    var namesOnly: Bool { more > 0 }

    /// The left side when nothing needs you: "All 9 fine", or "6 fine".
    var calm: String {
        if visibleCount > 0, fine == visibleCount, hiddenQuiet == 0 { return "All \(fine) fine" }
        return "\(fine) fine"
    }

    /// The right side: every other count that isn't zero ("6 fine · 1 running · 2 in hidden groups").
    var rest: String {
        var parts: [String] = []
        if !items.isEmpty { parts.append("\(fine) fine") }
        if quiet > 0 { parts.append("\(quiet) quiet") }
        if running > 0 { parts.append("\(running) running") }
        if outOfDate > 0 { parts.append("\(outOfDate) out of date") }
        if paused > 0 { parts.append("\(paused) paused") }
        if waiting > 0 { parts.append("\(waiting) waiting") }
        if hidden > 0 {
            let needing = hiddenNeeding > 0 ? ", \(hiddenNeeding) need\(hiddenNeeding == 1 ? "s" : "") you" : ""
            let quiet = hiddenQuiet > 0 ? ", \(hiddenQuiet) quiet" : ""
            parts.append("\(hidden) in hidden groups" + needing + quiet)
        }
        return parts.joined(separator: " · ")
    }

    /// The short form for the window's subtitle: "2 need you · 6 fine".
    var short: String {
        let needing = items.count + hiddenNeeding
        var parts = [needing > 0 ? "\(needing) need\(needing == 1 ? "s" : "") you · \(fine) fine" : calm]
        if quiet + hiddenQuiet > 0 { parts.append("\(quiet + hiddenQuiet) quiet") }
        return parts.joined(separator: " · ")
    }

    /// What the menu bar icon says: "Disk 91 % · Backup needs approval · 3 new reports", nil when nothing needs you.
    /// Every card counts here, hidden groups included: the icon is the one signal outside the panel.
    nonisolated static func attention(_ summary: Summary, broken: Int, unread: Int) -> String? {
        var parts: [String] = []
        if summary.items.count > 2 {
            let names = summary.items.prefix(2).map(\.name).joined(separator: ", ")
            parts.append("\(names) and \(summary.items.count - 2) more need you")
        } else {
            parts += summary.items.map { "\($0.name) \($0.detail)" }
        }
        if summary.hiddenNeeding > 0 {
            parts.append("\(summary.hiddenNeeding) in hidden groups need\(summary.hiddenNeeding == 1 ? "s" : "") you")
        }
        if broken > 0 { parts.append(broken == 1 ? "1 widget file can't be read" : "\(broken) widget files can't be read") }
        if unread > 0 { parts.append(unread == 1 ? "1 new report" : "\(unread) new reports") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Whether a group shown collapsed should open before jumping to the card.
    nonisolated static func groupToOpen(for id: String, in sections: [(name: String?, ids: [String])], collapsed: Set<String>) -> String? {
        guard let section = sections.first(where: { $0.ids.contains(id) }), let name = section.name, collapsed.contains(name) else { return nil }
        return name
    }
}

extension AppModel {
    /// The summary of every card, in the order they are drawn (ungrouped first, then by group), with the panel's
    /// hidden groups counted apart.
    func summary(of newest: Engine.State? = nil, hiding hidden: Set<String> = [], now: Date = Date()) -> Summary {
        let state = newest ?? self.state
        return Summary.make(WidgetSection.make(widgets).flatMap(\.widgets).map { widget in
            let group = widget.group?.trimmingCharacters(in: .whitespaces)
            return Summary.Card(id: widget.id, title: widget.title, sample: state.sample(widget.id),
                                stale: state.isStale(widget.id, at: now), paused: widget.isPaused,
                                hidden: group.map(hidden.contains) ?? false, alerts: widget.alertLevel)
        })
    }
}

/// The summary line: a dot in the worst status, the named cards as links, and the counts. Tinted only when something
/// needs you.
struct SummaryLine: View {
    let summary: Summary
    let jump: (String) -> Void

    var body: some View {
        // One line when it fits; otherwise the counts move under the names, never truncating them first.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                lead
                Spacer(minLength: 4)
                counts
            }
            VStack(alignment: .leading, spacing: 3) {
                lead
                counts.padding(.leading, summary.worst == nil ? 0 : 15)
            }
        }
        .font(.callout)
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Summary")
    }

    private var lead: some View {
        HStack(spacing: 8) {
            if let worst = summary.worst { StatusDot(status: worst) }
            if summary.items.isEmpty {
                Text(summary.hiddenNeeding > 0 ? "Nothing here needs you" : summary.calm).fontWeight(.semibold)
            } else {
                HStack(spacing: 4) {
                    ForEach(Array(summary.shown.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Text(summary.namesOnly ? "," : "·").foregroundStyle(.secondary) }
                        Button { jump(item.id) } label: {
                            (Text(item.name).fontWeight(.semibold).underline(color: .primary.opacity(0.35))
                             + Text(summary.namesOnly ? "" : " \(item.detail)"))
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .help("Show \(item.name)")
                        .accessibilityLabel("\(item.name) \(item.detail)")
                        .accessibilityHint("Shows the widget")
                    }
                    if summary.more > 0 { Text("and \(summary.more) more").foregroundStyle(.secondary).lineLimit(1) }
                }
            }
        }
    }

    @ViewBuilder private var counts: some View {
        if !summary.rest.isEmpty {
            Text(summary.rest).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
        }
    }

    private var background: AnyShapeStyle {
        guard let worst = summary.worst, !summary.items.isEmpty else { return AnyShapeStyle(.fill.quaternary) }
        return AnyShapeStyle(worst.color.opacity(0.12))
    }
}
