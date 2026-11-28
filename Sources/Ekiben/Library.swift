import EkibenCore
import SwiftUI

/// The widget library: categories in the window's sidebar, presets in a grid, the chosen preset's form and live preview in the inspector.
/// For anything no preset covers, the same ask box as the panel sits on top.
struct LibraryView: View {
    let model: AppModel
    @Bindable var nav: Navigation
    @State private var search = ""
    @State private var selected: String?

    static func categories(_ presets: [Preset]) -> [String] {
        // Alphabetical, so categories from new templates land where you'd look for them.
        Set(presets.map(\.category)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var presets: [Preset] {
        model.presets.filter { preset in
            (nav.libraryCategory == nil || preset.category == nav.libraryCategory)
                && (search.isEmpty || "\(preset.title) \(preset.summary) \(preset.category)".localizedCaseInsensitiveContains(search))
        }
    }

    private var current: Preset? { presets.first { $0.id == selected } ?? presets.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Only with an agent installed to answer.
            if model.agentAvailable == true {
                AskBox(model: model, prompt: "Describe a card: “my GitLab MRs with CI status”")
            }
            TemplateNotes(model: model)
            if presets.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], spacing: 12) {
                        ForEach(presets) { preset in
                            PresetCard(preset: preset, selected: preset.id == current?.id) { selected = preset.id }
                        }
                    }
                    .padding(.bottom, 12)
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.background)
        .navigationTitle(nav.libraryCategory ?? "Add Widget")
        .searchable(text: $search, placement: .toolbar, prompt: "Search widgets")
        .inspector(isPresented: .constant(current != nil)) {
            if let preset = current {
                PresetEditor(model: model, nav: nav, preset: preset).id(preset.id)
                    .inspectorColumnWidth(min: 320, ideal: 340, max: 420)
            }
        }
    }

    static func icon(_ category: String, in presets: [Preset]) -> String {
        presets.first { $0.category == category }?.icon ?? "square.grid.2x2"
    }
}

struct PresetCard: View {
    let preset: Preset
    let selected: Bool
    let pick: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: pick) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: preset.icon)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 34, height: 34)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                Text(preset.title).font(.headline)
                Text(preset.summary).font(.callout).foregroundStyle(.secondary).lineLimit(3).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
            .background(hovering ? AnyShapeStyle(.fill.quaternary) : AnyShapeStyle(.fill.quinary),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.separator.opacity(0.6)), lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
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
    var nav: Navigation?
    let preset: Preset
    @State private var values: [String: String] = [:]
    @State private var options = WidgetOptions()
    @State private var preview: Sample?
    @State private var problem: String?

    private var draft: Result<Widget, Error> { model.draft(preset, values: values, options: options) }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    ForEach(preset.params, id: \.name) { param in
                        field(param).help(param.summary)
                    }
                } header: {
                    Label(preset.title, systemImage: preset.icon)
                } footer: {
                    Text(preset.summary).settingsFooter()
                }
                Section {
                    RefreshPicker(every: $options.every, fallback: presetDefault)
                    AccentPicker(accent: $options.accent)
                    Toggle("Pin to menu bar", isOn: $options.pinned)
                }
                Section("Preview") {
                    if case let .success(widget) = draft {
                        WidgetCard(model: model, widget: widget, sample: preview, interactive: false)
                        if options.pinned {
                            LabeledContent("Menu bar") { PinPreview(widget: widget, sample: preview) }
                        }
                    } else if !missing.isEmpty {
                        Text("Fill in \(missing.formatted(.list(type: .and))) to see a preview.").font(.callout).foregroundStyle(.secondary)
                    } else if case let .failure(error) = draft {
                        Text(WidgetStore.describe(error)).font(.callout).foregroundStyle(.secondary)
                    }
                }
                if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                if let folder = preset.templateFolder {
                    Button("Show Template Files") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                        .help("A readable script and its form. Edit it, or copy the folder to make your own card.")
                }
                Spacer()
                Button("Add Widget") { add() }
                    .keyboardShortcut(.defaultAction)
                    .disabled((try? draft.get()) == nil)
            }
            .controlSize(.large)
            .padding(14)
            .background(.bar)
        }
        .task(id: draftKey) {
            try? await Task.sleep(for: .milliseconds(300))
            guard case let .success(widget) = draft else { preview = nil; return }
            preview = await model.engine.preview(widget)
        }
    }

    /// Required fields not filled in yet, by their label.
    private var missing: [String] {
        preset.params.filter { $0.fallback == nil && (values[$0.name] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }.map(label)
    }

    /// The refresh interval the preset uses when none is chosen.
    private var presetDefault: Double {
        // Required fields still empty would fail the draft, so stand-ins fill them: only the interval is read.
        var filled = values
        for param in preset.params where (filled[param.name] ?? "").isEmpty && param.fallback == nil {
            filled[param.name] = "placeholder"
        }
        return (try? model.draft(preset, values: filled, options: WidgetOptions()).get())?.every ?? 10
    }

    private var draftKey: String { "\(values)\(options.every ?? 0)\(options.accent?.rawValue ?? "")" }

    private func add() {
        switch draft {
        case let .success(widget):
            problem = model.add(widget)
            if problem == nil {
                if let id = try? draft.get().id { nav?.select(id, pane: .details) }
            }
        case let .failure(error):
            problem = WidgetStore.describe(error)
        }
    }

    @ViewBuilder private func field(_ param: Preset.Param) -> some View {
        switch param.kind {
        case .text:
            TextField(text: binding(param), prompt: Text(prompt(param))) { Text(label(param)) }
        case let .choice(options):
            Picker(label(param), selection: binding(param)) {
                if param.fallback == nil { Text("Choose…").tag("") }
                ForEach(options, id: \.self) { Text($0).tag($0) }
            }
            .onAppear { if values[param.name] == nil, let first = param.fallback, !first.isEmpty { values[param.name] = first } }
        case .credentialReference:
            CredentialPicker(model: model, title: label(param), suggested: preset.id, reference: binding(param))
        }
    }

    private func label(_ param: Preset.Param) -> String {
        param.name == "url" ? "URL" : param.name.replacingOccurrences(of: "_", with: " ").capitalized
    }

    private func prompt(_ param: Preset.Param) -> String {
        if let fallback = param.fallback, !fallback.isEmpty { return fallback }
        return param.fallback == nil ? "Required" : "Optional"
    }

    private func binding(_ param: Preset.Param) -> Binding<String> {
        Binding(get: { values[param.name] ?? "" }, set: { values[param.name] = $0 })
    }
}

/// How often a widget refreshes: common choices, plus the widget's own value when it is something else.
struct RefreshPicker: View {
    @Binding var every: Double?
    /// What "default" means for this widget.
    var fallback: Double

    private static let choices: [Double] = [2, 5, 10, 30, 60, 300, 900, 3600]

    var body: some View {
        Picker("Refresh", selection: $every) {
            Text("Every \(Self.text(fallback)) (default)").tag(Double?.none)
            ForEach(options, id: \.self) { Text("Every \(Self.text($0))").tag(Double?.some($0)) }
        }
    }

    private var options: [Double] {
        // An explicit value equal to the default still needs its own tag, or the picker shows nothing.
        var values = Self.choices.filter { $0 != fallback || $0 == every }
        if let every, !values.contains(every) { values.append(every); values.sort() }
        return values
    }

    static func text(_ seconds: Double) -> String {
        if seconds < 60 { return "\(seconds.formatted(.number.precision(.fractionLength(0...1)))) s" }
        if seconds < 3600 { return "\((seconds / 60).formatted(.number.precision(.fractionLength(0...1)))) min" }
        return "\((seconds / 3600).formatted(.number.precision(.fractionLength(0...1)))) h"
    }
}

/// Accent colours as swatches, not names.
struct AccentPicker: View {
    @Binding var accent: Accent?

    var body: some View {
        LabeledContent("Accent") {
            HStack(spacing: 6) {
                ForEach(Accent.allCases, id: \.self) { option in
                    let chosen = (accent ?? .blue) == option
                    Button { accent = option } label: {
                        Circle().fill(option.color.gradient)
                            .frame(width: 18, height: 18)
                            .overlay(Circle().strokeBorder(.primary.opacity(chosen ? 0.9 : 0), lineWidth: 2).padding(-3))
                            .padding(3)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(option.rawValue.capitalized)
                    .accessibilityLabel(option.rawValue.capitalized)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
        }
    }
}

/// What a pinned widget looks like in the menu bar.
struct PinPreview: View {
    let widget: Widget
    let sample: Sample?

    var body: some View {
        let look = Pins.look(widget, sample)
        HStack(spacing: 4) {
            Image(systemName: look.symbol).imageScale(.small).accessibilityHidden(true)
            if let mark = look.mark {
                Image(systemName: mark).foregroundStyle(look.markColor.map(AnyShapeStyle.init) ?? AnyShapeStyle(.primary)).imageScale(.small)
                    .accessibilityLabel(look.said ?? "")
            }
            Text(look.text).monospacedDigit().foregroundStyle(look.dimmed ? .secondary : .primary)
        }
        .font(.callout)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// Templates that can't be read, and newer versions of templates you edited (kept aside, never applied for you).
struct TemplateNotes: View {
    let model: AppModel

    var body: some View {
        if !model.templateProblems.isEmpty || !model.templateUpdates.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(model.templateProblems, id: \.file) { broken in
                    ProblemLine(text: "Template \(broken.file) can't be used: \(broken.problem)")
                }
                ForEach(model.templateUpdates) { update in
                    HStack {
                        Label("A newer “\(update.title)” template is available. Yours has your edits, so it was kept.",
                              systemImage: "arrow.down.circle")
                            .font(.callout)
                        Spacer()
                        Button("Compare in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([update.installed, update.available])
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
    }
}
