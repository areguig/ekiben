@testable import EkibenCore
import Foundation
import MCP
import Testing
@testable import EkibenMCP

/// Codex sends object-valued experimental capabilities, which the MCP SDK can't read: initialize must still
/// open a session, and Codex must count as an agent that talked to Ekiben.
@Suite struct CodexInitializeTests {
    @Test func codexInitializeOpensASessionAndCountsAsSeen() async throws {
        let paths = Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-codex-\(UUID().uuidString)"))
        let server = EkibenServer(tools: Tools(paths: paths, control: FakeControl()), token: "t")
        let body = Data(#"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{"experimental":{"codex/auth-change":{}},"extensions":{"codex/connection-lease":{}},"elicitation":{"form":{},"url":{}}},"clientInfo":{"name":"codex-mcp-client","title":"Codex","version":"0.178.0"}}}"#.utf8)
        let response = await server.handle(MCP.HTTPRequest(method: "POST", headers: [
            "Authorization": "Bearer t", "Content-Type": "application/json", "Accept": "application/json, text/event-stream",
        ], body: body, path: "/mcp"))
        #expect(response.statusCode == 200)
        // HTTP 200 and the session record come before the SDK decodes initialize: read the JSON-RPC reply itself.
        let reply = try #require(try await Self.message(id: 0, in: response))
        #expect(reply["error"] == nil, "\(reply)")
        let result = try #require(reply["result"] as? [String: Any])
        #expect(result["protocolVersion"] as? String == "2025-06-18")
        #expect((result["serverInfo"] as? [String: Any])?["name"] as? String == "ekiben")
        #expect(await server.lastSeen().keys.contains("codex-mcp-client"))
    }

    /// The JSON-RPC message with `id` in a JSON or SSE response body.
    private static func message(id: Int, in response: MCP.HTTPResponse) async throws -> [String: Any]? {
        var text = ""
        switch response.body {
        case .empty: break
        case let .data(data): text = String(decoding: data, as: UTF8.self)
        case let .stream(stream):
            for try await chunk in stream {
                text += String(decoding: chunk, as: UTF8.self)
                if text.contains("\"id\":\(id)") && text.hasSuffix("\n\n") { break }
            }
        }
        let candidates = text.contains("data:")
            ? text.components(separatedBy: "\n").filter { $0.hasPrefix("data:") }.map { String($0.dropFirst(5)) }
            : [text]
        for candidate in candidates {
            if let object = try? JSONSerialization.jsonObject(with: Data(candidate.utf8)) as? [String: Any],
               object["id"] as? Int == id { return object }
        }
        return nil
    }
}
