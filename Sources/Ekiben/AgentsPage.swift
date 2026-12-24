import AppKit
import EkibenCore
import SwiftUI

/// Your agents on the left; the chosen one's steps on the right: installed, connected, answered.
struct AgentsPage: View {
    let model: AppModel
    /// Holds the chosen agent, so other places can open its page.
    @Bindable var nav: Navigation
    @State private var checks: AgentChecks

    init(model: AppModel, nav: Navigation, checks: AgentChecks? = nil) {
        self.model = model
        self.nav = nav
        _checks = State(initialValue: checks ?? AgentChecks(model: model))
    }

    private var chosen: AgentHarness { nav.agent }

    var body: some View {
        HStack(spacing: 0) {
            List(AgentHarness.allCases, selection: Binding(get: { chosen }, set: { if let new = $0 { nav.agent = new } })) { harness in
                AgentStandingRow(harness: harness, standing: checks.standing(harness)).tag(harness)
            }
            .listStyle(.inset)
            .frame(width: 250)
            Divider()
            Form {
                AgentDetail(model: model, harness: chosen, standing: checks.standing(chosen), plan: checks.plans[chosen]) {
                    await checks.check(chosen)
                }
                .id(chosen)
                AdvancedAgentSettings(model: model)
            }
            .formStyle(.grouped)
        }
        .task { await checks.checkAll() }
    }
}

private struct AgentStandingRow: View {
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

    private var steps: AgentSteps {
        AgentSteps(harness: harness, standing: standing, plan: plan,
                   answeredAt: model.connectedAt.filter { AgentStanding.isClient($0.key, of: harness) }.values.max())
    }

    var body: some View {
        Section {
            let steps = steps
            step(1, done: steps.installed, title: "Installed", detail: steps.installedDetail)
            step(2, done: steps.connected, title: "Connected", detail: steps.connectedDetail)
            if let plan, !steps.connected, showsChanges {
                changes(plan)
            }
            step(3, done: steps.answered, title: "Answered", detail: steps.answeredDetail)
            HStack {
                if case let .problem(text) = standing { ProblemLine(text: text) }
                Spacer()
                if steps.connected {
                    Button(copied ? "Copied" : "Copy Question") {
                        model.copy(AgentSteps.question); copied = true
                        Task { try? await Task.sleep(for: .seconds(2)); copied = false }
                    }
                    Button("Check Again") { Task { await recheck() } }
                } else if let plan, plan.otherCopy != nil {
                    if plan.manualRepair == nil {
                        Button("Repair") { Task { await repair(plan) } }
                            .systemButton(prominent: true)
                            .disabled(working || !plan.installedCopy)
                    } else {
                        Button("Check Again") { Task { await recheck() } }
                    }
                } else if let plan {
                    Button(showsChanges ? "Hide Changes" : "Show Changes") { showsChanges.toggle() }
                    Button(plan.replacesExisting ? "Replace Ekiben Entry" : "Connect") { Task { await apply(plan) } }
                        .systemButton(prominent: true)
                        .disabled(working || !plan.installedCopy)
                } else if !steps.installed {
                    Button("Check Again") { Task { await recheck() } }
                }
            }
            if let problem = model.connectionFailures[harness] ?? model.connectionProblem { ProblemLine(text: problem) }
        } header: {
            Text(harness.title)
        } footer: {
            Text("Connecting adds only Ekiben's own entry to \(harness.title)'s settings, keeps a backup, and writes no token. Agents can read \(readable) They can add and change widgets; only you approve scripts.").settingsFooter()
        }
    }

    private var readable: String {
        AgentSteps.readable(sharedTitles: model.widgets.filter(\.sharedWithAgents).map(\.title),
                            inbox: model.settings.inboxForAgents == true)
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

    private func repair(_ plan: AgentConnectionPlan) async {
        working = true
        _ = await model.repairAgentConnection(plan)
        await recheck()
        working = false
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
