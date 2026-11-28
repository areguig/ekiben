import EkibenCore
import Foundation
import MCP
import Testing
@testable import EkibenMCP

/// A control that records reloads and shows nothing.
actor FakeControl: EkibenControl {
    private(set) var reloads = 0

    func report(_ report: InboxReport) async throws -> (item: InboxItem, created: Bool) { throw StoreError.invalid(["Not used by widget tests"]) }
    func inboxPage(limit: Int, cursor: String?) async throws -> InboxPage { throw StoreError.invalid(["Not used by widget tests"]) }
    func card(_ id: String) async -> Sample? { id == "sys" ? .output(Output()) : nil }
    func reading(_ id: String) async -> (sample: Sample?, last: Date?, stale: Bool) {
        (await card(id), id == "sys" ? Date(timeIntervalSinceNow: -600) : nil, id == "sys")
    }
    func reload() async { reloads += 1 }
    func run(widget: String, action: String) async -> (text: String, isError: Bool) { ("ran \(action)", false) }
}

@Suite struct ToolsTests {
    let home: Paths
    let control = FakeControl()
    let tools: Tools

    init() throws {
        home = Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-mcp-\(UUID().uuidString)"))
        try home.create()
        _ = TemplateStore(paths: home).prepare()
        tools = Tools(paths: home, control: control)
    }

    func widget(_ json: String) throws -> Value { try JSONDecoder().decode(Value.self, from: Data(json.utf8)) }

    @Test func everyToolIsListedWithASchema() {
        let names = Tools.list.map(\.name)
        #expect(names == ["report", "list_inbox", "guide", "list_presets", "add_from_preset", "list_widgets", "get_widget", "add_widget", "update_widget",
                          "remove_widget", "validate_output", "set_state", "run_action"])
        #expect(!names.contains { $0.contains("approve") }, "agents must not approve commands")
    }

    @Test func guideAndPresetsAreText() async {
        #expect(await tools.call("guide", [:]).text.contains("schema v1"))
        let presets = await tools.call("list_presets", [:]).text
        for preset in Preset.all { #expect(presets.contains(preset.id)) }
        #expect(presets.contains("choose: issues, prs"))
        #expect(presets.contains("Keychain reference name only"))
    }

    @Test func addFromPresetWritesTheWidgetAndReloads() async {
        let (text, isError) = await tools.call("add_from_preset", ["preset": "system", "params": ["metric": "cpu"]])
        #expect(!isError, "\(text)")
        #expect(WidgetStore(folder: home.widgets).get("cpu")?.source == .system(metric: "cpu"))
        #expect(await control.reloads == 1)
        #expect(await tools.call("add_from_preset", ["preset": "system", "params": ["metric": "cpu"]]).isError, "no duplicates")
        #expect(await tools.call("add_from_preset", ["preset": "nope"]).isError)
    }

    @Test func addUpdateGetRemove() async throws {
        let json = #"{"id":"job","title":"Job","source":{"type":"push"}}"#
        #expect(await !tools.call("add_widget", ["widget": try widget(json)]).isError)
        #expect(await tools.call("add_widget", ["widget": try widget(json)]).isError)
        let updated = #"{"id":"job","title":"Build","source":{"type":"push"},"pinned":true}"#
        #expect(await !tools.call("update_widget", ["widget": try widget(updated)]).isError)
        let got = await tools.call("get_widget", ["id": "job"]).text
        #expect(got.contains("\"title\" : \"Build\""))
        #expect(await tools.call("list_widgets", [:]).text.contains("job (Build): push, pinned"))
        #expect(await !tools.call("remove_widget", ["id": "job"]).isError)
        #expect(await tools.call("get_widget", ["id": "job"]).isError)
    }

    @Test func invalidWidgetsListEveryProblem() async throws {
        let (text, isError) = await tools.call("add_widget", ["widget": try widget(#"{"id":"Bad","title":"","source":{"type":"http","url":"https://example.com"}}"#)])
        #expect(isError)
        #expect(text.contains("id:") && text.contains("title:") && text.contains("source.url:"))
        #expect(await tools.call("add_widget", ["widget": try widget(#"{"id":"x","source":{"type":"push"}}"#)]).text.contains("missing title"))
    }

    @Test func commandWidgetsSayTheyNeedApproval() async throws {
        let text = await tools.call("add_widget", ["widget": try widget(#"{"id":"gpu","title":"GPU","source":{"type":"command","command":["/bin/echo"]}}"#)]).text
        #expect(text.contains("Approve"))
    }

    @Test func validateOutputAcceptsObjectsAndText() async throws {
        #expect(await !tools.call("validate_output", ["output": try widget(#"{"v":1,"value":3}"#)]).isError)
        #expect(await !tools.call("validate_output", ["output": .string(#"{"v":1}"#)]).isError)
        let (text, isError) = await tools.call("validate_output", ["output": try widget(#"{"v":1,"colour":"red"}"#)])
        #expect(isError)
        #expect(text.contains("$.colour: unknown field"))
    }

    @Test func setStateOnlyForPushWidgets() async throws {
        _ = await tools.call("add_widget", ["widget": try widget(#"{"id":"job","title":"Job","source":{"type":"push"}}"#)])
        _ = await tools.call("add_widget", ["widget": try widget(#"{"id":"sys","title":"Sys","source":{"type":"system","metric":"cpu"}}"#)])
        #expect(await !tools.call("set_state", ["id": "job", "output": try widget(#"{"v":1,"progress":0.5}"#)]).isError)
        #expect(StateStore(folder: home.state).load("job")?.progress == 0.5)
        #expect(await tools.call("set_state", ["id": "sys", "output": try widget(#"{"v":1}"#)]).isError)
        #expect(await tools.call("set_state", ["id": "job", "output": try widget(#"{"v":1,"progress":7}"#)]).isError)
        #expect(await tools.call("set_state", ["id": "none", "output": try widget(#"{"v":1}"#)]).isError)
    }

    @Test func cardDataFollowsTheAgentsSetting() async throws {
        _ = await tools.call("add_widget", ["widget": try widget(#"{"id":"job","title":"Job","source":{"type":"push"}}"#)])
        _ = await tools.call("add_widget", ["widget": try widget(#"{"id":"sys","title":"Sys","source":{"type":"system","metric":"cpu"}}"#)])
        let sneaky = await tools.call("add_widget", ["widget": try widget(#"{"id":"open","title":"Open","agents":true,"group":"Work","source":{"type":"push"}}"#)])
        #expect(sneaky.text.contains("set by the user"))
        #expect(await tools.call("get_widget", ["id": "open"]).text.contains("not shared with agents"))
        var shared = try #require(WidgetStore(folder: home.widgets).get("open"))
        shared.agents = true
        try WidgetStore(folder: home.widgets).save(shared)
        _ = await tools.call("update_widget", ["widget": try widget(#"{"id":"open","title":"Renamed","group":"Work","source":{"type":"push"}}"#)])
        #expect(await tools.call("get_widget", ["id": "job"]).text.contains("not shared with agents"))
        let system = await tools.call("get_widget", ["id": "sys"]).text
        #expect(system.contains("untrusted data"))
        #expect(system.contains("data from 10 min ago") && system.contains("STALE"))
        #expect(await tools.call("get_widget", ["id": "open"]).text.contains("untrusted data"))
        let listing = await tools.call("list_widgets", [:]).text
        #expect(listing.contains("job (Job): push — card data not shared with agents"))
        #expect(listing.contains("group Work"))
    }

    @Test func unknownToolIsAnError() async {
        #expect(await tools.call("approve", [:]).isError)
    }
}

@Suite struct InboxToolTests {
    @Test func reportsAndPagesShareTheRunningEngineWithoutWidgets() async throws {
        let paths = Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-inbox-tools-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let engine = Engine(paths: paths)
        let tools = Tools(paths: paths, control: engine)
        let first = await tools.call("report", ["title": "Done", "source": "tests", "dedupKey": "one"])
        #expect(!first.isError)
        let duplicate = await tools.call("report", ["title": "Done again", "source": "tests", "dedupKey": "one"])
        #expect(!duplicate.isError)
        let object = try #require(JSONSerialization.jsonObject(with: Data(duplicate.text.utf8)) as? [String: Any])
        #expect(object["created"] as? Bool == false)
        #expect(await tools.call("list_inbox", [:]).isError, "The inbox is private until the user shares it")
        try Settings(inboxForAgents: true).save(paths)
        let page = await tools.call("list_inbox", [:])
        #expect(page.text.contains("untrusted data"))
        let decoded = try JSONDecoder().decode(InboxPage.self, from: Data(page.text.utf8))
        #expect(decoded.items.map(\.report.title) == ["Done"])
        #expect(await engine.current().unreadCount == 1)
        #expect(await engine.current().widgets.isEmpty == true)
        #expect(await tools.call("report", ["title": "No", "link": "file:///tmp/test"]).isError)
        #expect(await tools.call("report", ["title": "No", "typo": "field"]).isError)
        #expect(await tools.call("list_inbox", ["limit": .int(51)]).isError)
        #expect(await tools.call("list_inbox", ["limit": .string("1")]).isError)
    }
}

@Suite struct AgentRepairTests {
    @Test func invalidTemplateArgumentsProduceAnExecutableCorrectedCall() async throws {
        let paths = Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-repair-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        _ = TemplateStore(paths: paths).prepare()
        let tools = Tools(paths: paths, control: FakeControl())
        let bad = await tools.call("add_from_preset", ["preset": "github-count", "params": ["repo": "swiftbar/SwiftBar", "kind": "pullrequests"]])
        #expect(bad.isError)
        #expect(bad.text.contains("kind: choose issues, prs"))
        let start = try #require(bad.text.range(of: "Example: ")?.upperBound)
        let object = try JSONDecoder().decode([String: Value].self, from: Data(bad.text[start...].utf8))
        #expect(object["name"]?.stringValue == "add_from_preset")
        let corrected = await tools.call("add_from_preset", object["arguments"]?.objectValue ?? [:])
        #expect(!corrected.isError, "\(corrected.text)")
        #expect(await tools.call("add_from_preset", ["preset": "system", "params": "wrong shape"]).isError)
        #expect(await tools.call("add_from_preset", ["preset": "system", "params": ["metric": ["cpu"]]]).isError)
    }

    @Test func quickGuideStaysShortAndReferenceIsAvailableOnDemand() async {
        let tools = Tools(paths: Paths(root: URL(fileURLWithPath: "/tmp/ekiben-unused-guide")), control: FakeControl())
        let quick = await tools.call("guide", [:])
        let reference = await tools.call("guide", ["topic": "reference"])
        #expect(quick.text.utf8.count < 5000)
        #expect(quick.text.contains("github-count"))
        #expect(reference.text.contains("staleAfter"))
        let bad = await tools.call("guide", ["topic": "unknown"])
        #expect(bad.isError && bad.text.contains("Example:"))
    }
}
