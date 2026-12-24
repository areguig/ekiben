import AppKit
import EkibenCore
import SwiftUI

/// What the menu bar item opens: every widget's card. An agent's answer shows under them while there is one (after
/// "Ask Agent to Fix", say); asking an agent to build a card lives in Add Widget.
struct PanelView: View {
    let model: AppModel
    var layout = PanelLayout()
    @AppStorage("compactCards") private var compact = false
    @State private var contentHeight: CGFloat = 0
    /// Everything but the cards: header, banners and an agent's answer.
    @State private var chromeHeight: CGFloat = 200
    @State private var totalHeight: CGFloat = 0
    @State private var cardsHeight: CGFloat = 0
    @State private var dropTarget: String?
    /// Where each card sits in the scrolled content, to end the panel on a whole row.
    @State private var cardFrames: [PanelOverflow.Place: CGRect] = [:]
    /// The cards not wholly in view; updated only when that set changes, not on every scrolled point.
    @State private var below: [String] = []
    @State private var scrollMemo = ScrollMemo()
    @Bindable private var groups = GroupPrefs.shared
    /// The undo banner shows for a few seconds after each change; ⌘Z keeps working after it hides.
    @State private var bannerShown: String?
    /// The card a summary link just pointed at: outlined for a moment.
    @State private var flashed: String?
    /// The card the arrow keys start from. The first card takes focus when the panel opens, but shows its ring only once
    /// an arrow key is pressed, as a menu highlights nothing until you do.
    @FocusState private var focusedCard: String?
    @State private var showsFocus = false
    /// Which agents this Mac has, looked up only while the first-run box shows.
    @State private var checks: AgentChecks?

    var body: some View {
        ScrollViewReader { proxy in
            panel(proxy)
        }
        .environment(\.onScreen, layout.onScreen)
    }

    private func panel(_ proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            UpdateNotice(model: model)
            if model.packing { PackingTitle(started: !model.widgets.isEmpty, done: packed) }
            if !model.widgets.isEmpty, !(model.packing && onlyStarters) {
                LiveSummary(model: model, hiding: groups.hidden) { jump(to: $0, proxy) }
            }
            // Not while filling the box: it would push the next place away from under the pointer. ⌘Z still works.
            if let label = model.undoLabel, bannerShown == label, !model.packing { UndoBanner(label: label) { model.undo() } }
            if let problem = model.problem {
                ProblemLine(text: problem)
            }
            cards(proxy)
            if model.packing {
                HStack(spacing: 14) {
                    Button("All Widgets…") { Windows.shared.show(.library(nil)) }
                    if !model.widgets.isEmpty { Button(packed ? "Done" : "Hide the Empty Places") { model.hidePlaces() } }
                }
                .buttonStyle(.link).font(.callout)
                if let checks { AgentRow(model: model, checks: checks, showsAnswer: false) }
            }
            if model.asker.phase != .idle { AskAnswer(model: model) }
        }
        .padding(14)
        .frame(width: Metrics.panelWidth)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard note.object is PanelWindow else { return }
            showsFocus = false
            focusedCard = visibleRows.first?.first?.id
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { totalHeight = $0; chromeHeight = max(0, totalHeight - cardsHeight) }
        .animation(.snappy(duration: 0.25), value: model.widgets.map(\.id))
        .animation(.snappy(duration: 0.25), value: bannerShown)
        .animation(.snappy(duration: 0.25), value: model.packing)
        // Again each time the panel opens: an agent may have been installed or connected since.
        .task(id: model.packing && layout.onScreen) {
            guard model.packing, layout.onScreen else { return }
            // The box was filled the last time: from now on it is an ordinary panel.
            if packed { model.hidePlaces(); return }
            let checks = checks ?? AgentChecks(model: model)
            self.checks = checks
            await checks.checkAll()
        }
        .task(id: model.undoLabel) {
            bannerShown = model.undoLabel
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { bannerShown = nil }
        }
        .background {
            // Keyboard shortcuts while the panel is key.
            Group {
                Button("Settings") { Windows.shared.show(.settings(nil)) }.keyboardShortcut(",")
                Button("Add Widget") { Windows.shared.show(.library(nil)) }.keyboardShortcut("n")
                Button("Refresh All") { model.widgets.forEach(model.refresh) }.keyboardShortcut("r")
                Button("Undo") { model.undo() }.keyboardShortcut("z").disabled(model.undoLabel == nil)
                Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
            .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("Ekiben").font(.system(size: 15, weight: .bold))
            if let marker = model.instanceIdentity.panelLabel {
                Text(marker).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .help(model.instanceIdentity.description)
                    .accessibilityLabel(model.instanceIdentity.description)
            }
            Spacer()
            if model.unreadCount > 0 {
                Button { Windows.shared.show(.inbox(nil)) } label: {
                    Label("\(model.unreadCount) new", systemImage: "tray.full").font(.caption.weight(.medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                .help("Open the inbox")
                .accessibilityLabel("\(model.unreadCount) new in Inbox")
            }
            IconButton(title: "Add a widget (⌘N)", symbol: "plus") { Windows.shared.show(.library(nil)) }
            Menu {
                Toggle("Compact Widgets", isOn: $compact)
                GroupFilterMenu(model: model)
                Button("Refresh All") { model.widgets.forEach(model.refresh) }
                Divider()
                // Not here: Inbox (the header's "new" button and the window's sidebar) and the widgets folder (General).
                Button("Open Ekiben") { Windows.shared.show(.widgets) }
                Button("Settings…") { Windows.shared.show(.settings(nil)) }
                Divider()
                Button("Quit Ekiben") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
                    .frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More")
            .accessibilityLabel("More")
        }
    }

    /// A summary link: opens the card's group if it is collapsed, scrolls to the card and outlines it for a moment.
    private func jump(to id: String, _ proxy: ScrollViewProxy) {
        let sections = WidgetSection.make(model.widgets, hiding: groups.hidden).map { (name: $0.name, ids: $0.widgets.map(\.id)) }
        if let name = Summary.groupToOpen(for: id, in: sections, collapsed: groups.collapsed) {
            withAnimation(.snappy(duration: 0.2)) { _ = groups.collapsed.remove(name) }
        }
        Task { @MainActor in
            withAnimation(.snappy(duration: 0.3)) { proxy.scrollTo(id, anchor: .center) }
            flashed = id
            try? await Task.sleep(for: .seconds(1.5))
            if flashed == id { flashed = nil }
        }
    }

    /// The cards' share of the screen: never past the Dock, whatever the answer below them takes.
    private var budget: CGFloat { max(160, min(Metrics.panelMaxHeight, layout.available - chromeHeight)) }

    /// Dragging a card onto another puts it in that card's place.
    private func drop(_ id: String?, on target: Widget) -> Bool {
        dropTarget = nil
        let ids = model.widgets.map(\.id)
        guard let id, let from = ids.firstIndex(of: id), let to = ids.firstIndex(of: target.id), from != to,
              let widget = model.widgets.first(where: { $0.id == id }) else { return false }
        model.move(widget, by: to - from)
        return true
    }

    private func card(_ widget: Widget, place: PanelOverflow.Place, half: Bool, shared: Bool, proxy: ScrollViewProxy) -> some View {
        WidgetCard(model: model, card: model.card(widget), compact: compact,
                   highlighted: model.asker.touched.contains(widget.id) || dropTarget == widget.id || flashed == widget.id
                       || (showsFocus && focusedCard == widget.id),
                   half: half, shared: shared)
            .id(widget.id)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PanelOverflow.space)) } action: { cardFrames[place] = $0 }
            .focusable()
            .focused($focusedCard, equals: widget.id)
            .focusEffectDisabled()
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return]) { press in
                switch PanelKeys.outcome(press.key, from: widget.id, showsFocus: showsFocus, rows: visibleRows) {
                case .showFocus: showsFocus = true
                case let .move(id): focusedCard = id
                    withAnimation(.snappy(duration: 0.2)) { proxy.scrollTo(id) }
                case let .open(id): Windows.shared.show(.details(id))
                case .ignored: return .ignored
                }
                return .handled
            }
            // A focused card would keep Escape from the panel, which closes on it like a menu.
            .onExitCommand { NSApp.keyWindow?.cancelOperation(nil) }
            .transition(.opacity.combined(with: .scale(scale: 0.97)))
            .draggable(widget.id) {
                Label(widget.title, systemImage: widget.symbol).padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .dropDestination(for: String.self) { ids, _ in
                drop(ids.first, on: widget)
            } isTargeted: { over in
                if over { dropTarget = widget.id } else if dropTarget == widget.id { dropTarget = nil }
            }
    }

    /// The rows on screen, group after group, for the arrow keys: the same layout `cards` draws.
    private var visibleRows: [[Bento.Cell]] {
        // Empty places are buttons of their own.
        visibleSections.flatMap(rows).map { $0.filter { Starter(place: $0.id) == nil } }.filter { !$0.isEmpty }
    }

    /// The groups, with one for ungrouped cards whenever empty places need it.
    private var sections: [WidgetSection] {
        let sections = WidgetSection.make(model.widgets, hiding: groups.hidden)
        let needed = model.packing && sections.first.map { $0.name != nil } ?? true
        return needed ? [WidgetSection(name: nil, widgets: [])] + sections : sections
    }

    private var offered: [Starter] {
        if model.widgets.contains(where: { $0.preset == Starter.claude.rawValue }) { return Starter.offered(claudeInstalled: true) }
        if model.widgets.contains(where: { $0.preset == Starter.reminders.rawValue }) { return Starter.offered(claudeInstalled: false) }
        let standing = checks?.standing(.claude) ?? .checking
        return Starter.offered(claudeInstalled: standing == .checking ? nil : standing != .notInstalled)
    }

    /// Every place offered holds its widget.
    private var packed: Bool {
        offered.count == 4 && offered.allSatisfy { starter in model.widgets.contains { $0.preset == starter.rawValue } }
    }

    private var onlyStarters: Bool { model.widgets.allSatisfy { $0.preset.flatMap { Starter(rawValue: $0) } != nil } }

    private var visibleSections: [WidgetSection] {
        sections
            .filter { section in section.name.map { !groups.collapsed.contains($0) } ?? true }
    }

    private func rows(_ section: WidgetSection) -> [[Bento.Cell]] {
        // The panel's width is fixed: its cards area is the panel less its padding.
        let half = Bento.halfWidth(width: Metrics.panelWidth - 28, columns: 2, spacing: compact ? 6 : Bento.spacing)
        let ids = section.name == nil && model.packing ? Starter.fill(section.widgets, among: model.widgets, with: offered) : section.widgets.map(\.id)
        return Bento.rows(ids.compactMap { id in
            if let starter = Starter(place: id) { return (id, starter.width) }
            return section.widgets.first { $0.id == id }.map { (id, CardWidth.of($0, model.card($0).sample, halfWidth: half)) }
        }, columns: 2)
    }

    /// Where the cards are now, in panel order. Frames of places no card holds any more (another row, a collapsed
    /// group) stay in `cardFrames` and are never read.
    private var places: [PanelOverflow.Place] {
        visibleSections.flatMap { section in rows(section).flatMap { row in row.map { place($0.id, in: [row], of: section) } } }
    }

    private func place(_ id: String, in rows: [[Bento.Cell]], of section: WidgetSection) -> PanelOverflow.Place {
        let row = rows.first { $0.contains { $0.id == id } }
        return .init(section: section.name, row: row?.first?.id ?? id, id: id)
    }

    private var fit: (height: CGFloat, overflows: Bool) {
        let bottoms = places.compactMap { cardFrames[$0]?.maxY }
        return PanelOverflow.height(content: contentHeight, budget: budget, bottoms: bottoms)
    }

    private func updateBelow() {
        let fit = fit
        let ids = fit.overflows
            ? PanelOverflow.hidden(places, frames: cardFrames, visibleBottom: scrollMemo.offset + fit.height).filter { Starter(place: $0) == nil } : []
        if ids != below { withAnimation(.snappy(duration: 0.25)) { below = ids } }
    }

    private func cards(_ proxy: ScrollViewProxy) -> some View {
        let fit = fit
        return VStack(spacing: 0) {
            scroller(proxy, height: fit.height)
            if !below.isEmpty {
                OverflowStrip(model: model, ids: below) { jump(to: $0, proxy) }
                    .transition(.opacity)
            }
        }
        // The strip belongs to the cards' share, so showing it doesn't shrink the budget it was reserved from.
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardsHeight = $0; chromeHeight = max(0, totalHeight - cardsHeight) }
        .onChange(of: cardFrames) { updateBelow() }
        .onChange(of: fit.height) { updateBelow() }
    }

    private func scroller(_ proxy: ScrollViewProxy, height: CGFloat) -> some View {
        ScrollView {
            VStack(spacing: compact ? 6 : 10) {
                ForEach(sections) { section in
                    if let name = section.name {
                        GroupHeader(model: model, section: section, collapsed: groups.collapsed.contains(name)) {
                            withAnimation(.snappy(duration: 0.2)) { groups.toggle(name) }
                        }
                    }
                    if section.name.map({ !groups.collapsed.contains($0) }) ?? true {
                        // Two columns: single values pack two to a row, rich cards and cards that need you take it.
                        let rows = rows(section)
                        BentoGrid(rows: rows, columns: 2, spacing: compact ? 6 : Bento.spacing) { id in
                            if let widget = section.widgets.first(where: { $0.id == id }) {
                                card(widget, place: place(id, in: rows, of: section), half: Bento.isHalf(id, in: rows, columns: 2), shared: Bento.sharesRow(id, in: rows), proxy: proxy)
                            } else if let starter = Starter(place: id) {
                                let spot = place(id, in: rows, of: section)
                                EmptyPlace(model: model, starter: starter)
                                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PanelOverflow.space)) } action: { cardFrames[spot] = $0 }
                                    .transition(.opacity)
                            }
                        }
                    }
                }
                if !groups.hidden.isEmpty {
                    Button("\(groups.hidden.count) group\(groups.hidden.count == 1 ? "" : "s") hidden · Show All") { groups.hidden = [] }
                        .buttonStyle(.link).font(.caption)
                }
                ForEach(model.broken, id: \.file) { broken in
                    VStack(alignment: .leading, spacing: 8) {
                        ProblemView(title: "\(broken.file) can't be read", lines: [broken.problem],
                                    symbol: "doc.badge.ellipsis", color: .red)
                        HStack {
                            if model.canAskAgent {
                                Button("Ask Agent to Fix") {
                                    model.ask("The Ekiben widget file \(broken.file) can't be read: \(broken.problem). Fix it.")
                                }
                            } else {
                                Button("Show File") { model.reveal(broken: broken.file) }
                                Button("Remove", role: .destructive) { model.removeBroken(broken.file) }
                            }
                        }
                        .controlSize(.small)
                    }
                    .card()
                }
            }
            .coordinateSpace(.named(PanelOverflow.space))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollIndicators(.never)
        .modifier(OfferedSizeModifier())
        .frame(height: height)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, offset in
            scrollMemo.offset = offset
            updateBelow()
        }
    }
}

/// The summary line on its own clock (5 s, so "out of date" counts change as time passes). It reads the whole engine
/// state in its own body, so a sample redraws this line and not the page around it. `subtitle` also says it as the
/// window's subtitle.
struct LiveSummary: View {
    let model: AppModel
    let hiding: Set<String>
    var subtitle = false
    let jump: (String) -> Void
    @Environment(\.onScreen) private var onScreen

    var body: some View {
        TimelineView(CardClock(ticksFrom: onScreen ? .distantPast : nil, staleAt: nil)) { context in
            let summary = model.summary(hiding: hiding, now: context.date)
            SummaryLine(summary: summary, jump: jump)
                .navigationSubtitle(subtitle ? summary.short : "")
        }
    }
}

/// "Removed CPU · Undo", for a few seconds after a change you might regret.
struct UndoBanner: View {
    let label: String
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.uturn.backward.circle.fill").foregroundStyle(.secondary)
            Text(label).font(.callout).lineLimit(1)
            Spacer()
            Button("Undo", action: undo).controlSize(.small).systemButton()
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

/// "Ask": one request to the agent, its progress, its full answer, what it changed and a way back.
struct AskBox: View {
    let model: AppModel
    let prompt: String
    var showsAnswer = true
    @State private var request = ""
    @State private var recall: Int?
    @State private var draft = ""
    @FocusState private var focused: Bool

    private var asker: Asker { model.asker }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 8) {
                TextField(prompt, text: $request, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...4)
                    .focused($focused)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(focused ? AnyShapeStyle(Color.accentColor.opacity(0.7)) : AnyShapeStyle(.separator)))
                    .onSubmit(send)
                    .onKeyPress(.upArrow) { step(1) }
                    .onKeyPress(.downArrow) { step(-1) }
                    .disabled(asker.busy)
                    .accessibilityLabel("Ask \(model.settings.currentAgent.name)")
                if asker.busy {
                    Button(action: asker.cancel) {
                        Image(systemName: "stop.fill").font(.system(size: 11, weight: .bold)).frame(width: 34, height: 34)
                    }
                    .buttonStyle(.plain)
                    .background(.fill.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .help("Stop")
                    .accessibilityLabel("Stop the agent")
                } else {
                    Button(action: send) {
                        Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Color.accentColor.opacity(canSend ? 1 : 0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .help("Send to \(model.settings.currentAgent.name) (Return)")
                    .accessibilityLabel("Send")
                }
            }
            if showsAnswer { AskAnswer(model: model) }
        }
    }

    private var canSend: Bool { !request.trimmingCharacters(in: .whitespaces).isEmpty && model.agentAvailable != false }

    private func send() {
        guard canSend else { return }
        model.ask(request)
        request = ""
        recall = nil
    }

    /// ↑ and ↓ walk through earlier requests, from an empty field or while already browsing; the draft comes back at the end.
    /// In a request you are typing, they move the cursor as usual.
    private func step(_ by: Int) -> KeyPress.Result {
        let history = asker.history
        guard !history.isEmpty else { return .ignored }
        if recall == nil {
            guard by > 0, request.isEmpty else { return .ignored }
            draft = request
        } else if request != history[recall!].request {
            return .ignored
        }
        let next = (recall ?? -1) + by
        if next < 0 { recall = nil; request = draft; return .handled }
        guard next < history.count else { return .handled }
        recall = next
        request = history[next].request
        return .handled
    }
}

/// Where a request to the agent stands: working, its answer, a failure, or stopped.
struct AskAnswer: View {
    let model: AppModel

    var body: some View {
        switch model.asker.phase {
        case .idle:
            EmptyView()
        case let .asking(agent):
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("\(agent) is working on it… You can close the panel.").font(.caption).foregroundStyle(.secondary)
            }
        case let .answered(text):
            AnswerView(model: model, text: text, symbol: "checkmark.circle.fill", color: .green)
        case let .failed(text):
            AnswerView(model: model, text: text, symbol: "exclamationmark.triangle.fill", color: .orange)
        case .cancelled:
            AnswerView(model: model, text: "Stopped.", symbol: "stop.circle.fill", color: .secondary)
        }
    }
}

/// The agent's answer, in full and selectable, with what changed and Undo.
struct AnswerView: View {
    let model: AppModel
    let text: String
    let symbol: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: symbol).foregroundStyle(color).font(.caption).padding(.top, 1)
                ScrollView {
                    Text(text).font(.caption).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 120)
                .fixedSize(horizontal: false, vertical: true)
                IconButton(title: "Dismiss", symbol: "xmark") { model.asker.dismiss() }
            }
            if let summary = model.asker.changeSummary {
                HStack(spacing: 8) {
                    Image(systemName: "square.and.pencil").font(.caption).foregroundStyle(.secondary)
                    Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Spacer(minLength: 0)
                    if model.asker.canUndo {
                        Button("Undo Changes") { model.asker.undoChanges() }.controlSize(.small)
                    }
                }
            }
            if let problem = model.asker.undoProblem { ProblemLine(text: problem) }
        }
        .padding(8)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

/// The first-run box's title: what to do, then how it goes.
struct PackingTitle: View {
    let started: Bool
    let done: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(done ? "Packed." : started ? "Looking good. Anything else?" : "Pack your box").font(.headline)
            Text(done ? "Your widgets keep themselves up to date." : "Tap what you want to see.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A problem that may list many files: three lines in the panel, the whole text on hover and in a copyable popover.
struct ProblemLine: View {
    let text: String
    @State private var expanded = false

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(text).lineLimit(3).foregroundStyle(.orange)
            Spacer(minLength: 0)
            if text.split(separator: "\n").count > 3 || text.count > 160 {
                Button("More") { expanded = true }.buttonStyle(.link)
                    .popover(isPresented: $expanded, arrowEdge: .trailing) {
                        ScrollView { Text(text).textSelection(.enabled).padding(12).frame(width: 360, alignment: .leading) }
                            .frame(maxHeight: 360)
                    }
            }
        }
        .font(.caption)
        .help(text)
    }
}

/// The scroll position, kept out of SwiftUI's state so scrolling doesn't redraw the panel point by point.
final class ScrollMemo {
    var offset: CGFloat = 0
}
