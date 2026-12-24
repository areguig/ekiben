import Foundation

/// The coding agent that "Change this panel" hands a request to: a command line with placeholders.
/// `{prompt}` is the request with Ekiben's instructions, `{mcp_config}` a file that connects the agent to Ekiben,
/// `{scripts}` the folder where scripts belong. The default is Claude Code in print mode, limited to Ekiben's
/// tools and to files in the scripts folder.
public struct Agent: Codable, Sendable, Equatable {
    public var name: String
    public var command: [String]

    public init(name: String, command: [String]) { (self.name, self.command) = (name, command) }

    public static let claude = Agent(name: "Claude Code", command: [
        "claude", "-p", "{prompt}", "--mcp-config", "{mcp_config}",
        "--allowedTools", "mcp__ekiben", "Read", "Edit({scripts}/**)",
    ])

    /// The argv to run, placeholders filled.
    public func argv(request: String, paths: Paths) -> [String] {
        let values = ["{prompt}": Self.prompt(request, paths: paths), "{mcp_config}": paths.mcpConfig.path, "{scripts}": Self.rule(paths.scripts)]
        return command.map { argument in values.reduce(argument) { $0.replacingOccurrences(of: $1.key, with: $1.value) } }
    }

    static func prompt(_ request: String, paths: Paths) -> String {
        """
        You change the user's Ekiben menu bar through the ekiben MCP tools. Read the guide tool first, prefer presets, \
        and put any script in \(paths.scripts.path). Check your work with get_widget. Answer in one or two short sentences.

        Request: \(request)
        """
    }

    /// A folder as a Claude Code permission path: "~/x" under the home folder, "//x" elsewhere.
    static func rule(_ folder: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return folder.path.hasPrefix(home + "/") ? "~" + folder.path.dropFirst(home.count) : "/" + folder.path
    }
}

/// The few settings Ekiben has, in settings.json.
public struct Settings: Codable, Sendable, Equatable {
    public var agent: Agent?
    public var notificationsEnabled: Bool?
    public var hotkey: HotkeySettings?
    /// Agents may read the inbox through Ekiben's tools. Off unless the user turns it on: reports come from scripts.
    public var inboxForAgents: Bool?
    /// Missing means enabled, so older settings receive release notices too.
    public var checkForUpdates: Bool?
    public var updateLastCheck: Date?
    /// The menu bar icon moves when its state changes. Missing means on.
    public var animateIcon: Bool?
    public var updateLastNotified: String?
    /// The panel still shows the empty places of the first-run box. An empty panel always does.
    public var packing: Bool?

    public init(agent: Agent? = nil, notificationsEnabled: Bool? = nil, hotkey: HotkeySettings? = nil, inboxForAgents: Bool? = nil) {
        self.agent = agent
        self.notificationsEnabled = notificationsEnabled
        self.hotkey = hotkey
        self.inboxForAgents = inboxForAgents
    }

    public var currentAgent: Agent { agent ?? .claude }

    public static func load(_ paths: Paths) -> Settings {
        guard let data = try? Data(contentsOf: paths.settings) else { return Settings() }
        return (try? JSONDecoder().decode(Settings.self, from: data)) ?? Settings()
    }

    public func save(_ paths: Paths) throws {
        try paths.create()
        try WidgetStore.encoder.encode(self).write(to: paths.settings, options: .atomic)
    }
}

public extension Paths {
    var settings: URL { root.appending(path: "settings.json") }
    var mcpConfig: URL { root.appending(path: "mcp.json") }

    /// Writes the MCP config agents use to reach Ekiben (it holds the token, so only the user can read it).
    func writeMCPConfig(port: Int) throws {
        let config = #"{"mcpServers": {"ekiben": {"type": "http", "url": "http://127.0.0.1:\#(port)/mcp", "headers": {"Authorization": "Bearer \#(try readToken())"}}}}"#
        try Data(config.utf8).write(to: mcpConfig, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: mcpConfig.path)
    }
}

/// A Carbon virtual key and modifier mask, independent of the UI framework.
public struct HotkeySettings: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var keyCode: UInt32
    public var modifiers: UInt32

    public init(enabled: Bool = true, keyCode: UInt32 = 14, modifiers: UInt32 = 2304) {
        self.enabled = enabled; self.keyCode = keyCode; self.modifiers = modifiers
    }
}
