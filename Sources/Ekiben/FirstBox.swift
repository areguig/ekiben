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

    /// The places to offer: Claude Code where it's installed, else Reminders; neither while that isn't known yet.
    static func offered(claudeInstalled: Bool?) -> [Starter] {
        [.mac, .calendar, .weather] + (claudeInstalled.map { [$0 ? .claude : .reminders] } ?? [])
    }

    /// The panel's cards with each empty place where its widget will go: after the starters that come before it, at the
    /// start when there are none. The cards keep the user's order. `all` also has the widgets shown elsewhere: one moved to a
    /// group leaves no empty place behind.
    static func fill(_ widgets: [Widget], among all: [Widget], with offered: [Starter]) -> [String] {
        var ids = widgets.map(\.id)
        for (index, starter) in offered.enumerated() where !all.contains(where: { $0.preset == starter.rawValue }) {
            let earlier = offered.prefix(index).flatMap { before in
                [before.place] + widgets.filter { $0.preset == before.rawValue }.map(\.id)
            }
            let after = ids.lastIndex { earlier.contains($0) }.map { $0 + 1 } ?? 0
            ids.insert(starter.place, at: after)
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
    @State private var check: Task<Void, Never>?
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

    private var checking: Bool { check != nil }

    /// Leaving the city drops its lookup, so a late answer adds nothing.
    private func leave() {
        check?.cancel(); check = nil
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
                    .onSubmit(addWeather)
                    .disabled(checking)
                if checking { ProgressView().controlSize(.small) } else {
                    Button("Add", action: addWeather).systemButton(prominent: true).disabled(trimmed.isEmpty)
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
        guard starter == .weather else { model.add(starter); return }
        typing = true
        // The field exists on the next turn of the run loop.
        Task { focused = true }
    }

    /// Asks for the weather first, so a mistyped city is said here instead of leaving a broken widget. Closing the
    /// panel doesn't stop it: a click anywhere closes a menu bar panel, and the user has already said Add. The widget,
    /// or what's wrong with the city, is there when it opens again.
    private func addWeather() {
        guard !trimmed.isEmpty, !checking else { return }
        problem = nil
        check = Task {
            let why = await model.addWeather(city: trimmed)
            guard !Task.isCancelled else { return }
            check = nil
            problem = why
            if problem != nil { focused = true }
        }
    }
}

/// The way to any other widget: ask the agent here, ask the one that's connected, or connect one.
struct AgentRow: View {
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
    let checks: AgentChecks
    /// False where the panel already shows the answer below.
    var showsAnswer = true
    @State private var copied = false
    static let example = "Add an Ekiben widget that shows "

    var body: some View {
        switch Way.of(askable: model.agentAvailable, askName: model.settings.currentAgent.name, standing: checks.standing) {
        case nil: EmptyView()
        case let .ask(name)?:
            AskBox(model: model, prompt: "Ask \(name) for any other widget", showsAnswer: showsAnswer)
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
