import Foundation
import Testing
@testable import EkibenCore
@testable import EkibenMCP

struct AlertOwnershipTests {
    @Test func agentsCannotSetChangeOrResetTheOwnersAlertLevel() async throws {
        let paths = Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-alert-tools-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try paths.create()
        let tools = Tools(paths: paths, control: FakeControl())
        let added = await tools.call("add_widget", ["widget": ["id": "job", "title": "Job", "source": ["type": "push"], "alerts": "never"]])
        #expect(!added.isError && added.text.contains("\"alerts\" is set by the user"))
        let store = WidgetStore(folder: paths.widgets)
        #expect(store.get("job")?.alerts == nil)
        var widget = try #require(store.get("job")); widget.alerts = .errors; try store.save(widget)
        let changed = await tools.call("update_widget", ["widget": ["id": "job", "title": "Job", "source": ["type": "push"], "alerts": "all"]])
        #expect(!changed.isError && changed.text.contains("\"alerts\" is set by the user"))
        #expect(store.get("job")?.alerts == .errors)
        let omitted = await tools.call("update_widget", ["widget": ["id": "job", "title": "Job", "source": ["type": "push"]]])
        #expect(!omitted.isError && omitted.text.contains("\"alerts\" is set by the user"))
        #expect(store.get("job")?.alerts == .errors)
    }
}
