import EkibenCore
import Foundation
import Testing

/// Agents on a made-up Mac: a home folder and an ekiben-cli helper under Ekiben's folder, and a connector that
/// never runs an agent. Nothing reads this Mac's own agent settings.
struct FakeAgents {
    let paths: Paths
    var home: URL { paths.root.appending(path: "home") }
    /// Installed: an app in the made-up home's Applications folder, so Connect and Repair are allowed.
    var helper: URL { home.appending(path: "Applications/Ekiben.app/Contents/MacOS/ekiben-cli") }
    static let port = 7650

    init(paths: Paths) throws {
        self.paths = paths
        try FileManager.default.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)
    }

    /// Finds an agent's command only when `installed` says so.
    func connector(installed: @escaping @Sendable (String) -> Bool) -> AgentConnector {
        AgentConnector(paths: paths, port: Self.port, home: home, environment: [:], helper: helper,
                       execute: { _, _ in
                           Issue.record("no agent command runs while checking")
                           return Runner.Result(stdout: Data(), stderr: "", status: 1, timedOut: false)
                       },
                       available: { name, _ in installed(name) })
    }

    /// Claude Code's settings with Ekiben's entry as Connect writes it.
    func connectClaude() throws {
        let args = ["mcp", "--home=\(paths.root.path)", "--port=\(Self.port)"].map { "\"\($0)\"" }.joined(separator: ", ")
        let config = #"{"mcpServers": {"ekiben": {"type": "stdio", "command": "\#(helper.path)", "args": [\#(args)]}}}"#
        try Data(config.utf8).write(to: home.appending(path: ".claude.json"))
    }
}
