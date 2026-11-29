import EkibenCore
import SwiftUI

/// How much room a card takes: a single value or state packs two to a row; anything rich, and any card that needs
/// you, takes the row.
enum CardWidth: Equatable {
    case half, full

    nonisolated static func of(_ widget: Widget, _ sample: Sample?) -> CardWidth {
        if CardAlert(sample) != nil || !(widget.actions ?? []).isEmpty { return .full }
        guard case let .output(out)? = sample else { return .half }
        let rich = out.progress != nil || out.subtitle != nil || out.status == .busy
            || !(out.gauges ?? []).isEmpty || !(out.rows ?? []).isEmpty || !(out.tiles ?? []).isEmpty
        return rich ? .full : .half
    }
}

/// The packed layout of the panel and the Widgets page: cards in the user's order, row by row. Nothing is moved to fill
/// a gap; the last card of a row widens to the row's end instead, so there are no holes and positions stay put.
enum Bento {
    struct Cell: Equatable {
        let id: String
        let column: Int
        var span: Int
    }

    static let spacing: CGFloat = 10

    /// Columns at a width: three on a wide window, two in the panel or a narrow window, one below that.
    /// `spacing` is the gap the grid is laid out with, so every column really gets `minimum`.
    nonisolated static func columns(width: CGFloat, spacing: CGFloat = spacing, minimum: CGFloat = 220) -> Int {
        max(1, min(3, Int((width + spacing) / (minimum + spacing))))
    }

    /// Rows of one group. A full card spans two columns (all of them with fewer than three).
    nonisolated static func rows(_ items: [(id: String, width: CardWidth)], columns: Int) -> [[Cell]] {
        let columns = max(1, columns)
        var rows: [[Cell]] = [], row: [Cell] = [], used = 0
        func close() {
            guard !row.isEmpty else { return }
            row[row.count - 1].span += columns - used
            rows.append(row)
            row = []; used = 0
        }
        for item in items {
            let span = item.width == .half ? 1 : min(columns, 2)
            if used + span > columns { close() }
            row.append(Cell(id: item.id, column: used, span: span))
            used += span
        }
        close()
        return rows
    }

    /// Whether a card takes the half layout: it shares its row, so only with two columns or more. In one column every
    /// card takes the row and the full layout, the way a lone half does, so nothing it says is left out.
    nonisolated static func isHalf(_ id: String, in rows: [[Cell]], columns: Int) -> Bool {
        columns > 1 && rows.contains { $0.contains { $0.id == id && $0.span == 1 } }
    }

    /// The card an arrow key leads to, over the rows of every visible group in order. Left and right follow the card
    /// order; up and down go to the card above or below the current card's first column.
    nonisolated static func move(from id: String, _ step: CardGrid.Step, in rows: [[Cell]]) -> String? {
        let order = rows.flatMap { $0 }
        guard let r = rows.firstIndex(where: { $0.contains { $0.id == id } }),
              let cell = rows[r].first(where: { $0.id == id }), let at = order.firstIndex(of: cell) else { return nil }
        switch step {
        case .left: return at > 0 ? order[at - 1].id : nil
        case .right: return at + 1 < order.count ? order[at + 1].id : nil
        case .up, .down:
            let to = r + (step == .up ? -1 : 1)
            guard rows.indices.contains(to) else { return nil }
            let target = rows[to]
            return (target.first { $0.column <= cell.column && cell.column < $0.column + $0.span } ?? target.last)?.id
        }
    }
}

/// The menu bar panel's keys on a focused card: the first arrow only shows where focus is, the next ones move it the
/// way the window's do (`Bento.move`), and Return opens the card's details. Escape closes the panel, as for a menu.
enum PanelKeys {
    enum Outcome: Equatable { case showFocus, move(String), open(String), ignored }

    nonisolated static func outcome(_ key: KeyEquivalent, from id: String, showsFocus: Bool, rows: [[Bento.Cell]]) -> Outcome {
        if key == .return { return showsFocus ? .open(id) : .ignored }
        guard let step = CardGrid.Step(key) else { return .ignored }
        guard showsFocus else { return .showFocus }
        return Bento.move(from: id, step, in: rows).map(Outcome.move) ?? .ignored
    }
}

/// Lays out rows of cells; cards in a row share its height.
struct BentoGrid<Content: View>: View {
    let rows: [[Bento.Cell]]
    let columns: Int
    var spacing: CGFloat = Bento.spacing
    @ViewBuilder let content: (String) -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(rows, id: \.first?.id) { row in
                BentoRow(spans: row.map(\.span), columns: columns, spacing: spacing) {
                    ForEach(row, id: \.id) { cell in
                        content(cell.id).environment(\.cardFillsHeight, true)
                    }
                }
            }
        }
    }
}

/// One bento row: splits the width it is offered by span, so cards narrow with the window (and the inspector) instead
/// of holding a width measured earlier, and gives every card the row's height.
struct BentoRow: Layout {
    let spans: [Int]
    let columns: Int
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // Any offered width is taken, down to zero, so the row never sets a minimum width on the window. Asked for its
        // ideal size, it reports the cards' own.
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.reduce(0, +)
            + CGFloat(max(subviews.count - 1, 0)) * spacing
        let height = zip(subviews, widths(width)).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths(bounds.width)) {
            subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }

    func widths(_ total: CGFloat) -> [CGFloat] {
        let columns = max(columns, 1)
        let column = max(0, (total - CGFloat(columns - 1) * spacing) / CGFloat(columns))
        return spans.map { CGFloat($0) * column + CGFloat($0 - 1) * spacing }
    }
}

extension EnvironmentValues {
    /// Set in a bento row: the card's surface stretches to the row's height, so neighbours line up.
    @Entry var cardFillsHeight = false
}
