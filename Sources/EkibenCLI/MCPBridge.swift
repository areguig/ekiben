import EkibenCore
import Foundation
import MCP

/// A per-agent stdio connection to the running app. Harness configs contain no bearer token.
actor MCPBridge {
    private let paths: Paths
    private let port: Int
    private var client: MCP.Client?
    /// Set once initialize failed to reach the app, so calls fail with its reason instead of waiting.
    private var problem: MCPError?
    /// Calls that arrived before initialize finished connecting: a piped client sends them without waiting.
    private var waiting: [CheckedContinuation<MCP.Client, Error>] = []
    /// Set while initialize is opening the app connection, so a repeated initialize can't open a second one.
    private var connecting = false
    /// The agent's client info from initialize, kept to open the app connection again after the app restarts.
    private var info: MCP.Implementation?
    /// The one reconnect in flight: concurrent requests that find the session gone all wait for it.
    private var reconnecting: Task<MCP.Client, Error>?
    /// Each app session's transport, to end that session on the app when it's left.
    private var transports: [ObjectIdentifier: HTTPClientTransport] = [:]
    /// Set once the bridge closes: a handshake that finishes afterwards is ended, never used.
    private var closed = false
    static let closing = "The bridge is closing"
    static let notRunning = "Ekiben isn't running; open it and try again"

    /// How long one request to the app may take; a test shortens it.
    private let requestTimeout: TimeInterval
    /// How long closing waits for a reconnect in flight before the process exits anyway; a test shortens it.
    private let closeTimeout: Duration

    init(paths: Paths, port: Int, requestTimeout: TimeInterval = 10, closeTimeout: Duration? = nil) {
        self.paths = paths; self.port = port; self.requestTimeout = requestTimeout
        self.closeTimeout = closeTimeout ?? .seconds(requestTimeout + 2)
    }

    static func run(paths: Paths, port: Int) async throws {
        try await run(paths: paths, port: port, transport: StdioTransport())
    }

    /// `drainPatience`: how long requests read before input ended may still take; a test shortens it.
    static func run(paths: Paths, port: Int, transport: some Transport, requestTimeout: TimeInterval = 10,
                    drainPatience: Duration = .seconds(30), closeTimeout: Duration? = nil) async throws {
        let bridge = MCPBridge(paths: paths, port: port, requestTimeout: requestTimeout, closeTimeout: closeTimeout)
        try await bridge.serve(transport, drainPatience: drainPatience)
    }

    /// Serves one agent's stdio session until its input ends, then closes.
    func serve(_ transport: some Transport, drainPatience: Duration = .seconds(30)) async throws {
        let bridge = self
        // Handshake only: agents connect with initialize, and that is when the bridge reaches the app.
        let server = Server(name: "ekiben", version: "1", instructions: Guide.instructions, capabilities: .init(tools: .init()),
                            configuration: .handshake, admissionCheck: { context in
            if context.method == Initialize.name, let info = context.clientInfo { try await bridge.connect(info) }
        })
        await server.setHandler(for: ListTools.self) { params, _ in try await bridge.list(cursor: params.cursor) }
        await server.setHandler(for: CallTool.self) { params, _ in try await bridge.call(params) }
        try await server.start(transport: DrainingTransport(transport, patience: drainPatience))
        do { try await server.waitUntilFinished() } catch { await bridge.close(); throw error }
        await bridge.close()
    }

    /// Opens the app connection once. The SDK runs this check for every initialize and marks the session
    /// initialized only after it returns, so a repeat can't be left to the SDK: any initialize after the first,
    /// still connecting or connected, is refused here.
    private func connect(_ info: MCP.Implementation) async throws {
        if connecting { throw MCPError.invalidRequest("Already initializing") }
        // `info` stays set while a reconnect replaces the app session, so a repeat then is refused too.
        if client != nil || self.info != nil { throw MCPError.invalidRequest("Already initialized") }
        connecting = true
        problem = nil
        defer { connecting = false }
        do {
            let client = try await open(info)
            if closed { await end(client); throw MCPError.internalError(Self.closing) }
            resolve(.success(client)); self.info = info
        } catch { resolve(.failure(error)); throw error }
    }

    private func resolve(_ result: Result<MCP.Client, Error>) {
        switch result {
        case let .success(client): self.client = client
        case let .failure(error): problem = error as? MCPError ?? .internalError(error.localizedDescription)
        }
        let waiting = waiting
        self.waiting = []
        waiting.forEach { $0.resume(with: result) }
    }

    /// The app connection, waiting for initialize when a call arrives first, and opening it again when an earlier
    /// reconnect failed (the app wasn't running yet).
    private func connected() async throws -> MCP.Client {
        if closed { throw MCPError.internalError(Self.closing) }
        if let client { return client }
        if info != nil { return try await reconnect(replacing: nil) }
        if let problem { throw problem }
        return try await withCheckedThrowingContinuation { waiting.append($0) }
    }

    /// Opens a new app session after `stale` stopped working; the agent's stdio session stays initialized. Requests
    /// that fail together share one reconnect, and one that fails after another request already reconnected uses it.
    private func reconnect(replacing stale: MCP.Client?) async throws -> MCP.Client {
        if let client, client !== stale { return client }
        if let reconnecting { return try await reconnecting.value }
        guard let info else { throw MCPError.internalError("Not initialized") }
        client = nil
        // The task clears its own marker when it ends: a request that finds it still set after that would be handed
        // a session that may already have failed.
        let task = Task { try await self.reopen(info) }
        reconnecting = task
        if let stale { await end(stale) }
        return try await task.value
    }

    private func reopen(_ info: MCP.Implementation) async throws -> MCP.Client {
        defer { reconnecting = nil }
        return try await adopt(try await open(info))
    }

    /// A session that expired is never used again: the SDK has dropped its id, so later requests on it would get a
    /// plain 404 that proves nothing. The next request opens a new one. The client is retired too (it would keep its
    /// receive loop and URL session); only the same client is cleared, so a late failure never drops a newer one.
    private func forget(_ expired: MCP.Client) async {
        if client === expired { client = nil }
        await end(expired)
    }

    /// App sessions the bridge still holds a client for.
    var openSessions: Int { transports.count }

    /// The reconnect itself publishes the new session, so closing finds it even while the request that started the
    /// reconnect is still busy (ending the old one). A session that opened after the bridge closed is ended on the
    /// app, never used.
    private func adopt(_ fresh: MCP.Client) async throws -> MCP.Client {
        if closed { await end(fresh); throw MCPError.internalError(Self.closing) }
        client = fresh
        return fresh
    }

    /// What a failed request proves. Only an expired session (the server's 404 for an unknown session id, which no
    /// handler saw) or a refused connection (nothing was sent) proves a request never ran.
    enum Failure: Equatable {
        case sessionExpired, refused
        /// The connection broke or timed out: the request may have run.
        case connectionLost
        /// An answer from the app (auth, protocol, a tool error): the session is fine.
        case answered
    }

    static func failure(_ error: Error) -> Failure {
        var error = error
        if case let .transportError(inner)? = error as? MCPError {
            if let status = inner as? HTTPStatusError { return status.isSessionExpired ? .sessionExpired : .answered }
            error = inner
        }
        guard let url = error as? URLError else { return .answered }
        switch url.code {
        case .cannotConnectToHost: return .refused
        case .timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotFindHost, .secureConnectionFailed: return .connectionLost
        default: return .answered
        }
    }

    /// Runs `request` on the app session. When the session is gone it reconnects once; the request is sent again
    /// only when `replay` allows it for what the failure proves.
    private func relay<T: Sendable>(replay: (Failure) -> Bool,
                                    _ request: @Sendable (MCP.Client) async throws -> T) async throws -> T {
        let client = try await connected()
        do { return try await request(client) } catch {
            let failure = Self.failure(error)
            guard failure != .answered else { throw error }
            let fresh: MCP.Client
            do { fresh = try await reconnect(replacing: client) } catch {
                throw failure == .refused || Self.failure(error) == .refused ? MCPError.internalError(Self.notRunning) : error
            }
            guard replay(failure) else { throw error }
            do { return try await request(fresh) } catch {
                // Sent once again only; a new session that expired meanwhile is left for the next request to replace.
                if Self.failure(error) == .sessionExpired { await forget(fresh) }
                throw error
            }
        }
    }

    private func open(_ info: MCP.Implementation) async throws -> MCP.Client {
        guard Self.token(paths) != nil else { throw MCPError.internalError("Open Ekiben first; its local connection token is missing") }
        let paths = paths
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = requestTimeout
        let transport = HTTPClientTransport(endpoint: URL(string: "http://127.0.0.1:\(port)/mcp")!, configuration: config,
            opensStandaloneStream: false, requestModifier: { request in
                // Read at request time so token rotation needs no harness config changes.
                if let token = Self.token(paths) { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            })
        let client = MCP.Client(name: info.name, version: info.version, configuration: .handshake)
        do { _ = try await client.connect(transport: transport) }
        catch {
            // The app may have opened the session before the handshake failed or was cancelled.
            await endSession(transport)
            await client.disconnect()
            // "Open Ekiben" only when nothing answers on the port; an auth or protocol failure says what it is.
            if Self.failure(error) == .refused { throw MCPError.internalError(Self.notRunning) }
            throw MCPError.internalError("Cannot connect to Ekiben on port \(port): \(error.localizedDescription)")
        }
        transports[ObjectIdentifier(client)] = transport
        return client
    }

    /// Leaves an app session: ends it on the app (the SDK's client only drops it locally, so the app would keep it
    /// until it expires), then disconnects. Best effort: an app that's gone has nothing to end.
    private func end(_ client: MCP.Client) async {
        if let transport = transports.removeValue(forKey: ObjectIdentifier(client)) { await endSession(transport) }
        await client.disconnect()
    }

    private func endSession(_ transport: HTTPClientTransport) async {
        if let id = await transport.sessionID {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/mcp")!, timeoutInterval: 2)
            request.httpMethod = "DELETE"
            request.setValue(id, forHTTPHeaderField: HTTPHeaderName.sessionID)
            if let token = Self.token(paths) { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            let config = URLSessionConfiguration.ephemeral
            config.connectionProxyDictionary = [:]
            // On a task of its own: the request that left the session is often cancelled by then (the agent is gone).
            let sent = request
            await Task { _ = try? await URLSession(configuration: config).data(for: sent) }.value
        }
    }

    private static func token(_ paths: Paths) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: paths.token) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 4097), data.count <= 4096,
              let value = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    /// Listing changes nothing, so it is sent once more on the new session whatever broke the old one.
    private func list(cursor: String?) async throws -> ListTools.Result {
        let result = try await relay(replay: { _ in true }) { try await $0.listTools(cursor: cursor) }
        return .init(tools: result.tools, nextCursor: result.nextCursor)
    }
    /// A call may have done something (run_action) even if its answer was lost: it is sent again only when the
    /// failure proves it never reached a handler.
    private func call(_ params: CallTool.Parameters) async throws -> CallTool.Result {
        let result = try await relay(replay: { $0 == .sessionExpired || $0 == .refused }) {
            try await $0.callTool(name: params.name, arguments: params.arguments, meta: params.meta)
        }
        return .init(content: result.content, isError: result.isError)
    }
    private func close() async {
        // A reconnect in flight is left to finish and is then ended (`adopt`): cancelled, its session could open on
        // the app with an id that never reaches the bridge. The process exits once this returns, so it waits for that,
        // for at most one request's time.
        closed = true
        if let pending = reconnecting {
            // Whichever comes first resumes; the other is left behind (a task group would wait for both).
            let timeout = closeTimeout
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                let once = Once(done)
                Task { _ = try? await pending.value; once.resume() }
                Task { try? await Task.sleep(for: timeout); once.resume() }
            }
        }
        if let client { await end(client) }
        client = nil
        resolve(.failure(MCPError.internalError("The bridge is closing")))
    }
}

/// Resumes a continuation the first time only.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    init(_ continuation: CheckedContinuation<Void, Never>) { self.continuation = continuation }
    func resume() { lock.withLock { let c = continuation; continuation = nil; return c }?.resume() }
}
