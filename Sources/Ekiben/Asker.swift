import EkibenCore
import Foundation
import Observation

/// One agent request at a time, with a complete answer and reversible config/script edits.
@MainActor @Observable
final class Asker {
    enum Phase: Equatable {
        case idle
        case asking(String)
        case answered(String)
        case failed(String)
        case cancelled
    }

    struct Entry: Identifiable, Equatable {
        let id: UUID
        let request: String
        let answer: String
        let date: Date
        let failed: Bool
    }

    private(set) var phase = Phase.idle
    private(set) var history: [Entry] = []
    private(set) var changeSummary: String?
    private(set) var undoProblem: String?
    private(set) var touched: Set<String> = []
    private var changes: FileChanges?
    private var task: Task<Void, Never>?
    private let paths: Paths
    private let port: Int

    init(paths: Paths, port: Int) { (self.paths, self.port) = (paths, port) }

    var busy: Bool { if case .asking = phase { true } else { false } }
    var canUndo: Bool { changes?.isEmpty == false && !busy }

    func ask(_ request: String) {
        let request = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty, !busy else { return }
        let agent = Settings.load(paths).currentAgent
        phase = .asking(agent.name)
        changes = nil; changeSummary = nil; undoProblem = nil; touched = []
        task = Task {
            let before: FileSnapshot
            do {
                try paths.create()
                before = try FileSnapshot.capture(paths)
                try paths.writeMCPConfig(port: port)
            } catch {
                finish(request, answer: "Can't prepare the request: \(error.localizedDescription)", failed: true)
                return
            }
            let path = await Runner.loginPath()
            let result = await Runner.run(agent.argv(request: request, paths: paths), timeout: 600, path: path)
            do {
                let diff = FileChanges(before: before, after: try FileSnapshot.capture(paths))
                if !diff.isEmpty {
                    changes = diff; changeSummary = diff.summary
                    touched = Set(diff.paths.filter { $0.hasPrefix("widgets/") && $0.hasSuffix(".json") && FileManager.default.fileExists(atPath: paths.root.appending(path: $0).path) }
                        .map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent })
                }
            } catch { undoProblem = "Couldn't record changes for undo: \(error.localizedDescription)" }
            let answer = String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if result.cancelled || Task.isCancelled {
                finish(request, answer: "Cancelled. Any changes already made are listed below.", failed: false, cancelled: true)
            } else if result.status == 0 {
                let shown = answer.isEmpty ? "Done." : answer
                finish(request, answer: result.stdoutTruncated ? shown + "\n(Output truncated.)" : shown, failed: false)
            } else {
                finish(request, answer: result.timedOut ? "\(agent.name) took too long" : "\(agent.name) failed: \(result.stderr)", failed: true)
            }
        }
    }

    private func finish(_ request: String, answer: String, failed: Bool, cancelled: Bool = false) {
        phase = cancelled ? .cancelled : failed ? .failed(answer) : .answered(answer)
        history.insert(Entry(id: UUID(), request: request, answer: answer, date: Date(), failed: failed), at: 0)
        if history.count > 20 { history.removeLast(history.count - 20) }
        task = nil
    }

    func cancel() { task?.cancel() }

    func undoChanges() {
        guard !busy, let changes else { return }
        let problems = changes.undo()
        self.changes = nil; touched = []
        undoProblem = problems.isEmpty ? nil : problems.joined(separator: "\n")
        changeSummary = problems.isEmpty ? "Widget config and script changes undone" : "Undo finished with skipped files"
    }

    func dismiss() { if !busy { phase = .idle; touched = [] } }
}
