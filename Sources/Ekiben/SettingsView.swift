import SwiftUI

/// How agents reach Ekiben, and where its files are.
struct SettingsView: View {
    let model: AppModel

    var body: some View {
        Form {
            Section("Agents (MCP)") {
                LabeledContent("Endpoint") { Text(model.mcpURL).textSelection(.enabled).monospaced() }
                LabeledContent("Claude Code") {
                    Button("Copy Command") { model.copy(model.claudeCommand) }
                }
                LabeledContent("Other agents") {
                    Button("Copy JSON Config") { model.copy(model.mcpJSON) }
                }
                Text("The setup includes Ekiben's token. Agents can add and change widgets; only you can approve commands.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Files") {
                LabeledContent("Folder") { Text(model.engine.paths.root.path).textSelection(.enabled).monospaced() }
                Button("Open in Finder") { model.openFolder() }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize()
    }
}
