import Foundation
import Testing
@testable import EkibenCore

@Suite struct AgentTests {
    @Test func fillsPlaceholders() throws {
        let home = try TempHome()
        let argv = Agent(name: "Test", command: ["agent", "--config={mcp_config}", "{prompt}", "Edit({scripts}/**)"]).argv(request: "add a clock", paths: home.paths)
        #expect(argv[0] == "agent")
        #expect(argv[1] == "--config=\(home.paths.mcpConfig.path)")
        #expect(argv[2].hasSuffix("Request: add a clock"))
        #expect(argv[2].contains(home.paths.scripts.path))
        #expect(argv[3] == "Edit(/\(home.paths.scripts.path)/**)")
    }

    @Test func claudeIsLimitedToEkibenAndScripts() throws {
        let home = try TempHome()
        let argv = Agent.claude.argv(request: "x", paths: home.paths)
        #expect(argv.contains("mcp__ekiben"))
        #expect(!argv.contains("Bash"))
        #expect(argv.contains("--mcp-config"))
    }

    @Test func homeFoldersUseTilde() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        #expect(Agent.rule(home.appending(path: ".config/ekiben/scripts")) == "~/.config/ekiben/scripts")
        #expect(Agent.rule(URL(fileURLWithPath: "/tmp/x")) == "//tmp/x")
    }

    @Test func settingsRoundTripAndDefault() throws {
        let home = try TempHome()
        #expect(Settings.load(home.paths).currentAgent == .claude)
        let custom = Agent(name: "Codex", command: ["codex", "exec", "{prompt}"])
        try Settings(agent: custom).save(home.paths)
        #expect(Settings.load(home.paths).currentAgent == custom)
    }

    @Test func mcpConfigIsPrivateAndHasTheToken() throws {
        let home = try TempHome()
        try home.paths.writeMCPConfig(port: 7650)
        let text = try String(contentsOf: home.paths.mcpConfig, encoding: .utf8)
        #expect(text.contains("127.0.0.1:7650/mcp"))
        #expect(text.contains(try home.paths.readToken()))
        let mode = try FileManager.default.attributesOfItem(atPath: home.paths.mcpConfig.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }
}
