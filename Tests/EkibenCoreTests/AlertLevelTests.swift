import Foundation
import Testing
@testable import EkibenCore

struct AlertLevelTests {
    private func sample(_ status: Status) -> Sample {
        var out = Output(); out.status = status; return .output(out)
    }

    @Test func onlySourceStatusesAreFiltered() {
        for level in AlertLevel.allCases {
            #expect((WidgetAttention(sample(.warn), alerts: level) != nil) == (level == .all))
            #expect((WidgetAttention(sample(.error), alerts: level) != nil) == (level != .never))
            for own: Sample in [.needsApproval(command: ["x"], changed: false), .needsApproval(command: ["x"], changed: true), .failed("timed out"), .schemaError(["v"])] {
                #expect(WidgetAttention(own, alerts: level) != nil)
                #expect(WidgetAttention(own, alerts: level)?.origin != .source)
            }
        }
        #expect(Widget(id: "w", title: "W", source: .push).alertLevel == .all)
        #expect(Choices.allowed("alerts") == ["all", "errors", "never"])
    }

    @Test func notificationsFollowLevelsAndKeepIntrinsicFailures() {
        func state(_ sample: Sample, _ level: AlertLevel) -> Engine.State {
            var result = Engine.State()
            result.widgets = [Widget(id: "job", title: "Job", source: .push, alerts: level)]
            result.samples = ["job": sample]
            return result
        }
        for level in AlertLevel.allCases {
            var edges = NotificationEdges()
            _ = edges.observe(state(sample(.ok), level), enabled: true)
            #expect(edges.observe(state(sample(.warn), level), enabled: true).count == (level == .all ? 1 : 0))
            #expect(edges.observe(state(sample(.warn), level), enabled: true).isEmpty)
            #expect(edges.observe(state(sample(.error), level), enabled: true).count == (level == .never ? 0 : 1))
            #expect(edges.observe(state(.failed("offline"), level), enabled: true).count == 1)
            #expect(edges.observe(state(.failed("still offline"), level), enabled: true).isEmpty)
            #expect(edges.observe(state(.schemaError(["v"]), level), enabled: true).count == 1)
            #expect(edges.observe(state(.needsApproval(command: ["x"], changed: true), level), enabled: true).count == 1)
            var completed = Output(); completed.status = .ok; completed.progress = 1
            _ = edges.observe(state(sample(.busy), level), enabled: true)
            #expect(edges.observe(state(.output(completed), level), enabled: true).count == (level == .all ? 1 : 0))
        }
    }
}
