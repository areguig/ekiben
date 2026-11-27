import Foundation

/// Runs a program with argv only (no shell), a timeout, and the user's login PATH.
public enum Runner {
    public struct Result: Sendable {
        public let stdout: Data
        public let stderr: String
        public let status: Int32
        public let timedOut: Bool
    }

    public static func run(_ argv: [String], timeout: Double = 10, path: String) async -> Result {
        guard let program = argv.first, let executable = resolve(program, path: path) else {
            return Result(stdout: Data(), stderr: "can't find \(argv.first ?? "") on PATH", status: 127, timedOut: false)
        }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: runBlocking(executable, Array(argv.dropFirst()).map(expand), timeout: timeout, path: path))
            }
        }
    }

    private static func runBlocking(_ executable: String, _ arguments: [String], timeout: Double, path: String) -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = path
        process.environment = environment
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice

        let output = Collector(), errors = Collector()
        out.fileHandleForReading.readabilityHandler = { output.append($0.availableData) }
        err.fileHandleForReading.readabilityHandler = { errors.append($0.availableData) }
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch {
            return Result(stdout: Data(), stderr: error.localizedDescription, status: 126, timedOut: false)
        }
        let timedOut = done.wait(timeout: .now() + timeout) == .timedOut
        if timedOut {
            process.terminate()
            _ = done.wait(timeout: .now() + 1)
        }
        out.fileHandleForReading.readabilityHandler = nil
        err.fileHandleForReading.readabilityHandler = nil
        output.append(out.fileHandleForReading.readDataToEndOfFile())
        errors.append(err.fileHandleForReading.readDataToEndOfFile())
        let stderr = String(decoding: errors.data.prefix(2000), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return Result(stdout: output.data, stderr: stderr, status: timedOut ? -1 : process.terminationStatus, timedOut: timedOut)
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
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let fallback = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        let result = await run([shell, "-l", "-c", "printf %s \"$PATH\""], timeout: 5, path: fallback)
        let path = String(decoding: result.stdout, as: UTF8.self)
        return result.status == 0 && !path.isEmpty ? path : fallback
    }
}

/// Bytes gathered from a pipe's handler thread.
private final class Collector: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()

    func append(_ data: Data) {
        lock.lock(); buffer.append(data); lock.unlock()
    }

    var data: Data {
        lock.lock(); defer { lock.unlock() }
        return buffer
    }
}
