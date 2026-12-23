import Foundation

/// How much room a widget's card takes in the bento. Missing means automatic.
public enum WidgetSize: String, Codable, Sendable, CaseIterable {
    /// Half width unless what it shows needs the row (`AutoSize`).
    case auto
    /// Always a half cell: the main value or state and one line; the rest is in Details and the menu.
    case small
    /// Always the full row.
    case wide
}

/// The Automatic rule: a card is half width unless what it shows would not fit a half cell. Pure, so it is tested
/// against real outputs; the app passes the half cell's width (from the grid, never the drawn card) and a measurer of
/// text in the row font.
public enum AutoSize {
    public static let maxRows = 3
    public static let maxGauges = 2
    /// Between a row's label and its value, and the card's padding on both sides, in points.
    public static let rowGap = 12.0
    public static let cardPadding = 24.0
    /// When text can't be measured: the longest label, value, and both together, in characters.
    public static let fallback = (label: 12, value: 18, combined: 28)

    /// Whether the output fits a half cell `halfWidth` points wide. `measure` gives a string's width in the row font;
    /// nil (or no width) falls back to counting characters.
    public static func fitsHalf(_ output: Output, halfWidth: Double?, measure: ((String) -> Double)?) -> Bool {
        if output.sessions != nil { return false }
        let rows = output.rows ?? [], gauges = output.gauges ?? []
        guard rows.count <= maxRows, gauges.count <= maxGauges, (output.tiles ?? []).isEmpty,
              output.subtitle == nil, output.progress == nil else { return false }
        guard let halfWidth, let measure else {
            return rows.allSatisfy { $0.label.count <= fallback.label && $0.value.count <= fallback.value
                && $0.label.count + $0.value.count <= fallback.combined }
                && gauges.allSatisfy { $0.label.count <= fallback.label }
        }
        let room = halfWidth - cardPadding
        // A status mark sits before the value: 7 pt plus 4 pt of spacing.
        let rowsFit = rows.allSatisfy { measure($0.label) + measure($0.value) + ($0.status == nil ? 0 : 11) + rowGap <= room }
        // Two rings share the row, each label under its own ring.
        let gaugeRoom = gauges.count > 1 ? (room - 8) / 2 : room
        return rowsFit && gauges.allSatisfy { measure($0.label) <= gaugeRoom }
    }
}
