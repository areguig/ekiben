import EkibenCore
import SwiftUI

/// The widgets offered on first run, each at its place in the panel: an empty place becomes the real widget in one tap.
enum Starter: String, CaseIterable {
    // In the order of their places.
    case mac = "system", calendar, weather, claude = "claude-code", reminders

    /// The place's id among the panel's cards; a widget id never holds a colon.
    var place: String { "place:" + rawValue }
    init?(place: String) {
        guard place.hasPrefix("place:") else { return nil }
        self.init(rawValue: String(place.dropFirst(6)))
    }

    var title: String {
        switch self {
        case .mac: "This Mac"
        case .calendar: "Calendar"
        case .weather: "Weather"
        case .claude: "Claude Code"
        case .reminders: "Reminders"
        }
    }

    var summary: String {
        switch self {
        case .mac: "Processor, memory and disk"
        case .calendar: "Your next event. macOS asks for access"
        case .weather: "Rain or sun today. Type your city"
        case .claude: "Found on this Mac. See who waits for you"
        case .reminders: "What is due today. macOS asks for access"
        }
    }

    /// The width its card takes once it has data.
    var width: CardWidth { self == .mac || self == .claude ? .full : .half }
}

/// The first-run box: the places on offer, and which of them hold their widget.
struct FirstBox {
    let offered: [Starter]
    private let filled: Set<Starter>
    /// Nothing but first-run widgets so far.
    let holdsOnlyStarters: Bool

    /// Claude Code is offered where it's installed, else Reminders; neither while that isn't known yet.
    init(_ widgets: [Widget], claudeInstalled: Bool?) {
        let starters = widgets.map { $0.preset.flatMap(Starter.init(rawValue:)) }
        filled = Set(starters.compactMap { $0 })
        holdsOnlyStarters = !starters.contains(nil)
        let last: Starter? = filled.contains(.claude) ? .claude : filled.contains(.reminders) ? .reminders
            : claudeInstalled.map { $0 ? .claude : .reminders }
        offered = [.mac, .calendar, .weather] + (last.map { [$0] } ?? [])
    }

    var isFull: Bool { offered.count == 4 && filled.isSuperset(of: offered) }

    /// The ungrouped cards with each empty place where its widget will go: after the starters that come before it, at
    /// the start when there are none. The cards keep the user's order.
    func ids(_ ungrouped: [Widget]) -> [String] {
        var ids = ungrouped.map(\.id)
        var next = 0
        for starter in offered {
            if filled.contains(starter) {
                // In a group, it's not among these cards, and leaves no place behind.
                guard let id = ungrouped.last(where: { $0.preset == starter.rawValue })?.id, let at = ids.firstIndex(of: id) else { continue }
                next = max(next, at + 1)
            } else {
                ids.insert(starter.place, at: next)
                next += 1
            }
        }
        return ids
    }
}

/// An empty place in the box: what would go there, and one tap to put it there. Weather asks for a city first.
struct EmptyPlace: View {
    let model: AppModel
    let starter: Starter
    @State private var typing = false
    @State private var city = ""
    /// The add under way: Weather's first looks its city up.
    @State private var adding: Task<Void, Never>?
    @State private var problem: String?
    @State private var hovering = false
    @FocusState private var focused: Bool
    @Environment(\.cardFillsHeight) private var fillsHeight

    var body: some View {
        Group {
            if typing { form } else { offer }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 96, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
        .background(hovering && !typing ? AnyShapeStyle(.fill.quaternary) : AnyShapeStyle(.clear), in: shape)
        .overlay(shape.strokeBorder(.secondary.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: typing ? [] : [5, 4])))
        .contentShape(shape)
        .onTapGesture { if !typing { tap() } }
        .onHover { hovering = $0 }
        .onDisappear(perform: leave)
    }

    /// Leaving the city drops its lookup, so a late answer adds nothing.
    private func leave() {
        adding?.cancel(); adding = nil
        typing = false; problem = nil
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous) }

    private var offer: some View {
        Button(action: tap) {
            VStack(alignment: .leading, spacing: 3) {
                Text(starter.title).font(.headline)
                Text(starter.summary).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Label("Add", systemImage: "plus").font(.callout.weight(.semibold)).foregroundStyle(Color.accentColor)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add \(starter.title)")
        .accessibilityHint(starter.summary)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(starter.title).font(.headline)
            HStack(spacing: 6) {
                TextField("City", text: $city, prompt: Text("Paris")).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("City")
                    .focused($focused)
                    .onSubmit(add)
                    .disabled(adding != nil)
                if adding != nil { ProgressView().controlSize(.small) } else {
                    Button("Add", action: add).systemButton(prominent: true).disabled(trimmed.isEmpty)
                        .accessibilityLabel("Add the city")
                }
            }
            Text(problem ?? "Sent to Open-Meteo.com only").font(.caption)
                .foregroundStyle(problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                .fixedSize(horizontal: false, vertical: true)
        }
        // Escape leaves the city, not the panel.
        .onExitCommand(perform: leave)
    }

    private var trimmed: String { city.trimmingCharacters(in: .whitespaces) }

    private func tap() {
        guard starter == .weather else { add(); return }
        typing = true
        // The field exists on the next turn of the run loop.
        Task { focused = true }
    }

    /// Closing the panel doesn't stop it: a click anywhere closes a menu bar panel, and the user has already said Add.
    /// The widget, or what's wrong with the city, is there when it opens again.
    private func add() {
        guard adding == nil, starter != .weather || !trimmed.isEmpty else { return }
        problem = nil
        adding = Task {
            let why = await model.add(starter, city: trimmed)
            guard !Task.isCancelled else { return }
            adding = nil
            problem = why
            if why != nil { focused = true }
        }
    }
}

/// The way to any other widget: ask the agent here, ask the one that's connected, or connect one.
struct AgentOffer: View {
    enum Way: Equatable {
        /// Ekiben can hand the request to this agent itself.
        case ask(String)
        /// This agent has Ekiben's tools: ask it where it runs.
        case askThere(AgentHarness)
        case connect

        /// Nil until it's known which agents this Mac has.
        static func of(askable: Bool?, askName: String, standing: (AgentHarness) -> AgentStanding) -> Way? {
            if askable == true { return .ask(askName) }
            let standings = AgentHarness.allCases.map { ($0, standing($0)) }
            if let connected = standings.first(where: { if case .connected = $0.1 { true } else { false } }) { return .askThere(connected.0) }
            return askable == nil || standings.contains { $0.1 == .checking } ? nil : .connect
        }
    }

    let model: AppModel
    /// What the ask field says, when there is one.
    let prompt: String?
    /// False where the panel already shows the answer below.
    let showsAnswer: Bool
    @State private var checks: AgentChecks
    @State private var copied = false
    @Environment(\.onScreen) private var onScreen
    static let example = "Add an Ekiben widget that shows "

    init(model: AppModel, prompt: String? = nil, showsAnswer: Bool = true) {
        (self.model, self.prompt, self.showsAnswer) = (model, prompt, showsAnswer)
        _checks = State(initialValue: AgentChecks(model: model))
    }

    var body: some View {
        Group {
            switch Way.of(askable: model.agentAvailable, askName: model.settings.currentAgent.name, standing: checks.standing) {
            // Something to hang the check on: an empty view runs no task.
            case nil: Color.clear.frame(height: 0)
            case let .ask(name)?:
                AskBox(model: model, prompt: prompt ?? "Ask \(name) for any other widget", showsAnswer: showsAnswer)
            case let .askThere(agent)?:
                line("\(agent.title) is connected", "Ask it for any other widget, in its own window.") {
                    Button(copied ? "Copied" : "Copy a Start") {
                        model.copy(Self.example); copied = true
                        Task { try? await Task.sleep(for: .seconds(2)); copied = false }
                    }
                    .help("Copies “\(Self.example)…”")
                }
            case .connect?:
                line("Any other widget?", "Your AI agent can build it for you.") { ConnectMenu(checks: checks) }
            }
        }
        // Checking runs an agent's own command, so only when there's none to ask here; again at each opening, as one may
        // have been installed or connected since.
        .task(id: onScreen && model.agentAvailable == false) {
            if onScreen, model.agentAvailable == false { await checks.checkAll() }
        }
    }

    private func line(_ title: String, _ detail: String, @ViewBuilder button: () -> some View) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles").foregroundStyle(Color.accentColor).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.callout.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            button().fixedSize()
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// The agents Ekiben can connect, this Mac's own first. Choosing one opens its page, which shows what Connect changes.
struct ConnectMenu: View {
    let checks: AgentChecks

    var body: some View {
        let here = AgentHarness.allCases.filter { checks.standing($0) != .notInstalled }
        let others = AgentHarness.allCases.filter { !here.contains($0) }
        Menu("Connect an Agent") {
            if !here.isEmpty { Section("On this Mac") { list(here) } }
            if !others.isEmpty { Section("Not installed yet") { list(others) } }
        }
        .menuStyle(.button)
        .systemButton()
    }

    private func list(_ agents: [AgentHarness]) -> some View {
        ForEach(agents) { agent in Button(agent.title) { Windows.shared.show(.agent(agent)) } }
    }
}
