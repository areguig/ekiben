import Darwin
@testable import EkibenCore
import Foundation
import MCP
import System
import Testing
@testable import EkibenCLI
@testable import EkibenMCP

/// A control with no widgets loaded; the bridge tests only list widgets.
private actor EmptyControl: EkibenControl {
    func report(_ report: InboxReport) async throws -> (item: InboxItem, created: Bool) { throw StoreError.invalid(["Not used"]) }
    func inboxPage(limit: Int, cursor: String?) async throws -> InboxPage { throw StoreError.invalid(["Not used"]) }
    func card(_ id: String) async -> Sample? { nil }
    func reading(_ id: String) async -> Reading { Reading(sample: nil, last: nil, stale: false) }
    func verdict(_ widget: Widget) async -> Approvals.Verdict? { nil }
    func reload() async {}
    func run(widget: String, action: String) async -> (text: String, isError: Bool) { ("", false) }
}

/// Reads the bridge's replies one line at a time, failing instead of waiting forever.
private final class Replies: @unchecked Sendable {
    struct Timeout: Error {}
    struct Ended: Error {}
    private let fd: Int32
    private var buffer = Data()
    init(fd: Int32) { self.fd = fd }

    private let queue = DispatchQueue(label: "ekiben.tests.replies")

    /// The next JSON-RPC message, within `seconds`. Reads block, so they run on a queue of their own, never on
    /// the shared concurrency threads that other tests need meanwhile.
    func next(within seconds: Double = 5) async throws -> [String: Any] {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try self.readMessage(within: seconds) }) }
        }
    }

    private func readMessage(within seconds: Double) throws -> [String: Any] {
        let deadline = Date().addingTimeInterval(seconds)
        while true {
            if let end = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let line = buffer[..<end]
                buffer = Data(buffer[(end + 1)...])
                if let object = try JSONSerialization.jsonObject(with: line) as? [String: Any] { return object }
                continue
            }
            let left = deadline.timeIntervalSinceNow
            guard left > 0 else { throw Timeout() }
            var poller = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&poller, 1, Int32(left * 1000)) > 0 else { throw Timeout() }
            var chunk = [UInt8](repeating: 0, count: 65536)
            let count = read(fd, &chunk, chunk.count)
            guard count > 0 else { throw Ended() }
            buffer.append(contentsOf: chunk[..<count])
        }
    }
}

/// The path Codex takes: `ekiben-cli mcp` on stdio, relaying to the app's HTTP server.
@Suite struct BridgeHandshakeTests {
    static let codexInitialize = #"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{"experimental":{"codex/auth-change":{}},"extensions":{"codex/connection-lease":{}},"elicitation":{"form":{},"url":{}}},"clientInfo":{"name":"codex-mcp-client","title":"Codex","version":"0.178.0"}}}"#

    private static func freePort() throws -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, length) == 0 && getsockname(fd, $0, &length) == 0 }
        }
        guard bound else { throw POSIXError(.EADDRNOTAVAIL) }
        return Int(UInt16(bigEndian: address.sin_port))
    }

    @Test func codexHandshakeWorksAndARepeatedInitializeKeepsTheAppSession() async throws {
        let paths = Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-bridge-\(UUID().uuidString)"))
        try paths.create()
        try Data("t".utf8).write(to: paths.token)
        let app = EkibenServer(tools: Tools(paths: paths, control: EmptyControl()), token: "t")
        let port = try Self.freePort()
        let serving = Task { await app.serve(port: port, retryEvery: .milliseconds(50)) { _ in } }
        defer { serving.cancel() }
        for _ in 0..<100 {
            if (try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/health")!)) != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }

        var input: [Int32] = [0, 0], output: [Int32] = [0, 0]
        #expect(pipe(&input) == 0 && pipe(&output) == 0)
        let transport = StdioTransport(input: FileDescriptor(rawValue: input[0]), output: FileDescriptor(rawValue: output[1]))
        let bridge = Task { try await MCPBridge.run(paths: paths, port: port, transport: transport) }
        let lines = [
            Self.codexInitialize,
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            Self.codexInitialize.replacingOccurrences(of: #""id":0"#, with: #""id":1"#),
            #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"list_widgets","arguments":{}}}"#,
        ]
        // One at a time, so the repeat arrives after the first initialize has opened the app session.
        let reader = Replies(fd: output[0])
        defer { close(output[0]) }
        var replies: [Int: [String: Any]] = [:]
        do {
            for line in lines {
                _ = (line + "\n").withCString { write(input[1], $0, strlen($0)) }
                guard line.contains(#""id":"#) else { continue }
                let reply = try await reader.next()
                replies[reply["id"] as? Int ?? -1] = reply
            }
        } catch {
            close(input[1]); close(output[1])
            throw error
        }
        let openSessions = await app.sessionCount
        let seen = await app.lastSeen().keys
        close(input[1])
        _ = try await bridge.value
        close(output[1])

        let first = try #require(replies[0]?["result"] as? [String: Any])
        #expect(first["protocolVersion"] as? String == "2025-06-18")
        #expect((first["serverInfo"] as? [String: Any])?["name"] as? String == "ekiben")
        // Refused by the bridge itself: the SDK marks the session initialized only after admission, so it can't be relied on.
        let refusal = (replies[1]?["error"] as? [String: Any])?["message"] as? String ?? ""
        #expect(refusal.contains("Already initialized"), "a repeated initialize is refused: \(refusal)")
        let call = try #require(replies[2]?["result"] as? [String: Any], "the tool call must return a result")
        #expect(call["isError"] as? Bool != true)
        #expect(openSessions == 1, "the repeat must not open a second app session")
        #expect(seen.contains("codex-mcp-client"))
    }
}
