import EkibenCore
import SwiftUI

/// The Ekiben window: a sidebar like System Settings, with your widgets, the inbox, the library and settings.
struct MainView: View {
    let model: AppModel
    @Bindable var nav: Navigation

    var body: some View {
        NavigationSplitView {
            List(selection: sidebarSelection) {
                Section {
                    // Badges read card state in their own views, so a sample redraws a badge, not the window.
                    SidebarBadge(title: "Widgets", symbol: "square.grid.2x2") { model.widgets.filter { model.needsUser($0) }.count }
                        .tag(Navigation.Destination.widgets)
                    SidebarBadge(title: "Inbox", symbol: "tray") { model.unreadCount }
                        .tag(Navigation.Destination.inbox)
                    row("Add Widget", "plus.square.on.square", .add(nil))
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

    /// The library's category is a filter inside Add Widget, so any category selects the one Add Widget row.
    private var sidebarSelection: Binding<Navigation.Destination?> {
        Binding(get: {
            if case .add = nav.destination { return .add(nil) }
            return nav.destination
        }, set: { new in
            if case .add = new, case .add = nav.destination { return }
            if let new { nav.destination = new }
        })
    }

    private func row(_ title: String, _ symbol: String, _ destination: Navigation.Destination, badge: Int = 0) -> some View {
        Label(title, systemImage: symbol)
            .badge(badge)
            .tag(destination)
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
            AgentsPage(model: model, nav: nav).navigationTitle("Agents")
        }
    }
}

/// A sidebar row whose badge count is read inside its own body.
private struct SidebarBadge: View {
    let title: String
    let symbol: String
    let count: () -> Int

    var body: some View { Label(title, systemImage: symbol).badge(count()) }
}

/// Every widget at full size, as a dashboard. Select one to edit it or see how its last update went, beside it.
struct WidgetsPage: View {
    let model: AppModel
    @Bindable var nav: Navigation

    @Bindable private var groups = GroupPrefs.shared
    /// The card with keyboard focus: Tab reaches the cards, arrows move between them, Return or Space selects.
    @FocusState private var focusedCard: String?
    @State private var gridWidth: CGFloat = 0
    private let spacing: CGFloat = 14
    /// The page stops growing here: past it, a value and its details drift apart.
    private nonisolated static let maxWidth: CGFloat = 1000

    /// The card a summary link just pointed at: outlined for a moment.
    @State private var flashed: String?

    private func tile(_ widget: Widget, half: Bool, shared: Bool) -> some View {
        WidgetCard(model: model, card: model.card(widget),
                   highlighted: widget.id == nav.selectedWidget || widget.id == flashed, half: half, shared: shared)
            .id(widget.id)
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
                guard let next = Bento.move(from: widget.id, step, in: visibleRows) else { return .ignored }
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

    /// Three columns at window size, fewer when the inspector leaves less room.
    private var columns: Int { Bento.columns(width: gridWidth, spacing: spacing) }

    private func rows(_ section: WidgetSection) -> [[Bento.Cell]] {
        // Measured against the grid's own half cell, never a drawn card, so a card's size can't feed back into the grid.
        let half = Bento.halfWidth(width: gridWidth, columns: columns, spacing: spacing)
        return Bento.rows(section.widgets.map { ($0.id, CardWidth.of($0, model.card($0).sample, halfWidth: half)) }, columns: columns)
    }

    /// The rows on screen, group after group, for the arrow keys.
    private var visibleRows: [[Bento.Cell]] {
        WidgetSection.make(model.widgets)
            .filter { section in section.name.map { !groups.collapsed.contains($0) } ?? true }
            .flatMap(rows)
    }

    /// A summary link: opens the card's group if collapsed, scrolls to the card, focuses and outlines it for a moment.
    private func jump(to id: String, _ proxy: ScrollViewProxy) {
        let sections = WidgetSection.make(model.widgets).map { (name: $0.name, ids: $0.widgets.map(\.id)) }
        if let name = Summary.groupToOpen(for: id, in: sections, collapsed: groups.collapsed) {
            withAnimation(.snappy(duration: 0.2)) { _ = groups.collapsed.remove(name) }
        }
        Task { @MainActor in
            withAnimation(.snappy(duration: 0.3)) { proxy.scrollTo(id, anchor: .center) }
            focusedCard = id
            flashed = id
            try? await Task.sleep(for: .seconds(1.5))
            if flashed == id { flashed = nil }
        }
    }

    private var selected: Widget? { model.widgets.first { $0.id == nav.selectedWidget } }

    var body: some View {
        Group {
            if model.widgets.isEmpty {
                ContentUnavailableView {
                    Label("No Widgets Yet", systemImage: "square.grid.2x2")
                } description: {
                    Text("Add a widget for a stock price, a YouTube channel, your GitHub issues or this Mac.")
                } actions: {
                    Button("Add a Widget") { nav.destination = .add(nil) }.systemButton(prominent: true)
                }
            } else {
                ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        LiveSummary(model: model, hiding: [], subtitle: true) { jump(to: $0, proxy) }
                        ForEach(WidgetSection.make(model.widgets)) { section in
                            if let name = section.name {
                                GroupHeader(model: model, section: section, collapsed: groups.collapsed.contains(name)) {
                                    withAnimation(.snappy(duration: 0.2)) { groups.toggle(name) }
                                }
                            }
                            if section.name.map({ !groups.collapsed.contains($0) }) ?? true {
                                let rows = rows(section)
                                BentoGrid(rows: rows, columns: columns, spacing: spacing) { id in
                                    if let widget = section.widgets.first(where: { $0.id == id }) {
                                        tile(widget, half: Bento.isHalf(id, in: rows, columns: columns), shared: Bento.sharesRow(id, in: rows))
                                    }
                                }
                            }
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: Self.maxWidth)
                    .frame(maxWidth: .infinity)
                }
                // Only the column count comes from this width; the rows split whatever width they are offered.
                .onGeometryChange(for: CGFloat.self) { min($0.size.width, Self.maxWidth) - 40 } action: { gridWidth = $0 }
                }
                .modifier(OfferedSizeModifier())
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

/// The arrow keys on the dashboard (`Bento.move` decides where they lead).
enum CardGrid {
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
}

extension AppModel {
    /// Owner-filtered attention: the same policy the summary, group badges and widget edges use.
    func needsUser(_ widget: Widget) -> Bool { alert(widget) != nil }

    func alert(_ widget: Widget) -> CardAlert? { alert(widget, in: state) }

    func alert(_ widget: Widget, in state: Engine.State) -> CardAlert? {
        WidgetPresentation(sample: state.sample(widget.id), paused: widget.isPaused, alerts: widget.alertLevel).alert
    }
}
