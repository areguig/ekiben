import EkibenCore
import Foundation

/// The running engine is what the tools control.
extension Engine: EkibenControl {
    /// One look at the state, so the value and its age always belong together.
    public func reading(_ id: String) async -> Reading {
        let state = current()
        return Reading(sample: state.samples[id], last: state.lastSuccess[id], stale: state.isStale(id),
                       report: state.reports[id], failures: state.failures[id] ?? 0)
    }

    public func verdict(_ widget: Widget) async -> Approvals.Verdict? { sourceVerdict(widget) }
}
