import Foundation

/// Pure transition detection: initial samples and repeated publications never alert.
public struct NotificationEdges: Sendable {
    public struct Event: Sendable, Equatable {
        public let widget: String
        public let title: String
        public let body: String
    }
    private var previous: [String: Sample] = [:]
    public init() {}

    public mutating func observe(_ state: Engine.State, enabled: Bool) -> [Event] {
        defer { previous = state.samples }
        guard enabled else { return [] }
        return state.widgets.compactMap { widget in
            guard widget.notify != false, widget.paused != true,
                  let sample = state.samples[widget.id], let old = previous[widget.id], sample != old else { return nil }
            if Self.isError(sample), !Self.isError(old) {
                return Event(widget: widget.id, title: "\(widget.title) needs attention", body: Self.message(sample))
            }
            guard let output = sample.output, let before = old.output, !Self.isError(sample) else { return nil }
            let completedStatus = before.status == .busy && output.status == .ok
            let completedProgress = before.progress.map { $0 < 1 } == true && output.progress == 1
            guard completedStatus || completedProgress else { return nil }
            return Event(widget: widget.id, title: "\(widget.title) finished", body: output.state ?? output.subtitle ?? "Job complete")
        }
    }

    private static func isError(_ sample: Sample) -> Bool {
        switch sample {
        case .failed, .schemaError: true
        case let .output(output): output.status == .error
        default: false
        }
    }

    private static func message(_ sample: Sample) -> String {
        switch sample {
        case let .failed(text): text
        case let .schemaError(problems): problems.first ?? "Invalid widget output"
        case let .output(output): output.state ?? output.subtitle ?? "Widget reported an error"
        default: "Widget needs attention"
        }
    }
}
