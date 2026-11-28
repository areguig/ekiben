import Foundation
import Testing
import EkibenCore
@testable import Ekiben

struct ViewLogicTests {
    @Test func argvSplitsQuotesWithoutAShell() throws {
        #expect(try Argv.split(#"agent --opt "two words" {prompt}"#) == ["agent", "--opt", "two words", "{prompt}"])
        #expect(try Argv.split(#"a 'it''s' b\ c "" $HOME"#) == ["a", "its", "b c", "", "$HOME"])
        #expect(throws: Argv.Problem.self) { try Argv.split(#"agent "open"#) }
    }

    @Test func argvJoinRoundTrips() throws {
        for argv in [["codex", "exec", "{prompt}"], ["agent", "two words", "it's", "", #"back\slash"#]] {
            #expect(try Argv.split(Argv.join(argv)) == argv)
        }
    }

    @Test func ageReadsNaturally() {
        let now = Date()
        #expect(Freshness.age(now, now: now) == "now")
        #expect(Freshness.age(now.addingTimeInterval(-42), now: now) == "42 s ago")
        #expect(Freshness.age(now.addingTimeInterval(-180), now: now) == "3 min ago")
        #expect(Freshness.age(now.addingTimeInterval(-7200), now: now) == "2 h ago")
    }

    @Test func staleStampNamesTheAge() {
        let now = Date()
        #expect(Freshness.staleStamp(now, now: now) == "Stale")
        #expect(Freshness.staleStamp(now.addingTimeInterval(-720), now: now) == "Stale · 12 min")
        #expect(Freshness.staleStamp(now.addingTimeInterval(-7200), now: now) == "Stale · 2 h")
    }

    @Test func dimmedDataKeepsOnlyWarningsAndErrorsInColour() {
        #expect(!OutputView.keepsColour(.busy, dimmed: true))
        #expect(!OutputView.keepsColour(.ok, dimmed: true))
        #expect(OutputView.keepsColour(.warn, dimmed: true))
        #expect(OutputView.keepsColour(.error, dimmed: true))
        #expect(OutputView.keepsColour(.busy, dimmed: false))
    }

    @Test func gaugesSpeakTheirStatus() {
        #expect(GaugeRing.spoken(Gauge(label: "Memory", value: 0.62, status: .warn)) == "62 percent, Warning")
        #expect(GaugeRing.spoken(Gauge(label: "Disk", value: 0.4)) == "40 percent")
    }

    @Test func refreshIntervalsReadNaturally() {
        #expect(RefreshPicker.text(5) == "5 s")
        #expect(RefreshPicker.text(120) == "2 min")
        #expect(RefreshPicker.text(3600) == "1 h")
    }
}

@Suite struct GroupTests {
    private func widget(_ id: String, _ group: String?) -> Widget {
        Widget(id: id, title: id, source: .push, group: group)
    }

    @Test func ungroupedFirstThenGroupsInCardOrder() {
        let sections = WidgetSection.make([widget("a", "Work"), widget("b", nil), widget("c", "Home"), widget("d", "Work"), widget("e", " ")])
        #expect(sections.map(\.name) == [nil, "Work", "Home"])
        #expect(sections[0].widgets.map(\.id) == ["b", "e"])
        #expect(sections[1].widgets.map(\.id) == ["a", "d"])
    }

    @Test func hiddenGroupsAreLeftOutButUngroupedStay() {
        let sections = WidgetSection.make([widget("a", "Work"), widget("b", nil), widget("c", "Home")], hiding: ["Work"])
        #expect(sections.map(\.name) == [nil, "Home"])
    }
}
