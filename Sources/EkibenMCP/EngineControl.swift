import EkibenCore
import Foundation

/// The running engine is what the tools control.
extension Engine: EkibenControl {
    /// One look at the state, so the value and its age always belong together.
    public func reading(_ id: String) async -> (sample: Sample?, last: Date?, stale: Bool) {
        let state = current()
        return (state.samples[id], state.lastSuccess[id], state.isStale(id))
    }
}
