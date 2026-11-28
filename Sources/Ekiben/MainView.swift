import EkibenCore
import SwiftUI

/// The Ekiben window: a sidebar like System Settings, with your widgets, the inbox, the library and settings.
struct MainView: View {
    let model: AppModel
    @Bindable var nav: Navigation

    var body: some View {
        NavigationSplitView {
            List(selection: $nav.destination) {
                Section {
                    row("Widgets", "square.grid.2x2", .widgets, badge: attentionCount)
                    row("Inbox", "tray", .inbox, badge: model.state.unreadCount)
                }
                Section("Add Widget") {
                    row("All Widgets", "plus.square.on.square", .add(nil))
                    ForEach(LibraryView.categories(model.presets), id: \.self) { category in
                        row(category, LibraryView.icon(category, in: model.presets), .add(category))
                    }
                }
                Section("Settings") {
                    row("General", "gearshape", .general)
                    row("Keys", "key", .keys)
                    row("Agents", "sparkles", .agents)
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
        } detail: {
            detail
        }
    }

    private func row(_ title: String, _ symbol: String, _ destination: Navigation.Destination, badge: Int = 0) -> some View {
        Label(title, systemImage: symbol)
            .badge(badge)
            .tag(destination)
    }

    private var attentionCount: Int {
        model.widgets.filter { model.needsUser($0) }.count
    }

    @ViewBuilder private var detail: some View {
        switch nav.destination {
        case .widgets:
            WidgetsPage(model: model, nav: nav).navigationTitle("Widgets")
        case .inbox:
            InboxView(model: model, focus: nav.inboxFocus).navigationTitle("Inbox")
        case let .add(category):
            LibraryView(model: model, nav: nav).navigationTitle(category ?? "Add Widget")
        case .general:
            GeneralPage(model: model).navigationTitle("General")
        case .keys:
            CredentialsPage(model: model).navigationTitle("Keys")
        case .agents:
            AgentsPage(model: model).navigationTitle("Agents")
        }
    }
}

/// Every widget at full size, as a dashboard. Select one to edit it or see how its last update went, beside it.
struct WidgetsPage: View {
    let model: AppModel
    @Bindable var nav: Navigation

    @Bindable private var groups = GroupPrefs.shared

    private func tile(_ widget: Widget) -> some View {
        WidgetCard(model: model, widget: widget, sample: model.state.sample(widget.id), highlighted: widget.id == nav.selectedWidget)
            .overlay(alignment: .topTrailing) {
                if nav.drafts[widget.id] != nil {
                    Text("Edited").font(.caption2.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.orange.opacity(0.2), in: Capsule()).padding(8)
                        .help("Unsaved changes")
                }
            }
            .onTapGesture { nav.selectedWidget = widget.id }
            .accessibilityAction(named: "Select") { nav.selectedWidget = widget.id }
    }

    private var selected: Widget? { model.widgets.first { $0.id == nav.selectedWidget } }

    var body: some View {
        Group {
            if model.widgets.isEmpty {
                ContentUnavailableView {
                    Label("No Widgets Yet", systemImage: "square.grid.2x2")
                } description: {
                    Text("Pick a ready-made one, or ask your agent to build the card you need.")
                } actions: {
                    Button("Add a Widget") { nav.destination = .add(nil) }.systemButton(prominent: true)
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(WidgetSection.make(model.widgets)) { section in
                            if let name = section.name {
                                GroupHeader(model: model, section: section, collapsed: groups.collapsed.contains(name)) {
                                    withAnimation(.snappy(duration: 0.2)) { groups.toggle(name) }
                                }
                            }
                            if section.name.map({ !groups.collapsed.contains($0) }) ?? true {
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300, maximum: 440), spacing: 14, alignment: .top)],
                                          alignment: .leading, spacing: 14) {
                                    ForEach(section.widgets) { widget in tile(widget) }
                                }
                            }
                        }
                    }
                    .padding(20)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .toolbar {
            Button("Add Widget", systemImage: "plus") { nav.destination = .add(nil) }
            Button("Refresh All", systemImage: "arrow.clockwise") { model.widgets.forEach(model.refresh) }
        }
        .inspector(isPresented: Binding(get: { selected != nil }, set: { if !$0 { nav.selectedWidget = nil } })) {
            if let widget = selected {
                VStack(spacing: 0) {
                    Picker("Show", selection: $nav.pane) {
                        ForEach(Navigation.Pane.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .padding(10)
                    switch nav.pane {
                    case .edit: EditView(model: model, nav: nav, id: widget.id)
                    case .details: DetailsView(model: model, id: widget.id)
                    }
                }
                .inspectorColumnWidth(min: 400, ideal: 460, max: 600)
            }
        }
    }
}

extension AppModel {
    /// A card that needs a look: approval, broken output, a failed run, or an error status.
    func needsUser(_ widget: Widget) -> Bool {
        switch state.sample(widget.id) {
        case .needsApproval?, .schemaError?, .failed?: true
        case let .output(out)?: out.status == .error
        default: false
        }
    }
}
