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
    /// Recent values, oldest first, drawn as a sparkline; optionally with the time of each value.
    public var spark: Spark?
    /// 0…1, drawn as a bar with `progressLabel` above it.
    public var progress: Double?
    public var progressLabel: String?
    public var rows: [Row]?
    /// Up to 4 small labelled values side by side (RAM, accept rate…).
    public var tiles: [Row]?
    public var gauges: [Gauge]?
    /// Text for the widget's own menu bar item when it is pinned; default: value + unit.
    public var pin: String?
    /// The sessions of the built-in Claude Code source. Not a field of schema v1, and never in JSON: a script
    /// that prints it is refused, and a saved state can't bring it back.
    public var sessions: SessionList?

    public init() {}

    /// Every field but `sessions`.
    private enum CodingKeys: String, CodingKey {
        case v, status, state, title, subtitle, value, unit, icon, spark, progress, progressLabel, rows, tiles, gauges, pin
    }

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
        return ValueText.joined(value, unit: unit)
    }
}

/// Every length and count schema v1 allows, in one place: the reader applies these and the guide prints them.
public enum Limits {
    public struct Limit: Sendable, Equatable {
        /// The field's path in the output, `[]` standing for any item of a list: "rows[].label".
        public let field: String
        public let max: Int
    }
    /// Longer text is shortened to `max` characters, ending in "…".
    public static let text: [Limit] = [
        .init(field: "state", max: 60), .init(field: "title", max: 60), .init(field: "subtitle", max: 120),
        .init(field: "value", max: 24), .init(field: "unit", max: 16), .init(field: "icon", max: 60),
        .init(field: "pin", max: 24), .init(field: "progressLabel", max: 60),
        .init(field: "rows[].label", max: 40), .init(field: "rows[].value", max: 60),
        .init(field: "tiles[].label", max: 40), .init(field: "tiles[].value", max: 60),
        .init(field: "gauges[].label", max: 20),
    ]
    /// Longer lists keep their first `max` items; spark keeps its last (newest) ones.
    public static let lists: [Limit] = [
        .init(field: "spark", max: 120), .init(field: "rows", max: 12), .init(field: "tiles", max: 4), .init(field: "gauges", max: 4),
    ]

    public static func text(_ field: String) -> Int { text.first { $0.field == field }!.max }
    public static func list(_ field: String) -> Int { lists.first { $0.field == field }!.max }

    /// One line for the guide: "state 60, title 60, …".
    public static var summary: String {
        "Text is shortened with … beyond: " + text.map { "\($0.field) \($0.max)" }.joined(separator: ", ")
            + ". Lists keep their first items: " + lists.filter { $0.field != "spark" }.map { "\($0.field) \($0.max)" }.joined(separator: ", ")
            + "; spark keeps its last \(list("spark")) points."
    }
}

/// Output that was read, and what was shortened to fit, said once per field: "Shortened 3 row labels to 40 characters".
public struct CheckedOutput: Sendable, Equatable {
    public var output: Output
    public var shortened: [String]
}

public extension Output {
    /// Reads and checks schema v1 output. Every problem is listed with its JSON path, so an agent can fix them all at once.
    static func parse(_ data: Data) -> Result<Output, SchemaErrors> { check(data).map(\.output) }
    static func from(_ any: Any) -> Result<Output, SchemaErrors> { check(any).map(\.output) }

    /// Like `parse`, keeping what was shortened. Too-long text and lists are fitted, not refused: a long merge-request
    /// title must not blank a card. Structure (not JSON, wrong types, missing v, unknown status) is still an error.
    static func check(_ data: Data) -> Result<CheckedOutput, SchemaErrors> {
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .failure(SchemaErrors(["$: the output is empty; print one JSON object"])) }
        guard let any = try? JSONSerialization.jsonObject(with: Data(text.utf8)) else {
            return .failure(SchemaErrors(["$: not JSON; print exactly one JSON object and nothing else on stdout"]))
        }
        return check(any)
    }

    static func check(_ any: Any) -> Result<CheckedOutput, SchemaErrors> {
        guard var object = any as? [String: Any] else { return .failure(SchemaErrors(["$: must be a JSON object"])) }
        // Before anything is shortened, so blank text leaves no "…" and no note.
        for (key, _) in ownText where (object[key] as? String).map(isBlank) == true { object[key] = nil }
        var reader = Reader()
        var out = Output()

        for key in object.keys.sorted() where !fields.contains(key) {
            reader.problems.append("$.\(key): unknown field (allowed: \(fields.sorted().joined(separator: ", ")))")
        }
        switch object["v"] {
        case let n as NSNumber where !isBool(n) && n.intValue == 1: out.v = 1
        case nil: reader.problems.append("$.v: missing; set \"v\": 1")
        default: reader.problems.append("$.v: must be 1")
        }
        out.status = reader.status(object["status"], at: "$.status")
        out.state = reader.string(object["state"], field: "state")
        out.title = reader.string(object["title"], field: "title")
        out.subtitle = reader.string(object["subtitle"], field: "subtitle")
        out.unit = reader.string(object["unit"], field: "unit")
        out.icon = reader.string(object["icon"], field: "icon")
        out.pin = reader.string(object["pin"], field: "pin")
        out.progressLabel = reader.string(object["progressLabel"], field: "progressLabel")
        out.value = reader.value(object["value"], at: "$.value", field: "value")
        if let raw = object["progress"] {
            if let p = number(raw), (0...1).contains(p) { out.progress = p } else { reader.problems.append("$.progress: must be a number from 0 to 1") }
        }
        if let raw = object["spark"] { out.spark = reader.spark(raw) }
        out.rows = reader.list(object["rows"], field: "rows", shape: "{label, value, status?}") { reader, item, path in reader.row(item, at: path, list: "rows") }
        out.tiles = reader.list(object["tiles"], field: "tiles", shape: "{label, value, status?}") { reader, item, path in reader.row(item, at: path, list: "tiles") }
        out.gauges = reader.list(object["gauges"], field: "gauges", shape: "{label, value 0…1, status?}") { reader, item, path in reader.gauge(item, at: path) }
        return reader.problems.isEmpty ? .success(CheckedOutput(output: out, shortened: reader.notes)) : .failure(SchemaErrors(reader.problems))
    }

    /// The text fields where blank text says nothing: it counts as not sent, so cards, pins and the summary all show the
    /// next best thing. Labels and values inside rows, tiles and gauges stay as they are: pins find them by name.
    private static let ownText: [(key: String, path: WritableKeyPath<Output, String?> & Sendable)] = [
        ("state", \.state), ("title", \.title), ("subtitle", \.subtitle), ("value", \.value), ("unit", \.unit),
        ("icon", \.icon), ("progressLabel", \.progressLabel), ("pin", \.pin),
    ]
    private static func isBlank(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }

    /// The same for output saved before this rule.
    mutating func dropBlankText() {
        for (_, path) in Self.ownText where self[keyPath: path].map(Self.isBlank) == true { self[keyPath: path] = nil }
    }

    /// 28.364 → "28.4", 50836 → "50836", 3.0 → "3".
    static func format(_ x: Double) -> String {
        if x == x.rounded(), abs(x) < 1e15 { return String(Int64(x)) }
        return String(format: abs(x) >= 100 ? "%.0f" : "%.1f", x)
    }

    /// A number as text that fits `limit` characters: in full when it fits, else in scientific notation ("1e+25"),
    /// so the stored value is the same text when it is read back and never shortened like words.
    static func format(_ x: Double, within limit: Int) -> String {
        let plain = format(x)
        guard plain.count > limit else { return plain }
        for digits in stride(from: 6, through: 1, by: -1) {
            let scientific = String(format: "%.\(digits)g", x)
            if scientific.count <= limit { return scientific }
        }
        return plain
    }

    static func isBool(_ n: NSNumber) -> Bool { CFGetTypeID(n) == CFBooleanGetTypeID() }

    static func number(_ any: Any) -> Double? {
        guard let n = any as? NSNumber, !isBool(n) else { return nil }
        return n.doubleValue
    }
}

/// Sparkline values, oldest first, with an optional time for each one.
/// In JSON it is either a list of numbers (`[38, 40, 42]`) or a list of `{"t": unix seconds, "v": number}` objects,
/// and it is written back in the shape it was read, so plain lists stay plain.
public struct Spark: Codable, Sendable, Equatable, RandomAccessCollection, ExpressibleByArrayLiteral {
    public var values: [Double]
    /// Unix seconds, one per value, never decreasing; nil for a plain list.
    public var times: [Double]?

    public init(values: [Double], times: [Double]? = nil) {
        precondition(times == nil || times?.count == values.count, "one time per value")
        self.values = values
        self.times = times
    }
    public init(arrayLiteral elements: Double...) { self.init(values: elements) }

    public var startIndex: Int { values.startIndex }
    public var endIndex: Int { values.endIndex }
    public subscript(i: Int) -> Double { values[i] }

    /// The time of the value at `i`, if the source gave times.
    public func time(at i: Int) -> Date? { times.map { Date(timeIntervalSince1970: $0[i]) } }

    /// The newest `count` values (and their times).
    func suffix(keeping count: Int) -> Spark {
        Spark(values: Array(values.suffix(count)), times: times.map { Array($0.suffix(count)) })
    }

    private struct Point: Codable { var t: Double; var v: Double }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let values = try? container.decode([Double].self) {
            self.init(values: values)
        } else {
            let points = try container.decode([Point].self)
            self.init(values: points.map(\.v), times: points.map(\.t))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let times {
            try container.encode(zip(times, values).map { Point(t: $0, v: $1) })
        } else {
            try container.encode(values)
        }
    }
}

/// Reads one output, collecting problems and what it shortened.
private struct Reader {
    var problems: [String] = []
    /// Field → how many values were shortened; in first-seen order.
    private var counts: [(field: String, count: Int)] = []

    var notes: [String] {
        counts.map { field, count in
            if let limit = Limits.lists.first(where: { $0.field == field }) {
                return field == "spark" ? "Kept the last \(limit.max) of \(count) spark values" : "Kept the first \(limit.max) of \(count) \(field)"
            }
            return "Shortened \(Self.name(field, count)) to \(Limits.text(field)) characters; only the shortened text is kept"
        }
    }

    /// A list of numbers, or of `{"t", "v"}` objects with times never going back; never a mix.
    mutating func spark(_ raw: Any) -> Spark? {
        let shape = "$.spark: must be a list of numbers, or of {\"t\": unix seconds, \"v\": number} objects, oldest first"
        guard let list = raw as? [Any] else { problems.append(shape); return nil }
        let spark: Spark
        if case let values = list.compactMap(Output.number), values.count == list.count {
            spark = Spark(values: values)
        } else {
            var values: [Double] = [], times: [Double] = []
            for (i, item) in list.enumerated() {
                guard let point = item as? [String: Any] else { problems.append(shape + "; don't mix numbers and objects"); return nil }
                let extra = point.keys.filter { $0 != "t" && $0 != "v" }.sorted()
                if !extra.isEmpty { problems.append("$.spark[\(i)].\(extra[0]): unknown field (allowed: t, v)"); return nil }
                guard let v = point["v"].flatMap(Output.number), v.isFinite else { problems.append("$.spark[\(i)].v: must be a number"); return nil }
                guard let t = point["t"].flatMap(Output.number), t.isFinite, t >= 0 else {
                    problems.append("$.spark[\(i)].t: must be a time in Unix seconds, e.g. 1796500000"); return nil
                }
                if let last = times.last, t < last { problems.append("$.spark[\(i)].t: times must not go back; list points oldest first"); return nil }
                values.append(v); times.append(t)
            }
            spark = Spark(values: values, times: times)
        }
        return spark.suffix(keeping: fit(list.count, field: "spark"))
    }

    /// "rows[].label", 3 → "3 row labels"; "title", 1 → "the title".
    static func name(_ field: String, _ count: Int) -> String {
        let parts = field.components(separatedBy: "[].")
        guard parts.count == 2 else { return "the \(field)" }
        let item = "\(parts[0].dropLast()) \(parts[1])"
        return "\(count) \(item)\(count == 1 ? "" : "s")"
    }

    private mutating func note(_ field: String, count: Int = 1, replacing: Bool = false) {
        if let i = counts.firstIndex(where: { $0.field == field }) { counts[i].count = replacing ? count : counts[i].count + count }
        else { counts.append((field, count)) }
    }

    /// How many items of a list of `count` to keep.
    mutating func fit(_ count: Int, field: String) -> Int {
        let max = Limits.list(field)
        if count > max { note(field, count: count, replacing: true) }
        return min(count, max)
    }

    func shorten(_ text: String, field: String) -> String {
        let max = Limits.text(field)
        return text.count <= max ? text : String(text.prefix(max - 1)) + "…"
    }

    mutating func fitted(_ text: String, field: String) -> String {
        let short = shorten(text, field: field)
        if short != text { note(field) }
        return short
    }

    mutating func string(_ any: Any?, field: String, at path: String? = nil) -> String? {
        switch any {
        case nil, is NSNull: return nil
        case let s as String: return fitted(s, field: field)
        default: problems.append("\(path ?? "$.\(field)"): must be a string"); return nil
        }
    }

    /// A number (formatted) or a string.
    mutating func value(_ any: Any?, at path: String, field: String) -> String? {
        switch any {
        case nil, is NSNull: return nil
        case let n as NSNumber where !Output.isBool(n): return fitted(Output.format(n.doubleValue, within: Limits.text(field)), field: field)
        case let s as String: return fitted(s, field: field)
        default: problems.append("\(path): must be a number or a string"); return nil
        }
    }

    mutating func status(_ any: Any?, at path: String) -> Status? {
        guard let any, !(any is NSNull) else { return nil }
        if let s = any as? String, let status = Status(rawValue: s) { return status }
        problems.append("\(path): must be one of \(Status.allCases.map(\.rawValue).joined(separator: ", "))")
        return nil
    }

    mutating func list<T>(_ any: Any?, field: String, shape: String, item: (inout Reader, Any, String) -> T?) -> [T]? {
        guard let any else { return nil }
        guard let list = any as? [Any] else { problems.append("$.\(field): must be a list of \(shape)"); return nil }
        let kept = list.prefix(fit(list.count, field: field))
        return kept.enumerated().compactMap { i, value in item(&self, value, "$.\(field)[\(i)]") }
    }

    mutating func row(_ any: Any, at path: String, list: String) -> Row? {
        guard let o = any as? [String: Any] else { problems.append("\(path): must be an object"); return nil }
        let label = string(o["label"], field: "\(list)[].label", at: "\(path).label")
        let value: String?
        switch o["value"] {
        case nil, is NSNull: problems.append("\(path).value: missing; a number or a string"); value = nil
        default: value = self.value(o["value"], at: "\(path).value", field: "\(list)[].value")
        }
        let status = status(o["status"], at: "\(path).status")
        if o["label"] == nil { problems.append("\(path).label: missing") }
        guard let label, let value else { return nil }
        return Row(label: label, value: value, status: status)
    }

    mutating func gauge(_ any: Any, at path: String) -> Gauge? {
        guard let o = any as? [String: Any] else { problems.append("\(path): must be an object"); return nil }
        let label = string(o["label"], field: "gauges[].label", at: "\(path).label")
        let value = o["value"].flatMap(Output.number)
        if value == nil || !(0...1).contains(value!) { problems.append("\(path).value: must be a number from 0 to 1") }
        let status = status(o["status"], at: "\(path).status")
        if o["label"] == nil { problems.append("\(path).label: missing") }
        guard let label, let value, (0...1).contains(value) else { return nil }
        return Gauge(label: label, value: value, status: status)
    }
}

/// Schema problems, one line each.
public struct SchemaErrors: Error, Sendable, Equatable, CustomStringConvertible {
    public let problems: [String]
    public init(_ problems: [String]) { self.problems = problems }
    public var description: String { problems.joined(separator: "\n") }
}
