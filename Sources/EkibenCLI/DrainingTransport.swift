import Foundation
import Logging
import MCP

/// A transport that, when its input ends, waits for every request it read to be answered before ending the stream.
/// The MCP server answers each request on a task of its own and stops once its input ends, so without this
/// `printf '<initialize>\n<call>\n' | ekiben-cli mcp` exits before writing either reply.
actor DrainingTransport<Inner: Transport>: Transport {
    private let inner: Inner
    nonisolated let logger: Logger
    /// Ids of requests read and not answered yet, as JSON text ("1", "\"a\"").
    private var open: Set<String> = []
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private let patience: Duration

    init(_ inner: Inner, patience: Duration = .seconds(30)) {
        self.inner = inner
        logger = Logger(label: "ekiben.bridge", factory: { _ in SwiftLogNoOpLogHandler() })
        self.patience = patience
    }

    func connect() async throws { try await inner.connect() }
    func disconnect() async { await inner.disconnect() }
    func didNegotiate(protocolVersion version: String) async { await inner.didNegotiate(protocolVersion: version) }

    func send(_ data: Data, options: TransportSendOptions) async throws {
        try await inner.send(data, options: options)
        for id in Self.ids(in: data, requests: false) { open.remove(id) }
        if open.isEmpty { release() }
    }

    func receive() -> AsyncThrowingStream<Data, Swift.Error> {
        let (stream, continuation) = AsyncThrowingStream<Data, Swift.Error>.makeStream()
        let task = Task {
            do {
                for try await data in await inner.receive() {
                    for id in Self.ids(in: data, requests: true) { open.insert(id) }
                    continuation.yield(data)
                }
                await drained()
                continuation.finish()
            } catch {
                await drained()
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    /// Returns once every open request was answered, or after `patience`, so a request that never gets a reply
    /// can't keep the bridge alive.
    private func drained() async {
        guard !open.isEmpty else { return }
        let patience = patience
        let timeout = Task { [weak self] in
            try? await Task.sleep(for: patience)
            await self?.release()
        }
        await withCheckedContinuation { waiters.append($0) }
        timeout.cancel()
    }

    private func release() {
        let waiting = waiters
        waiters = []
        waiting.forEach { $0.resume() }
    }

    /// The ids of the requests (objects with a method) or responses (without one) in a message or batch.
    static func ids(in data: Data, requests: Bool) -> [String] {
        guard let any = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let objects = (any as? [[String: Any]]) ?? (any as? [String: Any]).map { [$0] } ?? []
        return objects.compactMap { object in
            guard (object["method"] != nil) == requests, let id = object["id"], !(id is NSNull),
                  let text = try? JSONSerialization.data(withJSONObject: id, options: .fragmentsAllowed) else { return nil }
            return String(decoding: text, as: UTF8.self)
        }
    }
}
