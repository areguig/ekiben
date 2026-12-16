import Foundation
import Testing
@testable import EkibenCore

@Suite struct TemplateTests {
    func paths() -> Paths { Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-templates-\(UUID().uuidString)")) }
    func bundled() throws -> URL { try #require(TemplateStore.bundledFolder) }
    func changeRevision(_ folder: URL, to revision: Int) throws {
        let file = folder.appending(path: "template.json")
        var manifest = try JSONDecoder().decode(TemplateManifest.self, from: Data(contentsOf: file))
        manifest.revision = revision
        try JSONEncoder().encode(manifest).write(to: file)
        let script = folder.appending(path: "run.js")
        try (String(contentsOf: script, encoding: .utf8) + "\n// shipped revision \(revision)\n").write(to: script, atomically: true, encoding: .utf8)
    }

    @Test func installedCatalogBuildsSafeCommandsAndReferenceOnlyBindings() throws {
        let paths = paths(); defer { try? FileManager.default.removeItem(at: paths.root) }
        let result = TemplateStore(paths: paths).prepare()
        #expect(result.problems.isEmpty)
        #expect(Set(result.presets.map(\.id)) == ["stock-quote", "github-count", "youtube-channel", "kubernetes", "claude-usage", "codex-usage", "copilot-usage"])
        let required = ["repo": "owner/repo", "channel": "@example", "key": "test-key"]
        for preset in result.presets {
            let widget = try preset.make(required.filter { key, _ in preset.params.contains { $0.name == key } })
            #expect(widget.problems().isEmpty)
            #expect(preset.templateFolder?.resolvingSymlinksInPath().path.hasPrefix(paths.root.resolvingSymlinksInPath().path) == true)
            guard case let .command(argv, _) = widget.source else { Issue.record("Template is not a command"); continue }
            #expect(argv.prefix(3) == ["/usr/bin/osascript", "-l", "JavaScript"])
            #expect(!argv.last!.contains("test-key"))
            let payload = try #require(JSONSerialization.jsonObject(with: Data(argv.last!.utf8)) as? [String: String])
            #expect(payload["key"] == nil && payload["token"] == nil)
        }
        let stock = try #require(result.presets.first { $0.id == "stock-quote" })
        #expect(try stock.make(["key": "finance-key"]).credentials == ["ALPHAVANTAGE_API_KEY": "finance-key"])
        let github = try #require(result.presets.first { $0.id == "github-count" })
        #expect(throws: (any Error).self) { try github.make(["repo": "owner/repo", "kind": "invalid"]) }
    }

    @Test func everyPresetSaysWhatItShowsAndKeepsHowItWorksForTheForm() throws {
        let paths = paths(); defer { try? FileManager.default.removeItem(at: paths.root) }
        let presets = TemplateStore(paths: paths).prepare().presets + Preset.all
        for preset in presets {
            #expect(preset.details?.isEmpty == false, "\(preset.id) has no details")
            for jargon in ["MCP", "POST", "schema", "API", "kubectl", "gh ", "JSON"] {
                #expect(!preset.summary.contains(jargon), "\(preset.id) tile says \(jargon)")
            }
        }
        #expect(Preset.agentJob.details?.contains("set_state") == true)
    }

    @Test func seedUpdatesPreserveEditsStageOnceAndRespectDeletions() throws {
        let paths = paths(); defer { try? FileManager.default.removeItem(at: paths.root) }
        try paths.create()
        let source = paths.root.appending(path: "bundled")
        try FileManager.default.copyItem(at: bundled(), to: source)
        let store = TemplateStore(paths: paths, bundled: source)
        try store.installBundled()
        let edited = store.folder.appending(path: "stock-quote/run.js")
        let userText = try String(contentsOf: edited, encoding: .utf8) + "\n// user's edit\n"
        try userText.write(to: edited, atomically: true, encoding: .utf8)
        try changeRevision(source.appending(path: "stock-quote"), to: 2)
        try changeRevision(source.appending(path: "github-count"), to: 2)
        try store.installBundled()
        #expect(try String(contentsOf: edited, encoding: .utf8) == userText)
        #expect(try String(contentsOf: store.folder.appending(path: "github-count/run.js"), encoding: .utf8).contains("shipped revision 2"))
        let update = try #require(store.load().updates.first)
        #expect(update.id == "stock-quote")
        #expect(try String(contentsOf: update.available.appending(path: "run.js"), encoding: .utf8).contains("shipped revision 2"))
        try store.installBundled()
        #expect(store.load().updates.count == 1)
        #expect(store.load().updates.first?.available == update.available)
        let removed = store.folder.appending(path: "youtube-channel")
        try FileManager.default.removeItem(at: removed)
        try store.installBundled()
        #expect(!FileManager.default.fileExists(atPath: removed.path))
    }

    @Test func legacyMigrationKeepsMetadataAndRequiresNewApproval() throws {
        let paths = paths(); defer { try? FileManager.default.removeItem(at: paths.root) }
        try paths.create()
        let helper = paths.root.appending(path: "Ekiben.app/Contents/MacOS/ekiben-cli")
        try FileManager.default.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("legacy helper".utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        let argv = [helper.path, "source", "stock-quote", "--symbol=IBM", "--currency=USD"]
        let old = Widget(id: "finance", title: "My quote", icon: "star", accent: .orange, every: 123,
            source: .command(argv: argv, timeout: 12), pinned: true, order: 7, preset: "stock-quote", paused: true,
            notify: false, staleAfter: 900, credentials: ["ALPHAVANTAGE_API_KEY": "personal-stock-key"], group: "Work", agents: false)
        let widgets = WidgetStore(folder: paths.widgets); try widgets.save(old)
        let approvals = Approvals(file: paths.approvals)
        try approvals.approve(old.id, command: argv, path: "/usr/bin:/bin", credentialReferences: old.credentials!)
        let result = TemplateStore(paths: paths).prepare()
        #expect(result.problems.isEmpty)
        #expect(result.migrated == [old.id])
        let new = try #require(widgets.get(old.id))
        var expected = old; expected.source = new.source
        #expect(new == expected)
        guard case let .command(command, timeout) = new.source else { Issue.record("Expected script source"); return }
        #expect(timeout == 12)
        #expect(command[0] == "/usr/bin/osascript")
        #expect(approvals.verdict(old.id, command: command, path: "/usr/bin:/bin", credentialReferences: old.credentials!) != .approved)
        #expect(TemplateStore(paths: paths).prepare().migrated.isEmpty)
    }

    @Test func malformedPathsAndUserSymlinksNeverBecomeExecutableTemplates() throws {
        let paths = paths(); defer { try? FileManager.default.removeItem(at: paths.root) }
        let store = TemplateStore(paths: paths)
        try store.installBundled()
        let script = store.folder.appending(path: "stock-quote/run.js")
        try FileManager.default.removeItem(at: script)
        try FileManager.default.createSymbolicLink(at: script, withDestinationURL: URL(fileURLWithPath: "/bin/echo"))
        #expect(store.load().problems.contains { $0.file == "stock-quote" })
        let file = store.folder.appending(path: "github-count/template.json")
        var manifest = try JSONDecoder().decode(TemplateManifest.self, from: Data(contentsOf: file))
        manifest.script = "../../outside.js"
        try JSONEncoder().encode(manifest).write(to: file)
        #expect(store.load().problems.contains { $0.file == "github-count" })
    }
}

@Suite struct TemplateScriptTests {
    func source(_ id: String) throws -> String {
        let folder = try #require(TemplateStore.bundledFolder)
        // Execute parser functions without invoking the network entry point.
        return try String(contentsOf: folder.appending(path: "\(id)/run.js"), encoding: .utf8)
            .replacingOccurrences(of: "function run(argv)", with: "function providerRun(argv)")
    }
    func render(_ id: String, _ json: String, params: [String: String] = [:]) async throws -> Runner.Result {
        let options = String(decoding: try JSONEncoder().encode(params), as: UTF8.self)
        let code = try source(id) + "\nJSON.stringify(render(\(json),\(options)));"
        return await Runner.run(["/usr/bin/osascript", "-l", "JavaScript", "-e", code], timeout: 5, path: "/usr/bin:/bin")
    }
    func output(_ result: Runner.Result) throws -> Output {
        #expect(result.status == 0, "\(result.stderr)")
        if case let .success(output) = Output.parse(result.stdout) { return output }
        throw StoreError.invalid(["Script did not return schema-v1 output"])
    }

    @Test func providerFixturesKeepUnavailableDistinctFromZero() async throws {
        let stock = try output(await render("stock-quote", #"{"Global Quote":{"05. price":"248.0800","07. latest trading day":"2026-11-27"}}"#))
        #expect(stock.value == "248.08")
        #expect(stock.subtitle == "End-of-day quote · 2026-11-27")
        for invalid in [#"{"Information":"rate limited"}"#, #"{"Global Quote":{}}"#, #"{"Global Quote":{"05. price":true,"07. latest trading day":"today"}}"#] {
            #expect(try await render("stock-quote", invalid).status != 0)
        }
        let hidden = try output(await render("youtube-channel", #"{"items":[{"statistics":{"hiddenSubscriberCount":true}}]}"#, params: ["metric": "subscribers"]))
        #expect(hidden.value == "Hidden" && hidden.status == .muted)
        #expect(try await render("youtube-channel", #"{"items":[]}"#, params: ["metric": "views"]).status != 0)
    }

    @Test func kubernetesAndGitHubParsersKeepTheirSemantics() async throws {
        let pods = try output(await render("kubernetes", #"{"items":[{"status":{"phase":"Succeeded"}},{"status":{"phase":"Running","conditions":[{"type":"Ready","status":"True"}]}},{"status":{"phase":"Pending"}},{"metadata":{"deletionTimestamp":"now"},"status":{"phase":"Failed"}}]}"#, params: ["kind": "pods", "namespace": "test"]))
        #expect(pods.value == "1")
        let deployments = try output(await render("kubernetes", #"{"items":[{"spec":{"replicas":0}},{"spec":{"replicas":3},"status":{"availableReplicas":2}}]}"#, params: ["kind": "deployments", "namespace": "test"]))
        #expect(deployments.value == "1")
        let count = try output(await render("github-count", #"{"total_count":12,"incomplete_results":true}"#, params: ["repo": "owner/repo", "kind": "prs", "state": "open"]))
        #expect(count.value == "12" && count.status == .warn)
    }

    func usage(_ template: String, _ params: [String: String]) async throws -> Output {
        let script = try #require(TemplateStore.bundledFolder).appending(path: "\(template)/run.js")
        let payload = String(decoding: try JSONEncoder().encode(params), as: UTF8.self)
        return try output(await Runner.run(["/usr/bin/osascript", "-l", "JavaScript", script.path, payload], timeout: 5, path: "/usr/bin:/bin"))
    }

    @Test func claudeUsageShowsBothWindowsAndNeverInventsAZero() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ekiben-capture-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "capture.json")
        let soon = Int(Date().timeIntervalSince1970) + 3600, past = Int(Date().timeIntervalSince1970) - 60
        try Data(#"{"rate_limits":{"five_hour":{"used_percentage":32,"resets_at":\#(soon)},"seven_day":{"used_percentage":93,"resets_at":\#(soon)}}}"#.utf8).write(to: file)
        let both = try await usage("claude-usage", ["file": file.path, "window": "five_hour"])
        #expect(both.value == "32" && both.unit == "% used")
        #expect(both.status == .warn && both.state == "Weekly 93%", "the nearly full window names itself")
        #expect(both.gauges?.map(\.label) == ["5-hour", "Weekly"])
        #expect(both.rows?.contains { $0.label == "As of" } == true)

        try Data(#"{"rate_limits":{"five_hour":{"used_percentage":80,"resets_at":\#(past)}}}"#.utf8).write(to: file)
        let reset = try await usage("claude-usage", ["file": file.path, "window": "five_hour"])
        #expect(reset.value == nil && reset.state == "Fresh window", "a window that reset since the capture is not 80%")

        try Data(#"{"model":{}}"#.utf8).write(to: file)
        let none = try await usage("claude-usage", ["file": file.path])
        #expect(none.value == nil && none.state == "Unavailable" && none.status == .muted)
        let missing = try await usage("claude-usage", ["file": folder.appending(path: "none.json").path])
        #expect(missing.value == nil && missing.state == "Unavailable")
    }

    @Test func codexUsageReadsTheNewestSessionLogAndAsksToSignInWithoutOne() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "ekiben-codex-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let signedOut = try await usage("codex-usage", ["folder": home.path])
        #expect(signedOut.state == "Sign in again" && signedOut.status == .warn && signedOut.value == nil)

        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: home.appending(path: "auth.json"))
        let unused = try await usage("codex-usage", ["folder": home.path])
        #expect(unused.state == "Unavailable" && unused.value == nil)

        let soon = Int(Date().timeIntervalSince1970) + 3600
        func line(_ used: Int) -> String {
            #"{"timestamp":"2026-12-16T13:09:29.397Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":\#(used),"window_minutes":300,"resets_at":\#(soon)},"secondary":{"used_percent":11,"window_minutes":10080,"resets_at":\#(soon)},"plan_type":"plus"}}}"#
        }
        let older = home.appending(path: "sessions/2026/12/15"), newer = home.appending(path: "sessions/2026/12/16")
        for folder in [older, newer] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try Data((line(90) + "\n").utf8).write(to: older.appending(path: "rollout-2026-12-15T09-00-00-a.jsonl"))
        try Data((line(20) + "\n" + line(41) + "\n{\"type\":\"other\"}\n").utf8).write(to: newer.appending(path: "rollout-2026-12-16T09-00-00-b.jsonl"))
        let read = try await usage("codex-usage", ["folder": home.path, "window": "Weekly"])
        #expect(read.value == "11" && read.progress == nil, "two windows read as rings, not a bar too")
        #expect(read.gauges?.map(\.value) == [0.41, 0.11], "the newest reading of the newest log")
        #expect(read.rows?.contains { $0.label == "Plan" && $0.value == "Plus" } == true)
    }

    @Test func actualJXAPipeReaderStopsAtEOFAndBoundsOutput() async throws {
        let code = try source("github-count") + "\nJSON.stringify(execute(['/bin/echo','{\\\"value\\\":7}']));"
        let result = await Runner.run(["/usr/bin/osascript", "-l", "JavaScript", "-e", code], timeout: 2, path: "/usr/bin:/bin")
        #expect(!result.timedOut)
        #expect(result.status == 0)
        #expect(String(decoding: result.stdout, as: UTF8.self).contains("7"))
        let oversized = try source("github-count") + "\nexecute(['/usr/bin/yes','x']);"
        let limited = await Runner.run(["/usr/bin/osascript", "-l", "JavaScript", "-e", oversized], timeout: 3, path: "/usr/bin:/bin")
        #expect(!limited.timedOut)
        #expect(limited.status != 0)
        #expect(limited.stderr.contains("exceeds 1 MiB"))
    }
}
