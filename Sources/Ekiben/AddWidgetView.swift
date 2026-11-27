import EkibenCore
import SwiftUI

/// The preset gallery: pick one on the left, fill its few fields on the right, add it.
struct AddWidgetView: View {
    let model: AppModel
    @State private var selected = Preset.all[0].id
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Preset.all) { preset in
                    PresetRow(preset: preset, selected: preset.id == selected) { selected = preset.id }
                }
                Spacer()
            }
            .padding(10)
            .frame(width: 230)
            .background(.background.secondary)

            Divider()

            if let preset = Preset.named(selected) {
                PresetForm(preset: preset, model: model) { dismissWindow(id: "add") }
                    .id(preset.id)
            }
        }
        .frame(width: 680, height: 420)
    }
}

struct PresetRow: View {
    let preset: Preset
    let selected: Bool
    let pick: () -> Void

    var body: some View {
        Button(action: pick) {
            HStack(spacing: 10) {
                Image(systemName: preset.icon)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 22)
                    .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(Color.accentColor))
                VStack(alignment: .leading, spacing: 1) {
                    Text(preset.title).font(.body.weight(.medium))
                    Text(preset.category).font(.caption).foregroundStyle(selected ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct PresetForm: View {
    let preset: Preset
    let model: AppModel
    let done: () -> Void
    @State private var values: [String: String] = [:]
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Label(preset.title, systemImage: preset.icon).font(.title2.weight(.semibold))
                Text(preset.summary).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(preset.params, id: \.name) { param in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(param.name == "url" ? "URL" : param.name.capitalized).font(.callout.weight(.medium))
                        TextField(param.summary, text: binding(param), prompt: Text(prompt(param)))
                            .textFieldStyle(.roundedBorder)
                    }
                }
            }
            if let problem {
                Text(problem).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            HStack {
                Text("Or ask any connected agent to add one for you.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Add Widget") {
                    problem = model.add(preset, values: values.filter { !$0.value.isEmpty })
                    if problem == nil { done() }
                }
                .buttonStyle(QuietButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func prompt(_ param: Preset.Param) -> String {
        if let fallback = param.fallback, !fallback.isEmpty { return fallback }
        return param.fallback == nil ? "Required" : "Optional"
    }

    private func binding(_ param: Preset.Param) -> Binding<String> {
        Binding(get: { values[param.name] ?? "" }, set: { values[param.name] = $0 })
    }
}
