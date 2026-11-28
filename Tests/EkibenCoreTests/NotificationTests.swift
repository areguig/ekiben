import Testing
@testable import EkibenCore

@Suite struct NotificationTests {
    func state(_ status: Status, progress: Double? = nil, notify: Bool? = nil) -> Engine.State {
        var state = Engine.State()
        state.widgets = [Widget(id: "job", title: "Build", source: .push, notify: notify)]
        var output = Output(); output.status = status; output.progress = progress
        state.samples = ["job": .output(output)]
        return state
    }

    @Test func baselineAndRepeatedSamplesNeverNotify() {
        var edges = NotificationEdges()
        #expect(edges.observe(state(.error), enabled: true).isEmpty)
        #expect(edges.observe(state(.error), enabled: true).isEmpty)
        #expect(edges.observe(state(.busy, progress: 0.5), enabled: true).isEmpty)
        #expect(edges.observe(state(.ok, progress: 1), enabled: true).count == 1)
        #expect(edges.observe(state(.ok, progress: 1), enabled: true).isEmpty)
        #expect(edges.observe(state(.error), enabled: true).count == 1)
    }

    @Test func disabledAndOptedOutSamplesStillUpdateBaseline() {
        var edges = NotificationEdges()
        #expect(edges.observe(state(.busy), enabled: false).isEmpty)
        #expect(edges.observe(state(.ok), enabled: false).isEmpty)
        #expect(edges.observe(state(.ok), enabled: true).isEmpty)
        #expect(edges.observe(state(.busy), enabled: true).isEmpty)
        #expect(edges.observe(state(.error, notify: false), enabled: true).isEmpty)
        #expect(edges.observe(state(.error), enabled: true).isEmpty)
    }

    @Test func failedSourcesTriggerOnlyOneErrorTransition() {
        var edges = NotificationEdges()
        _ = edges.observe(state(.ok), enabled: true)
        var failed = state(.ok); failed.samples["job"] = .failed("offline")
        #expect(edges.observe(failed, enabled: true).count == 1)
        failed.samples["job"] = .failed("still offline")
        #expect(edges.observe(failed, enabled: true).isEmpty)
    }
}
