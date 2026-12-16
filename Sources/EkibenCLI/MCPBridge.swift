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

    init(paths: Paths, port: Int) { self.paths = paths; self.port = port }

    static func run(paths: Paths, port: Int) async throws {
        try await run(paths: paths, port: port, transport: StdioTransport())
    }

    static func run(paths: Paths, port: Int, transport: some Transport) async throws {
        let bridge = MCPBridge(paths: paths, port: port)
        // Handshake only: agents connect with initialize, and that is when the bridge reaches the app.
        let server = Server(name: "ekiben", version: "1", instructions: Guide.instructions, capabilities: .init(tools: .init()),
                            configuration: .handshake, admissionCheck: { context in
            if context.method == Initialize.name, let info = context.clientInfo { try await bridge.connect(info) }
        })
        await server.setHandler(for: ListTools.self) { params, _ in try await bridge.list(cursor: params.cursor) }
        await server.setHandler(for: CallTool.self) { params, _ in try await bridge.call(params) }
        try await server.start(transport: DrainingTransport(transport))
        do { try await server.waitUntilFinished() } catch { await bridge.close(); throw error }
        await bridge.close()
    }

    /// Opens the app connection once. The SDK runs this check for every initialize and marks the session
    /// initialized only after it returns, so a repeat can't be left to the SDK: any initialize after the first,
    /// still connecting or connected, is refused here.
    private func connect(_ info: MCP.Implementation) async throws {
        if connecting { throw MCPError.invalidRequest("Already initializing") }
        if client != nil { throw MCPError.invalidRequest("Already initialized") }
        connecting = true
        problem = nil
        defer { connecting = false }
        do { resolve(.success(try await open(info))) }
        catch { resolve(.failure(error)); throw error }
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

    /// The app connection, waiting for initialize when a call arrives first.
    private func connected() async throws -> MCP.Client {
        if let client { return client }
        if let problem { throw problem }
        return try await withCheckedThrowingContinuation { waiting.append($0) }
    }

    private func open(_ info: MCP.Implementation) async throws -> MCP.Client {
        guard Self.token(paths) != nil else { throw MCPError.internalError("Open Ekiben first; its local connection token is missing") }
        let paths = paths
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = 10
        let transport = HTTPClientTransport(endpoint: URL(string: "http://127.0.0.1:\(port)/mcp")!, configuration: config,
            opensStandaloneStream: false, requestModifier: { request in
                // Read at request time so token rotation needs no harness config changes.
                if let token = Self.token(paths) { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            })
        let client = MCP.Client(name: info.name, version: info.version, configuration: .handshake)
        do { _ = try await client.connect(transport: transport) }
        catch {
            await client.disconnect()
            throw MCPError.internalError("Cannot connect to Ekiben; open the app and check its port")
        }
        return client
    }

    private static func token(_ paths: Paths) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: paths.token) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 4097), data.count <= 4096,
              let value = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    private func list(cursor: String?) async throws -> ListTools.Result {
        let result = try await connected().listTools(cursor: cursor)
        return .init(tools: result.tools, nextCursor: result.nextCursor)
    }
    private func call(_ params: CallTool.Parameters) async throws -> CallTool.Result {
        let result = try await connected().callTool(name: params.name, arguments: params.arguments, meta: params.meta)
        return .init(content: result.content, isError: result.isError)
    }
    private func close() async {
        await client?.disconnect()
        client = nil
        resolve(.failure(MCPError.internalError("The bridge is closing")))
    }
}
