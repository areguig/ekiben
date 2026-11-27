import AppKit
import EkibenCore
import EkibenMCP
import Observation

/// The app's state for its views: what the engine publishes, plus the few things only the user can do
/// (approve, run, pin, add, remove).
@MainActor @Observable
final class AppModel {
    private(set) var state = Engine.State()
    /// An action waiting for the user to allow it, shown inline on its card.
    var confirming: (widget: String, action: Action)?
    /// A short note per card after an action ("Stop failed …").
    private(set) var notes: [String: String] = [:]
    private(set) var serverProblem: String?
    /// Where the Ekiben window opens.
    var section: WindowSection = .presets(nil)
    /// Agents that used MCP in the last few minutes.
    private(set) var connected: [String] = []

    let engine: Engine
    let asker: Asker
    let port: Int
    let token: String
    private var server: EkibenServer?

    init(paths: Paths = .standard, port: Int = AppModel.defaultPort, serve: Bool = true) {
        engine = Engine(paths: paths)
        asker = Asker(paths: paths, port: port)
        self.port = port
        token = (try? paths.readToken()) ?? ""
        let engine = engine
        Task { [weak self] in
            await engine.start { state in Task { @MainActor in self?.state = state } }
        }
        if serve { startServer(paths: paths) }
    }

    nonisolated static var defaultPort: Int { Int(ProcessInfo.processInfo.environment["EKIBEN_PORT"] ?? "") ?? 7650 }

    private func startServer(paths: Paths) {
        let server = EkibenServer(tools: Tools(paths: paths, control: engine), token: token)
        self.server = server
        let port = port
        Task { [weak self] in
            do { try await server.run(port: port) } catch {
                self?.serverProblem = "Port \(port) is busy (\(error.localizedDescription))"
            }
        }
        Task { [weak self] in
            while !Task.isCancelled {
                let names = await server.clients()
                guard let self else { return }
                if names != connected { connected = names }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    /// "MCP on · Claude Code connected".
    var mcpStatus: String {
        if serverProblem != nil { return "MCP off · port \(port) busy" }
        if connected.isEmpty { return "MCP on · no agent connected yet" }
        return "MCP on · \(ListFormatter.localizedString(byJoining: connected)) connected"
    }

    func ask(_ request: String) { asker.ask(request) }

    var widgets: [Widget] { state.widgets }
    var pinned: [Widget] { state.widgets.filter { $0.pinned == true } }

    /// The menu bar icon asks for a look when a card needs the user.
    var needsAttention: Bool {
        state.samples.values.contains { sample in
            switch sample {
            case .needsApproval, .schemaError, .failed: true
            case let .output(out): out.status == .error
            case .waiting: false
            }
        } || !state.broken.isEmpty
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

    func allowAndRun(_ action: Action, on widget: Widget) {
        confirming = nil
        Task {
            do { try await engine.approve(widget: widget.id, action: action.id) } catch {
                notes[widget.id] = error.localizedDescription
                return
            }
            await run(action, on: widget)
        }
    }

    private func run(_ action: Action, on widget: Widget) async {
        notes[widget.id] = "\(action.label)…"
        let (text, isError) = await engine.run(widget: widget.id, action: action.id)
        notes[widget.id] = isError ? text : nil
    }

    func togglePin(_ widget: Widget) {
        var changed = widget
        changed.pinned = widget.pinned == true ? nil : true
        save(changed)
    }

    func remove(_ widget: Widget) {
        try? WidgetStore(folder: engine.paths.widgets).delete(widget.id)
        Approvals(file: engine.paths.approvals).revoke(widget: widget.id)
        Task { await engine.reload() }
    }

    /// The widget a preset makes with these values and options, or why it can't.
    func draft(_ preset: Preset, values: [String: String], options: WidgetOptions) -> Result<Widget, Error> {
        Result {
            var widget = try preset.make(values.filter { !$0.value.isEmpty })
            options.apply(to: &widget)
            return widget
        }
    }

    /// Adds a widget; the error text when it can't.
    func add(_ draft: Widget) -> String? {
        do {
            var widget = draft
            let store = WidgetStore(folder: engine.paths.widgets)
            var id = widget.id, n = 2
            while store.get(id) != nil { id = "\(widget.id)-\(n)"; n += 1 }
            widget.id = id
            widget.order = (widgets.compactMap(\.order).max() ?? widgets.count) + 1
            try store.save(widget)
            Task { await engine.reload() }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func save(_ widget: Widget) {
        try? WidgetStore(folder: engine.paths.widgets).save(widget)
        Task { await engine.reload() }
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
        get { Settings.load(engine.paths) }
        set { try? newValue.save(engine.paths) }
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
