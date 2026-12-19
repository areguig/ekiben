import EkibenCore
import Foundation
import Testing
@testable import Ekiben

/// The Agents page's checks on a made-up Mac, where an agent is installed while a file named after its command
/// sits in a fake bin folder.
@MainActor
struct AgentChecksTests {
    struct Fixture {
        let model: AppModel
        let agents: FakeAgents
        var bin: URL { agents.paths.root.appending(path: "bin") }
    }

    func fixture(installed: Set<String>) throws -> Fixture {
        let paths = Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-agent-tests-\(UUID().uuidString)"))
        try paths.create()
        let agents = try FakeAgents(paths: paths)
        let bin = paths.root.appending(path: "bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        for name in installed { try Data().write(to: bin.appending(path: name)) }
        let connector = agents.connector { FileManager.default.fileExists(atPath: bin.appending(path: $0).path) }
        return Fixture(model: AppModel(paths: paths, serve: false, agentConnector: connector), agents: agents)
    }

    @Test func anAgentWithoutItsCommandIsNotInstalledAndGetsNoPlan() async throws {
        let made = try fixture(installed: [])
        let checks = AgentChecks(model: made.model)
        await checks.checkAll()
        #expect(checks.standing(.claude) == .notInstalled)
        #expect(checks.plans.isEmpty)
    }

    @Test func anAgentRemovedSinceTheLastCheckLosesItsPlan() async throws {
        let made = try fixture(installed: ["claude"])
        let checks = AgentChecks(model: made.model)
        await checks.check(.claude)
        #expect(checks.plans[.claude] != nil)
        try FileManager.default.removeItem(at: made.bin.appending(path: "claude"))
        await checks.check(.claude)
        #expect(checks.standing(.claude) == .notInstalled)
        #expect(checks.plans[.claude] == nil, "no Connect button for an agent that's gone")
    }

    @Test func anInstalledAgentWithoutEkibenIsNotSetUpAndGetsAPlanForItsConfig() async throws {
        let made = try fixture(installed: ["claude"])
        let checks = AgentChecks(model: made.model)
        await checks.check(.claude)
        #expect(checks.standing(.claude) == .notSetUp)
        let plan = try #require(checks.plans[.claude])
        #expect(plan.file == made.agents.home.appending(path: ".claude.json"))
        let steps = AgentSteps(harness: .claude, standing: checks.standing(.claude), plan: plan, answeredAt: nil)
        #expect(steps.installed && !steps.connected)
        #expect(steps.connectedDetail.hasPrefix("Adds Ekiben to ") && steps.connectedDetail.hasSuffix("/home/.claude.json."))
    }

    @Test func anAgentWhoseConfigHasEkibenIsConnected() async throws {
        let made = try fixture(installed: ["claude"])
        try made.agents.connectClaude()
        let checks = AgentChecks(model: made.model)
        await checks.check(.claude)
        #expect(checks.standing(.claude) == .connected(seen: false))
    }

    @Test func anOlderEkibenEntryIsReplaced() async throws {
        let made = try fixture(installed: ["claude"])
        let old = #"{"mcpServers": {"ekiben": {"type": "http", "url": "http://127.0.0.1:7650/mcp"}}}"#
        try Data(old.utf8).write(to: made.agents.home.appending(path: ".claude.json"))
        let checks = AgentChecks(model: made.model)
        await checks.check(.claude)
        #expect(checks.standing(.claude) == .notSetUp)
        let steps = AgentSteps(harness: .claude, standing: checks.standing(.claude), plan: checks.plans[.claude], answeredAt: nil)
        #expect(steps.connectedDetail == "An older Ekiben entry is there; Connect replaces it.")
    }

    /// #31: an entry running a copy of Ekiben that's gone is said on the row, with Repair.
    @Test func anEntryUsingACopyThatsGoneNeedsRepair() async throws {
        let made = try fixture(installed: ["claude"])
        let old = #"{"mcpServers": {"ekiben": {"type": "stdio", "command": "/old/Ekiben.app/Contents/MacOS/ekiben-cli", "args": ["mcp"]}}}"#
        try Data(old.utf8).write(to: made.agents.home.appending(path: ".claude.json"))
        let checks = AgentChecks(model: made.model)
        await checks.check(.claude)
        #expect(checks.standing(.claude) == .otherCopy(missing: true))
        #expect(checks.standing(.claude).word == "Uses a copy of Ekiben that's gone")
        let steps = AgentSteps(harness: .claude, standing: checks.standing(.claude), plan: checks.plans[.claude], answeredAt: nil)
        #expect(!steps.connected)
        #expect(steps.connectedDetail == "Claude Code runs /old/Ekiben.app/Contents/MacOS/ekiben-cli, which is gone, so it has lost Ekiben's tools. Repair points it here and keeps its other settings.")
    }

    /// A temporary copy never offers its own path to type in by hand: following it would recreate #31.
    @Test func aTemporaryCopySaysMoveFirstEvenWhenTheFileNeedsAHandRepair() async throws {
        let made = try fixture(installed: ["claude"])
        let gone = "/tmp/gone/Ekiben.app/Contents/MacOS/ekiben-cli"
        try Data(#"{"mcpServers":{"ekiben":{"command":"\#(gone)"}},"projects":{"/x":{"mcpServers":{"ekiben":{"command":"\#(gone)"}}}}}"#.utf8)
            .write(to: made.agents.home.appending(path: ".claude.json"))
        let temporary = made.agents.paths.root.appending(path: "Downloads/Ekiben.app/Contents/MacOS/ekiben-cli")
        try FileManager.default.createDirectory(at: temporary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: made.agents.helper, to: temporary)
        let connector = AgentConnector(paths: made.agents.paths, port: FakeAgents.port, home: made.agents.home, environment: [:],
                                       helper: temporary, available: { _, _ in true })
        let plan = try await connector.plan(.claude)
        #expect(plan.manualRepair != nil && !plan.installedCopy)
        let steps = AgentSteps(harness: .claude, standing: .otherCopy(missing: true), plan: plan, answeredAt: nil)
        #expect(steps.connectedDetail.hasSuffix(AgentSteps.moveFirst) && !steps.connectedDetail.contains("Downloads"))
    }

    /// The check that follows a failed Repair keeps the reason on that agent's row.
    @Test func aFailedRepairIsStillExplainedAfterTheCheck() async throws {
        let made = try fixture(installed: ["claude", "codex"])
        let config = made.agents.home.appending(path: ".claude.json")
        try Data(#"{"mcpServers": {"ekiben": {"type": "stdio", "command": "/old/Ekiben.app/Contents/MacOS/ekiben-cli", "args": ["mcp"]}}}"#.utf8).write(to: config)
        let checks = AgentChecks(model: made.model)
        await checks.check(.claude)
        let plan = try #require(checks.plans[.claude])
        try Data(#"{"mcpServers": {"ekiben": {"type": "stdio", "command": "/older/Ekiben.app/Contents/MacOS/ekiben-cli", "args": ["mcp"]}}}"#.utf8).write(to: config)
        #expect(await made.model.repairAgentConnection(plan) != nil)
        await checks.check(.claude)
        #expect(checks.plans[.claude]?.otherCopy != nil, "Repair is offered again")
        #expect(made.model.connectionFailures[.claude]?.contains("changed") == true, "and the failure is still said")
        #expect(made.model.connectionFailures[.codex] == nil, "on that agent's row only")
    }

    @Test func aPreviewThatFailsIsThatAgentsProblemNotThePages() async throws {
        let made = try fixture(installed: ["claude"])
        try FileManager.default.removeItem(at: made.agents.helper)
        let checks = AgentChecks(model: made.model)
        await checks.check(.claude)
        guard case let .problem(text) = checks.standing(.claude) else {
            Issue.record("expected a problem, got \(checks.standing(.claude))"); return
        }
        #expect(text.contains("ekiben-cli"))
        #expect(made.model.connectionProblem == nil, "the page-wide problem line stays clear")
        #expect(checks.plans[.claude] == nil)
    }
}

struct AgentStepsTests {
    @Test func stepsFollowTheStanding() {
        let missing = AgentSteps(harness: .codex, standing: .notInstalled, plan: nil, answeredAt: nil)
        #expect(!missing.installed && !missing.connected && !missing.answered)
        #expect(missing.installedDetail.contains("`codex`"))
        #expect(missing.connectedDetail == "Once it's installed, Ekiben can add itself to its settings.")

        let checking = AgentSteps(harness: .codex, standing: .checking, plan: nil, answeredAt: nil)
        #expect(!checking.installed, "an agent still being checked isn't shown as installed")

        let quiet = AgentSteps(harness: .claude, standing: .connected(seen: false), plan: nil, answeredAt: nil)
        #expect(quiet.installed && quiet.connected && !quiet.answered)
        #expect(quiet.answeredDetail.contains(AgentSteps.question))

        let answered = AgentSteps(harness: .claude, standing: .connected(seen: true), plan: nil, answeredAt: Date(timeIntervalSince1970: 0))
        #expect(answered.answered)
        #expect(answered.answeredDetail.hasPrefix("Claude Code last talked to Ekiben at "))
    }

    @Test func theFooterSaysWhatAgentsCanRead() {
        #expect(AgentSteps.readable(sharedTitles: [], inbox: false) == "no widgets, and not the inbox (change it per widget in its editor).")
        #expect(AgentSteps.readable(sharedTitles: ["CPU", "Deploys"], inbox: true)
                == "CPU and Deploys, and the inbox (change it per widget in its editor).")
    }
}
