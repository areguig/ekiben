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
        /// Cached successful data survives transient errors; samples still describes the latest attempt.
        public var lastGood: [String: Output] = [:]
        public var failures: [String: Int] = [:]
        public var nextRefresh: [String: Date] = [:]
        public var reports: [String: RunReport] = [:]
        public var inbox: [InboxItem] = []
        public var unreadCount = 0
        public var inboxProblem: String?

        public func isStale(_ id: String, at date: Date = Date()) -> Bool {
            guard let widget = widgets.first(where: { $0.id == id }) else { return false }
            return Self.isStale(widget, lastSuccess: lastSuccess[id], at: date)
        }

        /// Whether a widget's data is past its deadline: its own `staleAfter`, else three intervals (at least 30 s).
        public static func isStale(_ widget: Widget, lastSuccess: Date?, at date: Date = Date()) -> Bool {
            staleDate(widget, lastSuccess: lastSuccess).map { date > $0 } ?? false
        }

        /// When a widget's data goes stale; nil when it never does (paused, no data yet, or pushed with no deadline).
        public static func staleDate(_ widget: Widget, lastSuccess: Date?) -> Date? {
            guard widget.paused != true, let last = lastSuccess else { return nil }
            let threshold: Double
            if let explicit = widget.staleAfter { threshold = explicit }
            else if case .push = widget.source { return nil }
            else { threshold = max(3 * widget.interval, 30) }
            return last.addingTimeInterval(threshold)
        }

        public init() {}

        public func sample(_ id: String) -> Sample? { samples[id] }
    }

    public nonisolated let paths: Paths
    private let store: WidgetStore
    private let approvals: Approvals
    private let inboxStore: InboxStore
    private var inboxGeneration = 0
    private var onInbox: @Sendable (InboxItem) -> Void = { _ in }
    private var sampler: Sampler
    private var path = ""
    private var state = State()
    private var pollers: [String: Task<Void, Never>] = [:]
    private var watcher: Task<Void, Never>?
    private var requests: [String: UUID] = [:]
    private var requestTasks: [String: Task<SamplingRun, Never>] = [:]
    private var suspended = false
    private var fingerprint = ""
    private var publish: @Sendable (State) -> Void = { _ in }
    private let fetch: Fetch

    public init(paths: Paths, fetch: Fetch = .live) {
        self.paths = paths
        inboxStore = InboxStore(paths: paths)
        self.fetch = fetch
        store = WidgetStore(folder: paths.widgets)
        approvals = Approvals(file: paths.approvals)
        sampler = Sampler(approvals: approvals, states: StateStore(folder: paths.state), path: "", fetch: fetch)
    }

    /// Starts polling and watching. `publish` gets every new state.
    public func start(path: String? = nil, onInbox: @escaping @Sendable (InboxItem) -> Void = { _ in }, publish: @escaping @Sendable (State) -> Void) async {
        watcher?.cancel()
        suspend()
        suspended = false
        self.publish = publish
        self.onInbox = onInbox
        await refreshInbox()
        if let path { self.path = path } else { self.path = await Runner.loginPath() }
        sampler = Sampler(approvals: approvals, states: StateStore(folder: paths.state), path: self.path, fetch: fetch)
        try? paths.create()
        reload()
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                await self?.reloadIfChanged()
            }
        }
    }

    public func stop() {
        watcher?.cancel()
        watcher = nil
        suspend()
    }

    /// Sleep suspends sampling, including in-flight manual refreshes, without replaying or stopping actions.
    public func suspend() {
        suspended = true
        pollers.values.forEach { $0.cancel() }
        requestTasks.values.forEach { $0.cancel() }
        pollers = [:]; requestTasks = [:]; requests = [:]
        state.refreshing = []; state.nextRefresh = [:]
        publish(state)
    }

    /// Wake recovers all clocks once, sampling the current definitions rather than replaying missed intervals.
    public func resume() async {
        suspend()
        suspended = false
        state.failures = [:]
        reload()
    }

    /// Network recovery is narrower than wake: healthy local sources and user actions are left alone.
    public func networkRestored() {
        guard !suspended else { return }
        for widget in state.widgets where widget.paused != true && (state.failures[widget.id] ?? 0) > 0 {
            if case .push = widget.source { continue }
            pollers.removeValue(forKey: widget.id)?.cancel()
            requestTasks.removeValue(forKey: widget.id)?.cancel()
            requests[widget.id] = nil
            state.refreshing.remove(widget.id)
            state.failures[widget.id] = nil
            state.nextRefresh[widget.id] = nil
            pollers[widget.id] = poll(widget)
        }
        publish(state)
    }

    /// Failed sampling backs off to five minutes, never faster than the configured normal interval.
    public nonisolated static func retryDelay(interval: Double, failures: Int) -> Double {
        guard failures > 0 else { return interval }
        let backedOff = interval * pow(2, Double(min(failures - 1, 8)))
        return max(interval, min(300, backedOff))
    }

    public func current() -> State { state }

    public func card(_ id: String) -> Sample? { state.samples[id] }

    public func report(_ report: InboxReport) async throws -> (item: InboxItem, created: Bool) {
        let result = try await inboxStore.report(report)
        await refreshInbox()
        if result.created { onInbox(result.item) }
        return result
    }

    public func inboxPage(limit: Int = 50, cursor: String? = nil) async throws -> InboxPage {
        try await inboxStore.page(limit: limit, cursor: cursor)
    }
    public func markRead(_ id: UUID) async throws {
        try await inboxStore.markRead(id)
        await refreshInbox()
    }
    public func markAllRead() async throws {
        try await inboxStore.markAllRead()
        await refreshInbox()
    }
    public func removeInboxItem(_ id: UUID) async throws {
        try await inboxStore.remove(id)
        await refreshInbox()
    }
    private func refreshInbox() async {
        inboxGeneration += 1
        let generation = inboxGeneration
        do {
            let snapshot = try await inboxStore.snapshot()
            guard generation == inboxGeneration else { return }
            state.inbox = snapshot.page.items
            state.unreadCount = snapshot.unreadCount
            state.inboxProblem = nil
        } catch {
            guard generation == inboxGeneration else { return }
            state.inboxProblem = error.localizedDescription
        }
        publish(state)
    }


    /// Reload definitions, keeping unaffected sources and in-flight work on their existing clocks.
    public func reload() {
        fingerprint = store.fingerprint()
        let (widgets, broken) = store.load()
        let previous = Dictionary(uniqueKeysWithValues: state.widgets.map { ($0.id, $0) })
        let unchangedSources = Set(widgets.filter { previous[$0.id]?.source == $0.source && previous[$0.id]?.credentials == $0.credentials }.map(\.id))
        let restarted = Set(widgets.filter {
            guard let old = previous[$0.id] else { return true }
            return old.source != $0.source || old.credentials != $0.credentials || old.interval != $0.interval || (old.paused == true) != ($0.paused == true)
        }.map(\.id))
        let removed = Set(previous.keys).subtracting(widgets.map(\.id))
        for id in restarted.union(removed) {
            pollers.removeValue(forKey: id)?.cancel()
            requests[id] = nil
            requestTasks.removeValue(forKey: id)?.cancel()
            state.refreshing.remove(id)
            state.nextRefresh[id] = nil
        }
        state.lastSuccess = state.lastSuccess.filter { unchangedSources.contains($0.key) }
        state.lastGood = state.lastGood.filter { unchangedSources.contains($0.key) }
        state.reports = state.reports.filter { unchangedSources.contains($0.key) }
        state.failures = state.failures.filter { unchangedSources.contains($0.key) }
        state.samples = state.samples.filter { unchangedSources.contains($0.key) }
        state.updated = state.updated.filter { unchangedSources.contains($0.key) }
        state.widgets = widgets
        state.broken = broken
        for widget in widgets where widget.paused != true && !suspended {
            if restarted.contains(widget.id) || pollers[widget.id] == nil { pollers[widget.id] = poll(widget) }
            else if case .push = widget.source, pushedDate(widget.id) != state.lastSuccess[widget.id] {
                Task { [weak self] in await self?.refresh(widget) }
            }
        }
        publish(state)
    }

    private func reloadIfChanged() async {
        if store.fingerprint() != fingerprint { reload() }
        guard !suspended else { return }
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
                guard !Task.isCancelled else { return }
                if case .push = widget.source { return }
                guard let delay = await self?.scheduleNext(widget) else { return }
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            }
        }
    }

    private func scheduleNext(_ widget: Widget) -> Double? {
        guard !suspended, state.widgets.contains(where: { $0.id == widget.id && $0.source == widget.source && $0.paused != true }) else { return nil }
        let delay = Self.retryDelay(interval: widget.interval, failures: state.failures[widget.id] ?? 0)
        state.nextRefresh[widget.id] = Date().addingTimeInterval(delay)
        publish(state)
        return delay
    }

    /// Samples one widget now.
    public func refresh(_ id: String) async {
        guard let widget = state.widgets.first(where: { $0.id == id }) else { return }
        await refresh(widget)
    }

    private func refresh(_ widget: Widget) async {
        guard !suspended, requests[widget.id] == nil else { return }
        let request = UUID()
        requests[widget.id] = request
        state.refreshing.insert(widget.id)
        publish(state)
        let sampler = sampler
        let sampling = Task { await sampler.run(widget) }
        requestTasks[widget.id] = sampling
        let run = await withTaskCancellationHandler { await sampling.value } onCancel: { sampling.cancel() }
        let sample = run.sample
        // A reload, pause, or deletion invalidates the old request, including manual requests.
        guard requests[widget.id] == request else { return }
        requests[widget.id] = nil
        requestTasks[widget.id] = nil
        state.refreshing.remove(widget.id)
        guard !Task.isCancelled, state.widgets.contains(where: { $0.id == widget.id }) else {
            publish(state)
            return
        }
        let readAt: Date? = if case .push = widget.source { pushedDate(widget.id) } else { Date() }
        state.record(run, for: widget.id, readAt: readAt)
        if state.samples[widget.id] != sample {
            state.samples[widget.id] = sample
            state.updated[widget.id] = Date()
        }
        publish(state)
    }

    /// What a widget would show, without adding it (commands show that they need approval, Calendar and Reminders
    /// that they ask for access on Add).
    public func preview(_ widget: Widget) async -> Sample {
        await sampler.sample(widget, asks: false)
    }

    /// Why a widget the user is adding can't work, asked before it's saved: a city Open-Meteo doesn't know, say.
    public func problem(adding widget: Widget) async -> String? {
        guard case .weather = widget.source, case let .failed(why) = await sampler.sample(widget) else { return nil }
        return why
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
        try approvals.approve(Approvals.key(id, action: action), command: command, path: path, credentialReferences: widget.credentials ?? [:])
        if action == nil { await refresh(widget) }
    }

    /// Whether the widget's command source may run as it is defined now; nil for other sources.
    public func sourceVerdict(_ widget: Widget) -> Approvals.Verdict? {
        guard case let .command(argv, _) = widget.source else { return nil }
        return approvals.verdict(Approvals.key(widget.id), command: argv, path: path, credentialReferences: widget.credentials ?? [:])
    }

    /// Whether an action may run without asking.
    public func actionVerdict(widget id: String, action: String) -> Approvals.Verdict? {
        guard let widget = state.widgets.first(where: { $0.id == id }),
              let found = widget.actions?.first(where: { $0.id == action }) else { return nil }
        return approvals.verdict(Approvals.key(id, action: action), command: found.command, path: path, credentialReferences: widget.credentials ?? [:])
    }

    /// Runs an approved action, then samples the widget again while its state settles.
    public func run(widget id: String, action: String) async -> (text: String, isError: Bool) {
        guard let widget = state.widgets.first(where: { $0.id == id }),
              let found = widget.actions?.first(where: { $0.id == action }) else {
            return ("No action \(action) on \(id)", true)
        }
        switch approvals.verdict(Approvals.key(id, action: action), command: found.command, path: path, credentialReferences: widget.credentials ?? [:]) {
        case .approved: break
        case .needed: return ("\(found.label) needs the user's approval: they click it once in Ekiben", true)
        case let .missing(problem): return (problem, true)
        }
        let environment: [String: String]
        do { environment = try CredentialStore().resolve(widget.credentials ?? [:]) }
        catch { return (error.localizedDescription, true) }
        let result = await Runner.run(found.command, timeout: 60, path: path, environment: environment)
        Task { [weak self] in
            for delay in [0.5, 2, 5] {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                await self?.refresh(id)
            }
        }
        if result.timedOut { return ("\(found.label) timed out", true) }
        guard result.status == 0 else { return ("\(found.label) failed (exit \(result.status)) \(DiagnosticText.scrub(result.stderr, secrets: Array(environment.values)).prefix(200))", true) }
        return ("\(found.label) done", false)
    }
}

extension Engine.State {
    /// Keeps the last good data and the failure count in step with one attempt. A card without access to Calendars
    /// or Reminders shows its warning, but read nothing: it neither counts as good data nor backs off as a failure.
    mutating func record(_ run: SamplingRun, for id: String, readAt: Date?) {
        reports[id] = run.report
        if run.report.outcome == .noAccess {
            failures[id] = nil
        } else if case let .output(output) = run.sample {
            lastGood[id] = output
            failures[id] = nil
            lastSuccess[id] = readAt
        } else {
            switch run.sample {
            case .failed, .schemaError: failures[id] = min((failures[id] ?? 0) + 1, 1000)
            default: failures[id] = nil
            }
        }
    }
}
