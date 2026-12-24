import EkibenCore
import SwiftUI

/// One widget's editor: the everyday options as a form, everything else as its JSON, checked as you type.
struct EditView: View {
    let model: AppModel
    let nav: Navigation
    let id: String

    var body: some View {
        if let widget = model.widgets.first(where: { $0.id == id }) {
            // A new identity per saved version, so a save or an outside change starts the form afresh.
            WidgetEditor(model: model, nav: nav, original: widget).id("\(widget.id)\(EditView.encodeKey(widget))")
        } else {
            ContentUnavailableView("No Widget", systemImage: "square.dashed", description: Text("It was removed or renamed."))
        }
    }
}

extension EditView {
    static func encodeKey(_ widget: Widget) -> Int { WidgetEditor.encode(widget).hashValue }
}

struct WidgetEditor: View {
    let model: AppModel
    let nav: Navigation
    let original: Widget
    @State private var widget: Widget
    @State private var json = ""
    @State private var jsonProblem: String?
    @State private var problem: String?
    @State private var advanced = false

    init(model: AppModel, nav: Navigation, original: Widget) {
        self.model = model
        self.nav = nav
        self.original = original
        // Unsaved edits made earlier come back when you return to this widget.
        let draft = nav.drafts[original.id]
        _widget = State(initialValue: draft?.widget ?? original)
        _json = State(initialValue: draft?.json ?? Self.encode(original))
        // JSON left invalid stays visible, with its problem, when you come back: checked as fully as while typing.
        if let draft, let problem = Self.check(draft.json, id: original.id).problem {
            _jsonProblem = State(initialValue: problem)
            _advanced = State(initialValue: true)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Title", text: $widget.title)
                    LabeledContent("Icon") {
                        HStack {
                            TextField("Icon", text: iconBinding, prompt: Text("SF Symbol name, e.g. thermometer.medium"))
                                .labelsHidden()
                            Image(systemName: widget.icon ?? "square.grid.2x2").foregroundStyle(widget.tint).frame(width: 20)
                        }
                    }
                    AccentPicker(accent: $widget.accent)
                    LabeledContent("Group") {
                        HStack {
                            TextField("Group", text: groupBinding, prompt: Text("None")).labelsHidden()
                            if !groupNames.isEmpty {
                                Menu {
                                    ForEach(groupNames, id: \.self) { name in
                                        Button(name) { widget.group = name }
                                    }
                                } label: { Image(systemName: "chevron.down") }
                                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            }
                        }
                    }
                    Picker("Size", selection: sizeBinding) {
                        Text("Automatic").tag(WidgetSize.auto)
                        Text("Small").tag(WidgetSize.small)
                        Text("Wide").tag(WidgetSize.wide)
                    }
                    .pickerStyle(.segmented)
                    .help("Automatic takes half the row unless the card needs more room. Small shows only its value and one line. Wide takes the whole row.")
                } header: {
                    Text("Widget")
                }

                Section {
                    if case .push = widget.source {
                        LabeledContent("Updates") { Text("Pushed by agents and scripts").foregroundStyle(.secondary) }
                    } else {
                        RefreshPicker(every: $widget.every, fallback: 10)
                        Toggle("Paused", isOn: flag(\.paused, default: false))
                    }
                    Picker("Mark as stale after", selection: $widget.staleAfter) {
                        Text("Automatic").tag(Double?.none)
                        ForEach(staleChoices, id: \.self) { Text(TimeText.interval($0)).tag(Double?.some($0)) }
                    }
                } header: {
                    Text("Updates")
                } footer: {
                    Text("A stale widget shows its age so you never mistake old data for live data.").settingsFooter()
                }

                Section {
                    Picker("Alert me", selection: Binding(
                        get: { widget.alertLevel }, set: { widget.alerts = $0 == .all ? nil : $0 })) {
                        Text("Errors and warnings (default)").tag(AlertLevel.all)
                        Text("Errors only").tag(AlertLevel.errors)
                        Text("Never").tag(AlertLevel.never)
                    }
                    Toggle("Pin to menu bar", isOn: flag(\.pinned, default: false))
                    PinValuePicker(selection: $widget.pinShows,
                                   output: model.state.sample(widget.id)?.output ?? model.state.lastGood[widget.id])
                        .disabled(widget.pinned != true)
                    Toggle("Send notifications", isOn: flag(\.notify, default: true))
                        .disabled(!(model.settings.notificationsEnabled ?? false))
                    if !(model.settings.notificationsEnabled ?? false) {
                        // The card keeps its own choice; it just can't apply while notifications are off for Ekiben.
                        HStack(spacing: 6) {
                            Text("Notifications are off in General.").foregroundStyle(.secondary)
                            Button("Turn On Notifications…") { Windows.shared.show(.settings(.general)) }
                                .buttonStyle(.link)
                        }
                        .font(.callout)
                    }
                } header: {
                    Text("Attention")
                } footer: {
                    Text("Only statuses reported by the script can be quieted. Approval and execution problems still need you.").settingsFooter()
                }

                Section {
                    Toggle("Show script warnings", isOn: flag(\.showWarnings, default: false))
                } header: {
                    Text("Script Warnings")
                } footer: {
                    Text("Show shortening notes in Details. Copied reports and agent replies always include them.").settingsFooter()
                }

                Section {
                    Toggle("Readable by agents", isOn: agentsBinding)
                } header: {
                    Text("Agents")
                } footer: {
                    Text("Agents connected to Ekiben can read what this widget shows. Its text is passed as untrusted data. Only you can change this.").settingsFooter()
                }

                Section {
                    LabeledContent("Source") { Text(Self.describe(widget.source)).textSelection(.enabled).lineLimit(3) }
                    if let actions = widget.actions, !actions.isEmpty {
                        LabeledContent("Buttons") { Text(actions.map(\.label).joined(separator: ", ")) }
                    }
                    DisclosureGroup("Edit as JSON", isExpanded: $advanced) {
                        TextEditor(text: $json)
                            .font(.system(.callout, design: .monospaced))
                            .frame(minHeight: 180)
                            .scrollContentBackground(.hidden)
                            .autocorrectionDisabled()
                        if let jsonProblem {
                            Label(jsonProblem, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                        } else {
                            Label("Valid", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
                        }
                    }
                } header: {
                    Text("Source")
                } footer: {
                    Text("Changing a command asks for your approval again.").settingsFooter()
                }

                Section {
                    WidgetCard(model: model, widget: widget, sample: model.state.sample(original.id), interactive: false)
                } header: {
                    Text("Preview")
                } footer: {
                    if widget.source != original.source { Text("Shows the current data; the new source is read once you save.").settingsFooter() }
                }

                if let problem { Text(problem).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Button("Remove Widget", role: .destructive) {
                    nav.drafts[original.id] = nil
                    nav.selectedWidget = nil
                    model.remove(original)
                }
                Button("Show File") { model.reveal(original) }
                Spacer()
                Button("Revert") { widget = original; json = Self.encode(original); jsonProblem = nil; nav.drafts[original.id] = nil }
                    .disabled(widget == original && json == Self.encode(original))
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(widget == original || jsonProblem != nil || !widget.problems().isEmpty)
            }
            .controlSize(.large)
            .padding(14)
            .background(.bar)
        }
        .onChange(of: widget) { _, new in
            if (try? Self.decode(json)) != new { json = Self.encode(new) }
            keepDraft()
        }
        .onChange(of: json) { _, text in
            defer { keepDraft() }
            let (parsed, problem) = Self.check(text, id: original.id)
            jsonProblem = problem
            if let parsed, problem == nil, parsed != widget { widget = parsed }
        }
    }

    /// Common thresholds, plus the widget's own value when it is something else, so it always shows.
    private var staleChoices: [Double] {
        var values: [Double] = [60, 300, 900, 3600, 86400]
        if let current = widget.staleAfter, !values.contains(current) { values.append(current); values.sort() }
        return values
    }

    private var iconBinding: Binding<String> {
        Binding(get: { widget.icon ?? "" }, set: { widget.icon = $0.isEmpty ? nil : $0 })
    }

    private var groupNames: [String] { Array(Set(model.widgets.compactMap(\.group))).sorted() }

    /// Automatic is stored as no size, so files only say it when the owner picked one.
    private var sizeBinding: Binding<WidgetSize> {
        Binding(get: { widget.size ?? .auto }, set: { widget.size = $0 == .auto ? nil : $0 })
    }

    private var groupBinding: Binding<String> {
        Binding(get: { widget.group ?? "" }, set: { text in
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            widget.group = trimmed.isEmpty ? nil : String(trimmed.prefix(30))
        })
    }

    private var agentsBinding: Binding<Bool> {
        Binding(get: { widget.sharedWithAgents }, set: { on in
            var isSystem = false
            if case .system = widget.source { isSystem = true }
            widget.agents = on == isSystem ? nil : on
        })
    }

    private func flag(_ key: WritableKeyPath<Widget, Bool?>, default value: Bool) -> Binding<Bool> {
        Binding(get: { widget[keyPath: key] ?? value }, set: { widget[keyPath: key] = $0 == value ? nil : $0 })
    }

    /// Unsaved work, including JSON that doesn't parse yet, survives moving to another page.
    private func keepDraft() {
        let clean = widget == original && json == Self.encode(original)
        nav.drafts[original.id] = clean ? nil : EditorDraft(widget: widget, json: json)
    }

    private func save() {
        problem = model.update(widget)
        if problem == nil { nav.drafts[original.id] = nil }
    }

    /// The widget the JSON describes and its first problem: unreadable JSON, a schema problem, or a changed id.
    static func check(_ text: String, id: String) -> (widget: Widget?, problem: String?) {
        do {
            let parsed = try decode(text)
            var problems = parsed.problems()
            if parsed.id != id {
                problems.insert("id: stays \"\(id)\" here; to rename, duplicate the widget and remove this one", at: 0)
            }
            return (parsed, problems.first)
        } catch {
            return (nil, WidgetStore.describe(error))
        }
    }

    static func encode(_ widget: Widget) -> String {
        (try? WidgetStore.encoder.encode(widget)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    static func decode(_ text: String) throws -> Widget {
        try JSONDecoder().decode(Widget.self, from: Data(text.utf8))
    }

    static func describe(_ source: Source) -> String {
        switch source {
        case let .command(argv, _): "Runs \(argv.joined(separator: " "))"
        case let .http(url, _): "Reads \(url)"
        case .push: "Pushed by agents (set_state) and scripts (POST /state)"
        case let .system(metric): "Built in: \(metric)"
        case let .openai(url): "Model server at \(url)"
        case .claude: "Built in: Claude Code sessions"
        case let .weather(city): "The weather in \(city), from Open-Meteo.com"
        case let .calendar(show, calendars):
            (show == .events ? "Events from " : "Reminders from ") + (calendars?.joined(separator: ", ") ?? "every \(show == .events ? "calendar" : "list")")
        }
    }
}

/// The labels are the source's own words; a vanished label uses Automatic until it returns.
struct PinValuePicker: View {
    @Binding var selection: String?
    let output: Output?

    private var labels: [String] { output.map(PinValues.labels) ?? [] }

    var body: some View {
        Picker("Show", selection: $selection) {
            Text("Automatic").tag(String?.none)
            ForEach(labels, id: \.self) { Text($0).tag(String?.some($0)) }
            if let selection, !labels.contains(selection) {
                Text("Automatic (value unavailable)").tag(String?.some(selection))
            }
        }
        .help("Automatic uses the script's pin, then the value needing attention most, then its main value or state. Missing labels use Automatic.")
    }
}
