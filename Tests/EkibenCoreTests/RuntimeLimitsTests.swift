import Foundation
import Testing
@testable import EkibenCore

@Suite struct RuntimeLimitsTests {
    @Test func noisyOutputIsDrainedButRetainedBytesStayBounded() async {
        let result = await Runner.run(["/bin/sh", "-c", "head -c 2097152 /dev/zero; head -c 2097152 /dev/zero >&2"],
                                      timeout: 10, path: "/usr/bin:/bin", stdoutLimit: 8192, stderrLimit: 1024)
        #expect(result.status == 0)
        #expect(!result.timedOut)
        #expect(result.stdout.count == 8192)
        #expect(result.stderr.utf8.count == 1024)
        #expect(result.stdoutTruncated && result.stderrTruncated)
    }

    @Test func oneTruncatedStreamMarksTheResultTruncated() async {
        let result = await Runner.run(["/bin/sh", "-c", "head -c 4096 /dev/zero"],
                                      timeout: 10, path: "/usr/bin:/bin", stdoutLimit: 1024, stderrLimit: 1024)
        #expect(result.stdoutTruncated && !result.stderrTruncated)
        #expect(result.truncated)
    }

    @Test func queuedCancellationNeverLaunchesTheCommand() async throws {
        let home = try TempHome()
        let gate = ProcessLimiter(limit: 1)
        let started = home.paths.root.appending(path: "started")
        let unwanted = home.paths.root.appending(path: "unwanted")
        let first = Task { await Runner.run(["/bin/sh", "-c", "touch '\(started.path)'; sleep 10"], path: "/usr/bin:/bin", limiter: gate) }
        defer { first.cancel() }
        let deadline = Date().addingTimeInterval(30)
        while !FileManager.default.fileExists(atPath: started.path), Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(FileManager.default.fileExists(atPath: started.path))
        let second = Task { await Runner.run(["/usr/bin/touch", unwanted.path], path: "/usr/bin:/bin", limiter: gate) }
        try await Task.sleep(for: .milliseconds(50))
        second.cancel()
        #expect(await second.value.cancelled)
        #expect(!FileManager.default.fileExists(atPath: unwanted.path))
        first.cancel()
        _ = await first.value
        #expect(await Runner.run(["/bin/echo", "released"], path: "/usr/bin:/bin", limiter: gate).status == 0)
    }

    @Test func commandBudgetLimitsActualSimultaneousProcesses() async throws {
        let home = try TempHome()
        let events = home.paths.root.appending(path: "events")
        let gate = ProcessLimiter(limit: 2)
        let results = await withTaskGroup(of: Runner.Result.self, returning: [Runner.Result].self) { group in
            for _ in 0..<8 {
                group.addTask {
                    await Runner.run(["/bin/sh", "-c", "echo start >> '\(events.path)'; sleep 0.1; echo end >> '\(events.path)'"],
                                     path: "/usr/bin:/bin", limiter: gate)
                }
            }
            var results: [Runner.Result] = []
            for await result in group { results.append(result) }
            return results
        }
        #expect(results.allSatisfy { $0.status == 0 })
        var active = 0, peak = 0
        for event in try String(contentsOf: events, encoding: .utf8).split(separator: "\n") {
            active += event == "start" ? 1 : -1
            peak = max(peak, active)
        }
        #expect(peak == 2)
        #expect(active == 0)
    }

    @Test func inheritedPipeDoesNotKeepRunnerWaitingForADetachedChild() async {
        let began = Date()
        // The child outlives the parent by far more than any wait for a slot among the other tests' scripts (the
        // runner shares a limit of 4), so only waiting for the child's pipe could take this long.
        let result = await Runner.run(["/bin/sh", "-c", "sleep 12 & echo parent-done"], timeout: 1, path: "/usr/bin:/bin")
        #expect(result.status == 0)
        #expect(String(decoding: result.stdout, as: UTF8.self).contains("parent-done"))
        #expect(Date().timeIntervalSince(began) < 8)
    }
}
