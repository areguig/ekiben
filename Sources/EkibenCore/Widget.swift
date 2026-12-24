import Foundation

/// Accent colours a widget may pick. Named, never hex, so every widget fits the app's look.
public enum Accent: String, Codable, Sendable, CaseIterable {
    case blue, green, orange, purple, pink, teal, gray
}

/// The fields of a widget that take one of a fixed set of words, with those words: what errors, repairs and the
/// guide all list, so an agent always learns the allowed values for the very field it got wrong.
public enum Choices {
    public static let sourceTypes = ["command", "http", "push", "system", "openai", "calendar", "claude", "weather"]

    /// The allowed words for a field, by its key ("accent", "when", "type", "metric"); nil for free fields.
    public static func allowed(_ key: String) -> [String]? {
        switch key {
        case "accent": Accent.allCases.map(\.rawValue)
        case "when", "status": Status.allCases.map(\.rawValue)
        case "type": sourceTypes
        case "metric": SystemMetric.all
        case "show": CalendarShow.allCases.map(\.rawValue)
        case "size": WidgetSize.allCases.map(\.rawValue)
        case "alerts": AlertLevel.allCases.map(\.rawValue)
        default: nil
        }
    }

    /// "\"indigo\" is not allowed; one of blue, green, …" — the shape Tools' repair recognizes.
    public static func notAllowed(_ value: String, _ allowed: [String]) -> String {
        "\"\(value)\" is not allowed; one of \(allowed.joined(separator: ", "))"
    }

    /// The allowed word closest to what was written ("grey" → "gray"), else the first.
    public static func closest(to value: String, in allowed: [String]) -> String {
        func distance(_ a: [Character], _ b: [Character]) -> Int {
            var row = Array(0...b.count)
            for (i, x) in a.enumerated() {
                var previous = row[0]; row[0] = i + 1
                for (j, y) in b.enumerated() {
                    let current = row[j + 1]
                    row[j + 1] = x == y ? previous : 1 + min(previous, row[j], row[j + 1])
                    previous = current
                }
            }
            return row[b.count]
        }
        let value = Array(value.lowercased())
        let best = allowed.map { ($0, distance(value, Array($0))) }.min { $0.1 < $1.1 }
        guard let best, best.1 <= max(2, value.count / 2) else { return allowed.first ?? "" }
        return best.0
    }
}

/// Where a widget's data comes from.
public enum Source: Sendable, Equatable {
    /// Any executable; it prints one schema-v1 JSON object. Runs as the user, argv only (no shell), after approval.
    case command(argv: [String], timeout: Double?)
    /// GET a URL that returns schema-v1 JSON itself, or any JSON mapped with `map` (field → "$.path" or "text {$.path}").
    case http(url: String, map: [String: String]?)
    /// Nothing is polled: agents and scripts push the state (MCP `set_state` or POST /state/<id>).
    case push
    /// Built into the app: cpu, memory, disk, thermal, or overview (all of them as gauges).
    case system(metric: String)
    /// An OpenAI-compatible model server (MTPLX, llama.cpp, vLLM, LM Studio…): up/loading/busy, model, speed.
    case openai(url: String)
    /// Built into the app: the next events or the reminders due today, optionally from named calendars or lists only.
    case calendar(show: CalendarShow, calendars: [String]?)
    /// Built into the app: this Mac's Claude Code sessions, those waiting for you first.
    case claude
    /// Built into the app: the weather in a city ("Paris" or "Paris, Texas"), from Open-Meteo.
    case weather(city: String)

    public var type: String {
        switch self {
        case .command: "command"
        case .http: "http"
        case .push: "push"
        case .system: "system"
        case .openai: "openai"
        case .calendar: "calendar"
        case .claude: "claude"
        case .weather: "weather"
        }
    }
}

extension Source: Codable {
    private enum Key: String, CodingKey { case type, command, timeout, url, map, metric, show, calendars, city }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        switch try c.decode(String.self, forKey: .type) {
        case "command": self = .command(argv: try c.decode([String].self, forKey: .command),
                                        timeout: try c.decodeIfPresent(Double.self, forKey: .timeout))
        case "http": self = .http(url: try c.decode(String.self, forKey: .url), map: try c.decodeIfPresent([String: String].self, forKey: .map))
        case "push": self = .push
        case "system": self = .system(metric: try c.decode(String.self, forKey: .metric))
        case "openai": self = .openai(url: try c.decode(String.self, forKey: .url))
        case "calendar":
            let word = try c.decodeIfPresent(String.self, forKey: .show) ?? CalendarShow.events.rawValue
            guard let show = CalendarShow(rawValue: word) else {
                throw DecodingError.dataCorruptedError(forKey: .show, in: c, debugDescription: Choices.notAllowed(word, Choices.allowed("show")!))
            }
            self = .calendar(show: show, calendars: try c.decodeIfPresent([String].self, forKey: .calendars))
        case "claude": self = .claude
        case "weather": self = .weather(city: try c.decode(String.self, forKey: .city))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: Choices.notAllowed(other, Choices.sourceTypes))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(type, forKey: .type)
        switch self {
        case let .command(argv, timeout):
            try c.encode(argv, forKey: .command)
            try c.encodeIfPresent(timeout, forKey: .timeout)
        case let .http(url, map):
            try c.encode(url, forKey: .url)
            try c.encodeIfPresent(map, forKey: .map)
        case .push, .claude: break
        case let .system(metric): try c.encode(metric, forKey: .metric)
        case let .openai(url): try c.encode(url, forKey: .url)
        case let .calendar(show, calendars):
            try c.encode(show.rawValue, forKey: .show)
            try c.encodeIfPresent(calendars, forKey: .calendars)
        case let .weather(city): try c.encode(city, forKey: .city)
        }
    }
}

/// A button on a card. Its command is approved like a command source.
public struct Action: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var label: String
    public var command: [String]
    /// Only shown while the widget's status is one of these (e.g. Start only when muted). Default: always.
    public var when: [Status]?

    public init(id: String, label: String, command: [String], when: [Status]? = nil) {
        (self.id, self.label, self.command, self.when) = (id, label, command, when)
    }
}

/// One widget, stored as ~/.config/ekiben/widgets/<id>.json.
public struct Widget: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var icon: String?
    public var accent: Accent?
    /// Seconds between samples, 2…86400; default 10. Ignored for push.
    public var every: Double?
    public var source: Source
    /// Also show it as its own menu bar item.
    public var pinned: Bool?
    /// Label of the reported value shown in its pin; missing labels fall back to Automatic.
    public var pinShows: String?
    public var actions: [Action]?
    /// Lower comes first in the panel.
    public var order: Int?
    /// The preset it was made from, if any.
    public var preset: String?
    /// Pause automatic sampling; manual refresh remains available.
    public var paused: Bool?
    /// Per-widget notification opt-out; global permission is still required.
    public var notify: Bool?
    /// User-only source attention policy; approval and execution problems still need attention.
    public var alerts: AlertLevel?
    /// Show shortening notes in Details. Diagnostics and agent replies always retain them.
    public var showWarnings: Bool?
    /// Expected maximum sample age, in seconds. Push widgets have no default.
    public var staleAfter: Double?
    /// Environment name → Ekiben Keychain reference. Never the credential value.
    public var credentials: [String: String]?
    /// The section it shows in, e.g. "Work"; none puts it with the ungrouped cards.
    public var group: String?
    /// Whether agents can read what the card shows through Ekiben's tools. Default: only this Mac's system cards.
    public var agents: Bool?
    /// How much room its card takes; none means automatic.
    public var size: WidgetSize?

    public init(id: String, title: String, icon: String? = nil, accent: Accent? = nil, every: Double? = nil, source: Source,
                pinned: Bool? = nil, actions: [Action]? = nil, order: Int? = nil, preset: String? = nil,
                paused: Bool? = nil, notify: Bool? = nil, staleAfter: Double? = nil, credentials: [String: String]? = nil,
                group: String? = nil, agents: Bool? = nil, size: WidgetSize? = nil, showWarnings: Bool? = nil, pinShows: String? = nil, alerts: AlertLevel? = nil) {
        self.id = id; self.title = title; self.icon = icon; self.accent = accent; self.every = every
        self.source = source; self.pinned = pinned; self.actions = actions; self.order = order; self.preset = preset
        self.paused = paused; self.notify = notify; self.staleAfter = staleAfter; self.credentials = credentials
        self.group = group; self.agents = agents; self.size = size; self.showWarnings = showWarnings; self.pinShows = pinShows; self.alerts = alerts
    }

    /// Agents may read this card's data: its own setting, or by default only built-in system metrics,
    /// which hold nothing private and no text from elsewhere.
    public var sharedWithAgents: Bool {
        if let agents { return agents }
        if case .system = source { return true }
        return false
    }

    public var interval: Double { min(max(every ?? 10, 2), 86400) }

    /// Every problem with this widget, empty when it is fine.
    public func problems() -> [String] {
        var out: [String] = []
        if id.range(of: #"^[a-z0-9][a-z0-9-]{0,39}$"#, options: .regularExpression) == nil {
            out.append("id: lower-case letters, digits and -, at most 40, e.g. \"gpu\"")
        }
        if title.isEmpty || title.count > 40 { out.append("title: 1 to 40 characters") }
        if let pinShows, pinShows.isEmpty || pinShows.count > 40 { out.append("pinShows: a reported label from 1 to 40 characters, or omit it for Automatic") }
        if let every, !(2...86400).contains(every) { out.append("every: seconds from 2 to 86400") }
        if let staleAfter, !staleAfter.isFinite || staleAfter <= 0 { out.append("staleAfter: positive finite seconds") }
        if let group, group.trimmingCharacters(in: .whitespaces).isEmpty || group.count > 30 {
            out.append("group: 1 to 30 characters, e.g. \"Work\"; leave it out for no group")
        }
        switch source {
        case let .command(argv, timeout):
            if argv.isEmpty || argv[0].isEmpty { out.append("source.command: argv list, the program first, e.g. [\"/usr/bin/uptime\"]") }
            if let timeout, !(0.5...60).contains(timeout) { out.append("source.timeout: seconds from 0.5 to 60") }
        case let .http(url, map):
            out += Self.urlProblems(url, at: "source.url")
            for (field, _) in map ?? [:] where !Output.fields.contains(field) || ["v", "rows", "gauges", "spark"].contains(field) {
                out.append("source.map.\(field): can map v1 text and number fields only (status, state, title, subtitle, value, unit, icon, progress, progressLabel, pin)")
            }
        case .push, .claude: break
        case let .system(metric):
            if !SystemMetric.all.contains(metric) { out.append("source.metric: " + Choices.notAllowed(metric, SystemMetric.all)) }
        case let .openai(url):
            out += Self.urlProblems(url, at: "source.url")
        case let .calendar(_, calendars):
            if let calendars, calendars.isEmpty || calendars.count > 20 || calendars.contains(where: { $0.isEmpty || $0.count > 80 }) {
                out.append("source.calendars: 1 to 20 calendar or list names as shown in Calendar or Reminders; leave it out for all")
            }
        case let .weather(city):
            if city.trimmingCharacters(in: .whitespaces).isEmpty || city.count > WeatherSource.maxCity {
                out.append("source.city: a city, 1 to \(WeatherSource.maxCity) characters, e.g. \"Paris\" or \"Paris, Texas\"")
            }
        }
        for (name, reference) in credentials ?? [:] {
            if name.range(of: #"^[A-Z_][A-Z0-9_]{0,79}$"#, options: .regularExpression) == nil || !CredentialStore.validReference(reference) {
                out.append("credentials: environment names map to valid Keychain reference names, never credential values")
            }
        }
        var seen: Set<String> = []
        for (i, action) in (actions ?? []).enumerated() {
            if action.id.isEmpty || !seen.insert(action.id).inserted { out.append("actions[\(i)].id: missing or repeated") }
            if action.label.isEmpty || action.label.count > 24 { out.append("actions[\(i)].label: 1 to 24 characters") }
            if action.command.isEmpty || action.command[0].isEmpty { out.append("actions[\(i)].command: argv list, the program first") }
        }
        return out
    }

    /// Only this Mac and the tailnet: a URL in a widget never reaches the internet.
    static func urlProblems(_ text: String, at path: String) -> [String] {
        guard let url = URL(string: text), let scheme = url.scheme, ["http", "https"].contains(scheme), let host = url.host() else {
            return ["\(path): an http(s) URL, e.g. http://127.0.0.1:8001"]
        }
        let local = ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host) || host.hasSuffix(".ts.net") || host.hasSuffix(".local")
            || host.range(of: #"^100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.\d+\.\d+$"#, options: .regularExpression) != nil
        return local ? [] : ["\(path): only this Mac (127.0.0.1, localhost, .local) or your tailnet (*.ts.net, 100.64/10) are allowed"]
    }
}

public enum SystemMetric {
    public static let all = ["overview", "cpu", "memory", "disk", "thermal"]

    public static func icon(_ metric: String) -> String {
        switch metric {
        case "cpu": "cpu"
        case "memory": "memorychip"
        case "disk": "internaldrive"
        case "thermal": "thermometer.medium"
        default: "gauge.with.dots.needle.50percent"
        }
    }
}
