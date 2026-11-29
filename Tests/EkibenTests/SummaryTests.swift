import EkibenCore
import Foundation
import Testing
@testable import Ekiben

struct SummaryTests {
    private func out(_ status: Status? = nil, value: String? = nil, unit: String? = nil, state: String? = nil) -> Sample {
        var out = Output()
        out.status = status
        out.value = value
        out.unit = unit
        out.state = state
        return .output(out)
    }

    @Test func fineMeansLiveCurrentAndWithoutAWarning() {
        let summary = Summary.make([
            .init(id: "cpu", title: "CPU", sample: out(value: "17")),
            .init(id: "ok", title: "Model", sample: out(.ok, state: "Ready")),
            .init(id: "job", title: "Job", sample: out(.busy)),
            .init(id: "old", title: "Old", sample: out(.ok), stale: true),
            .init(id: "p", title: "Paused", sample: out(.ok), paused: true),
            .init(id: "w", title: "New", sample: .waiting),
            .init(id: "n", title: "Nothing yet", sample: nil),
        ])
        #expect(summary.items.isEmpty)
        #expect(summary.fine == 2 && summary.running == 1 && summary.outOfDate == 1 && summary.paused == 1 && summary.waiting == 2)
        #expect(summary.calm == "2 fine")
        #expect(summary.rest == "1 running · 1 out of date · 1 paused · 2 waiting")
    }

    @Test func allFineSaysSo() {
        let summary = Summary.make([.init(id: "a", title: "A", sample: out()), .init(id: "b", title: "B", sample: out(.ok))])
        #expect(summary.calm == "All 2 fine" && summary.rest.isEmpty && summary.worst == nil)
    }

    @Test func warningsCountAsNeedingYouLikeTheirEdgesAndErrorsComeFirst() {
        let summary = Summary.make([
            .init(id: "disk", title: "Disk", sample: out(.warn, value: "91", unit: "%")),
            .init(id: "cpu", title: "CPU", sample: out()),
            .init(id: "build", title: "Build", sample: .failed("exit 1")),
        ])
        #expect(summary.items.map(\.id) == ["build", "disk"])
        #expect(summary.items.map(\.detail) == ["failed", "91 %"])
        #expect(summary.worst == .error)
        #expect(summary.rest == "1 fine")
        #expect(summary.short == "2 need you · 1 fine")
        #expect(!summary.namesOnly)
    }

    @Test func pastTwoNamesItSaysHowManyMore() {
        let summary = Summary.make((1...4).map { .init(id: "\($0)", title: "C\($0)", sample: .failed("x")) })
        #expect(summary.shown.map(\.name) == ["C1", "C2"] && summary.more == 2 && summary.namesOnly)
    }

    @Test func approvalAndUnreadableOutputSayWhatIsWrong() {
        let summary = Summary.make([
            .init(id: "a", title: "Backup", sample: .needsApproval(command: ["x"], changed: false)),
            .init(id: "b", title: "Feed", sample: .schemaError(["v"])),
            .init(id: "c", title: "API", sample: out(.error, state: "Down")),
        ])
        #expect(summary.items.map(\.detail) == ["can't be read", "Down", "needs approval"])
    }

    @Test func hiddenGroupsAreCountedButNeverNamed() {
        let summary = Summary.make([
            .init(id: "a", title: "A", sample: out()),
            .init(id: "b", title: "Garage", sample: .failed("x"), hidden: true),
            .init(id: "c", title: "C", sample: out(), hidden: true),
        ])
        #expect(summary.items.isEmpty && summary.hidden == 2 && summary.hiddenNeeding == 1)
        #expect(summary.rest == "2 in hidden groups, 1 needs you")
        #expect(summary.worst == .warn)
        #expect(summary.short == "1 needs you · 1 fine")
    }

    @Test func jumpingIntoACollapsedGroupOpensIt() {
        let sections: [(name: String?, ids: [String])] = [(nil, ["a"]), ("Work", ["b", "c"])]
        #expect(Summary.groupToOpen(for: "c", in: sections, collapsed: ["Work"]) == "Work")
        #expect(Summary.groupToOpen(for: "c", in: sections, collapsed: []) == nil)
        #expect(Summary.groupToOpen(for: "a", in: sections, collapsed: ["Work"]) == nil)
    }

    @Test func theMenuBarDotLightsForWarningsAndNamesWhatNeedsYou() {
        let warning = Summary.make([.init(id: "disk", title: "Disk", sample: out(.warn, value: "91", unit: "%"))])
        #expect(Summary.attention(warning, broken: 0, unread: 0) == "Disk 91 %")
        let calm = Summary.make([.init(id: "cpu", title: "CPU", sample: out())])
        #expect(Summary.attention(calm, broken: 0, unread: 0) == nil)
        #expect(Summary.attention(calm, broken: 1, unread: 3) == "1 widget file can't be read · 3 new reports")
        let hidden = Summary.make([.init(id: "g", title: "Garage", sample: .failed("x"), hidden: true)])
        #expect(Summary.attention(hidden, broken: 0, unread: 0) == "1 in hidden groups needs you")
        let many = Summary.make((1...3).map { .init(id: "\($0)", title: "C\($0)", sample: .failed("x")) })
        #expect(Summary.attention(many, broken: 0, unread: 1) == "C1, C2 and 1 more need you · 1 new report")
    }
}
