import EkibenCore
import Foundation
import Hummingbird
import MCP
import NIOCore

/// Ekiben on 127.0.0.1 only: MCP at /mcp and pushed state at POST /state/<id>, both with the bearer token,
/// and GET /health. One MCP server per session, since an MCP server is initialized once per client.
public actor EkibenServer {
    private struct Session {
        let server: Server
        let transport: StatefulHTTPServerTransport
        let client: String
        var seen: Date
    }

    private let tools: Tools
    private let token: String
    private var sessions: [String: Session] = [:]

    public init(tools: Tools, token: String) {
        (self.tools, self.token) = (tools, token)
    }

    /// Serves until cancelled. When the port can't be bound, often because the previous Ekiben is still quitting,
    /// reports why and tries again, so the server comes up as soon as the port frees. `status` gets nil once listening.
    public func serve(port: Int, retryEvery delay: Duration = .seconds(2),
                      status: @escaping @Sendable (String?) async -> Void) async {
        while !Task.isCancelled {
            do {
                try await run(port: port) { await status(nil) }
                return
            } catch {
                guard !Task.isCancelled else { return }
                await status(Self.problem(error, port: port))
                try? await Task.sleep(for: delay)
            }
        }
    }

    /// Why the server isn't listening, in a line for settings. Only "address in use" says the port is taken.
    static func problem(_ error: any Error, port: Int) -> String {
        if let error = error as? IOError, error.errnoCode == EADDRINUSE {
            return "Port \(port) is used by another app; retrying"
        }
        return "Can't listen on port \(port): \(error); retrying"
    }

    /// Serves until cancelled.
    func run(port: Int, onRunning: @escaping @Sendable () async -> Void = {}) async throws {
        let router = Router()
        for method in [HTTPRequest.Method.post, .get, .delete] {
            router.on("mcp", method: method) { request, _ in try await self.mcp(request) }
        }
        router.post("state/:id") { request, context in
            try await self.push(request, id: context.parameters.get("id") ?? "")
        }
        router.post("inbox") { request, _ in try await self.report(request) }
        router.get("guide.md") { _, _ in
            var headers = HTTPFields()
            headers[.contentType] = "text/markdown; charset=utf-8"
            return Response(status: .ok, headers: headers, body: .init(byteBuffer: ByteBuffer(string: Guide.text)))
        }
        router.get("health") { _, _ in "ok" }
        let app = Application(router: router, configuration: .init(address: .hostname("127.0.0.1", port: port)),
                              onServerRunning: { _ in await onRunning() })
        try await app.runService(gracefulShutdownSignals: [])
    }

    func authorized(_ value: String?) -> Bool { value == "Bearer \(token)" }

    private func report(_ request: Request) async throws -> Response {
        guard authorized(request.headers[.authorization]) else { return Response(status: .unauthorized) }
        let body = try await request.body.collect(upTo: 1 << 20)
        guard let arguments = try? JSONDecoder().decode([String: Value].self, from: Data(buffer: body)) else {
            return Response(status: .badRequest, body: .init(byteBuffer: ByteBuffer(string: "Expected an InboxReport JSON object\n")))
        }
        let result = await tools.call("report", arguments)
        var headers = HTTPFields()
        headers[.contentType] = result.isError ? "text/plain; charset=utf-8" : "application/json"
        return Response(status: result.isError ? .badRequest : .ok, headers: headers,
                        body: .init(byteBuffer: ByteBuffer(string: result.text + "\n")))
    }

    private func push(_ request: Request, id: String) async throws -> Response {
        guard authorized(request.headers[.authorization]) else { return Response(status: .unauthorized) }
        let body = try await request.body.collect(upTo: 1 << 20)
        let (text, isError) = await tools.call("set_state", ["id": .string(id), "output": .string(String(buffer: body))])
        return Response(status: isError ? .badRequest : .ok, body: .init(byteBuffer: ByteBuffer(string: text + "\n")))
    }

    private func mcp(_ request: Request) async throws -> Response {
        let body = try await request.body.collect(upTo: 1 << 20)
        var headers: [String: String] = [:]
        for field in request.headers { headers[field.name.rawName] = field.value }
        let mcpRequest = MCP.HTTPRequest(method: request.method.rawValue, headers: headers,
                                         body: body.readableBytes > 0 ? Data(buffer: body) : nil, path: request.uri.path)
        return Self.response(from: await handle(mcpRequest))
    }

    func handle(_ request: MCP.HTTPRequest) async -> MCP.HTTPResponse {
        guard authorized(request.value(forHeader: "Authorization")) else {
            return .error(statusCode: 401, .invalidRequest("Ekiben needs its token: copy the MCP setup from Ekiben's settings"))
        }
        if let id = request.value(forHeader: HTTPHeaderName.sessionID), let session = sessions[id] {
            sessions[id]?.seen = Date()
            let response = await session.transport.handleRequest(request)
            if request.method == "DELETE", response.statusCode == 200 { sessions[id] = nil }
            return response
        }
        guard request.method == "POST", let body = request.body,
              let initialize = try? JSONDecoder().decode(Method.self, from: body), initialize.method == "initialize"
        else { return .error(statusCode: 404, .invalidRequest("Session not found; initialize first")) }

        let id = UUID().uuidString
        let transport = StatefulHTTPServerTransport(sessionIDGenerator: FixedID(id: id))
        // Handshake only: a session per initialize is what tells Ekiben which agent is talking to it.
        let server = Server(name: "ekiben", version: "1", instructions: Guide.instructions, capabilities: .init(tools: .init()),
                            configuration: .handshake)
        let tools = tools
        await server.setHandler(for: ListTools.self) { _, _ in .init(tools: Tools.list) }
        await server.setHandler(for: CallTool.self) { params, _ in
            let (text, isError) = await tools.call(params.name, params.arguments ?? [:])
            return .init(content: [.text(text)], isError: isError)
        }
        sessions[id] = Session(server: server, transport: transport, client: initialize.params?.clientInfo?.name ?? "an agent", seen: Date())
        do {
            try await server.start(transport: transport)
        } catch {
            sessions[id] = nil
            return .error(statusCode: 500, .internalError(error.localizedDescription))
        }
        return await transport.handleRequest(request)
    }

    /// How many agent sessions are open.
    var sessionCount: Int { sessions.count }

    /// Names of the agents that used MCP in the last `minutes`, most recent first.
    public func clients(minutes: Double = 10) -> [String] {
        lastSeen(minutes: minutes).sorted { $0.value > $1.value }.map(\.key)
    }

    /// When each agent last used MCP, for those seen in the last `minutes`.
    public func lastSeen(minutes: Double = 10) -> [String: Date] {
        let since = Date().addingTimeInterval(-minutes * 60)
        var seen: [String: Date] = [:]
        for session in sessions.values where session.seen > since {
            seen[session.client] = max(seen[session.client] ?? .distantPast, session.seen)
        }
        return seen
    }

    private struct Method: Decodable {
        struct Params: Decodable {
            struct Client: Decodable { let name: String? }
            let clientInfo: Client?
        }
        let method: String
        let params: Params?
    }

    private struct FixedID: SessionIDGenerator {
        let id: String
        func makeSessionID() -> String { id }
    }

    private static func response(from response: MCP.HTTPResponse) -> Response {
        var fields = HTTPFields()
        for (name, value) in response.headers {
            if let name = HTTPFields.Element.Name(name) { fields[name] = value }
        }
        let status = HTTPResponse.Status(code: response.statusCode)
        if case .stream(let events) = response.body {
            return Response(status: status, headers: fields, body: .init(asyncSequence: events.map { ByteBuffer(data: $0) }))
        }
        return Response(status: status, headers: fields, body: .init(byteBuffer: ByteBuffer(data: response.bodyData ?? Data())))
    }
}
