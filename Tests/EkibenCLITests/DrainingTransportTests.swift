import Foundation
import MCP
import System
import Testing
@testable import EkibenCLI

@Suite struct DrainingTransportTests {
    /// `printf '<initialize>\n<call>\n' | ekiben-cli mcp`: input ends right after the requests, while a call is
    /// still running. Both replies must still be written before the server finishes.
    @Test func answersPipedRequestsBeforeEndingAtEOF() async throws {
        var input: [Int32] = [0, 0], output: [Int32] = [0, 0]
        #expect(pipe(&input) == 0 && pipe(&output) == 0)
        let server = Server(name: "test", version: "1", capabilities: .init(tools: .init()))
        await server.setHandler(for: ListTools.self) { _, _ in
            try await Task.sleep(for: .milliseconds(300))
            return .init(tools: [Tool(name: "slow", description: "Slow", inputSchema: .object([:]))])
        }
        let transport = DrainingTransport(StdioTransport(input: FileDescriptor(rawValue: input[0]), output: FileDescriptor(rawValue: output[1])))
        try await server.start(transport: transport)
        let requests = """
            {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}
            {"jsonrpc":"2.0","method":"notifications/initialized"}
            {"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}

            """
        _ = requests.withCString { write(input[1], $0, strlen($0)) }
        close(input[1])
        try await server.waitUntilFinished()
        close(output[1])
        let replies = FileHandle(fileDescriptor: output[0], closeOnDealloc: true).readDataToEndOfFile()
        let ids = String(decoding: replies, as: UTF8.self).split(separator: "\n").compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])?["id"] as? Int
        }
        #expect(ids.sorted() == [1, 2])
        #expect(String(decoding: replies, as: UTF8.self).contains("slow"))
        close(input[0])
    }

    @Test func tracksRequestAndResponseIds() {
        let batch = Data(#"[{"jsonrpc":"2.0","id":1,"method":"a"},{"jsonrpc":"2.0","method":"note"},{"jsonrpc":"2.0","id":"x","method":"b"}]"#.utf8)
        #expect(DrainingTransport<StdioTransport>.ids(in: batch, requests: true) == ["1", "\"x\""])
        #expect(DrainingTransport<StdioTransport>.ids(in: Data(#"{"jsonrpc":"2.0","id":1,"result":{}}"#.utf8), requests: false) == ["1"])
        #expect(DrainingTransport<StdioTransport>.ids(in: Data(#"{"jsonrpc":"2.0","id":1,"result":{}}"#.utf8), requests: true).isEmpty)
    }
}
