import EkibenCore
import Foundation
import Observation

/// "Change this panel": hands the user's request to their coding agent, which uses Ekiben's MCP tools,
/// and keeps its short answer for the panel.
@MainActor @Observable
final class Asker {
    enum Phase: Equatable {
        case idle
        case asking(String)
        case answered(String)
        case failed(String)
    }

    private(set) var phase = Phase.idle
    private let paths: Paths
    private let port: Int

    init(paths: Paths, port: Int) { (self.paths, self.port) = (paths, port) }

    var busy: Bool { if case .asking = phase { true } else { false } }

    func ask(_ request: String) {
        let request = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty, !busy else { return }
        let agent = Settings.load(paths).currentAgent
        phase = .asking(agent.name)
        let paths = paths, port = port
        Task {
            do { try paths.writeMCPConfig(port: port) } catch {
                phase = .failed("Can't write the MCP config: \(error.localizedDescription)")
                return
            }
            let path = await Runner.loginPath()
            let result = await Runner.run(agent.argv(request: request, paths: paths), timeout: 600, path: path)
            let answer = String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if result.status == 0 {
                phase = .answered(answer.isEmpty ? "Done." : String(answer.suffix(400)))
            } else {
                phase = .failed(result.timedOut ? "\(agent.name) took too long" : "\(agent.name) failed: \(result.stderr.prefix(200))")
            }
        }
    }

    func dismiss() { if !busy { phase = .idle } }
}
