import Foundation

/// Keeps every widget's card up to date: loads the widget files, samples each source on its own clock,
/// notices edits to the folder, and runs approved actions. The UI only renders what it publishes.
public actor Engine {
    public struct State: Sendable, Equatable {
        public var widgets: [Widget] = []
        public var samples: [String: Sample] = [:]
        public var broken: [Broken] = []
        /// When each card last changed.
        public var updated: [String: Date] = [:]

        /// Last valid sample, even when its displayed value did not change.
        public var lastSuccess: [String: Date] = [:]
        public var refreshing: Set<String> = []

        public func isStale(_ id: String, at date: Date = Date()) -> Bool {
            guard let widget = widgets.first(where: { $0.id == id }), widget.paused != true,
                  let last = lastSuccess[id] else { return false }
            let threshold: Double
            if let explicit = widget.staleAfter { threshold = explicit }
            else if case .push = widget.source { return false }
            else { threshold = max(3 * widget.interval, 30) }
            return date.timeIntervalSince(last) > threshold
        }

        public init() {}

        public func sample(_ id: String) -> Sample? { samples[id] }
    }

    public nonisolated let paths: Paths
    private let store: WidgetStore
    private let approvals: Approvals
    private var sampler: Sampler
    private var path = ""
    private var state = State()
    private var pollers: [String: Task<Void, Never>] = [:]
    private var watcher: Task<Void, Never>?
    private var requests: [String: UUID] = [:]
    private var fingerprint = ""
    private var publish: @Sendable (State) -> Void = { _ in }
    private let fetch: Fetch

    public init(paths: Paths, fetch: Fetch = .live) {
        self.paths = paths
        self.fetch = fetch
        store = WidgetStore(folder: paths.widgets)
        approvals = Approvals(file: paths.approvals)
        sampler = Sampler(approvals: approvals, states: StateStore(folder: paths.state), path: "", fetch: fetch)
    }

    /// Starts polling and watching. `publish` gets every new state.
    public func start(path: String? = nil, publish: @escaping @Sendable (State) -> Void) async {
        self.publish = publish
        if let path { self.path = path } else { self.path = await Runner.loginPath() }
        sampler = Sampler(approvals: approvals, states: StateStore(folder: paths.state), path: self.path, fetch: fetch)
        try? paths.create()
        reload()
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                await self?.reloadIfChanged()
            }
        }
    }

    public func stop() {
        watcher?.cancel()
        pollers.values.forEach { $0.cancel() }
        pollers = [:]
        requests = [:]
        state.refreshing = []
    }

    public func current() -> State { state }

    public func card(_ id: String) -> Sample? { state.samples[id] }

    /// Reload definitions, keeping unaffected sources and in-flight work on their existing clocks.
    public func reload() {
        fingerprint = store.fingerprint()
        let (widgets, broken) = store.load()
        let previous = Dictionary(uniqueKeysWithValues: state.widgets.map { ($0.id, $0) })
        let unchangedSources = Set(widgets.filter { previous[$0.id]?.source == $0.source }.map(\.id))
        let restarted = Set(widgets.filter {
            guard let old = previous[$0.id] else { return true }
            return old.source != $0.source || old.interval != $0.interval || (old.paused == true) != ($0.paused == true)
        }.map(\.id))
        let removed = Set(previous.keys).subtracting(widgets.map(\.id))
        for id in restarted.union(removed) {
            pollers.removeValue(forKey: id)?.cancel()
            requests[id] = nil
            state.refreshing.remove(id)
        }
        state.lastSuccess = state.lastSuccess.filter { unchangedSources.contains($0.key) }
        state.samples = state.samples.filter { unchangedSources.contains($0.key) }
        state.updated = state.updated.filter { unchangedSources.contains($0.key) }
        state.widgets = widgets
        state.broken = broken
        for widget in widgets where widget.paused != true {
            if restarted.contains(widget.id) { pollers[widget.id] = poll(widget) }
            else if case .push = widget.source, pushedDate(widget.id) != state.lastSuccess[widget.id] {
                Task { [weak self] in await self?.refresh(widget) }
            }
        }
        publish(state)
    }

    private func reloadIfChanged() async {
        if store.fingerprint() != fingerprint { reload() }
        // Push state can also be written directly to disk, independently of MCP.
        for widget in state.widgets where widget.paused != true {
            guard case .push = widget.source else { continue }
            let stamp = pushedDate(widget.id)
            if stamp != state.lastSuccess[widget.id] { await refresh(widget) }
        }
    }

    private func pushedDate(_ id: String) -> Date? {
        try? paths.state.appending(path: "\(id).json")
            .resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    private func poll(_ widget: Widget) -> Task<Void, Never> {
        Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh(widget)
                if case .push = widget.source { return }
                try? await Task.sleep(for: .seconds(widget.interval))
            }
        }
    }

    /// Samples one widget now.
    public func refresh(_ id: String) async {
        guard let widget = state.widgets.first(where: { $0.id == id }) else { return }
        await refresh(widget)
    }

    private func refresh(_ widget: Widget) async {
        guard requests[widget.id] == nil else { return }
        let request = UUID()
        requests[widget.id] = request
        state.refreshing.insert(widget.id)
        publish(state)
        let sample = await sampler.sample(widget)
        // A reload, pause, or deletion invalidates the old request, including manual requests.
        guard requests[widget.id] == request else { return }
        requests[widget.id] = nil
        state.refreshing.remove(widget.id)
        guard !Task.isCancelled, state.widgets.contains(where: { $0.id == widget.id }) else {
            publish(state)
            return
        }
        if case .output = sample {
            if case .push = widget.source { state.lastSuccess[widget.id] = pushedDate(widget.id) }
            else { state.lastSuccess[widget.id] = Date() }
        }
        if state.samples[widget.id] != sample {
            state.samples[widget.id] = sample
            state.updated[widget.id] = Date()
        }
        publish(state)
    }

    /// What a widget would show, without adding it (commands show that they need approval).
    public func preview(_ widget: Widget) async -> Sample {
        await sampler.sample(widget)
    }

    // MARK: Approvals and actions

    /// Approves the widget's command source, or one of its actions. Only the UI calls this, never an agent.
    public func approve(widget id: String, action: String? = nil) async throws {
        guard let widget = state.widgets.first(where: { $0.id == id }) else { throw StoreError.notFound(id) }
        let command: [String]
        if let action {
            guard let found = widget.actions?.first(where: { $0.id == action }) else { throw StoreError.notFound("\(id)/\(action)") }
            command = found.command
        } else {
            guard case let .command(argv, _) = widget.source else { return }
            command = argv
        }
        try approvals.approve(Approvals.key(id, action: action), command: command, path: path)
        if action == nil { await refresh(widget) }
    }

    /// Whether an action may run without asking.
    public func actionVerdict(widget id: String, action: String) -> Approvals.Verdict? {
        guard let found = state.widgets.first(where: { $0.id == id })?.actions?.first(where: { $0.id == action }) else { return nil }
        return approvals.verdict(Approvals.key(id, action: action), command: found.command, path: path)
    }

    /// Runs an approved action, then samples the widget again while its state settles.
    public func run(widget id: String, action: String) async -> (text: String, isError: Bool) {
        guard let found = state.widgets.first(where: { $0.id == id })?.actions?.first(where: { $0.id == action }) else {
            return ("No action \(action) on \(id)", true)
        }
        switch approvals.verdict(Approvals.key(id, action: action), command: found.command, path: path) {
        case .approved: break
        case .needed: return ("\(found.label) needs the user's approval: they click it once in Ekiben", true)
        case let .missing(problem): return (problem, true)
        }
        let result = await Runner.run(found.command, timeout: 60, path: path)
        Task { [weak self] in
            for delay in [0.5, 2, 5] {
                try? await Task.sleep(for: .seconds(delay))
                await self?.refresh(id)
            }
        }
        if result.timedOut { return ("\(found.label) timed out", true) }
        guard result.status == 0 else { return ("\(found.label) failed (exit \(result.status)) \(result.stderr.prefix(200))", true) }
        return ("\(found.label) done", false)
    }
}
