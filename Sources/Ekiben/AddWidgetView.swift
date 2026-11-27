import EkibenCore
import SwiftUI

/// The preset gallery: pick one, fill its few fields, add it.
struct AddWidgetView: View {
    let model: AppModel
    @State private var selected: String? = Preset.all.first?.id
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        NavigationSplitView {
            List(Preset.all, selection: $selected) { preset in
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(preset.title)
                        Text(preset.category).font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: preset.icon)
                }
                .padding(.vertical, 3)
            }
            .navigationSplitViewColumnWidth(220)
        } detail: {
            if let preset = Preset.named(selected ?? "") {
                PresetForm(preset: preset, model: model) { dismissWindow(id: "add") }
                    .id(preset.id)
            } else {
                Text("Choose a preset").foregroundStyle(.secondary)
            }
        }
        .frame(minWidth: 640, minHeight: 420)
    }
}

struct PresetForm: View {
    let preset: Preset
    let model: AppModel
    let done: () -> Void
    @State private var values: [String: String] = [:]
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                Text(preset.summary).foregroundStyle(.secondary)
            } header: {
                Label(preset.title, systemImage: preset.icon).font(.title3.weight(.semibold))
            }
            Section {
                ForEach(preset.params, id: \.name) { param in
                    TextField(text: binding(param), prompt: Text(param.fallback.flatMap { $0.isEmpty ? nil : $0 } ?? param.summary)) {
                        VStack(alignment: .leading) {
                            Text(param.name.capitalized)
                            Text(param.summary).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if let problem {
                Section { Text(problem).foregroundStyle(.red).font(.callout) }
            }
            Section {
                Text("Or ask any connected agent: “add a widget for …”. Ekiben's settings have the MCP setup.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Add Widget") {
                    problem = model.add(preset, values: values.filter { !$0.value.isEmpty })
                    if problem == nil { done() }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .navigationTitle("Add Widget")
    }

    private func binding(_ param: Preset.Param) -> Binding<String> {
        Binding(get: { values[param.name] ?? "" }, set: { values[param.name] = $0 })
    }
}
