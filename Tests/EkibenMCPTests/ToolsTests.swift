import EkibenCore
import Foundation
import MCP
import Testing
@testable import EkibenMCP

/// A control that records reloads and shows nothing.
actor FakeControl: EkibenControl {
    private(set) var reloads = 0

    func card(_ id: String) async -> Sample? { nil }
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
        tools = Tools(paths: home, control: control)
    }

    func widget(_ json: String) throws -> Value { try JSONDecoder().decode(Value.self, from: Data(json.utf8)) }

    @Test func everyToolIsListedWithASchema() {
        let names = Tools.list.map(\.name)
        #expect(names == ["guide", "list_presets", "add_from_preset", "list_widgets", "get_widget", "add_widget", "update_widget",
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

    @Test func unknownToolIsAnError() async {
        #expect(await tools.call("approve", [:]).isError)
    }
}
