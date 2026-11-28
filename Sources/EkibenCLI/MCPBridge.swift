import EkibenCore
import Foundation
import MCP

/// A per-agent stdio connection to the running app. Harness configs contain no bearer token.
actor MCPBridge {
    private let paths: Paths
    private let port: Int
    private var client: MCP.Client?

    init(paths: Paths, port: Int) { self.paths = paths; self.port = port }

    static func run(paths: Paths, port: Int) async throws {
        let bridge = MCPBridge(paths: paths, port: port)
        let server = Server(name: "ekiben", version: "1", instructions: Guide.instructions, capabilities: .init(tools: .init()))
        await server.withMethodHandler(ListTools.self) { params in try await bridge.list(cursor: params.cursor) }
        await server.withMethodHandler(CallTool.self) { params in try await bridge.call(params) }
        try await server.start(transport: StdioTransport(), initializeHook: { info, _ in try await bridge.connect(info) })
        await server.waitUntilCompleted()
        await bridge.close()
    }

    private func connect(_ info: MCP.Client.Info) async throws {
        guard Self.token(paths) != nil else { throw MCPError.internalError("Open Ekiben first; its local connection token is missing") }
        let paths = paths
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = 10
        let transport = HTTPClientTransport(endpoint: URL(string: "http://127.0.0.1:\(port)/mcp")!, configuration: config,
            streaming: false, requestModifier: { request in
                var request = request
                // Read at request time so token rotation needs no harness config changes.
                if let token = Self.token(paths) { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
                return request
            })
        let client = MCP.Client(name: info.name, version: info.version)
        do { _ = try await client.connect(transport: transport) }
        catch {
            await client.disconnect()
            throw MCPError.internalError("Cannot connect to Ekiben; open the app and check its port")
        }
        self.client = client
    }

    private static func token(_ paths: Paths) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: paths.token) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 4097), data.count <= 4096,
              let value = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    private func list(cursor: String?) async throws -> ListTools.Result {
        guard let client else { throw MCPError.internalError("Ekiben is not connected") }
        let result = try await client.listTools(cursor: cursor)
        return .init(tools: result.tools, nextCursor: result.nextCursor)
    }
    private func call(_ params: CallTool.Parameters) async throws -> CallTool.Result {
        guard let client else { throw MCPError.internalError("Ekiben is not connected") }
        let result = try await client.callTool(name: params.name, arguments: params.arguments, meta: params._meta)
        return .init(content: result.content, isError: result.isError)
    }
    private func close() async { await client?.disconnect(); client = nil }
}
