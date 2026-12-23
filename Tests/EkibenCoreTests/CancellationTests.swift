import Darwin
import Foundation
import Testing
@testable import EkibenCore

@Suite struct CancellationTests {
    @Test func cancellationStopsParentAndChildrenAndPreservesPartialOutput() async throws {
        let home = try TempHome()
        let child = home.paths.root.appending(path: "child")
        let gate = home.paths.root.appending(path: "release")
        let marker = home.paths.root.appending(path: "should-not-exist")
        let script = try home.script("slow.sh", """
        echo started
        (while [ ! -f '\(gate.path)' ]; do sleep 0.05; done; touch '\(marker.path)') &
        echo $! > '\(child.path)'
        wait
        """)
        let task = Task { await Runner.run([script], timeout: 60, path: "/usr/bin:/bin") }
        defer { task.cancel() }
        let readyDeadline = Date().addingTimeInterval(10)
        while !FileManager.default.fileExists(atPath: child.path), Date() < readyDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let childPID = try #require(Int32(String(contentsOf: child, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        task.cancel()
        let result = await task.value
        #expect(result.cancelled)
        #expect(!result.timedOut)
        #expect(result.status == -1)
        #expect(String(decoding: result.stdout, as: UTF8.self).contains("started"))
        // Release work only after cancellation finishes. Scheduler load cannot run the child early.
        try Data().write(to: gate)
        let exitDeadline = Date().addingTimeInterval(5)
        while kill(childPID, 0) == 0, Date() < exitDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(kill(childPID, 0) == -1 && errno == ESRCH)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @Test func timeoutKillsATerminationResistantCommandAndItsChildren() async throws {
        let home = try TempHome()
        let child = home.paths.root.appending(path: "child")
        // These fixtures end on their own after a minute: a cleanup regression fails the test without leaving processes behind.
        let script = try home.script("stubborn.sh", """
        trap '' TERM
        (trap '' TERM; for i in $(seq 60); do sleep 1; done) &
        echo $! > '\(child.path)'
        for i in $(seq 60); do sleep 1; done
        """)
        let result = await Runner.run([script], timeout: 4, path: "/usr/bin:/bin")
        #expect(result.timedOut)
        #expect(!result.cancelled)
        #expect(result.status == -1)
        let childPID = try #require(Int32(String(contentsOf: child, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(await Self.gone(childPID), "a child that ignores SIGTERM is killed too")
    }

    /// Children are asked to stop before they are killed: while the command is still running, a child's TERM
    /// handler gets to run, so it can clean up.
    @Test func timeoutLetsChildrenHandleTermination() async throws {
        let home = try TempHome()
        let child = home.paths.root.appending(path: "child")
        let cleaned = home.paths.root.appending(path: "cleaned")
        let script = try home.script("tidy.sh", """
        trap '' TERM
        (trap ": > '\(cleaned.path)'; exit 0" TERM; for i in $(seq 1200); do sleep 0.05; done) &
        echo $! > '\(child.path)'
        for i in $(seq 60); do sleep 1; done
        """)
        let result = await Runner.run([script], timeout: 4, path: "/usr/bin:/bin")
        #expect(result.timedOut)
        let childPID = try #require(Int32(String(contentsOf: child, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(await Self.gone(childPID))
        #expect(FileManager.default.fileExists(atPath: cleaned.path), "the child's TERM handler ran")
    }

    private static func gone(_ pid: pid_t) async -> Bool {
        let deadline = Date().addingTimeInterval(5)
        while kill(pid, 0) == 0, Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        return kill(pid, 0) == -1 && errno == ESRCH
    }
}
