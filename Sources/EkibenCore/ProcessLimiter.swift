import Foundation

/// A shared, FIFO budget for subprocesses, including previews and actions.
/// Queued work never launches after cancellation and never holds a worker thread while waiting.
public actor ProcessLimiter {
    public static let shared = ProcessLimiter(limit: 4)
    private let limit: Int
    private var active = 0
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Bool, Never>
    }
    private var waiting: [Waiter] = []

    public init(limit: Int) { self.limit = max(1, limit) }

    func acquire() async -> Bool {
        guard !Task.isCancelled else { return false }
        if active < limit { active += 1; return true }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled { continuation.resume(returning: false) }
                else { waiting.append(Waiter(id: id, continuation: continuation)) }
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    private func cancel(_ id: UUID) {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: index).continuation.resume(returning: false)
    }

    func release() {
        if !waiting.isEmpty { waiting.removeFirst().continuation.resume(returning: true) }
        else { active -= 1 }
    }
}
