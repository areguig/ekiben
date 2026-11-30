@testable import EkibenCore
import Darwin
import Foundation
import Testing
@testable import EkibenMCP

/// The server must come up once its port frees, e.g. after the previous Ekiben finishes quitting, instead of
/// staying off until the next launch.
@Suite struct ServerRetryTests {
    private actor Statuses {
        private(set) var all: [String?] = []
        func add(_ status: String?) { all.append(status) }
    }

    /// A listening loopback socket on a free port, standing in for the app that holds it.
    private static func holdPort() throws -> (socket: Int32, port: Int) {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, length) == 0 && listen(fd, 1) == 0 && getsockname(fd, $0, &length) == 0
            }
        }
        guard bound else { close(fd); throw POSIXError(.EADDRNOTAVAIL) }
        return (fd, Int(UInt16(bigEndian: address.sin_port)))
    }

    private static func waitFor(_ condition: () async -> Bool) async throws {
        for _ in 0..<100 where !(await condition()) { try await Task.sleep(for: .milliseconds(50)) }
    }

    @Test func serverSaysThePortIsTakenThenListensOnceItFrees() async throws {
        let paths = Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-server-retry-\(UUID().uuidString)"))
        let server = EkibenServer(tools: Tools(paths: paths, control: FakeControl()), token: "t")
        let (holder, port) = try Self.holdPort()
        let statuses = Statuses()
        let serving = Task { await server.serve(port: port, retryEvery: .milliseconds(50)) { await statuses.add($0) } }
        defer { serving.cancel() }

        try await Self.waitFor { await statuses.all.contains { $0 != nil } }
        let problem = try #require(await statuses.all.first ?? nil)
        #expect(problem == "Port \(port) is used by another app; retrying")

        close(holder)
        try await Self.waitFor { await statuses.all.last == .some(nil) }
        #expect(await statuses.all.last == .some(nil))
        let (body, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/health")!)
        #expect(String(decoding: body, as: UTF8.self) == "ok")
    }

    @Test func otherErrorsShowTheirRealCause() {
        let problem = EkibenServer.problem(POSIXError(.EACCES), port: 7650)
        #expect(problem.hasPrefix("Can't listen on port 7650: "))
        #expect(!problem.contains("used by another app"))
    }
}
