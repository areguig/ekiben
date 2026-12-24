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
        #expect(summary.items.map(\.detail) == ["failed", "91%"])
        #expect(summary.worst == .error)
        #expect(summary.rest == "1 fine")
        #expect(summary.short == "2 need you · 1 fine")
        #expect(!summary.isList)
    }

    @Test(arguments: [(2, false, 2), (3, true, 3), (6, true, 6), (7, true, 5), (20, true, 5)])
    func pastTwoCardsEachGetsALine(count: Int, isList: Bool, listed: Int) {
        let summary = Summary.make((1...count).map { .init(id: "\($0)", title: "C\($0)", sample: .failed("x")) })
        #expect(summary.isList == isList && summary.listed.count == listed)
        #expect(summary.listed.map(\.name) == (1...listed).map { "C\($0)" }, "in card order")
    }

    @Test func theListSaysWhyInFull() {
        let cases: [(Sample, String)] = [
            (out(.warn, value: "+12", unit: "min late", state: "Departs 9:06"), "Departs 9:06 · +12 min late"),
            (out(.warn, value: "91", unit: "%"), "91%"),
            (out(.error), "Error"),
            (.failed("The server answered 503"), "The server answered 503"),
            (.failed("exit 2: no such\nfile"), "No such file"),
            (.failed("exit 1"), "Failed (exit 1)"),
            (.failed("timed out after 10 s"), "Timed out after 10 s"),
            (.failed(""), "Failed"),
            (.schemaError(["v"]), "Can't be read"),
            (.needsApproval(command: ["x"], changed: false), "Needs approval"),
            (.needsApproval(command: ["x"], changed: true), "Changed, needs approval"),
        ]
        for (sample, reason) in cases {
            #expect(Summary.make([.init(id: "a", title: "A", sample: sample)]).items.map(\.reason) == [reason])
        }
    }

    @Test(arguments: [
        (#"{"v":1,"status":"error","state":""}"#, "Error", "error"),
        (#"{"v":1,"status":"warn","state":" \t"}"#, "Warning", "warning"),
        (#"{"v":1,"status":"warn","state":"","value":""}"#, "Warning", "warning"),
        (#"{"v":1,"status":"warn","state":" ","value":"91","unit":"%"}"#, "91%", "91%"),
        (#"{"v":1,"status":"error","state":"Down","value":""}"#, "Down", "Down"),
        (#"{"v":1,"status":"error","value":"","unit":"%"}"#, "Error", "error"),
        (#"{"v":1,"status":"error","state":"Down","value":" ","unit":"%"}"#, "Down", "Down"),
        // Longer than the parser keeps: 24 characters of a value, 60 of a state.
        (#"{"v":1,"status":"error","value":"\#(String(repeating: " ", count: 25))","unit":"%"}"#, "Error", "error"),
        (#"{"v":1,"status":"error","state":"\#(String(repeating: " ", count: 61))"}"#, "Error", "error"),
        (#"{"v":1,"status":"error","state":"Down","value":"\#(String(repeating: " ", count: 25))","unit":"%"}"#, "Down", "Down"),
    ])
    func blankTextIsNoReason(json: String, reason: String, detail: String) throws {
        let output = try Output.parse(Data(json.utf8)).get()
        let item = try #require(Summary.make([.init(id: "a", title: "A", sample: .output(output))]).items.first)
        #expect(item.reason == reason && item.detail == detail)
    }

    @Test func aRestoredOldPushFollowsTheSameRule() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        var old = Output()
        old.status = .error; old.value = ""; old.unit = "%"
        StateStore(folder: folder).save("job", old)
        let restored = try #require(StateStore(folder: folder).load("job"))
        #expect(Summary.make([.init(id: "job", title: "Job", sample: .output(restored))]).items.map(\.reason) == ["Error"])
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
        #expect(Summary.attention(warning, broken: 0, unread: 0) == "Disk 91%")
        let calm = Summary.make([.init(id: "cpu", title: "CPU", sample: out())])
        #expect(Summary.attention(calm, broken: 0, unread: 0) == nil)
        #expect(Summary.attention(calm, broken: 1, unread: 3) == "1 widget file can't be read · 3 new reports")
        let hidden = Summary.make([.init(id: "g", title: "Garage", sample: .failed("x"), hidden: true)])
        #expect(Summary.attention(hidden, broken: 0, unread: 0) == "1 in hidden groups needs you")
        let many = Summary.make((1...3).map { .init(id: "\($0)", title: "C\($0)", sample: .failed("x")) })
        #expect(Summary.attention(many, broken: 0, unread: 1) == "C1, C2 and 1 more need you · 1 new report")
    }
}
