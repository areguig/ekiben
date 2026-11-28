import Foundation
import Network
import Testing
@testable import EkibenCore

private final class HTTPFixture: @unchecked Sendable {
    let listener: NWListener
    let response: Data
    private let queue = DispatchQueue(label: "ekiben-fetch-fixture")
    private var resumed = false // accessed only on queue

    init(body: Data, chunked: Bool) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let headers = chunked ? "Transfer-Encoding: chunked\r\n" : "Content-Length: \(body.count)\r\n"
        var data = Data("HTTP/1.1 200 OK\r\n\(headers)Connection: close\r\n\r\n".utf8)
        if chunked { data.append(Data("\(String(body.count, radix: 16))\r\n".utf8)) }
        data.append(body)
        if chunked { data.append(Data("\r\n0\r\n\r\n".utf8)) }
        response = data
    }

    func start() async throws -> UInt16 {
        listener.newConnectionHandler = { [response, queue] connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { _, _, _, _ in
                connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        return try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [self] state in
                guard !self.resumed else { return }
                switch state {
                case .ready:
                    self.resumed = true
                    listener.stateUpdateHandler = nil
                    continuation.resume(returning: listener.port!.rawValue)
                case let .failed(error):
                    self.resumed = true
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }
}

@Suite struct FetchLimitTests {
    @Test func oversizedDeclaredAndStreamedBodiesAreRejected() async throws {
        for chunked in [false, true] {
            let fixture = try HTTPFixture(body: Data(repeating: 32, count: Fetch.responseLimit + 1), chunked: chunked)
            let port = try await fixture.start()
            defer { fixture.listener.cancel() }
            let url = URL(string: "http://127.0.0.1:\(port)")!
            #expect(await Fetch.data(url) == nil)
        }
    }

    @Test func normalJSONStillLoadsFromTheBoundedTransport() async throws {
        let fixture = try HTTPFixture(body: Data(#"{"v":1,"value":"ok"}"#.utf8), chunked: true)
        let port = try await fixture.start()
        defer { fixture.listener.cancel() }
        let url = URL(string: "http://127.0.0.1:\(port)")!
        #expect(await Fetch.data(url) == Data(#"{"v":1,"value":"ok"}"#.utf8))
    }
}
