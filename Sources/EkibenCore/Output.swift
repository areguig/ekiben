import Foundation

/// The colour of a state. Widgets never pick raw colours: the app maps these to its palette.
public enum Status: String, Codable, Sendable, CaseIterable {
    case ok, warn, error, busy, muted
}

/// One line of a key–value table.
public struct Row: Codable, Sendable, Equatable {
    public var label: String
    public var value: String
    public var status: Status?

    public init(label: String, value: String, status: Status? = nil) {
        (self.label, self.value, self.status) = (label, value, status)
    }
}

/// A small ring gauge, `value` from 0 to 1.
public struct Gauge: Codable, Sendable, Equatable {
    public var label: String
    public var value: Double
    public var status: Status?

    public init(label: String, value: Double, status: Status? = nil) {
        (self.label, self.value, self.status) = (label, value, status)
    }
}

/// What a source produces and a card shows: schema v1. Every field is optional except `v`.
/// Scripts print exactly one of these as JSON; anything else is a schema error, shown as such, never half drawn.
public struct Output: Codable, Sendable, Equatable {
    public var v: Int = 1
    public var status: Status?
    /// Short state text next to the status dot ("Ready", "Generating · 1 request").
    public var state: String?
    public var title: String?
    public var subtitle: String?
    /// The big number or word. Numbers are formatted by the app.
    public var value: String?
    public var unit: String?
    /// An SF Symbol name; overrides the widget's icon.
    public var icon: String?
    /// Recent values, oldest first, drawn as a sparkline.
    public var spark: [Double]?
    /// 0…1, drawn as a bar with `progressLabel` above it.
    public var progress: Double?
    public var progressLabel: String?
    public var rows: [Row]?
    /// Up to 4 small labelled values side by side (RAM, accept rate…).
    public var tiles: [Row]?
    public var gauges: [Gauge]?
    /// Text for the widget's own menu bar item when it is pinned; default: value + unit.
    public var pin: String?

    public init() {}

    static let fields: Set<String> = ["v", "status", "state", "title", "subtitle", "value", "unit", "icon", "spark",
                                      "progress", "progressLabel", "rows", "tiles", "gauges", "pin"]

    /// The text a pinned item shows.
    public var pinText: String? {
        if let pin { return pin }
        return valueText
    }

    /// The value and its unit as running text: "28 tok/s", and "91%" or "63% used" with no space before a percent sign.
    public var valueText: String? {
        guard let value else { return nil }
        guard let unit, !unit.isEmpty else { return value }
        return unit.hasPrefix("%") ? value + unit : "\(value) \(unit)"
    }
}

public extension Output {
    /// Reads and checks schema v1 output. Every problem is listed with its JSON path, so an agent can fix them all at once.
    static func parse(_ data: Data) -> Result<Output, SchemaErrors> {
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .failure(SchemaErrors(["$: the output is empty; print one JSON object"])) }
        guard let any = try? JSONSerialization.jsonObject(with: Data(text.utf8)) else {
            let start = String(text.prefix(60)).replacingOccurrences(of: "\n", with: " ")
            return .failure(SchemaErrors(["$: not JSON (starts with \"\(start)\")"]))
        }
        return from(any)
    }

    static func from(_ any: Any) -> Result<Output, SchemaErrors> {
        guard let object = any as? [String: Any] else { return .failure(SchemaErrors(["$: must be a JSON object"])) }
        var problems: [String] = []
        var out = Output()

        for key in object.keys.sorted() where !fields.contains(key) {
            problems.append("$.\(key): unknown field (allowed: \(fields.sorted().joined(separator: ", ")))")
        }
        switch object["v"] {
        case let n as NSNumber where !isBool(n) && n.intValue == 1: out.v = 1
        case nil: problems.append("$.v: missing; set \"v\": 1")
        default: problems.append("$.v: must be 1")
        }
        out.status = status(object["status"], at: "$.status", &problems)
        out.state = string(object["state"], at: "$.state", max: 60, &problems)
        out.title = string(object["title"], at: "$.title", max: 60, &problems)
        out.subtitle = string(object["subtitle"], at: "$.subtitle", max: 120, &problems)
        out.unit = string(object["unit"], at: "$.unit", max: 16, &problems)
        out.icon = string(object["icon"], at: "$.icon", max: 60, &problems)
        out.pin = string(object["pin"], at: "$.pin", max: 24, &problems)
        out.progressLabel = string(object["progressLabel"], at: "$.progressLabel", max: 60, &problems)

        switch object["value"] {
        case nil, is NSNull: break
        case let n as NSNumber where !isBool(n): out.value = format(n.doubleValue)
        case let s as String where s.count <= 24: out.value = s
        case is String: problems.append("$.value: at most 24 characters")
        default: problems.append("$.value: must be a number or a string")
        }
        if let raw = object["progress"] {
            if let p = number(raw), (0...1).contains(p) { out.progress = p } else { problems.append("$.progress: must be a number from 0 to 1") }
        }
        if let raw = object["spark"] {
            if let list = raw as? [Any], list.count <= 120, case let values = list.compactMap(number), values.count == list.count {
                out.spark = values
            } else {
                problems.append("$.spark: must be a list of at most 120 numbers")
            }
        }
        if let raw = object["rows"] {
            if let list = raw as? [Any], list.count <= 12 {
                out.rows = list.enumerated().compactMap { i, item in row(item, at: "$.rows[\(i)]", &problems) }
            } else {
                problems.append("$.rows: must be a list of at most 12 {label, value, status?}")
            }
        }
        if let raw = object["tiles"] {
            if let list = raw as? [Any], list.count <= 4 {
                out.tiles = list.enumerated().compactMap { i, item in row(item, at: "$.tiles[\(i)]", &problems) }
            } else {
                problems.append("$.tiles: must be a list of at most 4 {label, value, status?}")
            }
        }
        if let raw = object["gauges"] {
            if let list = raw as? [Any], list.count <= 4 {
                out.gauges = list.enumerated().compactMap { i, item in gauge(item, at: "$.gauges[\(i)]", &problems) }
            } else {
                problems.append("$.gauges: must be a list of at most 4 {label, value 0…1, status?}")
            }
        }
        return problems.isEmpty ? .success(out) : .failure(SchemaErrors(problems))
    }

    /// 28.364 → "28.4", 50836 → "50836", 3.0 → "3".
    static func format(_ x: Double) -> String {
        if x == x.rounded(), abs(x) < 1e15 { return String(Int64(x)) }
        return String(format: abs(x) >= 100 ? "%.0f" : "%.1f", x)
    }

    private static func isBool(_ n: NSNumber) -> Bool { CFGetTypeID(n) == CFBooleanGetTypeID() }

    private static func number(_ any: Any) -> Double? {
        guard let n = any as? NSNumber, !isBool(n) else { return nil }
        return n.doubleValue
    }

    private static func string(_ any: Any?, at path: String, max: Int, _ problems: inout [String]) -> String? {
        switch any {
        case nil, is NSNull: return nil
        case let s as String where s.count <= max: return s
        case is String: problems.append("\(path): at most \(max) characters"); return nil
        default: problems.append("\(path): must be a string"); return nil
        }
    }

    private static func status(_ any: Any?, at path: String, _ problems: inout [String]) -> Status? {
        guard let any, !(any is NSNull) else { return nil }
        if let s = any as? String, let status = Status(rawValue: s) { return status }
        problems.append("\(path): must be one of \(Status.allCases.map(\.rawValue).joined(separator: ", "))")
        return nil
    }

    private static func row(_ any: Any, at path: String, _ problems: inout [String]) -> Row? {
        guard let o = any as? [String: Any] else { problems.append("\(path): must be an object"); return nil }
        let label = string(o["label"], at: "\(path).label", max: 40, &problems)
        var value: String?
        switch o["value"] {
        case let n as NSNumber where !isBool(n): value = format(n.doubleValue)
        case let s as String where s.count <= 60: value = s
        default: problems.append("\(path).value: must be a number or a string of at most 60 characters")
        }
        let status = status(o["status"], at: "\(path).status", &problems)
        guard let label, let value else {
            if label == nil, o["label"] == nil { problems.append("\(path).label: missing") }
            return nil
        }
        return Row(label: label, value: value, status: status)
    }

    private static func gauge(_ any: Any, at path: String, _ problems: inout [String]) -> Gauge? {
        guard let o = any as? [String: Any] else { problems.append("\(path): must be an object"); return nil }
        let label = string(o["label"], at: "\(path).label", max: 20, &problems)
        let value = o["value"].flatMap(number)
        if value == nil || !(0...1).contains(value!) { problems.append("\(path).value: must be a number from 0 to 1") }
        let status = status(o["status"], at: "\(path).status", &problems)
        guard let label, let value, (0...1).contains(value) else {
            if o["label"] == nil { problems.append("\(path).label: missing") }
            return nil
        }
        return Gauge(label: label, value: value, status: status)
    }
}

/// Schema problems, one line each.
public struct SchemaErrors: Error, Sendable, Equatable, CustomStringConvertible {
    public let problems: [String]
    public init(_ problems: [String]) { self.problems = problems }
    public var description: String { problems.joined(separator: "\n") }
}
