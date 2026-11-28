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
}
