import Foundation

/// A widget template with a few parameters: the fast way to add a common widget, for people and agents alike.
public struct Preset: Sendable, Identifiable {
    public struct Param: Sendable {
        public enum Kind: Sendable { case text, choice([String]), credentialReference }
        public let kind: Kind
        public let name: String
        public let summary: String
        /// Nil when required.
        public let fallback: String?
        /// A sample value for the empty field.
        public var example: String?
        /// Where to get the value (a key's provider page).
        public var link: URL?
        public init(name: String, summary: String, fallback: String?, kind: Kind = .text, example: String? = nil, link: URL? = nil) {
            self.name = name; self.summary = summary; self.fallback = fallback; self.kind = kind
            self.example = example; self.link = link
        }
    }

    /// Whether the widget can't work before the user saves a key from a provider.
    public var needsKey: Bool {
        params.contains { if case .credentialReference = $0.kind { $0.fallback == nil } else { false } }
    }

    public let id: String
    public let title: String
    /// What the widget shows, in plain words: the library tile's line.
    public let summary: String
    /// How it gets its data, for the form's footer and agents: providers, protocols, requirements.
    public var details: String? = nil
    public let icon: String
    public let category: String
    public let params: [Param]
    public var templateFolder: URL? = nil
    let build: @Sendable (_ values: [String: String]) -> Widget

    /// Fills in defaults, checks required parameters, and returns the widget (not saved).
    public func make(_ values: [String: String], id: String? = nil) throws -> Widget {
        var filled: [String: String] = [:]
        var problems: [String] = []
        for param in params {
            let given = values[param.name]?.trimmingCharacters(in: .whitespaces)
            if let given, given.utf8.count > 4096 { problems.append("\(param.name): at most 4096 UTF-8 bytes") }
            if let given, !given.isEmpty { filled[param.name] = given } else if let fallback = param.fallback {
                filled[param.name] = fallback
            } else {
                problems.append("\(param.name): required (\(param.summary))")
            }
        }
        for name in values.keys where !params.contains(where: { $0.name == name }) {
            problems.append("\(name): unknown parameter (\(params.map(\.name).joined(separator: ", ")))")
        }
        for param in params {
            guard let value = filled[param.name] else { continue }
            switch param.kind {
            case let .choice(options):
                if !options.contains(value) { problems.append("\(param.name): choose \(options.joined(separator: ", "))") }
            case .credentialReference:
                if !value.isEmpty, !CredentialStore.validReference(value) { problems.append("\(param.name): a Keychain reference name, not a credential value") }
            case .text: break
            }
        }
        guard problems.isEmpty else { throw StoreError.invalid(problems) }
        var widget = build(filled)
        if let id { widget.id = id }
        widget.preset = self.id
        let invalid = widget.problems()
        guard invalid.isEmpty else { throw StoreError.invalid(invalid) }
        return widget
    }

    /// The widget this preset makes before its required fields are filled in, unchecked: what a form shows as its
    /// defaults (refresh interval, accent). Empty fields take their fallback or a stand-in. Never saved.
    public func defaults(_ values: [String: String] = [:]) -> Widget {
        var filled: [String: String] = [:]
        for param in params {
            if let given = values[param.name]?.trimmingCharacters(in: .whitespaces), !given.isEmpty {
                filled[param.name] = given
            } else if let fallback = param.fallback {
                filled[param.name] = fallback
            } else if case let .choice(options) = param.kind, let first = options.first {
                filled[param.name] = first
            } else {
                filled[param.name] = param.name
            }
        }
        return build(filled)
    }

    static var helper: String {
        (Bundle.main.executableURL?.deletingLastPathComponent() ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)).appending(path: "ekiben-cli").path
    }

    /// "ollama serve --port 1" → ["ollama", "serve", "--port", "1"]. Presets take simple commands; widgets take argv.
    static func argv(_ command: String?) -> [String]? {
        guard let command, !command.isEmpty else { return nil }
        return command.split(separator: " ").map(String.init)
    }

    /// A widget id from a title: "Local Model" → "local-model".
    static func slug(_ text: String) -> String {
        let lowered = text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let collapsed = String(lowered).split(separator: "-").joined(separator: "-")
        return String(collapsed.prefix(40)).isEmpty ? "widget" : String(collapsed.prefix(40))
    }
}

public extension Preset {
    static let all: [Preset] = [system, claudeCode, calendar, reminders, weather, modelServer, agentJob, jsonURL, script]

    static func named(_ id: String) -> Preset? { all.first { $0.id == id } }

    static let modelServer = Preset(
        id: "model-server", title: "Local model server",
        summary: "Whether your local model server is up, which model it runs and how fast.",
        details: "Any OpenAI-compatible server: MTPLX, llama.cpp, LM Studio, vLLM… Optional commands add Start and Stop buttons.",
        icon: "brain.head.profile", category: "Local AI",
        params: [
            Param(name: "title", summary: "widget title", fallback: "Local model"),
            Param(name: "url", summary: "the server's base URL", fallback: "http://127.0.0.1:8080"),
            Param(name: "start", summary: "command that starts it, optional", fallback: ""),
            Param(name: "stop", summary: "command that stops it, optional", fallback: ""),
        ],
        build: { p in
            var actions: [Action] = []
            if let start = argv(p["start"]) { actions.append(Action(id: "start", label: "Start", command: start, when: [.muted])) }
            if let stop = argv(p["stop"]) { actions.append(Action(id: "stop", label: "Stop", command: stop, when: [.ok, .busy, .warn])) }
            return Widget(id: slug(p["title"]!), title: p["title"]!, icon: "brain.head.profile", accent: .blue, every: 5,
                          source: .openai(url: p["url"]!), pinned: true, actions: actions.isEmpty ? nil : actions)
        })

    /// "Work, Home" → ["Work", "Home"]; empty means every calendar or list.
    static func names(_ text: String?) -> [String]? {
        let names = (text ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return names.isEmpty ? nil : names
    }

    static let calendar = Preset(
        id: "calendar", title: "Calendar",
        summary: "What's on now and your next events today and tomorrow.",
        details: "Built in, no script. macOS asks once for access to your calendars. Nothing leaves this Mac, and agents can't read it unless you allow it.",
        icon: "calendar", category: "Productivity",
        params: [Param(name: "title", summary: "widget title", fallback: "Calendar"),
                 Param(name: "calendars", summary: "calendar names, separated by commas; empty for all", fallback: "")],
        build: { p in
            Widget(id: slug(p["title"]!), title: p["title"]!, icon: "calendar", accent: .pink, every: 60,
                   source: .calendar(show: .events, calendars: names(p["calendars"])))
        })

    static let reminders = Preset(
        id: "reminders", title: "Reminders",
        summary: "Reminders due today, with the overdue ones first.",
        details: "Built in, no script. macOS asks once for access to your reminders. Nothing leaves this Mac, and agents can't read it unless you allow it.",
        icon: "checklist", category: "Productivity",
        params: [Param(name: "title", summary: "widget title", fallback: "Reminders"),
                 Param(name: "lists", summary: "list names, separated by commas; empty for all", fallback: "")],
        build: { p in
            Widget(id: slug(p["title"]!), title: p["title"]!, icon: "checklist", accent: .orange, every: 60,
                   source: .calendar(show: .reminders, calendars: names(p["lists"])))
        })

    static let weather = Preset(
        id: "weather", title: "Weather",
        summary: "How warm it is in your city, and when the rain starts or stops.",
        details: "Built in, no script, no account. Ekiben sends the city, typed by you or set by your agent, to Open-Meteo.com, which provides the weather. Agents can't read it unless you allow it.",
        icon: "cloud.sun", category: "Web",
        params: [Param(name: "title", summary: "widget title", fallback: "Weather"),
                 Param(name: "city", summary: "a city; add a region when several share the name", fallback: nil, example: "Paris or Paris, Texas")],
        build: { p in
            Widget(id: slug(p["title"]!), title: p["title"]!, icon: "cloud.sun", accent: .blue, every: 900, source: .weather(city: p["city"]!))
        })

    static let system = Preset(
        id: "system", title: "System",
        summary: "CPU, memory, disk and thermal state of this Mac.",
        details: "Built in, no script.",
        icon: SystemMetric.icon("overview"), category: "System",
        params: [Param(name: "metric", summary: SystemMetric.all.joined(separator: " | "), fallback: "overview", kind: .choice(SystemMetric.all))],
        build: { p in
            let metric = p["metric"]!
            let titles = ["overview": "System", "cpu": "CPU", "memory": "Memory", "disk": "Disk", "thermal": "Thermal"]
            return Widget(id: metric == "overview" ? "system" : metric, title: titles[metric] ?? metric.capitalized,
                          icon: SystemMetric.icon(metric), accent: .green, every: 5, source: .system(metric: metric))
        })

    static let claudeCode = Preset(
        id: "claude-code", title: "Claude Code",
        summary: "Which sessions wait for you, which work and which just finished. Click one to open it.",
        details: "Built in, no script and no hooks: Ekiben asks the claude command, and reads the end of a conversation to show you its question. It saves and sends none of it, and agents can't read it unless you allow it.",
        icon: "sparkles.rectangle.stack", category: "Agents",
        params: [Param(name: "title", summary: "widget title", fallback: "Claude Code")],
        build: { p in
            Widget(id: slug(p["title"]!), title: p["title"]!, icon: "sparkles.rectangle.stack", accent: .orange, every: 3, source: .claude)
        })

    static let agentJob = Preset(
        id: "agent-job", title: "Agent job",
        summary: "The progress of a job that a script or an agent reports.",
        details: "Nothing is polled: the job pushes its state with MCP set_state or POST /state/<id>.",
        icon: "terminal", category: "Jobs",
        params: [Param(name: "title", summary: "widget title", fallback: "Agent job")],
        build: { p in Widget(id: slug(p["title"]!), title: p["title"]!, icon: "terminal", accent: .orange, source: .push) })

    static let jsonURL = Preset(
        id: "json-url", title: "JSON from a URL",
        summary: "One value from a web address on this Mac or your tailnet.",
        details: "Reads a JSON endpoint and picks the value with a JSONPath, e.g. $.data.count.",
        icon: "network", category: "Network",
        params: [
            Param(name: "title", summary: "widget title", fallback: nil),
            Param(name: "url", summary: "the endpoint", fallback: nil),
            Param(name: "value", summary: "JSONPath of the value, e.g. $.data.count", fallback: nil),
            Param(name: "unit", summary: "unit shown after the value, optional", fallback: ""),
        ],
        build: { p in
            var map = ["value": p["value"]!]
            if let unit = p["unit"], !unit.isEmpty { map["unit"] = unit }
            return Widget(id: slug(p["title"]!), title: p["title"]!, icon: "network", accent: .teal, every: 30,
                          source: .http(url: p["url"]!, map: map))
        })

    static let script = Preset(
        id: "script", title: "Custom script",
        summary: "Anything a script can print. It runs only after you approve it.",
        details: "The program prints one JSON object in Ekiben's widget format (schema v1).",
        icon: "chevron.left.forwardslash.chevron.right", category: "Custom",
        params: [
            Param(name: "title", summary: "widget title", fallback: nil),
            Param(name: "command", summary: "program and arguments, e.g. ~/bin/gpu-temp --json", fallback: nil),
            Param(name: "every", summary: "seconds between runs", fallback: "30"),
        ],
        build: { p in
            Widget(id: slug(p["title"]!), title: p["title"]!, icon: "chevron.left.forwardslash.chevron.right", accent: .gray,
                   every: Double(p["every"]!) ?? 30, source: .command(argv: argv(p["command"]) ?? [], timeout: nil))
        })
}
