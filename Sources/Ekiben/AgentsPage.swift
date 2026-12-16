import AppKit
import EkibenCore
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

/// Your agents on the left; the chosen one's steps on the right: installed, connected, answered.
struct AgentsPage: View {
    let model: AppModel
    @State private var chosen: AgentHarness = .claude
    @State private var plans: [AgentHarness: AgentConnectionPlan] = [:]
    @State private var problems: [AgentHarness: String] = [:]
    @State private var installed: [AgentHarness: Bool] = [:]

    var body: some View {
        HStack(spacing: 0) {
            List(AgentHarness.allCases, selection: Binding(get: { chosen }, set: { if let new = $0 { chosen = new } })) { harness in
                AgentRow(harness: harness, standing: standing(harness)).tag(harness)
            }
            .listStyle(.inset)
            .frame(width: 250)
            Divider()
            Form {
                AgentDetail(model: model, harness: chosen, standing: standing(chosen), plan: plans[chosen]) {
                    await check(chosen)
                }
                .id(chosen)
                AdvancedAgentSettings(model: model)
            }
            .formStyle(.grouped)
        }
        .task { await checkAll() }
    }

    private func standing(_ harness: AgentHarness) -> AgentStanding {
        let seen = model.connected.contains { AgentStanding.isClient($0, of: harness) }
        return AgentStanding.from(installed: installed[harness], configured: plans[harness]?.alreadyConfigured,
                                  problem: problems[harness], seen: seen)
    }

    private func checkAll() async {
        for harness in AgentHarness.allCases { await check(harness) }
    }

    /// Plans are read-only previews: they read the agent's config and change nothing.
    private func check(_ harness: AgentHarness) async {
        let present = await model.agentInstalled(harness)
        installed[harness] = present
        guard present else { plans[harness] = nil; problems[harness] = nil; return }
        let plan = await model.planAgentConnection(harness)
        plans[harness] = plan
        problems[harness] = plan == nil ? model.connectionProblem : nil
        if plan == nil { model.clearConnectionProblem() }
    }
}

private struct AgentRow: View {
    let harness: AgentHarness
    let standing: AgentStanding

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "terminal")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 26)
                .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(harness.title).font(.body.weight(.medium))
                HStack(spacing: 5) {
                    Circle().fill(standing.color).frame(width: 7, height: 7)
                    Text(standing.word).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

/// One agent as three steps. Connect previews exactly what changes, in which file, before anything is written.
private struct AgentDetail: View {
    let model: AppModel
    let harness: AgentHarness
    let standing: AgentStanding
    let plan: AgentConnectionPlan?
    let recheck: () async -> Void
    @State private var showsChanges = false
    @State private var working = false
    @State private var copied = false

    private var installed: Bool { standing != .notInstalled && standing != .checking }
    private var connected: Bool { if case .connected = standing { true } else { false } }
    private var answered: Bool { standing == .connected(seen: true) }
    private var answeredAt: Date? {
        model.connectedAt.filter { AgentStanding.isClient($0.key, of: harness) }.values.max()
    }
    private var question: String { "What Ekiben widgets do I have?" }

    var body: some View {
        Section {
            step(1, done: installed, title: "Installed",
                 detail: installed ? "\(harness.title)'s command is on this Mac." : "Install \(harness.title), then come back: Ekiben looks for its `\(harness.executable)` command.")
            step(2, done: connected, title: "Connected", detail: connectDetail)
            if let plan, !connected, showsChanges {
                changes(plan)
            }
            step(3, done: answered, title: "Answered",
                 detail: answered
                     ? "\(harness.title) last talked to Ekiben at \((answeredAt ?? Date()).formatted(date: .omitted, time: .shortened)). This stays green for 10 minutes after."
                     : "Start a new \(harness.title) session and ask: “\(question)”. This turns green when it answers.")
            HStack {
                if case let .problem(text) = standing { ProblemLine(text: text) }
                Spacer()
                if connected {
                    Button(copied ? "Copied" : "Copy Question") {
                        model.copy(question); copied = true
                        Task { try? await Task.sleep(for: .seconds(2)); copied = false }
                    }
                    Button("Check Again") { Task { await recheck() } }
                } else if let plan {
                    Button(showsChanges ? "Hide Changes" : "Show Changes") { showsChanges.toggle() }
                    Button(plan.replacesExisting ? "Replace Ekiben Entry" : "Connect") { Task { await apply(plan) } }
                        .systemButton(prominent: true)
                        .disabled(working)
                } else if !installed {
                    Button("Check Again") { Task { await recheck() } }
                }
            }
            if let problem = model.connectionProblem { ProblemLine(text: problem) }
        } header: {
            Text(harness.title)
        } footer: {
            Text("Connecting adds only Ekiben's own entry to \(harness.title)'s settings, keeps a backup, and writes no token. Agents can read \(readable) They can add and change widgets; only you approve scripts.").settingsFooter()
        }
    }

    private var connectDetail: String {
        if connected { return "Ekiben's tools are in \(harness.title)'s settings." }
        guard let plan else { return "Once it's installed, Ekiben can add itself to its settings." }
        return plan.replacesExisting ? "An older Ekiben entry is there; Connect replaces it." : "Adds Ekiben to \((plan.file.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath)."
    }

    private var readable: String {
        let cards = model.widgets.filter(\.sharedWithAgents).map(\.title)
        let cardText = cards.isEmpty ? "no widgets" : cards.formatted(.list(type: .and))
        let inbox = model.settings.inboxForAgents == true ? "the inbox" : "not the inbox"
        return "\(cardText), and \(inbox) (change it per widget in its editor)."
    }

    private func step(_ number: Int, done: Bool, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                Circle().fill(done ? AnyShapeStyle(Color.green) : AnyShapeStyle(.fill.tertiary)).frame(width: 20, height: 20)
                if done {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                } else {
                    Text("\(number)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(done ? "Done" : "To do")
    }

    private func changes(_ plan: AgentConnectionPlan) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(plan.summary).font(.callout).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Text(plan.redactedPreview).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
            .frame(maxHeight: 140)
            .background(.fill.quinary, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .padding(.leading, 30)
    }

    private func apply(_ plan: AgentConnectionPlan) async {
        working = true
        if await model.applyAgentConnection(plan) == nil { showsChanges = false }
        await recheck()
        working = false
    }
}

/// What a developer might need, out of everyone else's way: the server, any other agent, and the agent Ekiben asks.
private struct AdvancedAgentSettings: View {
    let model: AppModel
    @State private var expanded = false
    @State private var custom = ""
    @State private var useCustom = false
    @State private var copied: String?

    var body: some View {
        Section {
            DisclosureGroup("Advanced", isExpanded: $expanded) {
                LabeledContent("Server") {
                    HStack(spacing: 6) {
                        Image(systemName: model.serverProblem != nil ? "xmark.octagon.fill" : "checkmark.circle.fill")
                            .foregroundStyle(model.serverProblem != nil ? .red : .green)
                        Text(model.serverProblem ?? "Listening on \(model.mcpURL)").textSelection(.enabled)
                    }
                }
                Toggle("Agents can read the inbox", isOn: inboxForAgents)
                LabeledContent("Any other agent") { copyButton("Copy Prompt", model.agentGuidePrompt) }
                Text(model.agentGuidePrompt).font(.caption).monospaced().foregroundStyle(.secondary).textSelection(.enabled)
                HStack {
                    Spacer()
                    Button("Show Guide in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.agentGuideFile]) }
                }
                Picker("Agent Ekiben asks", selection: $useCustom) {
                    Text("Claude Code").tag(false)
                    Text("Custom command").tag(true)
                }
                if useCustom {
                    TextField("Command", text: $custom, prompt: Text("codex exec {prompt}")).monospaced()
                    if let problem = argvProblem { Text(problem).font(.caption).foregroundStyle(.orange) }
                    HStack {
                        Text("Placeholders: {prompt}, {mcp_config}, {scripts}").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Save") { save() }.disabled(!custom.contains("{prompt}") || (try? Argv.split(custom)) == nil)
                    }
                } else {
                    LabeledContent("Runs") {
                        Text(Agent.claude.command.joined(separator: " ")).font(.caption).monospaced().foregroundStyle(.secondary)
                            .textSelection(.enabled).lineLimit(2)
                    }
                }
                LabeledContent("Status") { AgentAvailability(model: model) }
            }
        } footer: {
            Text("The prompt points any agent on this Mac to Ekiben's guide, which holds no key or token. The agent Ekiben asks runs when you describe a widget in Add Widget or use Ask Agent to Fix, with Ekiben's tools only; scripts it writes still need your approval.").settingsFooter()
        }
        .onAppear {
            let agent = model.settings.agent
            useCustom = agent != nil
            custom = agent.map { Argv.join($0.command) } ?? ""
        }
        .onChange(of: useCustom) { _, on in
            if !on {
                var settings = model.settings
                settings.agent = nil
                model.settings = settings
                Task { await model.checkAgent() }
            }
        }
        .task { await model.checkAgent() }
    }

    private func copyButton(_ title: String, _ text: String) -> some View {
        Button(copied == title ? "Copied" : title) {
            model.copy(text)
            copied = title
            Task { try? await Task.sleep(for: .seconds(2)); if copied == title { copied = nil } }
        }
    }

    private var argvProblem: String? {
        do { _ = try Argv.split(custom); return nil } catch { return error.localizedDescription }
    }

    private var inboxForAgents: Binding<Bool> {
        Binding(get: { model.settings.inboxForAgents ?? false }, set: { on in
            var settings = model.settings
            settings.inboxForAgents = on ? true : nil
            model.settings = settings
        })
    }

    private func save() {
        guard let command = try? Argv.split(custom), !command.isEmpty else { return }
        var settings = model.settings
        settings.agent = Agent(name: command.first ?? "Agent", command: command)
        model.settings = settings
        Task { await model.checkAgent() }
    }
}
