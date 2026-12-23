import EkibenCore
import Foundation
import Testing
@testable import Ekiben

@MainActor @Suite struct PresentationTests {
    @Test func pauseAndStalenessHaveTheSamePrecedenceAcrossSurfaces() async throws {
        let paths = Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-presentation-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try paths.create()
        var widget = Widget(id: "job", title: "Job", source: .push)
        let store = WidgetStore(folder: paths.widgets)
        try store.save(widget)
        let model = AppModel(paths: paths, serve: false)
        // Wait only for the existing startup task, then drive real Engine publications.
        for _ in 0..<100 where model.widgets.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        var output = Output()
        output.value = "91"; output.unit = "%"; output.status = .warn
        let samples: [Sample] = [.output(output), .failed("exit 1"), .schemaError(["v"]), .needsApproval(command: ["x"], changed: false)]
        for sample in samples {
            for paused in [false, true] {
                widget.paused = paused
                let presentation = WidgetPresentation(sample: sample, paused: paused, stale: true)
                let summary = Summary.make([.init(id: widget.id, title: widget.title, sample: sample, stale: true, paused: paused)])
                let pin = Pins.look(widget, sample, stale: true)
                let group = GroupHeader.worst([presentation.alert].compactMap { $0 })
                #expect(summary.items.isEmpty == paused)
                #expect((Summary.attention(summary, broken: 0, unread: 0) == nil) == paused)
                #expect((group == nil) == paused)
                #expect((pin.mark == nil) == paused)
                if paused { #expect(pin.said == "Paused" && pin.dimmed && presentation.kind == .paused) }
                else { #expect(group == presentation.alert?.status && pin.markColor == presentation.alert?.status.color) }
            }
        }
        // A real published paused warning must also disappear from the sidebar's model predicate.
        widget.paused = true
        try store.save(widget)
        await model.engine.reload()
        StateStore(folder: paths.state).save(widget.id, output)
        await model.engine.refresh(widget.id)
        for _ in 0..<100 where model.state.sample(widget.id)?.output == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!model.needsUser(widget))
        #expect(model.alert(widget) == nil)
        #expect(model.glance.words == nil)
        #expect(WidgetPresentation(sample: .output(output), stale: true).alert?.status == .warn)
        output.status = .busy
        #expect(WidgetPresentation(sample: .output(output), stale: true).kind == .outOfDate)
    }
}
