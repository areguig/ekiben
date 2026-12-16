import Foundation
import Testing
@testable import EkibenCore

@Suite struct PresetTests {
    @Test func everyPresetBuildsAValidWidgetFromItsDefaults() throws {
        for preset in Preset.all {
            let required = preset.params.filter { $0.fallback == nil }
            var values: [String: String] = [:]
            let examples = ["url": "http://127.0.0.1:9", "value": "$.x", "command": "/bin/echo", "key": "test-key", "repo": "owner/repo", "channel": "@example"]
            for param in required { values[param.name] = examples[param.name] ?? "Example" }
            let widget = try preset.make(values)
            #expect(widget.problems().isEmpty, "\(preset.id)")
            #expect(widget.preset == preset.id)
        }
    }

    @Test func modelServerGetsStartAndStopActions() throws {
        let widget = try Preset.modelServer.make(["title": "Studio", "url": "http://127.0.0.1:8001", "start": "/usr/local/bin/srv start", "stop": "/usr/local/bin/srv stop"])
        #expect(widget.id == "studio")
        #expect(widget.actions?.map(\.id) == ["start", "stop"])
        #expect(widget.actions?.first?.command == ["/usr/local/bin/srv", "start"])
        #expect(widget.actions?.first?.when == [.muted])
    }

    @Test func missingAndUnknownParametersAreListed() {
        #expect(throws: StoreError.invalid(["command: required (program and arguments, e.g. ~/bin/gpu-temp --json)",
                                             "colour: unknown parameter (title, command, every)"])) {
            try Preset.script.make(["title": "T", "colour": "red"])
        }
    }

    @Test func slugs() {
        #expect(Preset.slug("Local Model") == "local-model")
        #expect(Preset.slug("GPU / temp!") == "gpu-temp")
        #expect(Preset.slug("!!!") == "widget")
    }
}

@Suite struct JSONPathTests {
    let document: [String: Any] = ["a": ["b": [10, 20, ["c": "x"]]], "n": NSNull()]

    @Test func readsKeysAndIndexes() {
        #expect(JSONPath.value("$.a.b[1]", in: document) as? Int == 20)
        #expect(JSONPath.value("$.a.b[-1].c", in: document) as? String == "x")
        #expect(JSONPath.value("$['a'].b[0]", in: document) as? Int == 10)
        #expect(JSONPath.value("$.a.zz", in: document) == nil)
        #expect(JSONPath.value("$.n", in: document) == nil)
        #expect(JSONPath.value("a.b", in: document) == nil)
    }

    @Test func templates() {
        #expect(JSONPath.evaluate("{$.a.b[0]} of {$.a.b[1]}", in: document) as? String == "10 of 20")
        #expect(JSONPath.evaluate("{$.nope} x", in: document) == nil)
        #expect(JSONPath.evaluate("plain", in: document) as? String == "plain")
    }
}

@Suite struct RunnerTests {
    @Test func resolvesOnPathAndExpandsHome() {
        #expect(Runner.resolve("ls", path: "/usr/bin:/bin") == "/bin/ls")
        #expect(Runner.resolve("nope-xyz", path: "/usr/bin:/bin") == nil)
        #expect(Runner.expand("~/x").hasSuffix("/x"))
        #expect(!Runner.expand("~/x").hasPrefix("~"))
    }

    @Test func passesArgumentsWithoutAShell() async {
        let result = await Runner.run(["/bin/echo", "$HOME; rm -rf /"], path: "/usr/bin:/bin")
        #expect(String(decoding: result.stdout, as: UTF8.self) == "$HOME; rm -rf /\n")
    }

    @Test func loginPathIsNotEmpty() async {
        #expect(await Runner.loginPath().contains("/usr/bin"))
    }

    @Test func loginPathReadsTheInteractiveShellAndIgnoresWhatItPrints() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".bun/bin"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // A fake shell: prints rc noise, and only adds /from/zshrc when started interactive, as zsh does with ~/.zshrc.
        let shell = dir.appendingPathComponent("sh")
        try """
        #!/bin/sh
        echo "Welcome back"
        case "$2" in -i) PATH=/from/zshrc:/usr/bin:/bin ;; *) PATH=/usr/bin:/bin ;; esac
        eval "$4"
        """.write(to: shell, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shell.path)
        let path = await Runner.readLoginPath(shell: shell.path, home: dir.path, extra: ["~/.bun/bin", "~/.missing/bin"])
        #expect(path == "/from/zshrc:/usr/bin:/bin:\(dir.path)/.bun/bin")
    }

    @Test func markersTakeTheLastPairAndNeedTwo() {
        #expect(Runner.between("#", in: "no marker") == nil)
        #expect(Runner.between("#", in: "only #one") == nil)
        #expect(Runner.between("#", in: "rc says #a# then #b#") == "b")
        #expect(Runner.between("#", in: "##") == "")
    }

    private actor Reads {
        private(set) var count = 0
        func next() -> String { count += 1; return "path\(count)" }
    }
    private final class Clock: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 0)
    }

    @Test func loginPathIsReadOnceAMinuteAndOnceForConcurrentCallers() async {
        let reads = Reads(), clock = Clock()
        let login = LoginPath(now: { clock.now }) {
            try? await Task.sleep(for: .milliseconds(50))
            return await reads.next()
        }
        async let a = login.value()
        async let b = login.value()
        #expect(await [a, b] == ["path1", "path1"], "concurrent callers share one read")
        clock.now += 59
        #expect(await login.value() == "path1", "cached within the minute")
        clock.now += 2
        #expect(await login.value() == "path2", "read again after a minute")
        #expect(await reads.count == 2)
    }

    @Test func loginPathFallsBackWhenTheInteractiveShellFails() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let shell = dir.appendingPathComponent("sh")
        try """
        #!/bin/sh
        # The interactive shell prints a PATH, then fails, as a broken ~/.zlogout would: it must not count.
        case "$2" in -i) PATH=/from/failed/shell:/usr/bin:/bin; eval "$4"; exit 1 ;; esac
        PATH=/login/only:/usr/bin:/bin
        eval "$3"
        """.write(to: shell, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shell.path)
        #expect(await Runner.readLoginPath(shell: shell.path, home: dir.path, extra: []) == "/login/only:/usr/bin:/bin")
    }
}
