import AppKit
import EkibenCore
import SwiftUI

/// What the menu bar item opens: every widget's card, then the ask box.
struct PanelView: View {
    let model: AppModel
    var layout = PanelLayout()
    @AppStorage("compactCards") private var compact = false
    @State private var contentHeight: CGFloat = 0
    /// Everything but the cards: header, banners, ask box and its answer.
    @State private var chromeHeight: CGFloat = 200
    @State private var totalHeight: CGFloat = 0
    @State private var cardsHeight: CGFloat = 0
    @State private var dropTarget: String?
    @Bindable private var groups = GroupPrefs.shared
    /// The undo banner shows for a few seconds after each change; ⌘Z keeps working after it hides.
    @State private var bannerShown: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let label = model.undoLabel, bannerShown == label { UndoBanner(label: label) { model.undo() } }
            if let problem = model.problem {
                ProblemLine(text: problem)
            }
            if model.widgets.isEmpty && model.state.broken.isEmpty {
                EmptyPanel(model: model)
            } else {
                cards
            }
            AskBox(model: model, prompt: "Ask \(model.settings.currentAgent.name) to add or change a widget", compact: true)
        }
        .padding(14)
        .frame(width: Metrics.panelWidth)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { totalHeight = $0; chromeHeight = max(0, totalHeight - cardsHeight) }
        .animation(.snappy(duration: 0.25), value: model.widgets.map(\.id))
        .animation(.snappy(duration: 0.25), value: bannerShown)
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
            if !model.widgets.isEmpty {
                Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if model.state.unreadCount > 0 {
                Button { Windows.shared.show(.inbox(nil)) } label: {
                    Label("\(model.state.unreadCount) new", systemImage: "tray.full").font(.caption.weight(.medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                .help("Open the inbox")
                .accessibilityLabel("\(model.state.unreadCount) new in Inbox")
            }
            IconButton(title: "Add a widget (⌘N)", symbol: "plus") { Windows.shared.show(.library(nil)) }
            Menu {
                Toggle("Compact Cards", isOn: $compact)
                GroupFilterMenu(model: model)
                Button("Refresh All") { model.widgets.forEach(model.refresh) }
                Divider()
                Button("Open Widgets Folder") { model.openFolder() }
                Button("Open Ekiben") { Windows.shared.show(.widgets) }
                Button("Inbox") { Windows.shared.show(.inbox(nil)) }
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

    /// "4 widgets · 1 needs you".
    private var summary: String {
        let count = model.widgets.count
        let attention = model.widgets.filter { model.needsUser($0) }.count
        let base = "\(count) widget\(count == 1 ? "" : "s")"
        return attention > 0 ? "\(base) · \(attention) need\(attention == 1 ? "s" : "") you" : base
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

    private func card(_ widget: Widget) -> some View {
        WidgetCard(model: model, widget: widget, sample: model.state.sample(widget.id), compact: compact,
                   highlighted: model.asker.touched.contains(widget.id) || dropTarget == widget.id)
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

    private var cards: some View {
        ScrollView {
            VStack(spacing: compact ? 6 : 10) {
                ForEach(WidgetSection.make(model.widgets, hiding: groups.hidden)) { section in
                    if let name = section.name {
                        GroupHeader(model: model, section: section, collapsed: groups.collapsed.contains(name)) {
                            withAnimation(.snappy(duration: 0.2)) { groups.toggle(name) }
                        }
                    }
                    if section.name.map({ !groups.collapsed.contains($0) }) ?? true {
                        ForEach(section.widgets) { widget in card(widget) }
                    }
                }
                if !groups.hidden.isEmpty {
                    Button("\(groups.hidden.count) group\(groups.hidden.count == 1 ? "" : "s") hidden · Show All") { groups.hidden = [] }
                        .buttonStyle(.link).font(.caption)
                }
                ForEach(model.state.broken, id: \.file) { broken in
                    VStack(alignment: .leading, spacing: 8) {
                        ProblemView(title: "\(broken.file) can't be read", lines: [broken.problem],
                                    symbol: "doc.badge.ellipsis", color: .red)
                        Button("Ask Agent to Fix") {
                            model.ask("The Ekiben widget file \(broken.file) can't be read: \(broken.problem). Fix it.")
                        }
                        .controlSize(.small)
                    }
                    .card()
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollIndicators(.automatic)
        .frame(height: min(contentHeight, budget))
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardsHeight = $0; chromeHeight = max(0, totalHeight - cardsHeight) }
        .mask {
            // Fades the bottom edge when there is more to scroll, so the overflow is visible.
            VStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .black.opacity(contentHeight > budget ? 0 : 1)],
                               startPoint: .top, endPoint: .bottom).frame(height: 24)
            }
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
    /// The panel's version: smaller, with the connection line under it.
    let compact: Bool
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
            answer
            if compact { ConnectionLine(model: model) }
        }
    }

    private var canSend: Bool { !request.trimmingCharacters(in: .whitespaces).isEmpty && model.agentAvailable != false }

    @ViewBuilder private var answer: some View {
        switch asker.phase {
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

/// One plain line under the ask box: who will answer, who is connected, and a fix when something is off.
struct ConnectionLine: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(color).font(.caption2)
            Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
            if needsSetup {
                Button("Set Up…") { Windows.shared.show(.settings(.agents)) }
                    .buttonStyle(.link).font(.caption)
            }
        }
        .padding(.leading, 2)
        .task { if model.agentAvailable == nil { await model.checkAgent() } }
    }

    private var agent: String { model.settings.currentAgent.name }
    private var needsSetup: Bool { model.serverProblem != nil || model.agentAvailable == false }

    private var symbol: String { needsSetup ? "exclamationmark.triangle.fill" : "checkmark.circle.fill" }
    private var color: Color { needsSetup ? .orange : .green }

    private var text: String {
        if model.serverProblem != nil { return "Agents can't reach Ekiben: port \(model.port) is busy" }
        if model.agentAvailable == false { return "\(agent) isn't installed" }
        if model.connected.isEmpty { return "\(agent) answers here" }
        return "\(agent) answers here · \(ListFormatter.localizedString(byJoining: model.connected)) connected"
    }
}

/// First run: what Ekiben is and the two ways to fill it.
struct EmptyPanel: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "takeoutbag.and.cup.and.straw")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your menu bar, packed your way").font(.headline)
                    Text("Cards for your jobs, models and machines.").font(.callout).foregroundStyle(.secondary)
                }
            }
            step(1, "Add a ready-made widget", detail: "CPU, a local model, a JSON URL, a script…") {
                Button("Add a Widget") { Windows.shared.show(.library(nil)) }.systemButton(prominent: true)
            }
            step(2, "Or let your agent build one", detail: "Describe it below, or connect Claude Code, Codex or any MCP client.") {
                Button("Connect an Agent…") { Windows.shared.show(.settings(.agents)) }.systemButton()
            }
        }
        .padding(.vertical, 6)
        .card()
    }

    private func step(_ number: Int, _ title: String, detail: String, @ViewBuilder action: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                .frame(width: 20, height: 20).background(.fill.tertiary, in: Circle())
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.callout.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                action().controlSize(.small)
            }
        }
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
