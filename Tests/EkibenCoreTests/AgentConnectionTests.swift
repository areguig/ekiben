import Foundation
import Testing
@testable import EkibenCore

@Suite struct AgentConnectionTests {
    func fixture() throws -> (Paths, URL) {
        let paths = Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-connect-\(UUID().uuidString)"))
        try paths.create()
        let helper = paths.root.appending(path: "ekiben-cli")
        try Data("test helper".utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        return (paths, helper)
    }
    func save(_ text: String, at file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    @Test func previewIsReadOnlyAndOMPApplyPreservesUnrelatedSettings() async throws {
        let (paths, helper) = try fixture(); defer { try? FileManager.default.removeItem(at: paths.root) }
        let config = paths.root.appending(path: ".omp/agent/mcp.json")
        let original = #"{"mcpServers":{"other":{"command":"test","env":{"EXAMPLE":"private-fixture"}}},"disabledServers":["ekiben","other"]}"#
        try save(original, at: config)
        let connector = AgentConnector(paths: paths, port: 7650, home: paths.root, environment: [:], helper: helper, available: { _, _ in true })
        let plan = try await connector.plan(.omp)
        #expect(plan.file == config)
        #expect(!plan.redactedPreview.contains("private-fixture"))
        #expect(!String(reflecting: plan).contains("private-fixture"))
        #expect(try String(contentsOf: config, encoding: .utf8) == original)
        try await connector.apply(plan)
        let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: config)) as? [String: Any])
        let servers = try #require(object["mcpServers"] as? [String: Any])
        #expect(servers["other"] != nil)
        #expect(object["disabledServers"] as? [String] == ["other"])
        #expect((servers["ekiben"] as? [String: Any])?["command"] as? String == helper.path)
        let second = try await connector.plan(.omp)
        #expect(second.alreadyConfigured)
        let files = try FileManager.default.contentsOfDirectory(at: config.deletingLastPathComponent(), includingPropertiesForKeys: nil)
        let backup = try #require(files.first { $0.lastPathComponent.contains("ekiben-backup") })
        #expect(try String(contentsOf: backup, encoding: .utf8) == original)
        #expect((try FileManager.default.attributesOfItem(atPath: backup.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }

    @Test func changedConfigAndSymlinkSubstitutionRejectAnOldPreview() async throws {
        let (paths, helper) = try fixture(); defer { try? FileManager.default.removeItem(at: paths.root) }
        let connector = AgentConnector(paths: paths, port: 7650, home: paths.root, environment: [:], helper: helper, available: { _, _ in true })
        let plan = try await connector.plan(.omp)
        try save("{}", at: plan.file)
        await #expect(throws: (any Error).self) { try await connector.apply(plan) }
        #expect(try String(contentsOf: plan.file, encoding: .utf8) == "{}")
        let next = try await connector.plan(.omp)
        try FileManager.default.removeItem(at: plan.file)
        try FileManager.default.createSymbolicLink(at: plan.file, withDestinationURL: helper)
        await #expect(throws: (any Error).self) { try await connector.apply(next) }
        #expect(try String(contentsOf: helper, encoding: .utf8) == "test helper")
    }

    @Test func nativeCodexSetupKeepsTOMLAndNeverUsesASecretArgument() async throws {
        let (paths, helper) = try fixture(); defer { try? FileManager.default.removeItem(at: paths.root) }
        let config = paths.root.appending(path: ".codex/config.toml")
        let original = "# User comment\nmodel = 'example'\n"
        try save(original, at: config)
        let connector = AgentConnector(paths: paths, port: 7651, home: paths.root, environment: [:], helper: helper, execute: { argv, _ in
            if argv.contains("get") {
                return Runner.Result(stdout: Data(), stderr: "No MCP server named 'ekiben' found.", status: 1, timedOut: false)
            }
            #expect(argv == ["codex", "mcp", "add", "ekiben", "--", helper.path, "mcp", "--home=\(paths.root.path)", "--port=7651"])
            do { try Data((original + "[mcp_servers.ekiben]\ncommand = 'example-helper'\n").utf8).write(to: config) }
            catch { Issue.record("Fixture failed: \(error)") }
            return Runner.Result(stdout: Data(), stderr: "", status: 0, timedOut: false)
        }, available: { _, _ in true })
        let plan = try await connector.plan(.codex)
        try await connector.apply(plan)
        #expect(try String(contentsOf: config, encoding: .utf8).hasPrefix(original))
    }

    @Test func failedReplacementRestoresOnlyAnUnchangedConfig() async throws {
        let (paths, helper) = try fixture(); defer { try? FileManager.default.removeItem(at: paths.root) }
        let config = paths.root.appending(path: ".claude.json")
        let original = #"{"mcpServers":{"ekiben":{"type":"http","url":"http://localhost"}},"other":42}"#
        try save(original, at: config)
        let connector = AgentConnector(paths: paths, port: 7650, home: paths.root, environment: [:], helper: helper, execute: { argv, _ in
            if argv.contains("remove") {
                do { try Data(#"{"mcpServers":{},"other":42}"#.utf8).write(to: config) } catch { Issue.record("Fixture failed") }
                return Runner.Result(stdout: Data(), stderr: "", status: 0, timedOut: false)
            }
            return Runner.Result(stdout: Data(), stderr: "Cannot add", status: 1, timedOut: false)
        }, available: { _, _ in true })
        let plan = try await connector.plan(.claude)
        #expect(plan.replacesExisting)
        await #expect(throws: (any Error).self) { try await connector.apply(plan) }
        #expect(try String(contentsOf: config, encoding: .utf8) == original)
    }
}
