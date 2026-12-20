import EkibenCore
import Foundation
import SwiftUI

/// Where an agent stands with Ekiben, from its config and whether it has talked to Ekiben lately.
enum AgentStanding: Equatable {
    case checking
    case notInstalled
    case notSetUp
    case connected(seen: Bool)
    /// Its Ekiben entry runs another copy's ekiben-cli (`missing`: one that is gone, so the agent lost the tools).
    case otherCopy(missing: Bool)
    case problem(String)

    var word: String {
        switch self {
        case .checking: "Checking…"
        case .notInstalled: "Not installed on this Mac"
        case .notSetUp: "Not set up"
        case .connected(seen: true): "Connected · answered recently"
        case .connected(seen: false): "Connected · not seen yet"
        case .otherCopy(missing: true): "Uses a copy of Ekiben that's gone"
        case .otherCopy(missing: false): "Uses another copy of Ekiben"
        case .problem: "Needs attention"
        }
    }

    var color: Color {
        switch self {
        case .connected: .green
        case .notInstalled, .problem, .otherCopy: .orange
        case .checking, .notSetUp: .secondary
        }
    }

    /// From a read-only setup preview: a configured entry is a connection, a failed preview a problem to show.
    nonisolated static func from(installed: Bool?, configured: Bool?, problem: String?, seen: Bool,
                                 otherCopyMissing: Bool? = nil) -> AgentStanding {
        guard let installed else { return .checking }
        if !installed { return .notInstalled }
        if let otherCopyMissing { return .otherCopy(missing: otherCopyMissing) }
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
        let plan = plans[harness]
        return AgentStanding.from(installed: installed[harness], configured: plan?.alreadyConfigured,
                                  problem: problems[harness], seen: seen,
                                  otherCopyMissing: plan?.otherCopy == nil ? nil : plan?.otherCopyMissing)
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
        switch await model.planAgentConnection(harness) {
        case let .success(plan): plans[harness] = plan; problems[harness] = nil
        case let .failure(problem): plans[harness] = nil; problems[harness] = problem.text
        }
    }
}

/// Why an agent's setup can't be previewed.
struct AgentPlanProblem: Error { let text: String }

/// An agent's three steps (installed, connected, answered) and what each says.
struct AgentSteps {
    let harness: AgentHarness
    let standing: AgentStanding
    let plan: AgentConnectionPlan?
    /// When the agent last talked to Ekiben.
    let answeredAt: Date?

    static let question = "What Ekiben widgets do I have?"
    static let moveFirst = "Move Ekiben to Applications first: an agent connected to this copy would lose Ekiben's tools once it's deleted."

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
        if let other = plan.otherCopy {
            let gone = plan.otherCopyMissing ? ", which is gone, so it has lost Ekiben's tools" : ", not this Ekiben"
            // A copy that isn't installed offers no path to copy by hand either: it would recreate the problem.
            let fix = !plan.installedCopy ? AgentSteps.moveFirst
                : plan.manualRepair ?? "Repair points it here and keeps its other settings."
            return "\(harness.title) runs \((other as NSString).abbreviatingWithTildeInPath)\(gone). \(fix)"
        }
        if !plan.installedCopy { return AgentSteps.moveFirst }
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
