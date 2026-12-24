import EkibenCore
import SwiftUI

/// What sits on top of the panel and the Widgets page: what needs you, by name, then honest counts. One line, or a list
/// with every reason once more than two cards need you.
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
        /// The same in full, for the list: "Departs 9:06 · +12 min late".
        let reason: String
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
                let item = Item(id: card.id, name: card.title, detail: detail(card.sample, alert: alert),
                                reason: reason(card.sample, alert: alert), status: alert.status)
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

    /// What the list says beside a card's name: what its script or source reported, on one line.
    nonisolated static func reason(_ sample: Sample?, alert: CardAlert) -> String {
        switch sample {
        case let .failed(problem)?:
            // "exit 1: No such file": the script's own words say more than its number.
            let words = problem.replacing(#/^exit \d+: /#, with: "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !words.isEmpty, words.wholeMatch(of: #/exit \d+/#) == nil else { return words.isEmpty ? "Failed" : "Failed (\(words))" }
            return words.prefix(1).uppercased() + words.dropFirst()
        case let .output(out)?:
            let parts = [out.state, out.valueText].compactMap { $0 }
            return parts.isEmpty ? alert.word : parts.joined(separator: " · ")
        case .needsApproval(_, true, _)?: return "Changed, needs approval"
        default: return alert.word
        }
    }

    var worst: Status? { items.first?.status ?? (hiddenNeeding > 0 ? .warn : nil) }
    var visibleCount: Int { items.count + fine + quiet + running + outOfDate + paused + waiting }

    /// Two cards fit in the line with what's wrong ("Build failed · Disk 91 %"); past two, each gets a line of its own.
    var isList: Bool { items.count > 2 }

    /// The list's lines before it is opened in full: all of them, or five when more than six, so "and 1 more" never
    /// takes the place of the one it hides.
    var listed: [Item] { items.count > 6 ? Array(items.prefix(5)) : items }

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

/// The summary: a dot in the worst status, the named cards as links, and the counts, or the list of what needs you.
/// Tinted only when something does.
struct SummaryLine: View {
    let summary: Summary
    let jump: (String) -> Void
    /// The list shows every card, past the first five.
    @State var showsAll = false

    var body: some View {
        Group {
            if summary.isList {
                list
            } else {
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
                    ForEach(Array(summary.items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Text("·").foregroundStyle(.secondary) }
                        Button { jump(item.id) } label: {
                            (Text(item.name).fontWeight(.semibold).underline(color: .primary.opacity(0.35))
                             + Text(" \(item.detail)"))
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .help("Show \(item.name)")
                        .accessibilityLabel("\(item.name) \(item.detail)")
                        .accessibilityHint("Shows the widget")
                    }
                }
            }
        }
    }

    private static let rowHeight: CGFloat = 26, tallest = 8

    /// In the window the counts sit on the right, and a reason stays near its name.
    private var list: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 24) {
                cards.frame(width: 480)
                Spacer(minLength: 0)
                counts.fixedSize().frame(height: Self.rowHeight)
            }
            VStack(alignment: .leading, spacing: 3) {
                cards
                counts.padding(.leading, 15)
            }
        }
    }

    private var cards: some View {
        let folded = summary.listed.count < summary.items.count
        let items = showsAll ? summary.items : summary.listed
        return VStack(alignment: .leading, spacing: 0) {
            if items.count > Self.tallest {
                // Half a row shows that there is more, and the cards keep their share of the panel.
                ScrollView { rows(items) }.frame(height: Self.rowHeight * (CGFloat(Self.tallest) + 0.5))
            } else {
                rows(items)
            }
            if folded {
                Button(showsAll ? "Show fewer" : "and \(summary.items.count - items.count) more") { showsAll.toggle() }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .frame(height: Self.rowHeight).padding(.leading, 15)
            }
        }
    }

    private func rows(_ items: [Summary.Item]) -> some View {
        VStack(spacing: 0) { ForEach(items) { row($0) } }
    }

    private func row(_ item: Summary.Item) -> some View {
        Button { jump(item.id) } label: {
            HStack(spacing: 8) {
                StatusDot(status: item.status)
                Text(item.name).fontWeight(.semibold).lineLimit(1)
                Text(item.reason).monospacedDigit().lineLimit(1).frame(maxWidth: .infinity, alignment: .trailing)
                Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.secondary)
            }
            .frame(height: Self.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowStyle())
        .help("\(item.name): \(item.reason)")
        .accessibilityLabel("\(item.name), \(item.status.name): \(item.reason)")
        .accessibilityHint("Shows the widget")
    }

    /// A row lights up under the pointer, a little past its text.
    private struct RowStyle: ButtonStyle {
        @State private var hovered = false
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background(.primary.opacity(configuration.isPressed ? 0.14 : hovered ? 0.08 : 0),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .onHover { hovered = $0 }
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
