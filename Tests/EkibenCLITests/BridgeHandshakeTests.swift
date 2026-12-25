import Darwin
@testable import EkibenCore
import Foundation
import MCP
import Network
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

/// A control whose buttons count their runs and take `delay` to answer: a side effect whose reply can be lost.
private actor SlowControl: EkibenControl {
    let delay: Duration
    private(set) var runs = 0
    init(delay: Duration) { self.delay = delay }
    func report(_ report: InboxReport) async throws -> (item: InboxItem, created: Bool) { throw StoreError.invalid(["Not used"]) }
    func inboxPage(limit: Int, cursor: String?) async throws -> InboxPage { throw StoreError.invalid(["Not used"]) }
    func card(_ id: String) async -> Sample? { nil }
    func reading(_ id: String) async -> Reading { Reading(sample: nil, last: nil, stale: false) }
    func verdict(_ widget: Widget) async -> Approvals.Verdict? { nil }
    func reload() async {}
    func run(widget: String, action: String) async -> (text: String, isError: Bool) {
        runs += 1
        try? await Task.sleep(for: delay)
        return ("ran", false)
    }
}

/// One whole HTTP request, taken off a connection's bytes once all of it has come.
private struct RelayedRequest {
    let data: Data
    var text: String { String(decoding: data, as: UTF8.self) }
    var session: String? { Self.header("mcp-session-id", in: text) }

    init?(from pending: inout Data) {
        guard let head = pending.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let length = Self.header("content-length", in: String(decoding: pending[..<head.lowerBound], as: UTF8.self)).flatMap(Int.init) ?? 0
        guard pending.endIndex - head.upperBound >= length else { return nil }
        data = Data(pending[..<(head.upperBound + length)])
        pending = Data(pending[(head.upperBound + length)...])
    }

    private static func header(_ name: String, in text: String) -> String? {
        text.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix(name + ":") }
            .map { $0.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces) }
    }
}

/// A TCP relay between the bridge and the app that can drop the answer to a request (the request reaches the app, its
/// handler runs, and the connection closes before the reply gets back), or hold a request until released. Both name
/// the request, never "the next one": an answer's last bytes can come late, and a request can be lost on its way here.
private final class DroppingProxy: @unchecked Sendable {
    private let listener: NWListener
    private let lock = NSLock()
    private var dropping: String?
    /// The connection whose next answer is dropped.
    private var dropped: ObjectIdentifier?
    private var holding: String?
    /// The session whose requests pass while others are held.
    private var passing: String?
    private var sent: [RelayedRequest] = []
    private var held: (RelayedRequest, NWConnection)?
    private var connections: [NWConnection] = []
    private(set) var port = 0

    init(target: Int) async throws {
        listener = try NWListener(using: .tcp, on: .any)
        let ready = AsyncStream<Int>.makeStream()
        listener.stateUpdateHandler = { [listener] state in
            if case .ready = state { ready.continuation.yield(Int(listener.port?.rawValue ?? 0)); ready.continuation.finish() }
        }
        listener.newConnectionHandler = { [weak self] client in
            guard let self else { return }
            let upstream = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UInt16(target))!, using: .tcp)
            self.lock.withLock { self.connections += [client, upstream] }
            client.start(queue: .global()); upstream.start(queue: .global())
            self.relayRequests(from: client, to: upstream)
            self.relayAnswers(from: upstream, to: client)
        }
        listener.start(queue: .global())
        var port = 0
        for await value in ready.stream { port = value }
        self.port = port
    }

    /// Drops the answer to the next request containing `marker`.
    func dropAnswer(to marker: String) { lock.withLock { dropping = marker } }
    /// Holds the first request containing `marker` that isn't on `session`.
    func hold(_ marker: String, notOn session: String? = nil) { lock.withLock { (holding, passing) = (marker, session) } }
    /// Every request sent toward the app so far, the held one included.
    var requests: [RelayedRequest] { lock.withLock { sent } }
    /// The session of the last request that has one.
    var lastSession: String? { requests.last { $0.session != nil }?.session }
    var holdsRequest: Bool { lock.withLock { held != nil } }
    func release() {
        guard let (request, app) = lock.withLock({ defer { holding = nil; held = nil }; return held }) else { return }
        app.send(content: request.data, completion: .contentProcessed { _ in })
    }

    /// Reads in tiny pieces, so that every run has requests cut anywhere, as TCP may.
    private func relayRequests(from bridge: NWConnection, to app: NWConnection, pending: Data = Data()) {
        bridge.receive(minimumIncompleteLength: 1, maximumLength: 16) { [weak self] data, _, done, error in
            guard let self else { return }
            var pending = pending + (data ?? Data())
            while let request = RelayedRequest(from: &pending) {
                if !self.keeps(request, to: app) { app.send(content: request.data, completion: .contentProcessed { _ in }) }
            }
            if done || error != nil { app.cancel(); return }
            self.relayRequests(from: bridge, to: app, pending: pending)
        }
    }

    /// Notes a request on its way to the app, and whether it is the one to hold.
    private func keeps(_ request: RelayedRequest, to app: NWConnection) -> Bool {
        lock.withLock {
            sent.append(request)
            if let marker = dropping, request.text.contains(marker) { (dropping, dropped) = (nil, ObjectIdentifier(app)) }
            guard let marker = holding, request.text.contains(marker), passing == nil || request.session != passing else { return false }
            (holding, held) = (nil, (request, app))
            return true
        }
    }

    private func relayAnswers(from app: NWConnection, to bridge: NWConnection) {
        app.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self else { return }
            if data != nil, self.lock.withLock({ self.dropped == ObjectIdentifier(app) }) { app.cancel(); bridge.cancel(); return }
            if let data { bridge.send(content: data, completion: .contentProcessed { _ in }) }
            if done || error != nil { bridge.cancel(); return }
            self.relayAnswers(from: app, to: bridge)
        }
    }

    func stop() {
        listener.cancel()
        lock.withLock { connections.forEach { $0.cancel() } }
    }
}

/// Set once, read from anywhere.
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var isSet = false
    func set() { lock.withLock { isSet = true } }
    var value: Bool { lock.withLock { isSet } }
}

/// Reads the bridge's replies one line at a time, failing instead of waiting forever.
private final class Replies: @unchecked Sendable {
    struct Timeout: Error {}
    struct Ended: Error {}
    private let fd: Int32
    private var buffer = Data()
    init(fd: Int32) { self.fd = fd }
    func close() { Darwin.close(fd) }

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

    /// A real app server on a free port (or `port`, to restart it there), with its token where the bridge reads it.
    private static func startApp(paths givenPaths: Paths? = nil, port givenPort: Int? = nil,
                                 control: any EkibenControl = EmptyControl()) async throws -> (app: EkibenServer, paths: Paths, port: Int, serving: Task<Void, Never>) {
        let paths = givenPaths ?? Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-bridge-\(UUID().uuidString)"))
        try paths.create()
        try Data("t".utf8).write(to: paths.token)
        let app = EkibenServer(tools: Tools(paths: paths, control: control), token: "t")
        let port = try givenPort ?? freePort()
        let serving = Task { await app.serve(port: port, retryEvery: .milliseconds(50)) { _ in } }
        for _ in 0..<100 {
            if (try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/health")!)) != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        return (app, paths, port, serving)
    }

    /// The bridge on a pair of pipes: write requests to `input`, read replies from `output`.
    private final class Bridge {
        private let pipes: (inputRead: Int32, input: Int32, output: Int32)
        private var inputOpen = true
        let replies: Replies
        let run: Task<Void, Error>
        let bridge: MCPBridge

        init(paths: Paths, port: Int, requestTimeout: TimeInterval = 10, drainPatience: Duration = .seconds(30),
             closeTimeout: Duration? = nil) {
            var input: [Int32] = [0, 0], output: [Int32] = [0, 0]
            _ = pipe(&input); _ = pipe(&output)
            let transport = StdioTransport(input: FileDescriptor(rawValue: input[0]), output: FileDescriptor(rawValue: output[1]))
            let bridge = MCPBridge(paths: paths, port: port, requestTimeout: requestTimeout, closeTimeout: closeTimeout)
            self.bridge = bridge
            run = Task { try await bridge.serve(transport, drainPatience: drainPatience) }
            pipes = (input[0], input[1], output[1])
            replies = Replies(fd: output[0])
        }

        func send(_ lines: [String]) {
            _ = (lines.joined(separator: "\n") + "\n").withCString { write(pipes.input, $0, strlen($0)) }
        }

        /// End of input, as when the client's pipe closes.
        func endInput() {
            guard inputOpen else { return }
            inputOpen = false
            close(pipes.input)
        }

        /// Ends input, waits for the bridge to finish and closes the pipes (the SDK's transport leaves them open).
        func finish() async {
            endInput()
            _ = try? await run.value
            close(pipes.inputRead)
            close(pipes.output)
            replies.close()
        }
    }

    static let initialized = #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#
    static let listWidgets = #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"list_widgets","arguments":{}}}"#

    @Test func codexHandshakeWorksAndARepeatedInitializeKeepsTheAppSession() async throws {
        let (app, paths, port, serving) = try await Self.startApp()
        defer { serving.cancel() }
        let bridge = Bridge(paths: paths, port: port)
        let lines = [
            Self.codexInitialize,
            Self.initialized,
            Self.codexInitialize.replacingOccurrences(of: #""id":0"#, with: #""id":1"#),
            Self.listWidgets,
        ]
        // One at a time, so the repeat arrives after the first initialize has opened the app session.
        var replies: [Int: [String: Any]] = [:]
        do {
            for line in lines {
                bridge.send([line])
                guard line.contains(#""id":"#) else { continue }
                let reply = try await bridge.replies.next()
                replies[reply["id"] as? Int ?? -1] = reply
            }
        } catch {
            await bridge.finish()
            throw error
        }
        let openSessions = await app.sessionCount
        let seen = await app.lastSeen().keys
        await bridge.finish()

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

    /// `printf '<initialize>\n<initialized>\n<call>\n' | ekiben-cli mcp`: the call arrives before the app
    /// connection is open, and input ends right behind it; the call must still get its reply.
    @Test func aCallPipedRightBehindInitializeWaitsForTheAppConnection() async throws {
        let (_, paths, port, serving) = try await Self.startApp()
        defer { serving.cancel() }
        let bridge = Bridge(paths: paths, port: port)
        bridge.send([Self.codexInitialize, Self.initialized, Self.listWidgets])
        bridge.endInput()
        var replies: [Int: [String: Any]] = [:]
        do {
            for _ in 0..<2 {
                let reply = try await bridge.replies.next()
                replies[reply["id"] as? Int ?? -1] = reply
            }
        } catch {
            await bridge.finish()
            throw error
        }
        await bridge.finish()
        #expect(replies[0]?["result"] != nil)
        let call = try #require(replies[2]?["result"] as? [String: Any], "the piped call must get a result: \(replies)")
        #expect(call["isError"] as? Bool != true)
    }
    // MARK: #33: the bridge reconnects when the app restarts, and never replays a call that may have run.

    private static func call(_ id: Int, _ tool: String = "list_widgets", _ arguments: String = "{}") -> String {
        #"{"jsonrpc":"2.0","id":\#(id),"method":"tools/call","params":{"name":"\#(tool)","arguments":\#(arguments)}}"#
    }
    private static func list(_ id: Int) -> String { #"{"jsonrpc":"2.0","id":\#(id),"method":"tools/list","params":{}}"# }

    /// Sends one request and returns its reply, skipping anything else.
    private static func ask(_ bridge: Bridge, _ line: String, id: Int, within seconds: Double = 8) async throws -> [String: Any] {
        bridge.send([line])
        while true {
            let reply = try await bridge.replies.next(within: seconds)
            if reply["id"] as? Int == id { return reply }
        }
    }

    private static func stop(_ serving: Task<Void, Never>, port: Int) async {
        serving.cancel()
        await serving.value
        for _ in 0..<100 {
            if (try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/health")!)) == nil { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    @Test func afterTheAppRestartsOneNewSessionServesTheSameAgentSession() async throws {
        let (_, paths, port, serving) = try await Self.startApp()
        let bridge = Bridge(paths: paths, port: port)
        var restarted: Task<Void, Never>?
        do {
            _ = try await Self.ask(bridge, Self.codexInitialize, id: 0)
            bridge.send([Self.initialized])
            #expect(try await Self.ask(bridge, Self.call(1), id: 1)["result"] != nil)

            await Self.stop(serving, port: port)
            let (app, _, _, serving2) = try await Self.startApp(paths: paths, port: port)
            restarted = serving2
            // No second initialize on stdio: the bridge opens the new app session itself, once.
            let call = try await Self.ask(bridge, Self.call(2), id: 2)
            #expect((call["result"] as? [String: Any]).map { $0["isError"] as? Bool != true } == true, "\(call)")
            let tools = try await Self.ask(bridge, Self.list(3), id: 3)
            #expect(((tools["result"] as? [String: Any])?["tools"] as? [Any])?.isEmpty == false)
            #expect(await app.sessionCount == 1)
            await bridge.finish()
            #expect(await app.sessionCount == 0, "the bridge ends its app session when the agent leaves")
        } catch { await bridge.finish(); restarted?.cancel(); throw error }
        restarted?.cancel()
    }

    @Test func aCallWhileTheAppIsDownSaysSoAndALaterOneReconnects() async throws {
        let (_, paths, port, serving) = try await Self.startApp()
        let bridge = Bridge(paths: paths, port: port)
        var restarted: Task<Void, Never>?
        do {
            _ = try await Self.ask(bridge, Self.codexInitialize, id: 0)
            bridge.send([Self.initialized])
            await Self.stop(serving, port: port)

            let down = try await Self.ask(bridge, Self.call(1), id: 1)
            let message = ((down["error"] as? [String: Any])?["message"] as? String) ?? "\(down)"
            #expect(message.contains("Ekiben isn't running; open it and try again"), "\(message)")
            let downAgain = try await Self.ask(bridge, Self.list(2), id: 2)
            #expect(((downAgain["error"] as? [String: Any])?["message"] as? String)?.contains("isn't running") == true)

            let (app, _, _, serving2) = try await Self.startApp(paths: paths, port: port)
            restarted = serving2
            let back = try await Self.ask(bridge, Self.call(3), id: 3)
            #expect((back["result"] as? [String: Any]).map { $0["isError"] as? Bool != true } == true, "\(back)")
            #expect(await app.sessionCount == 1)
        } catch { await bridge.finish(); restarted?.cancel(); throw error }
        await bridge.finish()
        restarted?.cancel()
    }

    /// run_action may have run when its answer is lost: the bridge doesn't send it again, and later requests work
    /// on a new app session.
    @Test func aCallWhoseAnswerIsLostIsNotReplayed() async throws {
        let control = SlowControl(delay: .milliseconds(100))
        let (_, paths, port, serving) = try await Self.startApp(control: control)
        defer { serving.cancel() }
        let proxy = try await DroppingProxy(target: port)
        defer { proxy.stop() }
        let bridge = Bridge(paths: paths, port: proxy.port)
        do {
            _ = try await Self.ask(bridge, Self.codexInitialize, id: 0)
            bridge.send([Self.initialized])
            #expect(try await Self.ask(bridge, Self.call(1), id: 1)["result"] != nil)
            proxy.dropAnswer(to: "run_action")
            let lost = try await Self.ask(bridge, Self.call(2, "run_action", #"{"id":"deploy","action":"restart"}"#), id: 2)
            #expect(lost["error"] != nil, "\(lost)")
            try await Task.sleep(for: .milliseconds(500))
            #expect(await control.runs == 1, "the call was sent again")
            let after = try await Self.ask(bridge, Self.call(3), id: 3)
            #expect((after["result"] as? [String: Any]).map { $0["isError"] as? Bool != true } == true, "\(after)")
            #expect(await control.runs == 1)
        } catch { await bridge.finish(); throw error }
        await bridge.finish()
    }

    /// The bridge closes (input ended and the wait for open requests ran out) while it is reopening its app session:
    /// it waits for that handshake, ends the session on the app and never uses it, so the call waiting for it doesn't
    /// run, all before it returns (when the CLI exits).
    @Test func aReconnectThatFinishesAfterTheBridgeClosedIsNotUsed() async throws {
        let control = SlowControl(delay: .milliseconds(10))
        let (_, paths, port, serving) = try await Self.startApp(control: control)
        let proxy = try await DroppingProxy(target: port)
        defer { proxy.stop() }
        let bridge = Bridge(paths: paths, port: proxy.port, drainPatience: .milliseconds(200))
        var restarted: Task<Void, Never>?
        do {
            _ = try await Self.ask(bridge, Self.codexInitialize, id: 0)
            bridge.send([Self.initialized])
            #expect(try await Self.ask(bridge, Self.call(1), id: 1)["result"] != nil)
            await Self.stop(serving, port: port)
            let (app, _, _, serving2) = try await Self.startApp(paths: paths, port: port, control: control)
            restarted = serving2

            // The call finds its session expired, so it would be sent again on the new one.
            proxy.hold(#""method":"initialize""#)
            bridge.send([Self.call(2, "run_action", #"{"id":"deploy","action":"restart"}"#)])
            for _ in 0..<600 where !proxy.holdsRequest { try await Task.sleep(for: .milliseconds(50)) }
            #expect(proxy.holdsRequest, "the new handshake is held")
            bridge.endInput()
            let ended = Flag()
            let run = bridge.run
            Task { _ = try? await run.value; ended.set() }
            try await Task.sleep(for: .milliseconds(800)) // the wait for open requests has run out: the bridge is closing
            #expect(!ended.value, "the bridge exited with a handshake in flight")
            proxy.release()
            _ = try? await bridge.run.value
            // Checked right when the bridge returns, as the CLI exits then.
            #expect(await app.sessionCount == 0, "the session opened while closing is still on the app")
            #expect(await control.runs == 0, "the call ran on a session opened after the bridge closed")
        } catch { proxy.release(); await bridge.finish(); restarted?.cancel(); throw error }
        await bridge.finish()
        restarted?.cancel()
    }

    /// The reconnect finishes while the request that started it is still ending the old session (its DELETE held),
    /// and the bridge closes then: the new session is ended before the bridge returns.
    @Test func aReconnectFinishedWhileTheOldSessionIsEndingIsEndedOnClose() async throws {
        let (app, paths, port, serving) = try await Self.startApp()
        defer { serving.cancel() }
        let proxy = try await DroppingProxy(target: port)
        defer { proxy.stop() }
        let bridge = Bridge(paths: paths, port: proxy.port, drainPatience: .milliseconds(200))
        do {
            _ = try await Self.ask(bridge, Self.codexInitialize, id: 0)
            bridge.send([Self.initialized])
            // The answer is lost: the old session is still on the app, so leaving it sends a DELETE, held here.
            proxy.dropAnswer(to: "tools/list")
            proxy.hold("DELETE ")
            bridge.send([Self.list(1)])
            for _ in 0..<600 where !proxy.holdsRequest { try await Task.sleep(for: .milliseconds(50)) }
            #expect(proxy.holdsRequest, "the old session's DELETE is held")
            for _ in 0..<1500 where await app.sessionCount < 2 { try await Task.sleep(for: .milliseconds(20)) }
            #expect(await app.sessionCount == 2, "the new session is open beside the old one")
            bridge.endInput()
            _ = try? await bridge.run.value
            #expect(await app.sessionCount == 1, "only the old session, its DELETE held, may remain when the bridge returns")
            proxy.release()
        } catch { proxy.release(); await bridge.finish(); throw error }
        await bridge.finish()
    }

    /// A handshake that stalls past the close deadline doesn't keep the bridge from returning.
    @Test func closingWaitsForAStalledReconnectOnlyUntilItsDeadline() async throws {
        let (_, paths, port, serving) = try await Self.startApp()
        let proxy = try await DroppingProxy(target: port)
        defer { proxy.stop() }
        let bridge = Bridge(paths: paths, port: proxy.port, drainPatience: .milliseconds(200), closeTimeout: .milliseconds(500))
        var restarted: Task<Void, Never>?
        do {
            _ = try await Self.ask(bridge, Self.codexInitialize, id: 0)
            bridge.send([Self.initialized])
            await Self.stop(serving, port: port)
            let (_, _, _, serving2) = try await Self.startApp(paths: paths, port: port)
            restarted = serving2

            proxy.hold(#""method":"initialize""#)
            bridge.send([Self.list(1)])
            for _ in 0..<600 where !proxy.holdsRequest { try await Task.sleep(for: .milliseconds(50)) }
            bridge.endInput()
            let ended = Flag()
            let run = bridge.run
            Task { _ = try? await run.value; ended.set() }
            for _ in 0..<60 where !ended.value { try await Task.sleep(for: .milliseconds(50)) }
            #expect(ended.value, "the bridge kept waiting for a stalled handshake")
            proxy.release()
        } catch { proxy.release(); await bridge.finish(); restarted?.cancel(); throw error }
        await bridge.finish()
        restarted?.cancel()
    }

    /// The new session expires while the request is sent again on it: that request fails (it's sent only once more),
    /// and the next one opens another session without trying the expired one first, with no second initialize.
    @Test func aReplacementThatExpiresDuringTheRetryIsReplacedByTheNextRequest() async throws {
        let (_, paths, port, serving) = try await Self.startApp()
        let proxy = try await DroppingProxy(target: port)
        defer { proxy.stop() }
        let bridge = Bridge(paths: paths, port: proxy.port)
        var restarted: Task<Void, Never>?
        do {
            _ = try await Self.ask(bridge, Self.codexInitialize, id: 0)
            bridge.send([Self.initialized])
            await Self.stop(serving, port: port)
            let (app, _, _, serving2) = try await Self.startApp(paths: paths, port: port)
            restarted = serving2

            // The list finds the old session gone, or its connection; the one sent again on the new session is held.
            let old = try #require(proxy.lastSession)
            proxy.hold(#""method":"tools/list""#, notOn: old)
            bridge.send([Self.list(1)])
            for _ in 0..<600 where !proxy.holdsRequest { try await Task.sleep(for: .milliseconds(50)) }
            #expect(proxy.holdsRequest, "the list sent again is held")
            let id = try #require(proxy.lastSession)
            #expect(id != old, "a list on the old session passes")
            // The app forgets that session before the request reaches it.
            var forget = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/mcp")!)
            forget.httpMethod = "DELETE"
            forget.setValue(id, forHTTPHeaderField: "MCP-Session-Id")
            forget.setValue("Bearer t", forHTTPHeaderField: "Authorization")
            _ = try await URLSession.shared.data(for: forget)
            #expect(await app.sessionCount == 0)
            proxy.release()
            var first = try await bridge.replies.next(within: 8)
            while first["id"] as? Int != 1 { first = try await bridge.replies.next(within: 8) }
            #expect(first["error"] != nil, "sent once more only: \(first)")
            let uses = { proxy.requests.count { $0.session == id } }
            let usedBefore = uses()

            let next = try await Self.ask(bridge, Self.list(2), id: 2)
            #expect(uses() == usedBefore, "a request was sent again on the expired session")
            #expect(await bridge.bridge.openSessions == 1, "the expired client is still held")
            #expect(((next["result"] as? [String: Any])?["tools"] as? [Any])?.isEmpty == false, "\(next)")
            #expect(await app.sessionCount == 1)
        } catch { proxy.release(); await bridge.finish(); restarted?.cancel(); throw error }
        await bridge.finish()
        restarted?.cancel()
    }

    /// A repeated initialize while the bridge reopens its app session is refused: one upstream handshake only.
    @Test func aRepeatedInitializeDuringAReconnectOpensNoSecondSession() async throws {
        let (_, paths, port, serving) = try await Self.startApp()
        let proxy = try await DroppingProxy(target: port)
        defer { proxy.stop() }
        let bridge = Bridge(paths: paths, port: proxy.port)
        var restarted: Task<Void, Never>?
        do {
            _ = try await Self.ask(bridge, Self.codexInitialize, id: 0)
            bridge.send([Self.initialized])
            await Self.stop(serving, port: port)
            let (app, _, _, serving2) = try await Self.startApp(paths: paths, port: port)
            restarted = serving2

            proxy.hold(#""method":"initialize""#)
            bridge.send([Self.list(1)])
            for _ in 0..<600 where !proxy.holdsRequest { try await Task.sleep(for: .milliseconds(50)) }
            #expect(proxy.holdsRequest, "the reconnect is held")
            let again = try await Self.ask(bridge, Self.codexInitialize.replacingOccurrences(of: #""id":0"#, with: #""id":9"#), id: 9)
            #expect(again["error"] != nil, "\(again)")
            proxy.release()
            #expect(try await Self.ask(bridge, Self.list(2), id: 2)["result"] != nil)
            #expect(await app.sessionCount == 1)
        } catch { proxy.release(); await bridge.finish(); restarted?.cancel(); throw error }
        await bridge.finish()
        restarted?.cancel()
    }

    @Test func onlyAnExpiredSessionOrARefusedConnectionProvesACallNeverRan() {
        #expect(MCPBridge.failure(MCPError.transportError(HTTPStatusError(statusCode: 404, isSessionExpired: true))) == .sessionExpired)
        #expect(MCPBridge.failure(MCPError.transportError(HTTPStatusError(statusCode: 404))) == .answered)
        #expect(MCPBridge.failure(MCPError.transportError(HTTPStatusError(statusCode: 401))) == .answered)
        #expect(MCPBridge.failure(URLError(.cannotConnectToHost)) == .refused)
        #expect(MCPBridge.failure(MCPError.transportError(URLError(.cannotConnectToHost))) == .refused)
        #expect(MCPBridge.failure(URLError(.timedOut)) == .connectionLost)
        #expect(MCPBridge.failure(URLError(.networkConnectionLost)) == .connectionLost)
        #expect(MCPBridge.failure(MCPError.invalidParams("x")) == .answered)
    }

}
