import Darwin
import Foundation

/// CPU, memory, disk and thermal state of this Mac, read from the kernel, no script.
public actor SystemStats {
    private var lastTicks: (busy: UInt64, total: UInt64)?
    private var cpu: (value: Double?, at: ContinuousClock.Instant)?
    private var disk: (value: Double?, at: ContinuousClock.Instant)?
    /// Time since boot, sleep included: setting the Mac's clock back can't keep an old reading alive.
    private let now: @Sendable () -> ContinuousClock.Instant
    private let readTicks: @Sendable () -> (busy: UInt64, total: UInt64)?
    private let readDisk: @Sendable () -> Double?

    public init() { self.init(now: { .now }) }

    init(now: @escaping @Sendable () -> ContinuousClock.Instant,
         readTicks: @escaping @Sendable () -> (busy: UInt64, total: UInt64)? = SystemStats.cpuTicks,
         readDisk: @escaping @Sendable () -> Double? = SystemStats.diskUsed) {
        (self.now, self.readTicks, self.readDisk) = (now, readTicks, readDisk)
    }

    public func output(_ metric: String) -> Output {
        var out = Output()
        out.icon = SystemMetric.icon(metric)
        switch metric {
        case "cpu":
            let cpu = cpuUsage()
            out.value = percent(cpu); out.unit = "%"; out.status = Self.cpuLevel(cpu)
        case "memory":
            let memory = Self.memoryUsage()
            out.value = percent(memory); out.unit = "% used"; out.status = Self.level(memory)
        case "disk":
            let disk = diskUsage()
            out.value = percent(disk); out.unit = "% used"; out.status = Self.level(disk)
        case "thermal":
            let (word, status) = Self.thermal()
            out.value = word; out.status = status
        default:
            let cpu = cpuUsage(), memory = Self.memoryUsage(), disk = diskUsage()
            out.gauges = [Gauge(label: "CPU", value: cpu ?? 0, status: Self.cpuLevel(cpu)),
                          Gauge(label: "Memory", value: memory ?? 0, status: Self.level(memory)),
                          Gauge(label: "Disk", value: disk ?? 0, status: Self.level(disk))]
            (out.state, out.status) = Self.overview(memory: memory, disk: disk, thermal: Self.thermal())
        }
        return out
    }

    private func percent(_ x: Double?) -> String { x.map { String(Int(($0 * 100).rounded())) } ?? "–" }

    /// ok below 70 %, warn below 90 %, error above.
    static func level(_ x: Double?) -> Status {
        guard let x else { return .muted }
        return x < 0.7 ? .ok : (x < 0.9 ? .warn : .error)
    }

    /// A busy CPU is a Mac at work, not a problem: a warning only near the top, never an error.
    static func cpuLevel(_ x: Double?) -> Status {
        guard let x else { return .muted }
        return x < 0.9 ? .ok : .warn
    }

    /// The overview says what its red rings say, so a full disk is never counted as fine.
    static func overview(memory: Double?, disk: Double?, thermal: (word: String, status: Status)) -> (state: String?, status: Status?) {
        var full: [String] = []
        for (name, value) in [("Disk", disk), ("Memory", memory)] where level(value) == .error {
            full.append("\(name) \(ValueText.percent(value ?? 0))% full")
        }
        if thermal.status != .ok { full.append("Thermal: \(thermal.word)") }
        guard !full.isEmpty else { return (nil, nil) }
        let error = level(disk) == .error || level(memory) == .error || thermal.status == .error
        return (full.joined(separator: " · "), error ? .error : thermal.status)
    }

    /// One reading for every card: each reading measures the time since the last, so cards reading in turn would each
    /// measure a different moment and disagree.
    func cpuUsage() -> Double? {
        let now = now()
        if let cpu, now - cpu.at < Self.cpuShared { return cpu.value }
        let value = cpuSinceLast()
        cpu = (value, now)
        return value
    }

    /// Longer than half the default interval (5 s), so two cards out of step still share.
    static let cpuShared: Duration = .seconds(3)
    static let diskShared: Duration = .seconds(60)

    /// Busy share of all CPU ticks since the previous call (since boot on the first).
    private func cpuSinceLast() -> Double? {
        guard let ticks = readTicks() else { return nil }
        defer { lastTicks = ticks }
        guard let last = lastTicks, ticks.total > last.total else { return ticks.total > 0 ? Double(ticks.busy) / Double(ticks.total) : nil }
        return Double(ticks.busy - last.busy) / Double(ticks.total - last.total)
    }

    static func cpuTicks() -> (busy: UInt64, total: UInt64)? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        let user = UInt64(info.cpu_ticks.0), system = UInt64(info.cpu_ticks.1), idle = UInt64(info.cpu_ticks.2), nice = UInt64(info.cpu_ticks.3)
        let busy = user + system + nice
        return (busy, busy + idle)
    }

    /// Like Activity Monitor's "memory used": app + wired + compressed, over physical memory.
    static func memoryUsage() -> Double? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        let page = Double(getpagesize())
        let app = Double(stats.internal_page_count) - Double(stats.purgeable_count)
        let used = (app + Double(stats.wire_count) + Double(stats.compressor_page_count)) * page
        return min(max(used / Double(ProcessInfo.processInfo.physicalMemory), 0), 1)
    }

    /// Asking for the free space can enumerate volumes and query purgeable files, by far the slowest reading here, and
    /// it changes slowly: once a minute, and only when a card shows it.
    func diskUsage() -> Double? {
        let now = now()
        if let disk, now - disk.at < Self.diskShared { return disk.value }
        let value = readDisk()
        disk = (value, now)
        return value
    }

    static func diskUsed() -> Double? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard let values = try? home.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
              let total = values.volumeTotalCapacity, total > 0,
              let free = values.volumeAvailableCapacityForImportantUsage else { return nil }
        return 1 - Double(free) / Double(total)
    }

    static func thermal() -> (String, Status) {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: ("Nominal", .ok)
        case .fair: ("Fair", .ok)
        case .serious: ("Serious", .warn)
        case .critical: ("Critical", .error)
        @unknown default: ("Unknown", .muted)
        }
    }
}
