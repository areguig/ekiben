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
    /// The card with keyboard focus: Tab reaches the cards, arrows move between them, Return or Space selects.
    @FocusState private var focusedCard: String?
    @State private var gridWidth: CGFloat = 0

    private func tile(_ widget: Widget) -> some View {
        WidgetCard(model: model, widget: widget, sample: model.state.sample(widget.id), highlighted: widget.id == nav.selectedWidget)
            .overlay(alignment: .topTrailing) {
                if nav.drafts[widget.id] != nil {
                    Text("Edited").font(.caption2.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.orange.opacity(0.2), in: Capsule()).padding(8)
                        .help("Unsaved changes")
                }
            }
            .focusable()
            .focused($focusedCard, equals: widget.id)
            .onKeyPress(keys: [.return, .space]) { _ in
                nav.selectedWidget = widget.id
                return .handled
            }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                guard let step = CardGrid.Step(press.key) else { return .ignored }
                guard let next = CardGrid.move(from: widget.id, step, in: visibleSections, columns: columns) else { return .ignored }
                focusedCard = next
                return .handled
            }
            .onTapGesture {
                nav.selectedWidget = widget.id
                focusedCard = widget.id
            }
            .accessibilityAddTraits(widget.id == nav.selectedWidget ? .isSelected : [])
            .accessibilityAction(named: "Select") { nav.selectedWidget = widget.id }
    }

    /// The ids of the cards on screen, by group, in the order they are drawn.
    private var visibleSections: [[String]] {
        WidgetSection.make(model.widgets)
            .filter { section in section.name.map { !groups.collapsed.contains($0) } ?? true }
            .map { $0.widgets.map(\.id) }
    }

    /// Columns of the adaptive grid below at its current width.
    private var columns: Int { CardGrid.columns(width: gridWidth) }

    private var selected: Widget? { model.widgets.first { $0.id == nav.selectedWidget } }

    var body: some View {
        Group {
            if model.widgets.isEmpty {
                ContentUnavailableView {
                    Label("No Widgets Yet", systemImage: "square.grid.2x2")
                } description: {
                    Text("Add a card for a stock price, a YouTube channel, your GitHub issues or this Mac.")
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
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: CardGrid.minimum, maximum: 440), spacing: CardGrid.spacing, alignment: .top)],
                                          alignment: .leading, spacing: 14) {
                                    ForEach(section.widgets) { widget in tile(widget) }
                                }
                            }
                        }
                    }
                    .padding(20)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width - 40 } action: { gridWidth = $0 }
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

/// Arrow-key movement over the dashboard's grids: one grid per group, filled row by row.
enum CardGrid {
    static let minimum: CGFloat = 300
    static let spacing: CGFloat = 14

    enum Step {
        case left, right, up, down

        init?(_ key: KeyEquivalent) {
            switch key {
            case .leftArrow: self = .left
            case .rightArrow: self = .right
            case .upArrow: self = .up
            case .downArrow: self = .down
            default: return nil
            }
        }
    }

    /// How many columns `GridItem.adaptive(minimum:)` fits in `width`.
    static func columns(width: CGFloat) -> Int { max(1, Int((width + spacing) / (minimum + spacing))) }

    /// The card an arrow leads to, or nil at the edge. Left and right run through every card in order; up and down
    /// keep the column within a group and step to the nearest card of the group above or below.
    static func move(from id: String, _ step: Step, in sections: [[String]], columns: Int) -> String? {
        guard let s = sections.firstIndex(where: { $0.contains(id) }), let i = sections[s].firstIndex(of: id) else { return nil }
        let all = sections.flatMap { $0 }
        let columns = max(1, columns)
        switch step {
        case .left, .right:
            guard let at = all.firstIndex(of: id) else { return nil }
            let to = at + (step == .left ? -1 : 1)
            return all.indices.contains(to) ? all[to] : nil
        case .up:
            if i >= columns { return sections[s][i - columns] }
            guard s > 0 else { return nil }
            let above = sections[s - 1]
            let lastRow = (above.count - 1) / columns * columns
            return above[min(lastRow + i % columns, above.count - 1)]
        case .down:
            if i + columns < sections[s].count { return sections[s][i + columns] }
            // A shorter last row: drop to its last card rather than skip the group's tail.
            if i / columns < (sections[s].count - 1) / columns { return sections[s].last }
            guard s + 1 < sections.count else { return nil }
            let below = sections[s + 1]
            return below[min(i % columns, below.count - 1)]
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
