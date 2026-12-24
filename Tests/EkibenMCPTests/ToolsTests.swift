@testable import EkibenCore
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
    var readings: [String: Reading] = [:]
    func set(_ id: String, _ reading: Reading) { readings[id] = reading }
    func reading(_ id: String) async -> Reading {
        if let reading = readings[id] { return reading }
        return Reading(sample: await card(id), last: id == "sys" ? Date(timeIntervalSinceNow: -600) : nil, stale: id == "sys")
    }
    var verdicts: [String: Approvals.Verdict] = [:]
    func set(_ id: String, verdict: Approvals.Verdict) { verdicts[id] = verdict }
    func verdict(_ widget: Widget) async -> Approvals.Verdict? {
        guard case .command = widget.source else { return nil }
        return verdicts[widget.id] ?? .needed(changed: false)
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
        #expect(listing.contains("job (Job): push — health: not run yet — widget data not shared with agents"))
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

extension ToolsTests {
    /// Health is not card data: an agent sees why its widget fails even when the card isn't shared, but not what it printed.
    @Test func noCalendarAccessTellsTheUserHowToAllowIt() {
        let widget = Widget(id: "todo", title: "Reminders", source: .calendar(show: .reminders, calendars: nil))
        let denied = Sample.output(CalendarSource.noAccess("Reminders"))
        let report = RunReport(widget: widget, startedAt: Date(), sample: denied, approval: .notRequired)
        // First read denied, and denied again after earlier data went stale: the same step either way.
        for reading in [Reading(sample: denied, report: report),
                        Reading(sample: denied, last: Date(timeIntervalSinceNow: -7200), stale: true, report: report)] {
            let health = Tools.health(widget, reading)
            #expect(health.contains("Health: no access to Calendars or Reminders"))
            #expect(health.contains("Next: Ask the user to allow Ekiben in System Settings › Privacy & Security › Reminders"))
        }
    }

    /// Where the user is stays out of what agents read, and survives an agent's edit, until the user shares the widget.
    @Test func aWeatherCityIsHiddenUntilShared() async throws {
        let store = WidgetStore(folder: home.widgets)
        try store.save(Widget(id: "w", title: "Weather", source: .weather(city: "Reykjavik")))
        // A city Open-Meteo doesn't know, as the source reports it.
        let failed = await WeatherSource().sample("Reykjavik", fetch: Fetch(json: { _ in .ok(JSON([String: Any]())) }))
        func fail() async throws {
            let saved = try #require(store.get("w"))
            await control.set("w", Reading(sample: failed, report: RunReport(widget: saved, startedAt: Date(), sample: failed, approval: .notRequired), failures: 1))
        }
        try await fail()
        let text = await tools.call("get_widget", ["id": "w"]).text, list = await tools.call("list_widgets", [:]).text
        #expect(!text.contains("Reykjavik") && !list.contains("Reykjavik"))
        #expect(text.contains(Tools.hiddenCity) && text.contains("Reason: Open-Meteo.com doesn't know this city") && !text.contains("Fix the script"))

        let edit = #"{"id":"w","title":"Outside","source":{"type":"weather","city":"\#(Tools.hiddenCity)"}}"#
        #expect(await !tools.call("update_widget", ["widget": try widget(edit)]).isError)
        #expect(store.get("w")?.title == "Outside" && store.get("w")?.source == .weather(city: "Reykjavik"))
        let new = edit.replacingOccurrences(of: #""w""#, with: #""other""#)
        #expect(await tools.call("add_widget", ["widget": try widget(new)]).isError && store.get("other") == nil)

        var shared = try #require(store.get("w")); shared.agents = true
        try store.save(shared); try await fail()
        #expect(await tools.call("get_widget", ["id": "w"]).text.contains("Reykjavik"))
    }

    @Test func healthIsAlwaysShownWithoutPrintedText() async throws {
        let json = #"{"id":"mrs","title":"MRs","source":{"type":"command","command":["/bin/sh","/tmp/mrs.sh"]}}"#
        _ = await tools.call("add_widget", ["widget": try widget(json)])
        let mrs = try #require(WidgetStore(folder: home.widgets).get("mrs"))
        let failed = Sample.failed("exit 2: token SECRET-ish text")
        let result = Runner.Result(stdout: Data("private stdout".utf8), stderr: "private stderr", status: 2, timedOut: false)
        await control.set("mrs", Reading(sample: failed, report: RunReport(widget: mrs, startedAt: Date(), sample: failed, approval: .approved, result: result), failures: 3))
        var text = await tools.call("get_widget", ["id": "mrs"]).text
        #expect(text.contains("Health: failed") && text.contains("exit code 2") && text.contains("Failed 3 times in a row"))
        #expect(text.contains("Next: Fix the script"))
        #expect(!text.contains("private") && !text.contains("SECRET"), "printed text stays behind the sharing switch")
        #expect(await tools.call("list_widgets", [:]).text.contains("mrs (MRs): command — health: failed — widget data not shared"))

        let rejected = Sample.schemaError(["$.rows[3].value: must be a number or a string"])
        await control.set("mrs", Reading(sample: rejected, report: RunReport(widget: mrs, startedAt: Date(), sample: rejected, approval: .approved,
            result: Runner.Result(stdout: Data("{}".utf8), stderr: "", status: 0, timedOut: false))))
        text = await tools.call("get_widget", ["id": "mrs"]).text
        #expect(text.contains("Health: output rejected") && text.contains("$.rows[3].value: must be a number or a string") && text.contains("validate_output"))

        let fitted = Sample.output(Output())
        await control.set("mrs", Reading(sample: fitted, last: Date(), report: RunReport(widget: mrs, startedAt: Date(), sample: fitted, approval: .approved,
            shortened: ["Shortened 3 row labels to 40 characters"])))
        text = await tools.call("get_widget", ["id": "mrs"]).text
        #expect(text.contains("Health: fine, with shortened text") && text.contains("Warning: Shortened 3 row labels to 40 characters"))

        let changed = Sample.needsApproval(command: ["/bin/sh", "/tmp/mrs.sh"], changed: true, what: ["/tmp/mrs.sh"])
        await control.set("mrs", Reading(sample: changed))
        text = await tools.call("get_widget", ["id": "mrs"]).text
        #expect(text.contains("Health: script changed since approval"))
        #expect(text.contains("Waiting for the user's approval: /tmp/mrs.sh changed since it was approved"))

        await control.set("mrs", Reading(sample: .waiting))
        #expect(await tools.call("list_widgets", [:]).text.contains("health: waiting for first push"))
    }

    @Test func updatingAnApprovedScriptSaysItWaitsAgainAndWhy() async throws {
        let json = #"{"id":"mrs","title":"MRs","source":{"type":"command","command":["/bin/sh","/tmp/mrs.sh"]}}"#
        _ = await tools.call("add_widget", ["widget": try widget(json)])
        await control.set("mrs", verdict: .needed(changed: true, what: ["/tmp/mrs.sh"]))
        let text = await tools.call("update_widget", ["widget": try widget(json)]).text
        #expect(text.contains("Waiting for the user's approval: /tmp/mrs.sh changed since it was approved"))
        await control.set("mrs", verdict: .approved)
        #expect(await tools.call("update_widget", ["widget": try widget(json)]).text.contains("approved, so it runs now"))
    }

    @Test func validateOutputAcceptsLongTextWithAWarning() async throws {
        let long = String(repeating: "x", count: 80)
        let (text, isError) = await tools.call("validate_output", ["output": try widget(#"{"v":1,"rows":[{"label":"\#(long)","value":1}]}"#)])
        #expect(!isError)
        #expect(text.contains("Shortened 1 row label to 40 characters"))
    }
}

extension AgentRepairTests {
    /// A word outside a field's choices names that field, lists its words and gives the same call fixed for it.
    @Test func enumErrorsNameTheFieldItsChoicesAndAFixedCall() async throws {
        let paths = Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-enum-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let tools = Tools(paths: paths, control: FakeControl())
        let cases: [(json: String, field: String, allowed: [String], fixed: String)] = [
            (#"{"id":"a","title":"A","accent":"indigo","source":{"type":"push"}}"#, "accent", Accent.allCases.map(\.rawValue), #""accent":"#),
            (#"{"id":"b","title":"B","accent":"grey","source":{"type":"push"}}"#, "accent", Accent.allCases.map(\.rawValue), #""accent":"gray""#),
            (#"{"id":"c","title":"C","source":{"type":"pushh"}}"#, "source.type", Choices.sourceTypes, #""type":"push""#),
            (#"{"id":"d","title":"D","source":{"type":"system","metric":"cpuu"}}"#, "source.metric", SystemMetric.all, #""metric":"cpu""#),
            (#"{"id":"e","title":"E","source":{"type":"push"},"actions":[{"id":"go","label":"Go","command":["/bin/echo"],"when":["ok","red"]}]}"#,
             "actions[0].when[1]", Status.allCases.map(\.rawValue), #""when":["ok","#),
        ]
        for item in cases {
            let widget = try JSONDecoder().decode(Value.self, from: Data(item.json.utf8))
            let bad = await tools.call("add_widget", ["widget": widget])
            #expect(bad.isError)
            #expect(bad.text.contains("Fix: \(item.field) must be one of \(item.allowed.joined(separator: ", "))"), "\(bad.text)")
            #expect(!bad.text.contains("Cannot initialize"), "\(bad.text)")
            let start = try #require(bad.text.range(of: "Example: ")?.upperBound)
            #expect(bad.text[start...].contains(item.fixed), "\(bad.text)")
            let object = try JSONDecoder().decode([String: Value].self, from: Data(bad.text[start...].utf8))
            let fixed = await tools.call(object["name"]?.stringValue ?? "", object["arguments"]?.objectValue ?? [:])
            #expect(!fixed.isError, "\(fixed.text)")
        }
        let reference = await tools.call("guide", ["topic": "reference"]).text
        for word in Accent.allCases.map(\.rawValue) + Choices.sourceTypes + SystemMetric.all + Status.allCases.map(\.rawValue) {
            #expect(reference.contains(word), "\(word) missing from the reference")
        }
    }
}
