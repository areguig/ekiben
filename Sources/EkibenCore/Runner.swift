import Foundation
import Darwin

/// Runs a program with argv only (no shell), a timeout, and the user's login PATH.
public enum Runner {
    public struct Result: Sendable {
        public let stdout: Data
        public let stderr: String
        public let status: Int32
        public let timedOut: Bool
        public let cancelled: Bool
        public let stdoutTruncated: Bool
        public let stderrTruncated: Bool
        public var truncated: Bool { stdoutTruncated || stderrTruncated }

        public init(stdout: Data, stderr: String, status: Int32, timedOut: Bool, cancelled: Bool = false, stdoutTruncated: Bool = false, stderrTruncated: Bool = false) {
            self.stdout = stdout; self.stderr = stderr; self.status = status
            self.timedOut = timedOut; self.cancelled = cancelled
            self.stdoutTruncated = stdoutTruncated; self.stderrTruncated = stderrTruncated
        }
    }

    public static let stdoutLimit = 1 << 20
    public static let stderrLimit = 64 << 10

    public static func run(_ argv: [String], timeout: Double = 10, path: String,
                           stdoutLimit: Int = Runner.stdoutLimit, stderrLimit: Int = Runner.stderrLimit,
                           environment: [String: String] = [:], limiter: ProcessLimiter = .shared) async -> Result {
        guard let program = argv.first, let executable = resolve(program, path: path) else {
            return Result(stdout: Data(), stderr: "can't find \(argv.first ?? "") on PATH", status: 127, timedOut: false)
        }
        guard await limiter.acquire() else {
            return Result(stdout: Data(), stderr: "Cancelled", status: -1, timedOut: false, cancelled: true)
        }
        let cancellation = Cancellation()
        let result = await withTaskCancellationHandler {
            if Task.isCancelled { cancellation.cancel() }
            return await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(returning: runBlocking(executable, Array(argv.dropFirst()).map(expand),
                        timeout: timeout, path: path, cancellation: cancellation,
                        stdoutLimit: max(0, stdoutLimit), stderrLimit: max(0, stderrLimit), additionalEnvironment: environment))
                }
            }
        } onCancel: { cancellation.cancel() }
        await limiter.release()
        return result
    }

    private static func runBlocking(_ executable: String, _ arguments: [String], timeout: Double, path: String, cancellation: Cancellation, stdoutLimit: Int, stderrLimit: Int, additionalEnvironment: [String: String]) -> Result {
        if cancellation.value { return Result(stdout: Data(), stderr: "Cancelled", status: -1, timedOut: false, cancelled: true) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment.merge(additionalEnvironment) { _, configured in configured }
        environment["PATH"] = path
        process.environment = environment
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice

        let output = Collector(limit: stdoutLimit), errors = Collector(limit: stderrLimit)
        let descriptors = [out.fileHandleForReading.fileDescriptor, err.fileHandleForReading.fileDescriptor]
        for descriptor in descriptors { _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK) }
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch {
            return Result(stdout: Data(), stderr: error.localizedDescription, status: 126, timedOut: false)
        }
        let deadline = Date().addingTimeInterval(timeout)
        var timedOut = false
        var cancelled = false
        while true {
            output.drain(descriptors[0]); errors.drain(descriptors[1])
            if done.wait(timeout: .now()) == .success || !process.isRunning { break }
            cancelled = cancellation.value
            timedOut = Date() >= deadline
            if cancelled || timedOut {
                // Freeze the parent while enumerating children so they cannot escape between snapshots.
                let pid = process.processIdentifier
                kill(pid, SIGSTOP)
                let descendants = children(of: pid, freeze: true)
                for child in descendants.reversed() { kill(child, SIGTERM) }
                kill(pid, SIGTERM)
                for child in descendants { kill(child, SIGCONT) }
                kill(pid, SIGCONT)
                _ = done.wait(timeout: .now() + 0.3)
                for child in descendants.reversed() { kill(child, SIGKILL) }
                if process.isRunning { kill(pid, SIGKILL) }
                if process.isRunning { _ = done.wait(timeout: .now() + 1) }
                break
            }
            var pollers = descriptors.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
            _ = pollers.withUnsafeMutableBufferPointer { Darwin.poll($0.baseAddress, nfds_t($0.count), 50) }
            // A closed pipe otherwise makes poll spin while the process keeps working.
            if pollers.allSatisfy({ $0.revents & Int16(POLLHUP) != 0 }) {
                _ = done.wait(timeout: .now() + 0.05)
                if !process.isRunning { break }
            }
        }
        // Never wait for EOF: a detached child can inherit a pipe after the parent exits.
        output.drain(descriptors[0]); errors.drain(descriptors[1])
        let stderr = String(decoding: errors.data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return Result(stdout: output.data, stderr: stderr, status: (timedOut || cancelled) ? -1 : process.terminationStatus, timedOut: timedOut, cancelled: cancelled,
                      stdoutTruncated: output.truncated, stderrTruncated: errors.truncated)
    }

    private static func children(of pid: pid_t, freeze: Bool) -> [pid_t] {
        var buffer = [pid_t](repeating: 0, count: 4096)
        let capacity = Int32(buffer.count * MemoryLayout<pid_t>.size)
        let count = buffer.withUnsafeMutableBytes { proc_listchildpids(pid, $0.baseAddress, capacity) }
        guard count > 0 else { return [] }
        let direct = Array(buffer.prefix(Int(count))).filter { $0 > 0 }
        if freeze { for child in direct { kill(child, SIGSTOP) } }
        return direct + direct.flatMap { children(of: $0, freeze: freeze) }
    }

    /// "~/bin/x" → "/Users/me/bin/x".
    public static func expand(_ argument: String) -> String {
        argument.hasPrefix("~/") ? FileManager.default.homeDirectoryForCurrentUser.path + argument.dropFirst(1) : argument
    }

    /// The absolute path of a program: as given when it has a slash, else the first match on PATH.
    public static func resolve(_ program: String, path: String) -> String? {
        let expanded = expand(program)
        if expanded.contains("/") { return FileManager.default.isExecutableFile(atPath: expanded) ? expanded : nil }
        for folder in path.split(separator: ":") {
            let candidate = "\(folder)/\(expanded)"
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    /// The PATH a login shell has, so scripts find Homebrew tools when the app is opened from Finder.
    public static func loginPath() async -> String {
        await LoginPath.shared.value()
    }

    /// The PATH an interactive login shell has, since installers (bun, opencode, nvm…) add their folder in
    /// ~/.zshrc, which a non-interactive login shell skips. Falls back to the non-interactive shell when the
    /// user's rc files fail or are too slow, and always appends the usual per-user install folders that exist.
    static func readLoginPath(shell: String, home: String, extra: [String]) async -> String {
        let fallback = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        let marker = "__EKIBEN_PATH__"
        let script = "printf '\\n\(marker)%s\(marker)' \"$PATH\""
        var path = ""
        for flags in [["-l", "-i", "-c"], ["-l", "-c"]] {
            let result = await run([shell] + flags + [script], timeout: 5, path: fallback)
            // A shell that printed the PATH and then failed (an rc or logout file, a timeout) doesn't count.
            if result.status == 0, let found = between(marker, in: String(decoding: result.stdout, as: UTF8.self)), !found.isEmpty {
                path = found
                break
            }
        }
        var parts = (path.isEmpty ? fallback : path).split(separator: ":").map(String.init)
        for folder in extra.map({ $0.hasPrefix("~/") ? home + $0.dropFirst() : $0 })
        where !parts.contains(folder) && FileManager.default.fileExists(atPath: folder) {
            parts.append(folder)
        }
        return parts.joined(separator: ":")
    }

    /// The text between the last pair of markers, so whatever an rc file prints first is ignored.
    static func between(_ marker: String, in text: String) -> String? {
        let pieces = text.components(separatedBy: marker)
        guard pieces.count >= 3 else { return nil }
        return pieces[pieces.count - 2]
    }

    /// Where agent CLIs install themselves when the shell setup doesn't say.
    static let usualFolders = ["~/.local/bin", "~/.bun/bin", "~/.opencode/bin", "~/.cargo/bin"]
}

/// The login PATH, read once a minute at most: an interactive shell can take most of a second to start.
actor LoginPath {
    static let shared = LoginPath {
        await Runner.readLoginPath(shell: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh",
                                   home: NSHomeDirectory(), extra: Runner.usualFolders)
    }
    private let read: @Sendable () async -> String
    private let now: @Sendable () -> Date
    private var cached: (path: String, at: Date)?
    private var reading: Task<String, Never>?

    init(now: @escaping @Sendable () -> Date = Date.init, read: @escaping @Sendable () async -> String) {
        self.now = now
        self.read = read
    }

    func value() async -> String {
        if let cached, now().timeIntervalSince(cached.at) < 60 { return cached.path }
        if let reading { return await reading.value }
        let task = Task { await read() }
        reading = task
        let path = await task.value
        cached = (path, now())
        reading = nil
        return path
    }
}

/// Retains a bounded prefix while draining both pipes on the process worker thread.
private final class Collector {
    private let limit: Int
    private(set) var data = Data()
    private(set) var truncated = false
    init(limit: Int) { self.limit = limit }

    func drain(_ descriptor: Int32) {
        var buffer = [UInt8](repeating: 0, count: 8192)
        // Fairness: a source continuously writing stdout must not starve stderr or cancellation.
        for _ in 0..<32 {
            let count = Darwin.read(descriptor, &buffer, buffer.count)
            guard count > 0 else { return }
            let retained = min(count, max(0, limit - data.count))
            if retained > 0 { data.append(contentsOf: buffer.prefix(retained)) }
            if retained < count { truncated = true }
        }
    }
}

/// Cancellation can arrive before process launch or while a blocking pipe read is in flight.
private final class Cancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    var value: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
}
