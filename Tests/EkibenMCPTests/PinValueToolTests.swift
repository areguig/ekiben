import Foundation
import Testing
@testable import EkibenCore
@testable import EkibenMCP

struct PinValueToolTests {
    @Test func agentsCanSetAndChangeThePinChoice() async throws {
        let paths = Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-pin-tools-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try paths.create()
        let tools = Tools(paths: paths, control: FakeControl())
        #expect(!(await tools.call("add_widget", ["widget": ["id": "job", "title": "Job", "source": ["type": "push"], "pinShows": "CPU"]])).isError)
        #expect(WidgetStore(folder: paths.widgets).get("job")?.pinShows == "CPU")
        #expect(!(await tools.call("update_widget", ["widget": ["id": "job", "title": "Job", "source": ["type": "push"], "pinShows": "Main value"]])).isError)
        #expect(WidgetStore(folder: paths.widgets).get("job")?.pinShows == "Main value")
    }
}
