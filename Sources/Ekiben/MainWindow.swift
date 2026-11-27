import EkibenCore
import SwiftUI

/// What the Ekiben window shows: presets (all, or one category), or a settings page.
enum WindowSection: Hashable {
    case presets(String?)
    case agents
    case general
}

/// The Ekiben window: a sidebar of preset categories and settings pages, and the page itself.
struct MainWindow: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(section: $model.section)
            Divider()
            Group {
                switch model.section {
                case let .presets(category): PresetsPage(model: model, category: category)
                case .agents: AgentsPage(model: model)
                case .general: GeneralPage(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 1000, height: 640)
        .background(.background)
    }
}

struct Sidebar: View {
    @Binding var section: WindowSection

    static var categories: [String] {
        Preset.all.map(\.category).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            heading("Add widget")
            item("All presets", icon: "square.grid.2x2", .presets(nil))
            ForEach(Self.categories, id: \.self) { category in
                item(category, icon: Self.icon(category), .presets(category))
            }
            heading("Settings").padding(.top, 14)
            item("Agents", icon: "sparkles", .agents)
            item("General", icon: "gearshape", .general)
            Spacer()
        }
        .padding(12)
        .frame(width: 200)
        .background(.background.secondary)
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.bottom, 4)
    }

    private func item(_ title: String, icon: String, _ target: WindowSection) -> some View {
        let selected = section == target
        return Button { section = target } label: {
            Label(title, systemImage: icon)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .frame(height: 30)
                .foregroundStyle(selected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .background(selected ? AnyShapeStyle(.fill.secondary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    static func icon(_ category: String) -> String {
        Preset.all.first { $0.category == category }?.icon ?? "square.grid.2x2"
    }
}

// MARK: Presets

struct PresetsPage: View {
    let model: AppModel
    let category: String?
    @State private var selected: String?
    @State private var search = ""

    private var presets: [Preset] {
        Preset.all.filter { preset in
            (category == nil || preset.category == category)
                && (search.isEmpty || "\(preset.title) \(preset.summary)".localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(category ?? "All presets").font(.title2.weight(.semibold))
                    Spacer()
                    SearchField(text: $search)
                }
                AskBanner(model: model)
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
                        ForEach(presets) { preset in
                            PresetCard(preset: preset, selected: preset.id == current?.id) { selected = preset.id }
                        }
                    }
                }
                .scrollIndicators(.never)
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider()

            if let preset = current {
                PresetEditor(model: model, preset: preset).id(preset.id)
                    .frame(width: 340)
            }
        }
    }

    private var current: Preset? {
        presets.first { $0.id == selected } ?? presets.first
    }
}

struct SearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search presets", text: $text).textFieldStyle(.plain)
        }
        .padding(.horizontal, 10)
        .frame(width: 220, height: 30)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// "Or ask any connected agent": the same request box as the panel, for what no preset covers.
struct AskBanner: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles").foregroundStyle(Color.accentColor)
            Text("No preset fits? Describe the widget in the panel's “Change this panel” box and \(model.settings.currentAgent.name) builds it.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }
}

struct PresetCard: View {
    let preset: Preset
    let selected: Bool
    let pick: () -> Void

    var body: some View {
        Button(action: pick) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: preset.icon).font(.system(size: 18, weight: .medium)).foregroundStyle(Color.accentColor)
                Text(preset.title).font(.headline)
                Text(preset.summary).font(.caption).foregroundStyle(.secondary).lineLimit(3).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
            .background(.fill.quinary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.separator.opacity(0.5)), lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The options every widget has, beyond its preset's parameters.
struct WidgetOptions: Equatable {
    var every: Double?
    var accent: Accent?
    var pinned = false

    func apply(to widget: inout Widget) {
        if let every { widget.every = every }
        if let accent { widget.accent = accent }
        widget.pinned = pinned ? true : nil
    }
}

/// The selected preset's fields, its options and a live preview of the card it makes.
struct PresetEditor: View {
    let model: AppModel
    let preset: Preset
    @State private var values: [String: String] = [:]
    @State private var options = WidgetOptions()
    @State private var preview: Sample?
    @State private var problem: String?
    @Environment(\.dismissWindow) private var dismissWindow

    private var draft: Result<Widget, Error> { model.draft(preset, values: values, options: options) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(preset.title, systemImage: preset.icon).font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(preset.params, id: \.name) { param in
                        field(param.name == "url" ? "URL" : param.name.capitalized) {
                            TextField(param.summary, text: binding(param), prompt: Text(prompt(param)))
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                    HStack(spacing: 12) {
                        field("Refresh") {
                            Picker("Refresh", selection: $options.every) {
                                Text("Default").tag(Double?.none)
                                ForEach([5.0, 10, 30, 60, 300], id: \.self) { Text(Self.every($0)).tag(Double?.some($0)) }
                            }
                            .labelsHidden()
                        }
                        field("Accent") {
                            Picker("Accent", selection: $options.accent) {
                                Text("Default").tag(Accent?.none)
                                ForEach(Accent.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(Accent?.some($0)) }
                            }
                            .labelsHidden()
                        }
                    }
                    Toggle("Pin to menu bar", isOn: $options.pinned).toggleStyle(.switch)

                    field("Preview") {
                        if case let .success(widget) = draft {
                            WidgetCard(model: model, widget: widget, sample: preview)
                                .allowsHitTesting(false)
                            if options.pinned {
                                HStack(spacing: 6) {
                                    Text(Pins.title(widget, preview).string).font(.callout).monospacedDigit()
                                    Text("in the menu bar").font(.caption).foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }
                        } else if case let .failure(error) = draft {
                            Text(error.localizedDescription).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
                }
            }
            .scrollIndicators(.never)
            HStack(spacing: 8) {
                Button("Cancel") { dismissWindow(id: "main") }.buttonStyle(QuietButtonStyle(fill: true))
                Button("Add Widget") { add() }
                    .buttonStyle(QuietButtonStyle(prominent: true, fill: true))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .background(.background.secondary.opacity(0.5))
        .task(id: draftKey) {
            try? await Task.sleep(for: .milliseconds(300))
            guard case let .success(widget) = draft else { preview = nil; return }
            preview = await model.engine.preview(widget)
        }
    }

    private var draftKey: String { "\(values)\(options.every ?? 0)\(options.accent?.rawValue ?? "")" }

    private func add() {
        switch draft {
        case let .success(widget):
            problem = model.add(widget)
            if problem == nil { dismissWindow(id: "main") }
        case let .failure(error):
            problem = error.localizedDescription
        }
    }

    private func field(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func prompt(_ param: Preset.Param) -> String {
        if let fallback = param.fallback, !fallback.isEmpty { return fallback }
        return param.fallback == nil ? "Required" : "Optional"
    }

    private func binding(_ param: Preset.Param) -> Binding<String> {
        Binding(get: { values[param.name] ?? "" }, set: { values[param.name] = $0 })
    }

    static func every(_ seconds: Double) -> String { seconds < 60 ? "\(Int(seconds)) s" : "\(Int(seconds / 60)) min" }
}
