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

    @Test func statusWordsStayPrimaryUnlessIdleOrNotLive() {
        for status in [Status.ok, .warn, .error, .busy, nil] { #expect(!OutputView.textIsSecondary(status, dimmed: false)) }
        #expect(OutputView.textIsSecondary(.muted, dimmed: false))
        #expect(OutputView.textIsSecondary(.error, dimmed: true))
    }

    @Test func onlyCardsThatNeedYouTradeTheirColourForStatus() {
        var out = Output()
        #expect(CardAlert(.output(out)) == nil)
        out.status = .busy
        #expect(CardAlert(.output(out)) == nil)
        out.status = .warn
        #expect(CardAlert(.output(out))?.status == .warn)
        #expect(CardAlert(.output(out))?.word == "Warning")
        out.state = "Almost full"
        #expect(CardAlert(.output(out))?.word == "Almost full")
        #expect(CardAlert(.failed("exit 1"))?.status == .error && CardAlert(.failed("exit 1"))?.word == "Failed")
        #expect(CardAlert(.schemaError(["v"]))?.status == .error)
        #expect(CardAlert(.needsApproval(command: ["x"], changed: false))?.word == "Needs your OK")
        #expect(CardAlert(.waiting) == nil && CardAlert(nil) == nil)
    }

    @Test func aCollapsedGroupsDotTakesTheWorstStatus() {
        let warn = CardAlert(.needsApproval(command: ["x"], changed: false))!
        let error = CardAlert(.failed("x"))!
        #expect(GroupHeader.worst([warn, error]) == .error)
        #expect(GroupHeader.worst([warn]) == .warn)
        #expect(GroupHeader.worst([]) == nil)
    }

    @Test func gaugesSpeakTheirStatus() {
        #expect(GaugeRing.spoken(Gauge(label: "Memory", value: 0.62, status: .warn)) == "62 percent, Warning")
        #expect(GaugeRing.spoken(Gauge(label: "Disk", value: 0.4)) == "40 percent")
    }

    @Test func pinsShowTheCardsSymbolAndValueNeverAnOKMark() {
        let widget = Widget(id: "stock", title: "Stock quote", icon: "chart.line.uptrend.xyaxis", source: .push)
        var out = Output()
        out.value = "231.40"
        #expect(Pins.look(widget, .output(out)) == PinLook(symbol: "chart.line.uptrend.xyaxis", text: "231.40", said: nil))
        out.status = .ok
        #expect(Pins.look(widget, .output(out)).mark == nil)
        out.status = .warn
        #expect(Pins.look(widget, .output(out)).mark == Status.warn.symbol)
        #expect(Pins.look(widget, .output(out)).markColor == Status.warn.color)
        out.status = .busy
        #expect(Pins.look(widget, .output(out)).mark == Status.busy.symbol && Pins.look(widget, .output(out)).markColor == nil)
        let stale = Pins.look(widget, .output(out), stale: true)
        #expect(stale.dimmed && stale.mark == nil && stale.text == "231.40")
        #expect(Pins.look(widget, .failed("exit 1")).text == "Failed")
        #expect(Pins.look(widget, .schemaError(["v"])).markColor == Status.error.color)
        #expect(Pins.look(widget, .needsApproval(command: ["x"], changed: false)).mark == "lock.shield")
        // Nothing to show yet: a short label, never the full title.
        #expect(Pins.look(widget, nil).text == "Stock quo…")
        #expect(Pins.look(widget, .output(Output())).text == "Stock quo…")
        #expect(Pins.shortLabel("CPU") == "CPU")
    }

    @Test func pinMenusLeadWithTheFixWhenFailing() {
        #expect(Pins.MenuEntry.list(for: .failed("exit 1")).prefix(2) == [.tryAgain, .details])
        #expect(Pins.MenuEntry.list(for: .output(Output())) == [.refresh, .show, .edit, .separator, .unpin])
        let now = Date()
        var out = Output()
        out.subtitle = "+1.2 %"
        #expect(Pins.detail(.output(out), alert: nil, updated: now.addingTimeInterval(-120), now: now) == "+1.2 % · updated 2 min ago")
        #expect(Pins.detail(.failed("x"), alert: CardAlert(.failed("x")), updated: nil, now: now) == "Failed · no data yet")
    }

    @Test func arrowsMoveThroughTheDashboardGrid() {
        // Two columns: group one is a b / c d / e, group two is f g.
        let sections = [["a", "b", "c", "d", "e"], ["f", "g"]]
        func move(_ id: String, _ step: CardGrid.Step) -> String? { CardGrid.move(from: id, step, in: sections, columns: 2) }
        #expect(move("b", .right) == "c")
        #expect(move("e", .right) == "f")
        #expect(move("a", .left) == nil)
        #expect(move("a", .down) == "c")
        #expect(move("d", .down) == "e")
        #expect(move("e", .down) == "f")
        #expect(move("g", .up) == "e")
        #expect(move("c", .up) == "a")
        #expect(move("a", .up) == nil)
        #expect(move("g", .down) == nil)
        #expect(CardGrid.columns(width: 600) == 1)
        #expect(CardGrid.columns(width: 614) == 2)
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
