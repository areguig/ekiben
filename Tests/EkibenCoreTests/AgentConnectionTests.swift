import Foundation
import Testing
@testable import EkibenCore

@Suite struct AgentConnectionTests {
    func fixture() throws -> (Paths, URL) {
        let paths = Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-connect-\(UUID().uuidString)"))
        try paths.create()
        // Installed: an app directly in the test home's Applications folder.
        let helper = try executable(at: paths.root.appending(path: "Applications/Ekiben.app/Contents/MacOS/ekiben-cli"))
        return (paths, helper)
    }
    func executable(at file: URL) throws -> URL {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("test helper".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        return file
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
    // MARK: #31: only an installed copy connects, and an entry using another copy is reported and repaired.

    @Test func aTemporaryCopyCanCheckButNotConnect() async throws {
        let (paths, _) = try fixture(); defer { try? FileManager.default.removeItem(at: paths.root) }
        let temporary = try executable(at: paths.root.appending(path: "scratchpad/try/Ekiben.app/Contents/MacOS/ekiben-cli"))
        let connector = AgentConnector(paths: paths, port: 7650, home: paths.root, environment: [:], helper: temporary, available: { _, _ in true })
        let plan = try await connector.plan(.omp)
        #expect(!plan.installedCopy)
        await #expect(throws: (any Error).self) { try await connector.apply(plan) }
        #expect(!FileManager.default.fileExists(atPath: plan.file.path))

        // A link in Applications to a temporary copy doesn't make it installed.
        let link = paths.root.appending(path: "Applications/Linked.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: paths.root.appending(path: "scratchpad/try/Ekiben.app"))
        let linked = AgentConnector(paths: paths, port: 7650, home: paths.root, environment: [:],
                                    helper: link.appending(path: "Contents/MacOS/ekiben-cli"), available: { _, _ in true })
        #expect(!(try await linked.plan(.omp)).installedCopy)
        #expect(AgentConnector.isInstalled(URL(fileURLWithPath: "/Applications/Ekiben.app/Contents/MacOS/ekiben-cli"),
                                           roots: [URL(fileURLWithPath: "/Applications")]))
        #expect(!AgentConnector.isInstalled(URL(fileURLWithPath: "/Applications/Tools/Ekiben.app/Contents/MacOS/ekiben-cli"),
                                            roots: [URL(fileURLWithPath: "/Applications")]))
        #expect(!AgentConnector.isInstalled(URL(fileURLWithPath: "/Volumes/Ekiben/Ekiben.app/Contents/MacOS/ekiben-cli"),
                                            roots: [URL(fileURLWithPath: "/Applications")]))
    }

    @Test func anEntryUsingAMissingOrAnotherCopyIsReportedFromAnyCopy() async throws {
        let (paths, helper) = try fixture(); defer { try? FileManager.default.removeItem(at: paths.root) }
        let config = paths.root.appending(path: ".claude.json")
        let gone = paths.root.appending(path: "scratchpad/gone/Ekiben.app/Contents/MacOS/ekiben-cli").path
        try save(#"{"mcpServers":{"ekiben":{"type":"stdio","command":"\#(gone)","args":["mcp"]}}}"#, at: config)
        // Checked from a temporary copy: the status is still read.
        let temporary = try executable(at: paths.root.appending(path: "Downloads/Ekiben.app/Contents/MacOS/ekiben-cli"))
        let fromTemporary = AgentConnector(paths: paths, port: 7650, home: paths.root, environment: [:], helper: temporary, available: { _, _ in true })
        let stale = try await fromTemporary.plan(.claude)
        #expect(stale.otherCopy == gone && stale.otherCopyMissing && !stale.alreadyConfigured)
        await #expect(throws: (any Error).self) { try await fromTemporary.repair(stale) }

        let other = try executable(at: paths.root.appending(path: "Downloads/Other.app/Contents/MacOS/ekiben-cli"))
        try save(#"{"mcpServers":{"ekiben":{"type":"stdio","command":"\#(other.path)","args":["mcp"]}}}"#, at: config)
        let connector = AgentConnector(paths: paths, port: 7650, home: paths.root, environment: [:], helper: helper, available: { _, _ in true })
        let foreign = try await connector.plan(.claude)
        #expect(foreign.otherCopy == other.path && !foreign.otherCopyMissing)

        try save(#"{"mcpServers":{"ekiben":{"type":"stdio","command":"\#(helper.path)","args":["mcp"]}}}"#, at: config)
        #expect(try await connector.plan(.claude).otherCopy == nil)
    }

    @Test func repairChangesOnlyTheCommandBytes() async throws {
        let (paths, helper) = try fixture(); defer { try? FileManager.default.removeItem(at: paths.root) }
        let gone = "/private/var/folders/xy/T/scratchpad/try-1.2/Ekiben.app/Contents/MacOS/ekiben-cli"
        let connector = AgentConnector(paths: paths, port: 7650, home: paths.root, environment: [:], helper: helper, available: { _, _ in true })
        let slash = { (path: String) in path.replacingOccurrences(of: "/", with: "\\/") }
        let cases: [(AgentHarness, URL, String, String)] = [
            (.claude, paths.root.appending(path: ".claude.json"),
             "{\n  \"projects\": {\"/x\": {\"history\": []}},\n  \"mcpServers\": {\n    \"ekiben\": {\"type\": \"stdio\", \"command\": \"\(gone)\", \"args\": [\"mcp\", \"--home=/custom\"], \"env\": {\"EKIBEN_PORT\": \"7651\"}}\n  }\n}\n", gone),
            (.copilot, paths.root.appending(path: ".copilot/mcp-config.json"),
             "{\"mcpServers\":{\"ekiben\":{\"command\":\"\(slash(gone))\",\"args\":[\"mcp\"],\"disabled\":true}}}", slash(gone)),
            (.omp, paths.root.appending(path: ".omp/agent/mcp.json"),
             "{\"disabledServers\": [\"ekiben\"], \"mcpServers\": {\"ekiben\": {\"command\": \"\(gone)\", \"args\": []}}}", gone),
            (.opencode, paths.root.appending(path: ".config/opencode/opencode.json"),
             "{\"mcp\": {\"servers\": {\"ekiben\": {\"type\": \"local\", \"command\": [\"\(gone)\", \"mcp\"], \"enabled\": false}}}}", gone),
        ]
        for (harness, file, original, written) in cases {
            try save(original, at: file)
            let plan = try await connector.plan(harness)
            #expect(plan.otherCopy == gone && plan.manualRepair == nil, "\(harness)")
            try await connector.repair(plan)
            let expected = original.replacingOccurrences(of: written, with: written == gone ? helper.path : slash(helper.path))
            #expect(try String(contentsOf: file, encoding: .utf8) == expected, "\(harness): only the command's bytes change")
        }
    }

    @Test func repairLeavesAnAmbiguousFileToTheUser() async throws {
        let (paths, helper) = try fixture(); defer { try? FileManager.default.removeItem(at: paths.root) }
        let gone = "/tmp/gone/Ekiben.app/Contents/MacOS/ekiben-cli"
        let config = paths.root.appending(path: ".claude.json")
        let original = #"{"mcpServers":{"ekiben":{"command":"\#(gone)"}},"projects":{"/x":{"mcpServers":{"ekiben":{"command":"\#(gone)"}}}}}"#
        try save(original, at: config)
        let connector = AgentConnector(paths: paths, port: 7650, home: paths.root, environment: [:], helper: helper, available: { _, _ in true })
        let plan = try await connector.plan(.claude)
        #expect(plan.manualRepair?.contains(helper.path) == true)
        await #expect(throws: (any Error).self) { try await connector.repair(plan) }
        #expect(try String(contentsOf: config, encoding: .utf8) == original)
    }

    @Test func codexRepairIsCheckedByCodexAndRestoredWhenItDisagrees() async throws {
        let (paths, helper) = try fixture(); defer { try? FileManager.default.removeItem(at: paths.root) }
        let gone = "/tmp/gone/Ekiben.app/Contents/MacOS/ekiben-cli"
        let config = paths.root.appending(path: ".codex/config.toml")
        let original = "# mine\nmodel = 'example'\n\n[mcp_servers.ekiben]\ncommand = \"\(gone)\"\nargs = [\"mcp\", \"--port=7650\"]\nenabled = true\n"
        try save(original, at: config)
        for agrees in [true, false] {
            try save(original, at: config)
            let connector = AgentConnector(paths: paths, port: 7650, home: paths.root, environment: [:], helper: helper, execute: { _, _ in
                let text = (try? String(contentsOf: config, encoding: .utf8)) ?? ""
                let command = text.contains(helper.path) ? (agrees ? helper.path : "/elsewhere") : gone
                let json = #"{"enabled":true,"transport":{"type":"stdio","command":"\#(command)","args":["mcp","--port=7650"]}}"#
                return Runner.Result(stdout: Data(json.utf8), stderr: "", status: 0, timedOut: false)
            }, available: { _, _ in true })
            let plan = try await connector.plan(.codex)
            #expect(plan.otherCopy == gone && plan.manualRepair == nil)
            if agrees {
                try await connector.repair(plan)
                #expect(try String(contentsOf: config, encoding: .utf8) == original.replacingOccurrences(of: gone, with: helper.path))
            } else {
                await #expect(throws: (any Error).self) { try await connector.repair(plan) }
                #expect(try String(contentsOf: config, encoding: .utf8) == original)
            }
        }
    }

    /// Codex disagrees with the repair, but the file was saved again while it was checking: the newer bytes stay.
    @Test func aRollbackNeverOverwritesSettingsSavedDuringTheCheck() async throws {
        let (paths, helper) = try fixture(); defer { try? FileManager.default.removeItem(at: paths.root) }
        let gone = "/tmp/gone/Ekiben.app/Contents/MacOS/ekiben-cli"
        let config = paths.root.appending(path: ".codex/config.toml")
        try save("[mcp_servers.ekiben]\ncommand = \"\(gone)\"\nargs = [\"mcp\"]\n", at: config)
        let newer = "model = 'newer'\n[mcp_servers.ekiben]\ncommand = \"\(helper.path)\"\nargs = [\"mcp\"]\n"
        let connector = AgentConnector(paths: paths, port: 7650, home: paths.root, environment: [:], helper: helper, execute: { _, _ in
            let text = (try? String(contentsOf: config, encoding: .utf8)) ?? ""
            if text.contains(helper.path) { try? Data(newer.utf8).write(to: config) } // an editor saves meanwhile
            let command = text.contains(helper.path) ? "/elsewhere" : gone
            let json = #"{"enabled":true,"transport":{"type":"stdio","command":"\#(command)","args":["mcp"]}}"#
            return Runner.Result(stdout: Data(json.utf8), stderr: "", status: 0, timedOut: false)
        }, available: { _, _ in true })
        let plan = try await connector.plan(.codex)
        do { try await connector.repair(plan); Issue.record("Codex disagreed") } catch {
            #expect(error.localizedDescription.contains("left as it is") && error.localizedDescription.contains("ekiben-backup"))
        }
        #expect(try String(contentsOf: config, encoding: .utf8) == newer)
    }

    /// The path checked as installed is the one written: a link to the installed app can go away afterwards. A helper
    /// removed after the preview is never written.
    @Test func connectWritesTheInstalledPathNotALinkToIt() async throws {
        let (paths, helper) = try fixture(); defer { try? FileManager.default.removeItem(at: paths.root) }
        let link = paths.root.appending(path: "Desktop/Ekiben.app")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: paths.root.appending(path: "Applications/Ekiben.app"))
        let connector = AgentConnector(paths: paths, port: 7650, home: paths.root, environment: [:],
                                       helper: link.appending(path: "Contents/MacOS/ekiben-cli"), available: { _, _ in true })
        let plan = try await connector.plan(.omp)
        #expect(plan.installedCopy)
        try await connector.apply(plan)
        try FileManager.default.removeItem(at: link)
        let written = try String(contentsOf: plan.file, encoding: .utf8)
        #expect(written.contains(helper.resolvingSymlinksInPath().path) && !written.contains("Desktop"))

        try FileManager.default.removeItem(at: plan.file)
        let fresh = AgentConnector(paths: paths, port: 7650, home: paths.root, environment: [:], helper: helper, available: { _, _ in true })
        let preview = try await fresh.plan(.omp)
        try FileManager.default.removeItem(at: helper)
        await #expect(throws: (any Error).self) { try await fresh.apply(preview) }
        #expect(!FileManager.default.fileExists(atPath: plan.file.path))
    }

}
