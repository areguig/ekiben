import Foundation

/// A pin shows one stable value, never a rotation. Selection is by the labels the source reports.
public enum PinValues {
    public static let main = "Main value"

    public struct Value: Equatable, Sendable {
        public let text: String
        public let status: Status?
    }

    private struct Named {
        let label: String
        let value: String
        let status: Status?
    }

    /// Repeated labels refer to the first match: main value, gauges, rows, then tiles.
    public static func labels(_ output: Output) -> [String] {
        var seen: Set<String> = []
        let labels = (output.value == nil ? [] : [main]) + named(output).map(\.label)
        return labels.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    public static func resolve(_ output: Output, showing label: String? = nil) -> Value? {
        if let label {
            if label == main, let value = output.valueText { return Value(text: fit(value), status: output.status) }
            if let chosen = named(output).first(where: { $0.label == label && !label.isEmpty }) {
                return value(chosen, overall: output.status)
            }
        }
        if let pin = output.pin { return Value(text: fit(pin), status: output.status) }
        // Only warnings and errors ask for attention. Equal statuses keep source order.
        let attention = named(output).filter { $0.status == .warn || $0.status == .error }
            .reduce(nil as Named?) { best, item in
                guard let best else { return item }
                return rank(item.status) > rank(best.status) ? item : best
            }
        if let attention { return value(attention, overall: output.status) }
        if let value = output.valueText { return Value(text: fit(value), status: output.status) }
        if let state = output.state { return Value(text: fit(state), status: output.status) }
        return nil
    }

    private static func named(_ output: Output) -> [Named] {
        let gauges = (output.gauges ?? []).map { Named(label: $0.label, value: "\(ValueText.percent($0.value))%", status: $0.status) }
        let rows = ((output.rows ?? []) + (output.tiles ?? [])).map { Named(label: $0.label, value: $0.value, status: $0.status) }
        return gauges + rows
    }

    private static func value(_ item: Named, overall: Status?) -> Value {
        let limit = Limits.text("pin")
        // Preserve the selected value; spend any remaining room on its label.
        let room = limit - item.value.count - 1
        let text = item.label.isEmpty || room < 2 ? fit(item.value) : fit(item.label, limit: room) + " " + item.value
        return Value(text: text, status: rank(overall) >= rank(item.status) ? overall : item.status)
    }

    private static func fit(_ text: String, limit: Int = Limits.text("pin")) -> String {
        text.count <= limit ? text : String(text.prefix(max(0, limit - 1))) + "…"
    }

    private static func rank(_ status: Status?) -> Int {
        switch status {
        case .error?: 5
        case .warn?: 4
        case .busy?: 3
        case .ok?: 2
        case .muted?: 1
        case nil: 0
        }
    }
}
