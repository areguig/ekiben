import Darwin
import Foundation

public enum AgentHarness: String, CaseIterable, Sendable, Identifiable {
    case claude, codex, copilot, omp, opencode
    public var id: String { rawValue }
    public var title: String {
        switch self { case .claude: "Claude Code"; case .codex: "Codex"; case .copilot: "Copilot CLI"; case .omp: "omp"; case .opencode: "opencode" }
    }
    public var executable: String { self == .claude ? "claude" : rawValue }
}

public struct AgentConnectionPlan: Sendable, Identifiable, CustomStringConvertible, CustomDebugStringConvertible {
    public let id: UUID
    public let harness: AgentHarness
    public let file: URL
    public let summary: String
    public let redactedPreview: String
    public let replacesExisting: Bool
    public let alreadyConfigured: Bool
    /// Whether the running Ekiben is installed (an app directly in /Applications or ~/Applications, symlinks resolved):
    /// only an installed copy may Connect or Repair, so agents never point at a copy that disappears.
    public let installedCopy: Bool
    /// The command of an existing Ekiben entry that is missing or isn't this copy's ekiben-cli.
    public let otherCopy: String?
    public let otherCopyMissing: Bool
    /// Why Repair can't rewrite only the command here, and what to change by hand.
    public let manualRepair: String?
    public var description: String { "\(harness.title) setup at \(file.path)" }
    public var debugDescription: String { description }
    fileprivate let owner: UUID
    fileprivate let original: Data?
    fileprivate let replacement: Data?
    fileprivate let add: [String]?
    fileprivate let remove: [String]?
    fileprivate let path: String
    fileprivate let repaired: Data?
    fileprivate let repairArgs: [String]?
    fileprivate let repairEnabled: Bool
}

/// Plans are read-only. Applying is a separate, explicit UI action with a private backup and a stale-preview check.
public actor AgentConnector {
    public typealias Execute = @Sendable ([String], String) async -> Runner.Result
    private let owner = UUID()
    private let paths: Paths
    private let port: Int
    private let home: URL
    private let environment: [String: String]
    private let helper: URL
    private let execute: Execute
    private let available: @Sendable (String, String) -> Bool
    private let installRoots: [URL]
    private var applying = false
    public static let moveToApplications = "Move Ekiben to Applications first, then connect from there: agents would lose Ekiben's tools when this copy is deleted"

    public init(paths: Paths, port: Int, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                environment: [String: String] = ProcessInfo.processInfo.environment,
                helper: URL? = nil, execute: Execute? = nil,
                available: @escaping @Sendable (String, String) -> Bool = { Runner.resolve($0, path: $1) != nil },
                installRoots: [URL]? = nil) {
        self.paths = paths; self.port = port; self.home = home; self.environment = environment
        self.installRoots = installRoots ?? [URL(fileURLWithPath: "/Applications"), home.appending(path: "Applications")]
        // Resolved once: the path checked as installed is the path written, so removing a link to the app later
        // doesn't break the agent's command.
        self.helper = (helper ?? URL(fileURLWithPath: Preset.helper)).resolvingSymlinksInPath()
        self.available = available
        self.execute = execute ?? { argv, path in
            await Runner.run(argv, timeout: 15, path: path, stdoutLimit: 256 << 10, stderrLimit: 8 << 10, environment: environment)
        }
    }

    /// Whether the agent's command is on the login PATH, the same check a plan makes first.
    public func isInstalled(_ harness: AgentHarness) async -> Bool {
        available(harness.executable, await Runner.loginPath())
    }

    public func plan(_ harness: AgentHarness) async throws -> AgentConnectionPlan {
        guard FileManager.default.isExecutableFile(atPath: helper.path) else { throw problem("Rebuild or reinstall Ekiben.app with its ekiben-cli helper first") }
        let file = try configFile(harness)
        let original = try Self.snapshot(file)
        let path = await Runner.loginPath()
        if !available(harness.executable, path) { throw problem("Install \(harness.title) first; its command is not on your login PATH") }
        let args = ["mcp", "--home=\(paths.root.path)", "--port=\(port)"]
        let entry: [String: Any] = harness == .opencode
            ? ["type": "local", "command": [helper.path] + args]
            : ["type": "stdio", "command": helper.path, "args": args]
        var existing: [String: Any]?
        var root: [String: Any] = [:]
        var blocked = false
        if harness == .codex, original != nil {
            let result = await execute(["codex", "mcp", "get", "ekiben", "--json"], path)
            if result.status == 0, !result.truncated,
               let object = try? JSONSerialization.jsonObject(with: result.stdout) as? [String: Any] {
                existing = object["transport"] as? [String: Any]
                blocked = object["enabled"] as? Bool == false
            } else if !result.stderr.contains("No MCP server named") {
                throw problem("Cannot inspect Codex's existing connection; check its configuration")
            }
        } else if harness != .codex {
            if let original {
                let options: JSONSerialization.ReadingOptions = harness == .omp ? [] : [.json5Allowed]
                guard let object = try? JSONSerialization.jsonObject(with: original, options: options) as? [String: Any] else {
                    throw problem("This config is not plain JSON; use the agent's setup command to preserve its comments and format")
                }
                root = object
            }
            let servers: [String: Any]
            if harness == .opencode {
                let mcp = try Self.object(root["mcp"], field: "mcp")
                servers = try Self.object(mcp["servers"], field: "mcp.servers")
            } else { servers = try Self.object(root["mcpServers"], field: "mcpServers") }
            if let value = servers["ekiben"] {
                guard let object = value as? [String: Any] else { throw problem("Existing Ekiben connection has an invalid format") }
                existing = object
            }
            blocked = existing?["disabled"] as? Bool == true || existing?["enabled"] as? Bool == false
            if harness == .omp { blocked = blocked || (root["disabledServers"] as? [String] ?? []).contains("ekiben") }
        }
        let parsedRoot = root
        let existingType = existing?["type"] as? String
        let existingCommand = existing?["command"] as? String
        let existingArray = existing?["command"] as? [String]
        let existingArgs = existing?["args"] as? [String]
        let matches: Bool
        if harness == .opencode {
            matches = existingType == "local" && existingArray == [helper.path] + args
        } else {
            matches = existingCommand == helper.path && existingArgs == args
        }
        let already = matches && !blocked
        var replacement: Data?
        var add: [String]?
        var remove: [String]?
        if harness == .omp {
            var servers = try Self.object(root["mcpServers"], field: "mcpServers")
            servers["ekiben"] = entry; root["mcpServers"] = servers
            if let disabled = root["disabledServers"] as? [String] { root["disabledServers"] = disabled.filter { $0 != "ekiben" } }
            replacement = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        } else {
            switch harness {
            case .claude:
                add = ["claude", "mcp", "add", "--scope", "user", "--transport", "stdio", "ekiben", "--", helper.path] + args
                if existing != nil { remove = ["claude", "mcp", "remove", "--scope", "user", "ekiben"] }
            case .codex: add = ["codex", "mcp", "add", "ekiben", "--", helper.path] + args
            case .copilot:
                add = ["copilot", "mcp", "add", "ekiben", "--", helper.path] + args
                if existing != nil { remove = ["copilot", "mcp", "remove", "ekiben"] }
            case .opencode: add = ["opencode", "mcp", "add", "--global", "ekiben", "--", helper.path] + args
            case .omp: break
            }
        }
        let installedCopy = Self.isInstalled(helper, roots: installRoots)
        let oldCommand = harness == .opencode ? existingArray?.first : existingCommand
        let otherCopy = oldCommand.flatMap { Self.sameFile($0, helper) ? nil : $0 }
        let otherCopyMissing = otherCopy.map { !FileManager.default.isExecutableFile(atPath: $0) } ?? false
        var repaired: Data?
        var manualRepair: String?
        if let otherCopy, let original {
            repaired = harness == .codex
                ? Self.repairedTOML(original, old: otherCopy, new: helper.path)
                : Self.repairedJSON(original, root: parsedRoot, harness: harness, old: otherCopy, new: helper.path)
            if repaired == nil {
                manualRepair = "Ekiben can't change only that command in \(file.path) without touching other settings. In its ekiben entry, change the command to \(helper.path)."
            }
        }
        let preview = String(decoding: try JSONSerialization.data(withJSONObject: entry, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
        let summary = already ? "Ekiben is already configured. Restart or reload the agent to connect."
            : "\(existing == nil ? "Add" : "Replace") Ekiben's user connection. A private backup is kept. Restart or reload the agent afterward."
        return AgentConnectionPlan(id: UUID(), harness: harness, file: file, summary: summary, redactedPreview: preview,
            replacesExisting: existing != nil, alreadyConfigured: already, installedCopy: installedCopy, otherCopy: otherCopy,
            otherCopyMissing: otherCopyMissing, manualRepair: manualRepair, owner: owner, original: original,
            replacement: replacement, add: add, remove: remove, path: path, repaired: repaired,
            repairArgs: harness == .opencode ? existingArray.map { Array($0.dropFirst()) } : existingArgs, repairEnabled: !blocked)
    }

    public func apply(_ plan: AgentConnectionPlan) async throws {
        guard plan.owner == owner, !applying else { throw problem("Setup is already running or this preview is no longer valid") }
        guard try Self.snapshot(plan.file) == plan.original else { throw problem("The agent config changed; preview the setup again") }
        guard !plan.alreadyConfigured else { return }
        try checkHelper(plan)
        applying = true
        defer { applying = false }
        let backup = plan.file.deletingLastPathComponent().appending(path: ".\(plan.file.lastPathComponent).ekiben-backup-\(UUID().uuidString)")
        if let original = plan.original { try Self.write(original, to: backup) }
        if let replacement = plan.replacement { try Self.write(replacement, to: plan.file); return }
        // Native commands preserve TOML/JSONC formatting and unrelated agent settings.
        if let remove = plan.remove {
            let result = await execute(remove, plan.path)
            guard result.status == 0 else { throw problem("Could not replace Ekiben's existing connection; original backup: \(backup.path)") }
        }
        let afterRemoval = try Self.snapshot(plan.file)
        guard let add = plan.add else { throw problem("Invalid setup plan") }
        let result = await execute(add, plan.path)
        guard result.status == 0, !result.timedOut, !result.cancelled else {
            // Roll back only when the failed command left the file unchanged since our last snapshot.
            if try Self.snapshot(plan.file) == afterRemoval, let original = plan.original { try Self.write(original, to: plan.file) }
            throw problem("Agent setup failed. \(plan.original == nil ? "No original config backup was needed." : "Original backup: " + backup.path)")
        }
        guard try Self.snapshot(plan.file) != nil else { throw problem("The agent wrote a different config location; check its configuration directory") }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: plan.file.path)
    }

    /// Points an entry that uses another copy at this one, changing only the command's bytes: arguments, environment,
    /// enabled state and every other byte stay as they are. A format that can't be edited that way is left to the
    /// user (`manualRepair`).
    public func repair(_ plan: AgentConnectionPlan) async throws {
        guard plan.owner == owner, !applying else { throw problem("Setup is already running or this preview is no longer valid") }
        guard plan.otherCopy != nil else { return }
        try checkHelper(plan)
        guard let repaired = plan.repaired else { throw problem(plan.manualRepair ?? "Repair this entry by hand") }
        guard try Self.snapshot(plan.file) == plan.original else { throw problem("The agent config changed; check it again") }
        applying = true
        defer { applying = false }
        let backup = plan.file.deletingLastPathComponent().appending(path: ".\(plan.file.lastPathComponent).ekiben-backup-\(UUID().uuidString)")
        if let original = plan.original { try Self.write(original, to: backup) }
        try Self.write(repaired, to: plan.file)
        guard plan.harness == .codex else { return }
        // Codex's TOML is checked by Codex itself: the entry must now run this helper with the same arguments.
        let result = await execute(["codex", "mcp", "get", "ekiben", "--json"], plan.path)
        let object = result.status == 0 ? (try? JSONSerialization.jsonObject(with: result.stdout)) as? [String: Any] : nil
        let transport = object?["transport"] as? [String: Any]
        guard transport?["command"] as? String == helper.path, transport?["args"] as? [String] == plan.repairArgs,
              (object?["enabled"] as? Bool ?? true) == plan.repairEnabled else {
            let byHand = "In its ekiben entry, change the command to \(helper.path)."
            // Restore only what Repair wrote: a file saved again meanwhile (an editor, the agent) is left as it is.
            guard try Self.snapshot(plan.file) == repaired, let original = plan.original else {
                throw problem("Codex read the repaired entry differently, and \(plan.file.path) changed meanwhile, so it was left as it is. The original is in \(backup.path). \(byHand)")
            }
            try Self.write(original, to: plan.file)
            throw problem("Codex read the repaired entry differently, so it was restored. \(byHand)")
        }
    }

    /// Only an installed copy whose helper is still there may be written into an agent's settings.
    private func checkHelper(_ plan: AgentConnectionPlan) throws {
        guard plan.installedCopy, Self.isInstalled(helper, roots: installRoots) else { throw problem(Self.moveToApplications) }
        guard FileManager.default.isExecutableFile(atPath: helper.path) else {
            throw problem("Ekiben's ekiben-cli helper is no longer at \(helper.path); reinstall Ekiben, then check again")
        }
    }

    /// An app directly inside one of `roots`, with every symlink resolved, so a link into a temporary copy doesn't count.
    static func isInstalled(_ helper: URL, roots: [URL]) -> Bool {
        let macOS = helper.resolvingSymlinksInPath().deletingLastPathComponent()
        let contents = macOS.deletingLastPathComponent(), app = contents.deletingLastPathComponent()
        guard macOS.lastPathComponent == "MacOS", contents.lastPathComponent == "Contents", app.pathExtension == "app" else { return false }
        let parent = app.deletingLastPathComponent().standardizedFileURL.path
        return roots.contains { $0.resolvingSymlinksInPath().standardizedFileURL.path == parent }
    }

    static func sameFile(_ path: String, _ helper: URL) -> Bool {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path == helper.resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// The JSON with only the old command string's bytes replaced, when that string occurs exactly once and the
    /// result parses to the same document with only Ekiben's command changed.
    static func repairedJSON(_ original: Data, root: [String: Any], harness: AgentHarness, old: String, new: String) -> Data? {
        var expected = root
        if harness == .opencode {
            guard var mcp = root["mcp"] as? [String: Any], var servers = mcp["servers"] as? [String: Any],
                  var entry = servers["ekiben"] as? [String: Any], var command = entry["command"] as? [String], !command.isEmpty else { return nil }
            command[0] = new; entry["command"] = command; servers["ekiben"] = entry; mcp["servers"] = servers; expected["mcp"] = mcp
        } else {
            guard var servers = root["mcpServers"] as? [String: Any], var entry = servers["ekiben"] as? [String: Any] else { return nil }
            entry["command"] = new; servers["ekiben"] = entry; expected["mcpServers"] = servers
        }
        let options: JSONSerialization.ReadingOptions = harness == .omp ? [] : [.json5Allowed]
        for escaped in [false, true] {
            guard let from = jsonString(old, escapingSlashes: escaped), let to = jsonString(new, escapingSlashes: escaped),
                  let replaced = replacingOnce(from, with: to, in: original),
                  let parsed = try? JSONSerialization.jsonObject(with: replaced, options: options) as? [String: Any],
                  NSDictionary(dictionary: parsed).isEqual(to: expected) else { continue }
            return replaced
        }
        return nil
    }

    /// Codex's TOML with only the old command string's bytes replaced, in the same quoting, when it occurs exactly once.
    /// Codex checks the result after writing (`repair`).
    static func repairedTOML(_ original: Data, old: String, new: String) -> Data? {
        let plain = { (text: String) in !text.contains { $0 == "\"" || $0 == "'" || $0 == "\\" || $0.isNewline || $0.asciiValue.map { $0 < 0x20 } == true } }
        guard plain(old), plain(new) else { return nil }
        let forms = ["\"", "'"].map { quote in (Data((quote + old + quote).utf8), Data((quote + new + quote).utf8)) }
        let counts = forms.map { occurrences($0.0, in: original) }
        guard counts.reduce(0, +) == 1, let form = zip(forms, counts).first(where: { $0.1 == 1 })?.0 else { return nil }
        return replacingOnce(form.0, with: form.1, in: original)
    }

    private static func jsonString(_ text: String, escapingSlashes: Bool) -> Data? {
        guard let data = try? JSONSerialization.data(withJSONObject: [text], options: escapingSlashes ? [] : [.withoutEscapingSlashes]),
              data.count >= 2 else { return nil }
        return data.dropFirst().dropLast()
    }

    private static func occurrences(_ needle: Data, in data: Data) -> Int {
        var count = 0, start = data.startIndex
        while let range = data.range(of: needle, in: start..<data.endIndex) { count += 1; start = range.upperBound }
        return count
    }

    private static func replacingOnce(_ needle: Data, with replacement: Data, in data: Data) -> Data? {
        guard occurrences(needle, in: data) == 1, let range = data.range(of: needle) else { return nil }
        var result = data
        result.replaceSubrange(range, with: replacement)
        return result
    }

    private func configFile(_ harness: AgentHarness) throws -> URL {
        func folder(_ variable: String, _ fallback: URL) -> URL {
            environment[variable].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: Runner.expand($0)) } ?? fallback
        }
        switch harness {
        case .claude: return environment["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: Runner.expand($0)).appending(path: ".claude.json") } ?? home.appending(path: ".claude.json")
        case .codex: return folder("CODEX_HOME", home.appending(path: ".codex")).appending(path: "config.toml")
        case .copilot: return folder("COPILOT_HOME", home.appending(path: ".copilot")).appending(path: "mcp-config.json")
        case .omp: return folder("PI_CODING_AGENT_DIR", home.appending(path: ".omp/agent")).appending(path: "mcp.json")
        case .opencode:
            let folder = folder("XDG_CONFIG_HOME", home.appending(path: ".config")).appending(path: "opencode")
            let json = folder.appending(path: "opencode.json"), jsonc = folder.appending(path: "opencode.jsonc")
            let hasJSON = FileManager.default.fileExists(atPath: json.path), hasJSONC = FileManager.default.fileExists(atPath: jsonc.path)
            if hasJSON && hasJSONC { throw problem("Both opencode.json and opencode.jsonc exist; choose a single global config before connecting") }
            return hasJSONC ? jsonc : json
        }
    }
    private static func object(_ value: Any?, field: String) throws -> [String: Any] {
        guard let value else { return [:] }
        guard let object = value as? [String: Any] else { throw StoreError.invalid(["\(field): expected an object"]) }
        return object
    }
    private func problem(_ text: String) -> StoreError { .invalid([text]) }
    private static func snapshot(_ file: URL) throws -> Data? {
        let attrs: [FileAttributeKey: Any]
        do { attrs = try FileManager.default.attributesOfItem(atPath: file.path) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
        guard attrs[.type] as? FileAttributeType == .typeRegular, (attrs[.size] as? NSNumber)?.intValue ?? Int.max <= 8 << 20 else {
            throw StoreError.invalid(["Config must be a regular file, at most 8 MiB; symlink configs need manual setup"])
        }
        let data = try Data(contentsOf: file)
        guard data.count <= 8 << 20 else { throw StoreError.invalid(["Config is too large"]) }
        return data
    }
    private static func write(_ data: Data, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temp = file.deletingLastPathComponent().appending(path: ".ekiben-\(UUID().uuidString).tmp")
        guard FileManager.default.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else { throw StoreError.invalid(["Cannot save agent setup"]) }
        defer { try? FileManager.default.removeItem(at: temp) }
        guard rename(temp.path, file.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}
