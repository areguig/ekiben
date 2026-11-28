import Foundation
import Testing
@testable import EkibenCore

@Suite struct CancellationTests {
    @Test func cancellationStopsParentAndChildrenAndPreservesPartialOutput() async throws {
        let home = try TempHome()
        let parent = home.paths.root.appending(path: "parent")
        let child = home.paths.root.appending(path: "child")
        let marker = home.paths.root.appending(path: "should-not-exist")
        let script = try home.script("slow.sh", """
        echo $$ > '\(parent.path)'
        echo started
        (sleep 2; touch '\(marker.path)') &
        echo $! > '\(child.path)'
        wait
        """)
        let started = Date()
        let task = Task { await Runner.run([script], timeout: 60, path: "/usr/bin:/bin") }
        while !FileManager.default.fileExists(atPath: child.path), Date().timeIntervalSince(started) < 3 {
            try await Task.sleep(for: .milliseconds(20))
        }
        task.cancel()
        let result = await task.value
        #expect(result.cancelled)
        #expect(!result.timedOut)
        #expect(Date().timeIntervalSince(started) < 2)
        #expect(String(decoding: result.stdout, as: UTF8.self).contains("started"))
        try await Task.sleep(for: .milliseconds(2200))
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @Test func timeoutKillsATerminationResistantCommand() async throws {
        let home = try TempHome()
        let script = try home.script("stubborn.sh", "trap '' TERM; while :; do sleep 1; done")
        let started = Date()
        let result = await Runner.run([script], timeout: 0.2, path: "/usr/bin:/bin")
        #expect(result.timedOut)
        #expect(!result.cancelled)
        #expect(Date().timeIntervalSince(started) < 2)
    }
}
