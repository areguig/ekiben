import AppKit
import EkibenCore
import Network

/// Lives for the whole run. Tells the engine when the Mac sleeps, wakes or gets its network back. Sampling only: no action is ever run here.
@MainActor
final class Lifecycle {
    private let engine: Engine
    private let monitor = NWPathMonitor()
    private var observers: [NSObjectProtocol] = []
    private var online: Bool?

    init(engine: Engine, onWake: @escaping @MainActor @Sendable () -> Void = {}) {
        self.engine = engine
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [engine] _ in
            Task { await engine.suspend() }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [engine] _ in
            Task { @MainActor in await engine.resume(); onWake() }
        })
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            Task { @MainActor in self?.network(satisfied) }
        }
        monitor.start(queue: .main)
    }

    /// Only a change from offline to online counts, not the monitor's first report.
    private func network(_ satisfied: Bool) {
        defer { online = satisfied }
        guard online == false, satisfied else { return }
        Task { await engine.networkRestored() }
    }
}
