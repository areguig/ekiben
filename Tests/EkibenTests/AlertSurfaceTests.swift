import EkibenCore
import Foundation
import Testing
@testable import Ekiben

@MainActor struct AlertSurfaceTests {
    @Test func quietSourceStatusesAgreeAcrossSummaryBadgesPinsAndWidth() {
        for level in AlertLevel.allCases {
            for status in [Status.warn, .error] {
                let widget = Widget(id: "job", title: "Job", source: .push, size: .small, alerts: level)
                var out = Output(); out.value = "95"; out.unit = "%"; out.status = status; out.state = "Known status"
                let sample = Sample.output(out)
                let attention = WidgetPresentation(sample: sample, alerts: level).alert
                let quiet = status == .warn ? level != .all : level == .never
                let summary = Summary.make([.init(id: "job", title: "Job", sample: sample, alerts: level)])
                #expect((attention == nil) == quiet)
                #expect(summary.quiet == (quiet ? 1 : 0) && summary.fine == 0)
                #expect((Summary.attention(summary, broken: 0, unread: 0) == nil) == quiet)
                #expect((GroupHeader.worst([attention].compactMap { $0 }) == nil) == quiet)
                #expect(CardWidth.of(widget, sample) == (status == .error && !quiet ? .full : .half))
                var automatic = widget; automatic.size = nil
                #expect(CardWidth.of(automatic, sample) == (status == .error && !quiet ? .full : .half))
                let pin = Pins.look(widget, sample)
                #expect(pin.mark != nil && pin.text == "95%")
                #expect(pin.said == "Known status")
                #expect((pin.markColor == nil) == quiet)
                #expect(CardAlert(sample)?.word == "Known status", "The widget keeps its source's status words")
                if quiet {
                    #expect(summary.rest.contains("1 quiet") && summary.short.contains("1 quiet"))
                    #expect(!summary.calm.contains("All"))
                }
            }
        }
    }

    @Test func quietHiddenWidgetsCannotMakeTheSummaryClaimAllFine() {
        var error = Output(); error.status = .error
        let summary = Summary.make([
            .init(id: "fine", title: "Fine", sample: .output(Output())),
            .init(id: "hidden", title: "Private group", sample: .output(error), hidden: true, alerts: .never)
        ])
        #expect(summary.hiddenQuiet == 1 && summary.hiddenNeeding == 0)
        #expect(summary.rest.contains("1 quiet") && summary.short.contains("1 quiet"))
        #expect(!summary.calm.contains("All"))
        #expect(Summary.attention(summary, broken: 0, unread: 0) == nil)
    }

    @Test func ownProblemsKeepAttentionAtEveryLevel() {
        for level in AlertLevel.allCases {
            let widget = Widget(id: "job", title: "Job", source: .push, size: .small, alerts: level)
            for sample: Sample in [.needsApproval(command: ["x"], changed: true), .failed("timed out"), .schemaError(["v"])] {
                let summary = Summary.make([.init(id: "job", title: "Job", sample: sample, alerts: level)])
                #expect(summary.items.count == 1 && summary.quiet == 0)
                #expect(Summary.attention(summary, broken: 0, unread: 0) != nil)
                #expect(CardWidth.of(widget, sample) == .full)
                var paused = widget; paused.paused = true
                #expect(CardWidth.of(paused, sample) == .full, "Pausing must not hide historical execution problem content")
                #expect(Pins.look(widget, sample).markColor != nil)
            }
        }
        var out = Output(); out.status = .error
        #expect(WidgetPresentation(sample: .output(out), paused: true, alerts: .all).kind == .paused)
        #expect(WidgetPresentation(sample: .output(out), stale: true, alerts: .never).kind == .outOfDate)
    }

    @Test func theSidebarAndGroupUseTheOwnersCurrentStoredChoice() async throws {
        let paths = Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-alerts-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try paths.create()
        let widget = Widget(id: "job", title: "Job", source: .push, alerts: .never)
        try WidgetStore(folder: paths.widgets).save(widget)
        var out = Output(); out.status = .error
        StateStore(folder: paths.state).save(widget.id, out)
        let model = AppModel(paths: paths, serve: false)
        for _ in 0..<200 {
            if model.state.sample(widget.id)?.output?.status == .error { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.state.sample(widget.id)?.output?.status == .error)
        #expect(!model.needsUser(widget) && model.alert(widget) == nil && model.glance.words == nil)
        #expect(GroupHeader.worst([model.alert(widget)].compactMap { $0 }) == nil)
        #expect(model.summary().quiet == 1)
        await model.engine.suspend()
    }
}
