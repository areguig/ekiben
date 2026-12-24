import AppKit
import EkibenCore
import EkibenMCP
import Observation

/// The app's state for its views: what the engine publishes, plus the few things only the user can do
/// (approve, run, pin, add, remove).
@MainActor @Observable
final class AppModel {
    /// The engine's state as the panel and the window show it; behind `latest` while neither is on screen. Views that
    /// draw cards read `widgets` and `card(_:)` instead, which change only when their own part does.
    private(set) var state = Engine.State()
    /// The engine's newest state, for the menu bar icon and the pins.
    private(set) var latest = Engine.State()
    /// The widgets in order, set only when one of them changes (not on every sample).
    private(set) var widgets: [Widget] = []
    /// Widget files that can't be read, and unread reports: also set only when they change.
    private(set) var broken: [Broken] = []
    private(set) var unreadCount = 0
    @ObservationIgnored private var cards: [String: CardState] = [:]
    /// An action waiting for the user to allow it, shown inline on its card.
    var confirming: (widget: String, action: Action)?
    private(set) var serverProblem: String?
    /// Agents that used MCP in the last few minutes.
    private(set) var connected: [String] = []
    /// When each connected agent last reached Ekiben: "answered" lasts ten minutes, never indefinitely.
    private(set) var connectedAt: [String: Date] = [:]

    private(set) var problem: String?
    private(set) var undoLabel: String?
    private(set) var agentAvailable: Bool?
    private(set) var notificationProblem: String?
    private(set) var hotkeyProblem: String?
    private(set) var credentialReferences: [String] = []
    private(set) var presets: [Preset] = Preset.all
    private(set) var templateProblems: [Broken] = []
    private(set) var templateUpdates: [TemplateUpdate] = []
    private(set) var connectionProblem: String?
    /// Why the last Connect or Repair of each agent failed, until its next one: checks don't clear it.
    private(set) var connectionFailures: [AgentHarness: String] = [:]
    private let agentConnector: AgentConnector
    private let credentials: CredentialStore
    var openPanel: (() -> Void)?
    var openInboxItem: ((UUID) -> Void)?
    /// Windows a link can open: settings, the widget library, one widget's editor. Never runs anything.
    enum LinkWindow: Equatable { case settings, add, edit(String), details(String), widgets, inbox }
    var showWindow: ((LinkWindow) -> Void)?
    private var undoChanges: FileChanges?
    private var storedSettings: Settings
    private let hotkey = Hotkey()
    private let notifier = Notifier()
    private(set) var availableUpdate: AppRelease?
    /// A newer version installed over this running one: Restart opens it (InstalledUpdate).
    private(set) var installedUpdate: String?
    private let appBundle: URL?
    private(set) var checkingForUpdates = false
    private let updateChecker: UpdateChecker
    private let updater: Updater
    private let updateNotification: (@MainActor (AppRelease) async -> Bool)?
    private let appVersion: String
    private var updateSchedule: Task<Void, Never>?
    private var updateGeneration = 0
    private var notificationRequest = 0
    private let integrationsEnabled: Bool
    private let menuBarEnabled: Bool
    let instanceIdentity: InstanceIdentity

    let engine: Engine
    let asker: Asker
    let port: Int
    let token: String
    private var server: EkibenServer?

    init(paths: Paths = .standard, port: Int = AppModel.defaultPort, serve: Bool = true, menuBarEnabled: Bool = true,
         updateChecker: UpdateChecker = UpdateChecker(),
         updater: Updater = Updater(),
         updateNotification: (@MainActor (AppRelease) async -> Bool)? = nil,
         agentConnector: AgentConnector? = nil,
         credentials: CredentialStore = CredentialStore(),
         fetch: Fetch = .live,
         appVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev",
         appBundle: URL? = Bundle.main.bundleURL) {
        self.appBundle = appBundle
        self.updateNotification = updateNotification
        self.updateChecker = updateChecker
        self.updater = updater
        self.appVersion = appVersion
        self.menuBarEnabled = menuBarEnabled
        instanceIdentity = InstanceIdentity(root: paths.root, labelled: Launch.snapshot == nil)
        integrationsEnabled = serve
        storedSettings = Settings.load(paths)
        engine = Engine(paths: paths, fetch: fetch)
        asker = Asker(paths: paths, port: port)
        self.credentials = credentials
        credentialReferences = (try? credentials.references()) ?? []
        self.port = port
        token = (try? paths.readToken()) ?? ""
        self.agentConnector = agentConnector ?? AgentConnector(paths: paths, port: port)
        do { try paths.writeGuide() } catch { connectionProblem = error.localizedDescription }
        let engine = engine
        Task { [weak self] in
            let catalog = await Task.detached { TemplateStore(paths: paths).prepare() }.value
            if let self {
                self.presets = Preset.all + catalog.presets
                self.templateProblems = catalog.problems
                self.templateUpdates = catalog.updates
            } else { return }
            await engine.start(onInbox: { item in Task { @MainActor in
                guard let self else { return }
                self.notifier.inbox(item, enabled: self.storedSettings.notificationsEnabled == true)
            } }) { state in Task { @MainActor in
                guard let self else { return }
                self.apply(state)
                self.notifier.observe(state, enabled: self.storedSettings.notificationsEnabled == true)
            } }
        }
        notifier.reportProblem = { [weak self] in self?.notificationProblem = $0 }
        notifier.onOpen = { [weak self] _ in self?.openPanel?() }
        notifier.onOpenRelease = { [weak self] release in self?.installUpdate(release) }
        notifier.onOpenInbox = { [weak self] id in
            guard let self else { return }
            if let openInboxItem { openInboxItem(id) } else { openPanel?() }
        }
        if serve {
            startServer(paths: paths)
            configureHotkey()
            scheduleUpdates(first: true)
        }
        Task { [weak self] in await self?.checkAgent() }
    }

    nonisolated static var defaultPort: Int { Int(ProcessInfo.processInfo.environment["EKIBEN_PORT"] ?? "") ?? 7650 }

    private func startServer(paths: Paths) {
        let server = EkibenServer(tools: Tools(paths: paths, control: engine), token: token)
        self.server = server
        let port = port
        Task { [weak self] in
            await server.serve(port: port) { [weak self] problem in
                await MainActor.run {
                    if self?.serverProblem != problem { self?.serverProblem = problem }
                }
            }
        }
        Task { [weak self] in
            while !Task.isCancelled {
                let seen = await server.lastSeen()
                guard let self else { return }
                let names = seen.sorted { $0.value > $1.value }.map(\.key)
                if names != connected { connected = names }
                if seen != connectedAt { connectedAt = seen }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    /// "MCP on · Claude Code connected".
    var mcpStatus: String {
        if serverProblem != nil { return "MCP off · can't listen on port \(port)" }
        if connected.isEmpty { return "MCP on · no agent connected yet" }
        return "MCP on · \(ListFormatter.localizedString(byJoining: connected)) connected"
    }

    func reloadTemplates() async {
        let paths = engine.paths
        let catalog = await Task.detached { TemplateStore(paths: paths).load() }.value
        presets = Preset.all + catalog.presets
        templateProblems = catalog.problems
        templateUpdates = catalog.updates
    }

    var agentGuideFile: URL { engine.paths.guide }
    var agentGuideURL: URL { URL(string: "http://127.0.0.1:\(port)/guide.md")! }
    var agentGuidePrompt: String {
        "Before using Ekiben, read the local guide at \(String(reflecting: agentGuideFile.path)) and follow it. Data folder: \(String(reflecting: engine.paths.root.path)). Then use the configured ekiben MCP tools."
    }
    /// A read-only preview, or why there is none. It leaves `connectionProblem` alone: a check that follows a failed
    /// Connect or Repair must not hide why it failed.
    func planAgentConnection(_ harness: AgentHarness) async -> Result<AgentConnectionPlan, AgentPlanProblem> {
        do { return .success(try await agentConnector.plan(harness)) }
        catch { return .failure(AgentPlanProblem(text: error.localizedDescription)) }
    }
    func agentInstalled(_ harness: AgentHarness) async -> Bool { await agentConnector.isInstalled(harness) }
    func applyAgentConnection(_ plan: AgentConnectionPlan) async -> String? {
        connectionFailures[plan.harness] = nil
        do { try await agentConnector.apply(plan); return nil }
        catch { connectionFailures[plan.harness] = error.localizedDescription; return error.localizedDescription }
    }

    /// Points an agent's entry that uses another copy of Ekiben at this one, changing only its command.
    func repairAgentConnection(_ plan: AgentConnectionPlan) async -> String? {
        connectionFailures[plan.harness] = nil
        do { try await agentConnector.repair(plan); return nil }
        catch { connectionFailures[plan.harness] = error.localizedDescription; return error.localizedDescription }
    }

    func report(_ report: InboxReport) async -> String? {
        do { _ = try await engine.report(report); return nil } catch { return error.localizedDescription }
    }
    func markRead(_ item: InboxItem) {
        Task { do { try await engine.markRead(item.id) } catch { problem = error.localizedDescription } }
    }
    func markAllRead() {
        Task { do { try await engine.markAllRead() } catch { problem = error.localizedDescription } }
    }
    func removeInboxItem(_ item: InboxItem) {
        Task { do { try await engine.removeInboxItem(item.id) } catch { problem = error.localizedDescription } }
    }
    func loadInboxPage(cursor: String?) async -> InboxPage? {
        do { return try await engine.inboxPage(cursor: cursor) } catch { problem = error.localizedDescription; return nil }
    }

    func ask(_ request: String) { asker.ask(request) }

    /// The panel is on screen. True until the Presenter hides it, so a model without one always updates.
    @ObservationIgnored var panelShown = true { didSet { catchUp() } }
    @ObservationIgnored var windowShown = false { didSet { catchUp() } }

    private func catchUp() { if panelShown || windowShown, state != latest { show(latest) } }

    /// Takes a new engine state. The menu bar follows `latest`; the cards follow only while someone can see them, since
    /// a hidden panel lays itself out on every change. Until every card has something to show they follow too, so the
    /// first opening finds the panel ready.
    func apply(_ state: Engine.State) {
        latest = state
        let ready = state.widgets.allSatisfy { $0.isPaused || self.state.samples[$0.id] != nil }
        if panelShown || windowShown || !ready || widgets != state.widgets || broken != state.broken { show(state) }
        if unreadCount != state.unreadCount { unreadCount = state.unreadCount }
    }

    /// Gives each card its own part of the state, changed parts only.
    private func show(_ state: Engine.State) {
        self.state = state
        if widgets != state.widgets { widgets = state.widgets }
        if broken != state.broken { broken = state.broken }
        for widget in state.widgets { card(widget).update(widget, from: state) }
        if cards.count > state.widgets.count {
            let ids = Set(state.widgets.map(\.id))
            cards = cards.filter { ids.contains($0.key) }
        }
    }

    /// The card's state, kept for as long as the widget exists.
    func card(_ widget: Widget) -> CardState {
        if let card = cards[widget.id] { return card }
        let card = CardState(widget)
        card.update(widget, from: state)
        cards[widget.id] = card
        return card
    }
    var pinned: [Widget] { latest.widgets.filter { $0.pinned == true } }

    /// The menu bar icon: one tile stands out when anything needs the user (the same cards the edges, the summary and
    /// the badges count, warnings included), for a broken widget file or unread reports. Its words name what.
    var glance: Glance {
        let summary = summary(of: latest)
        return Glance(icon: .of(summary, broken: latest.broken.count, unread: latest.unreadCount),
                      words: Summary.attention(summary, broken: latest.broken.count, unread: latest.unreadCount)
                          ?? (summary.running > 0 ? "\(summary.running) running" : nil))
    }

    func approve(_ widget: Widget) {
        Task { try? await engine.approve(widget: widget.id) }
    }

    /// Runs the action, or asks first when it was never approved or changed since.
    func tap(_ action: Action, on widget: Widget) {
        Task {
            if await engine.actionVerdict(widget: widget.id, action: action.id) == .approved {
                await run(action, on: widget)
            } else {
                confirming = (widget.id, action)
            }
        }
    }

    /// Brings a Claude Code session to the front; the card says so when it can't.
    func open(_ session: AgentSession, on widget: Widget) {
        guard WidgetCard.opensSessions(widget, interactive: true) else { return }
        Task { card(widget).note = await SessionOpener.open(session, folder: FileManager.default.temporaryDirectory) }
    }

    func allowAndRun(_ action: Action, on widget: Widget) {
        confirming = nil
        Task {
            do { try await engine.approve(widget: widget.id, action: action.id) } catch {
                card(widget).note = error.localizedDescription
                return
            }
            await run(action, on: widget)
        }
    }

    private func run(_ action: Action, on widget: Widget) async {
        card(widget).note = "\(action.label)…"
        let (text, isError) = await engine.run(widget: widget.id, action: action.id)
        card(widget).note = isError ? text : nil
    }

    func togglePin(_ widget: Widget) {
        var changed = widget
        changed.pinned = widget.pinned == true ? nil : true
        _ = perform("\(changed.pinned == true ? "Pinned" : "Unpinned") \(widget.title)") {
            try WidgetStore(folder: engine.paths.widgets).save(changed)
        }
    }

    /// Whether "Ask Agent to Fix" has an agent to ask: the ask agent's program is installed. Without one, a broken card
    /// offers Show File and Remove instead.
    var canAskAgent: Bool { agentAvailable == true }

    /// Deletes a widget file that can't be read, with the same undo as any removal.
    func removeBroken(_ file: String) {
        _ = perform("Removed \(file)") {
            try FileManager.default.removeItem(at: engine.paths.widgets.appending(path: file))
        }
    }

    func reveal(broken file: String) {
        NSWorkspace.shared.activateFileViewerSelecting([engine.paths.widgets.appending(path: file)])
    }

    func remove(_ widget: Widget) {
        _ = perform("Removed \(widget.title)") {
            try WidgetStore(folder: engine.paths.widgets).delete(widget.id)
            Approvals(file: engine.paths.approvals).revoke(widget: widget.id)
        }
    }

    func update(_ widget: Widget) -> String? {
        perform("Edited \(widget.title)") {
            let store = WidgetStore(folder: engine.paths.widgets)
            guard store.get(widget.id) != nil else { throw StoreError.notFound(widget.id) }
            try store.save(widget)
        }
    }

    func duplicate(_ widget: Widget) -> String? {
        var copy = widget
        copy.pinned = nil
        copy.title = String((widget.title + " Copy").prefix(40))
        let result = add(copy)
        if result == nil { undoLabel = "Duplicated \(widget.title)" }
        return result
    }

    func refresh(_ widget: Widget) { Task { await engine.refresh(widget.id) } }

    func togglePause(_ widget: Widget) {
        var copy = widget
        copy.paused = widget.paused == true ? nil : true
        _ = perform("\(copy.paused == true ? "Paused" : "Resumed") \(widget.title)") {
            try WidgetStore(folder: engine.paths.widgets).save(copy)
        }
    }

    func move(_ widget: Widget, by offset: Int) {
        guard offset != 0 else { return }
        _ = perform("Moved \(widget.title)") {
            let store = WidgetStore(folder: engine.paths.widgets)
            var ordered = store.load().widgets
            guard let index = ordered.firstIndex(where: { $0.id == widget.id }) else { throw StoreError.notFound(widget.id) }
            let destination = min(max(0, index + offset), ordered.count - 1)
            guard destination != index else { return }
            ordered.insert(ordered.remove(at: index), at: destination)
            for (index, var item) in ordered.enumerated() { item.order = index; try store.save(item) }
        }
    }

    func undo() {
        guard let undoChanges else { return }
        let problems = undoChanges.undo()
        self.undoChanges = nil; undoLabel = nil
        problem = problems.isEmpty ? nil : problems.joined(separator: "\n")
        Task { await engine.reload() }
    }

    /// Every local config edit shares the same conflict-aware undo mechanism as agent changes.
    @discardableResult
    private func perform(_ label: String, _ body: () throws -> Void) -> String? {
        do {
            try engine.paths.create()
            let before = try FileSnapshot.capture(engine.paths)
            var failure: String?
            do { try body() } catch { failure = error.localizedDescription }
            let changes = FileChanges(before: before, after: try FileSnapshot.capture(engine.paths))
            if !changes.isEmpty { undoChanges = changes; undoLabel = label }
            problem = failure
            Task { await engine.reload() }
            return failure
        } catch {
            problem = error.localizedDescription
            return problem
        }
    }

    /// The widget a preset makes with these values and options, or why it can't.
    func draft(_ preset: Preset, values: [String: String], options: WidgetOptions) -> Result<Widget, Error> {
        Result {
            var widget = try preset.make(values.filter { !$0.value.isEmpty })
            options.apply(to: &widget)
            return widget
        }
    }

    /// The panel shows the first-run box's empty places: while it has no widget, then until they're filled or hidden.
    var packing: Bool { broken.isEmpty && (widgets.isEmpty || storedSettings.packing == true) }

    func hidePlaces() {
        var changed = settings
        changed.packing = nil
        settings = changed
    }

    /// Puts a first-run widget in its place; the others stay on offer.
    @discardableResult
    func add(_ starter: Starter, values: [String: String] = [:]) -> String? {
        // The files, not `widgets`: a second tap can come before the engine has read the first one's.
        guard let preset = Preset.named(starter.rawValue),
              !WidgetStore(folder: engine.paths.widgets).load().widgets.contains(where: { $0.preset == preset.id }) else { return nil }
        switch draft(preset, values: values, options: WidgetOptions()) {
        case let .failure(error): return WidgetStore.describe(error)
        case var .success(widget):
            widget.title = starter.title
            widget.order = Starter.allCases.firstIndex(of: starter)! + 1
            if storedSettings.packing != true {
                var changed = settings
                changed.packing = true
                settings = changed
            }
            return add(widget)
        }
    }

    /// Adds the weather once Open-Meteo knows the city; else says why, and adds nothing. Nor does it add anything when
    /// the form was left (its task cancelled) or the places hidden before the answer came.
    func addWeather(city: String) async -> String? {
        switch draft(Preset.weather, values: ["city": city], options: WidgetOptions()) {
        case let .failure(error): return WidgetStore.describe(error)
        case let .success(widget):
            let why = await engine.problem(adding: widget)
            guard !Task.isCancelled, packing else { return nil }
            if let why { return why }
            return add(.weather, values: ["city": city])
        }
    }

    /// Adds a widget, last unless it has a place; the error text when it can't.
    func add(_ draft: Widget) -> String? {
        perform("Added \(draft.title)") {
            var widget = draft
            let store = WidgetStore(folder: engine.paths.widgets)
            var id = widget.id, n = 2
            while store.get(id) != nil {
                let suffix = "-\(n)"
                id = String(widget.id.prefix(40 - suffix.count)) + suffix
                n += 1
            }
            widget.id = id
            widget.order = draft.order ?? (store.load().widgets.compactMap(\.order).max() ?? widgets.count) + 1
            try store.save(widget)
        }
    }

    func saveCredential(reference: String, value: String) -> String? {
        do {
            try credentials.save(value, as: reference)
            credentialReferences = try credentials.references()
            return nil
        } catch { return error.localizedDescription }
    }

    func removeCredential(reference: String) -> String? {
        do {
            try credentials.remove(reference)
            credentialReferences = try credentials.references()
            return nil
        } catch { return error.localizedDescription }
    }

    func report(for widget: Widget) -> RunReport? { state.reports[widget.id] }

    func copyReport(for widget: Widget) {
        guard let report = report(for: widget) else { return }
        copy(report.copyText())
    }

    func openFolder() { NSWorkspace.shared.open(engine.paths.root) }

    func reveal(_ widget: Widget) {
        NSWorkspace.shared.activateFileViewerSelecting([engine.paths.widgets.appending(path: "\(widget.id).json")])
    }

    /// Shows the first file the command names (the script) in Finder.
    func reveal(command: [String]) {
        let files = command.map(Runner.expand).filter { $0.hasPrefix("/") && FileManager.default.fileExists(atPath: $0) }
        if let file = files.last { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file)]) }
    }

    var settings: Settings {
        get { storedSettings }
        set {
            do {
                try newValue.save(engine.paths)
                let agentChanged = storedSettings.agent != newValue.agent
                let updatesChanged = storedSettings.checkForUpdates != newValue.checkForUpdates
                storedSettings = newValue
                if updatesChanged {
                    updateGeneration += 1
                    availableUpdate = nil
                    scheduleUpdates(first: true)
                }
                configureHotkey()
                if agentChanged { Task { [weak self] in await self?.checkAgent() } }
            } catch { problem = error.localizedDescription }
        }
    }

    /// Check Now is available even when automatic checks are off.
    func checkForUpdates() async {
        guard !checkingForUpdates else { return }
        checkingForUpdates = true
        let generation = updateGeneration
        let release = await updateChecker.check(currentVersion: appVersion)
        defer { checkingForUpdates = false }
        guard generation == updateGeneration, !Task.isCancelled else { return }
        availableUpdate = release
        var settings = storedSettings
        settings.updateLastCheck = Date()
        if let release, UpdateChecker.shouldNotify(release, lastNotified: settings.updateLastNotified,
                                                   enabled: settings.notificationsEnabled == true) {
            let sent: Bool
            if let updateNotification { sent = await updateNotification(release) }
            else { sent = await notifier.update(release, installable: updater.canInstall) }
            if sent { settings.updateLastNotified = release.version }
        }
        // A notification submission may suspend: preserve settings changed in the meantime.
        var latest = storedSettings
        latest.updateLastCheck = settings.updateLastCheck
        latest.updateLastNotified = settings.updateLastNotified
        do { try latest.save(engine.paths); storedSettings = latest } catch { /* Release checks stay quiet. */ }
        scheduleUpdates()
    }

    var canInstallUpdates: Bool { updater.canInstall }

    /// What the update spot says: a newer installed version first (restarting needs no download), then a release.
    var updateBanner: UpdateBanner? { UpdateBanner.of(installed: installedUpdate, available: availableUpdate) }

    /// Called each time the panel opens: reads the bundle's Info.plist by path, so a replaced bundle is seen.
    func checkInstalledVersion() {
        guard let appBundle else { return }
        let found = InstalledUpdate.version(of: appBundle, newerThan: appVersion)
        if found != installedUpdate { installedUpdate = found }
    }

    /// Quits and opens the same app path again, which now holds the newer version. Nothing is downloaded.
    /// The folder and port this instance actually opened, absolute, however they were given (`--home`,
    /// `EKIBEN_HOME`, relative or not): the replacement starts from another working directory.
    var restartArguments: [String] {
        LaunchOptions(home: engine.paths.root.standardizedFileURL.path, port: port, noMenuBar: Launch.noMenuBar)
            .relaunchArguments(from: URL(fileURLWithPath: "/", isDirectory: true))
    }

    func restartIntoInstalledVersion() {
        guard let appBundle else { return }
        do {
            try InstalledUpdate.restart(appBundle, arguments: restartArguments) { NSApp.terminate(nil) }
        } catch { problem = "Couldn't restart Ekiben: \(error.localizedDescription). Quit it and open it again." }
    }

    /// Sparkle downloads, checks the signature and relaunches; a build without it opens the release page.
    func installUpdate(_ release: AppRelease) {
        if updater.canInstall { updater.install() }
        else if UpdateChecker.isReleaseURL(release.url) { NSWorkspace.shared.open(release.url) }
    }

    func updateAfterWake() {
        guard storedSettings.checkForUpdates != false,
              UpdateChecker.isDue(lastCheck: storedSettings.updateLastCheck) else { return }
        Task { [weak self] in await self?.checkForUpdates() }
    }

    private func scheduleUpdates(first: Bool = false) {
        updateSchedule?.cancel()
        guard integrationsEnabled, storedSettings.checkForUpdates != false else { return }
        let remaining = storedSettings.updateLastCheck.map { UpdateChecker.interval - Date().timeIntervalSince($0) } ?? 0
        let delay = max(first ? 60 : 1, remaining)
        updateSchedule = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            await self?.checkForUpdates()
        }
    }

    func checkAgent() async {
        let agent = storedSettings.currentAgent
        agentAvailable = nil
        let path = await Runner.loginPath()
        guard agent == storedSettings.currentAgent else { return }
        agentAvailable = agent.command.first.map { Runner.resolve($0, path: path) != nil } ?? false
    }

    func setNotificationsEnabled(_ enabled: Bool) async {
        notificationRequest += 1
        let request = notificationRequest
        notificationProblem = nil
        if enabled {
            do {
                let allowed = try await notifier.requestPermission()
                guard request == notificationRequest else { return }
                var changed = settings
                changed.notificationsEnabled = allowed
                settings = changed
                if !allowed { notificationProblem = "Notifications are disabled in macOS Settings. Enable them there to receive alerts." }
            } catch {
                guard request == notificationRequest else { return }
                notificationProblem = error.localizedDescription
                var changed = settings; changed.notificationsEnabled = false; settings = changed
            }
        } else {
            var changed = settings; changed.notificationsEnabled = false; settings = changed
        }
    }

    private func configureHotkey() {
        guard integrationsEnabled, menuBarEnabled else { return }
        do {
            try hotkey.configure(storedSettings.hotkey ?? HotkeySettings()) { [weak self] in self?.openPanel?() }
            hotkeyProblem = nil
        } catch { hotkeyProblem = error.localizedDescription }
    }

    /// Only navigation and sampling are exposed to other apps; links cannot execute actions.
    @discardableResult
    func handleURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "ekiben", url.user == nil, url.password == nil,
              url.port == nil, url.query == nil, url.fragment == nil else { return false }
        switch url.host?.lowercased() {
        case "open" where url.path.isEmpty || url.path == "/":
            openPanel?(); return true
        case "settings" where url.path.isEmpty || url.path == "/":
            showWindow?(.settings); return true
        case "add" where url.path.isEmpty || url.path == "/":
            showWindow?(.add); return true
        case "widgets" where url.path.isEmpty || url.path == "/":
            showWindow?(.widgets); return true
        case "inbox" where url.path.isEmpty || url.path == "/":
            showWindow?(.inbox); return true
        case "edit", "details":
            let components = url.pathComponents.filter { $0 != "/" }
            guard components.count == 1, widgets.contains(where: { $0.id == components[0] }) else { return false }
            showWindow?(url.host?.lowercased() == "edit" ? .edit(components[0]) : .details(components[0])); return true
        case "refresh":
            let components = url.pathComponents.filter { $0 != "/" }
            guard components.count == 1, let widget = widgets.first(where: { $0.id == components[0] }) else { return false }
            refresh(widget); return true
        default: return false
        }
    }

    // MARK: MCP setup

    var mcpURL: String { "http://127.0.0.1:\(port)/mcp" }

    var claudeCommand: String {
        "claude mcp add --scope user --transport http ekiben \(mcpURL) --header \"Authorization: Bearer \(token)\""
    }

    var mcpJSON: String {
        #"{"mcpServers": {"ekiben": {"type": "http", "url": "\#(mcpURL)", "headers": {"Authorization": "Bearer \#(token)"}}}}"#
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
