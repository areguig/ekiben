import Darwin
import Foundation

/// CPU, memory, disk and thermal state of this Mac, read from the kernel, no script.
public actor SystemStats {
    private var lastTicks: (busy: UInt64, total: UInt64)?

    public init() {}

    public func output(_ metric: String) -> Output {
        var out = Output()
        out.icon = SystemMetric.icon(metric)
        switch metric {
        case "cpu":
            let cpu = cpuUsage()
            out.value = percent(cpu); out.unit = "%"; out.status = Self.level(cpu)
        case "memory":
            let memory = Self.memoryUsage()
            out.value = percent(memory); out.unit = "% used"; out.status = Self.level(memory)
        case "disk":
            let disk = Self.diskUsage()
            out.value = percent(disk); out.unit = "% used"; out.status = Self.level(disk)
        case "thermal":
            let (word, status) = Self.thermal()
            out.value = word; out.status = status
        default:
            // Disk capacity can enumerate APFS volumes and query CacheDelete. Only read it when displayed.
            let cpu = cpuUsage(), memory = Self.memoryUsage(), disk = Self.diskUsage()
            out.gauges = [Gauge(label: "CPU", value: cpu ?? 0, status: Self.level(cpu)),
                          Gauge(label: "Memory", value: memory ?? 0, status: Self.level(memory)),
                          Gauge(label: "Disk", value: disk ?? 0, status: Self.level(disk))]
            let (word, status) = Self.thermal()
            if status != .ok { out.state = "Thermal: \(word)"; out.status = status }
        }
        return out
    }

    private func percent(_ x: Double?) -> String { x.map { String(Int(($0 * 100).rounded())) } ?? "–" }

    /// ok below 70 %, warn below 90 %, error above.
    static func level(_ x: Double?) -> Status {
        guard let x else { return .muted }
        return x < 0.7 ? .ok : (x < 0.9 ? .warn : .error)
    }

    /// Busy share of all CPU ticks since the previous call (since boot on the first).
    func cpuUsage() -> Double? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        let user = UInt64(info.cpu_ticks.0), system = UInt64(info.cpu_ticks.1), idle = UInt64(info.cpu_ticks.2), nice = UInt64(info.cpu_ticks.3)
        let busy = user + system + nice, total = busy + idle
        defer { lastTicks = (busy, total) }
        guard let last = lastTicks, total > last.total else { return total > 0 ? Double(busy) / Double(total) : nil }
        return Double(busy - last.busy) / Double(total - last.total)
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

    static func diskUsage() -> Double? {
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
