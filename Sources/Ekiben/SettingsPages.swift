import AppKit
import EkibenCore
import ServiceManagement
import SwiftUI

/// How agents reach Ekiben, and which agent "Change this panel" uses.
struct AgentsPage: View {
    let model: AppModel
    @State private var custom = ""
    @State private var useCustom = false

    var body: some View {
        SettingsScroll(title: "Agents") {
            SettingsCard(title: "MCP server", subtitle: "Agents add and change widgets through these tools. Only you can approve scripts.") {
                HStack(spacing: 6) {
                    StatusDot(status: model.serverProblem != nil ? .error : (model.connected.isEmpty ? .muted : .ok))
                    Text(model.mcpStatus).font(.callout)
                }
                LabeledRow("Endpoint") { Text(model.mcpURL).monospaced().textSelection(.enabled) }
                HStack(spacing: 8) {
                    Button("Copy for Claude Code") { model.copy(model.claudeCommand) }.buttonStyle(QuietButtonStyle())
                    Button("Copy JSON Config") { model.copy(model.mcpJSON) }.buttonStyle(QuietButtonStyle())
                }
                Text("Both include Ekiben's token: paste them only into your own agents.").font(.caption).foregroundStyle(.secondary)
            }
            SettingsCard(title: "Change this panel", subtitle: "The agent that gets the requests you type in the panel. It runs with Ekiben's tools only, and may write scripts in Ekiben's scripts folder.") {
                Picker("Agent", selection: $useCustom) {
                    Text("Claude Code").tag(false)
                    Text("Custom command").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if useCustom {
                    TextField("codex exec {prompt}", text: $custom).textFieldStyle(.roundedBorder).monospaced()
                    Text("Placeholders: {prompt}, {mcp_config} (a file connecting the agent to Ekiben), {scripts}.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Save") { save() }.buttonStyle(QuietButtonStyle(prominent: true)).disabled(!custom.contains("{prompt}"))
                } else {
                    Text(Agent.claude.command.joined(separator: " ")).font(.caption).monospaced().foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
        }
        .onAppear {
            let agent = model.settings.agent
            useCustom = agent != nil
            custom = agent?.command.joined(separator: " ") ?? ""
        }
        .onChange(of: useCustom) { _, custom in if !custom { model.settings = Settings() } }
    }

    private func save() {
        let command = custom.split(separator: " ").map(String.init)
        model.settings = Settings(agent: Agent(name: command.first ?? "Agent", command: command))
    }
}

/// Start at login, the data folder, quit.
struct GeneralPage: View {
    let model: AppModel
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var loginProblem: String?

    var body: some View {
        SettingsScroll(title: "General") {
            SettingsCard(title: "Start at login", subtitle: "Keep your widgets in the menu bar from the moment you log in.") {
                Toggle("Open Ekiben at login", isOn: $atLogin).toggleStyle(.switch)
                if let loginProblem { Text(loginProblem).font(.caption).foregroundStyle(.orange) }
            }
            SettingsCard(title: "Files", subtitle: "Widgets, scripts and pushed state are plain files: edit them by hand or keep them in git.") {
                LabeledRow("Folder") { Text(model.engine.paths.root.path).monospaced().textSelection(.enabled) }
                Button("Open in Finder") { model.openFolder() }.buttonStyle(QuietButtonStyle())
            }
            SettingsCard(title: "Ekiben", subtitle: "Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")") {
                Button("Quit Ekiben") { NSApp.terminate(nil) }.buttonStyle(QuietButtonStyle())
            }
        }
        .onChange(of: atLogin) { _, on in
            do {
                if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                loginProblem = nil
            } catch {
                loginProblem = "macOS refused: \(error.localizedDescription). Run Ekiben from Applications."
                atLogin = SMAppService.mainApp.status == .enabled
            }
        }
    }
}

struct SettingsScroll<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(.title2.weight(.semibold))
                content
            }
            .padding(20)
            .frame(maxWidth: 620, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
    }
}

struct SettingsCard<Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(subtitle).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            content
        }
        .card()
    }
}

struct LabeledRow<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary).frame(width: 80, alignment: .leading)
            content
            Spacer(minLength: 0)
        }
        .font(.callout)
    }
}
