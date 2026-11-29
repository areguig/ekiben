import Foundation
import MCP
import Testing
@testable import EkibenCore
@testable import EkibenMCP

struct WarningPersistenceTests {
    @Test func pushWarningsRemainInHealthRegardlessOfTheAppSwitch() async throws {
        let paths = Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-warning-tools-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let engine = Engine(paths: paths)
        await engine.start(path: "/usr/bin:/bin") { _ in }
        let tools = Tools(paths: paths, control: engine)
        let widget = Widget(id: "job", title: "Job", source: .push, showWarnings: false)
        try WidgetStore(folder: paths.widgets).save(widget)
        await engine.reload()
        let output: Value = ["v": 1, "state": .string(String(repeating: "x", count: 128))]
        let valid = await tools.call("validate_output", ["output": output])
        #expect(!valid.isError && valid.text.contains("only the shortened text is kept"))
        let pushed = await tools.call("set_state", ["id": "job", "output": output])
        #expect(!pushed.isError && pushed.text.contains("only the shortened text is kept"))
        for _ in 0..<200 {
            if await engine.reading("job").report?.shortened.isEmpty == false { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let first = await tools.call("get_widget", ["id": "job"])
        #expect(first.text.contains("Health: fine, with shortened text"))
        #expect(first.text.contains("Warning:") && first.text.contains("only the shortened text is kept"))
        #expect(!first.text.contains("Next: Nothing to do"))
        #expect(await tools.call("list_widgets", [:]).text.contains("with shortened text"))
        let report = try #require(await engine.reading("job").report)
        #expect(report.copyText().contains("only the shortened text is kept"))
        let json = try JSONDecoder().decode(Value.self, from: JSONEncoder().encode(Widget(id: "job", title: "Job", source: .push, showWarnings: true)))
        #expect(!(await tools.call("update_widget", ["widget": json])).isError)
        #expect(WidgetStore(folder: paths.widgets).get("job")?.showWarnings == true)
        #expect(await tools.call("get_widget", ["id": "job"]).text.contains("Warning:"))
        _ = await tools.call("set_state", ["id": "job", "output": ["v": 1, "state": "short"]])
        for _ in 0..<200 {
            if await engine.reading("job").report?.shortened.isEmpty == true { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!(await tools.call("get_widget", ["id": "job"])).text.contains("Warning:"))
        await engine.suspend()
    }
}
