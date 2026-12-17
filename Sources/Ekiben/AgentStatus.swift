import EkibenCore
import Foundation
import SwiftUI

/// Where an agent stands with Ekiben, from its config and whether it has talked to Ekiben lately.
enum AgentStanding: Equatable {
    case checking
    case notInstalled
    case notSetUp
    case connected(seen: Bool)
    case problem(String)

    var word: String {
        switch self {
        case .checking: "Checking…"
        case .notInstalled: "Not installed on this Mac"
        case .notSetUp: "Not set up"
        case .connected(seen: true): "Connected · answered recently"
        case .connected(seen: false): "Connected · not seen yet"
        case .problem: "Needs attention"
        }
    }

    var color: Color {
        switch self {
        case .connected: .green
        case .notInstalled, .problem: .orange
        case .checking, .notSetUp: .secondary
        }
    }

    /// From a read-only setup preview: a configured entry is a connection, a failed preview a problem to show.
    nonisolated static func from(installed: Bool?, configured: Bool?, problem: String?, seen: Bool) -> AgentStanding {
        guard let installed else { return .checking }
        if !installed { return .notInstalled }
        if let configured { return configured ? .connected(seen: seen) : .notSetUp }
        if let problem { return .problem(problem) }
        return .checking
    }

    /// Whether an MCP client name ("claude-code", "codex-mcp-client") is this agent.
    nonisolated static func isClient(_ name: String, of harness: AgentHarness) -> Bool {
        name.lowercased().contains(harness == .claude ? "claude" : harness.rawValue)
    }
}

/// Each agent's install check and read-only setup preview, as the Agents page shows them.
@MainActor @Observable
final class AgentChecks {
    private let model: AppModel
    private(set) var plans: [AgentHarness: AgentConnectionPlan] = [:]
    private var problems: [AgentHarness: String] = [:]
    private var installed: [AgentHarness: Bool] = [:]

    init(model: AppModel) { self.model = model }

    func standing(_ harness: AgentHarness) -> AgentStanding {
        let seen = model.connected.contains { AgentStanding.isClient($0, of: harness) }
        return AgentStanding.from(installed: installed[harness], configured: plans[harness]?.alreadyConfigured,
                                  problem: problems[harness], seen: seen)
    }

    func checkAll() async {
        for harness in AgentHarness.allCases { await check(harness) }
    }

    /// Plans are read-only previews: they read the agent's config and change nothing. A preview that fails is
    /// this agent's problem, shown on its row, not the page-wide connection problem.
    func check(_ harness: AgentHarness) async {
        let present = await model.agentInstalled(harness)
        installed[harness] = present
        guard present else { plans[harness] = nil; problems[harness] = nil; return }
        let plan = await model.planAgentConnection(harness)
        plans[harness] = plan
        problems[harness] = plan == nil ? model.connectionProblem : nil
        if plan == nil { model.clearConnectionProblem() }
    }
}

/// An agent's three steps (installed, connected, answered) and what each says.
struct AgentSteps {
    let harness: AgentHarness
    let standing: AgentStanding
    let plan: AgentConnectionPlan?
    /// When the agent last talked to Ekiben.
    let answeredAt: Date?

    static let question = "What Ekiben widgets do I have?"

    var installed: Bool { standing != .notInstalled && standing != .checking }
    var connected: Bool { if case .connected = standing { true } else { false } }
    var answered: Bool { standing == .connected(seen: true) }

    var installedDetail: String {
        installed ? "\(harness.title)'s command is on this Mac."
            : "Install \(harness.title), then come back: Ekiben looks for its `\(harness.executable)` command."
    }

    var connectedDetail: String {
        if connected { return "Ekiben's tools are in \(harness.title)'s settings." }
        guard let plan else { return "Once it's installed, Ekiben can add itself to its settings." }
        return plan.replacesExisting ? "An older Ekiben entry is there; Connect replaces it."
            : "Adds Ekiben to \((plan.file.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath)."
    }

    var answeredDetail: String {
        guard answered else {
            return "Start a new \(harness.title) session and ask: “\(Self.question)”. This turns green when it answers."
        }
        return "\(harness.title) last talked to Ekiben at \((answeredAt ?? Date()).formatted(date: .omitted, time: .shortened)). This stays green for 10 minutes after."
    }

    /// What agents can read, for the page's footer: the widgets shared with them, and the inbox if allowed.
    static func readable(sharedTitles: [String], inbox: Bool) -> String {
        let cards = sharedTitles.isEmpty ? "no widgets" : sharedTitles.formatted(.list(type: .and))
        return "\(cards), and \(inbox ? "the inbox" : "not the inbox") (change it per widget in its editor)."
    }
}
