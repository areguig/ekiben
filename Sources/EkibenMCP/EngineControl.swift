import EkibenCore
import Foundation

/// The running engine is what the tools control.
extension Engine: EkibenControl {
    public func freshness(_ id: String) async -> (last: Date?, stale: Bool) {
        let state = current()
        return (state.lastSuccess[id], state.isStale(id))
    }
}
