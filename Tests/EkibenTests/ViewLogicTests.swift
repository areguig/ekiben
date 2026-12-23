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

    @Test func agesReadTheSameEverywhere() {
        let now = Date()
        #expect(TimeText.ago(now, now: now) == "now")
        #expect(TimeText.ago(now.addingTimeInterval(-42), now: now) == "42 s ago")
        #expect(TimeText.ago(now.addingTimeInterval(-180), now: now) == "3 min ago")
        #expect(TimeText.ago(now.addingTimeInterval(-7200), now: now) == "2 h ago")
        #expect(TimeText.ago(now.addingTimeInterval(-3 * 86400), now: now) == "3 d ago")
        #expect(TimeText.ago(now.addingTimeInterval(-30 * 86400), now: now) != "30 d ago")
        #expect(TimeText.until(now.addingTimeInterval(40), now: now) == "in 40 s")
        #expect(TimeText.until(now, now: now) == "now")
    }

    @Test func percentTextMatchesAcrossValuesPinsChartsAndSpokenProgress() {
        var output = Output()
        output.value = "63"; output.unit = "% used"
        #expect(output.valueText == "63% used")
        #expect(output.pinText == output.valueText)
        #expect(Sparkline.format(63, unit: output.unit) == output.valueText)
        #expect(Sparkline.summary([63, 64], unit: output.unit).contains("63% used"))
        for fraction in [0.294, 0.299, 0, 1] {
            output.value = nil; output.unit = nil; output.progress = fraction
            let visible = "\(ValueText.percent(fraction))%"
            #expect(output.compactText == visible)
            #expect(GaugeRing.spoken(Gauge(label: "Progress", value: fraction)) == "\(ValueText.percent(fraction)) percent")
        }
    }

    @Test func panelEndsOnAWholeCardAndListsTheRest() {
        let fits = PanelOverflow.height(content: 400, budget: 600, bottoms: [120, 250, 400])
        #expect(fits.height == 400 && !fits.overflows, "everything fits: no strip")
        let over = PanelOverflow.height(content: 900, budget: 600, bottoms: [120, 250, 380, 560, 700, 900])
        #expect(over.overflows)
        #expect(over.height == 380, "ends on the last card bottom that leaves room for the strip (600 - 44)")
        let tall = PanelOverflow.height(content: 900, budget: 300, bottoms: [800, 900])
        #expect(tall.height == 300 - PanelOverflow.stripHeight, "a card taller than the room keeps the room")

        func at(_ id: String, row: String? = nil) -> PanelOverflow.Place { .init(section: nil, row: row ?? id, id: id) }
        let frames = [at("a"): CGRect(x: 0, y: 0, width: 10, height: 100), at("b"): CGRect(x: 0, y: 110, width: 10, height: 100),
                      at("c"): CGRect(x: 0, y: 220, width: 10, height: 100)]
        #expect(PanelOverflow.hidden([at("a"), at("b"), at("c"), at("gone")], frames: frames, visibleBottom: 210) == ["c"])
        #expect(PanelOverflow.hidden([at("a"), at("b"), at("c")], frames: frames, visibleBottom: 320) == [], "scrolled to the end")
        #expect(PanelOverflow.ordered(["c", "d", "e", "f"], needing: ["e": .warn, "f": .error]) == ["f", "e", "c", "d"],
                "widgets that need you come first, errors before warnings")
    }

    /// A card that starts needing you moves from half a row to its own row; its fading copy reports the old frame last.
    @Test func aCardThatChangedRowIsStillListedBelow() {
        let old = PanelOverflow.Place(section: nil, row: "issues", id: "backup")
        let new = PanelOverflow.Place(section: nil, row: "backup", id: "backup")
        var frames = [new: CGRect(x: 0, y: 529, width: 344, height: 182)]
        frames[old] = CGRect(x: 179, y: 251, width: 162, height: 112)
        #expect(PanelOverflow.hidden([new], frames: frames, visibleBottom: 519) == ["backup"])
    }

    @Test @MainActor func cardsFollowOnlyWhileShownAndTheMenuBarAlways() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "ekiben-shown-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = AppModel(paths: Paths(root: root), serve: false)
        let widget = Widget(id: "disk", title: "Disk", source: .push)
        func state(_ value: String, _ status: Status) -> Engine.State {
            var out = Output(); out.value = value; out.status = status
            var state = Engine.State(); state.widgets = [widget]; state.samples = ["disk": .output(out)]
            return state
        }
        model.panelShown = false
        model.apply(state("50", .ok))
        #expect(model.card(widget).sample?.output?.value == "50", "the hidden panel is ready before its first opening")
        #expect(model.glance.words == nil)

        model.apply(state("97", .error))
        #expect(model.card(widget).sample?.output?.value == "50", "a hidden panel doesn't redraw")
        #expect(model.glance.words == "Disk 97", "the dot does")

        model.panelShown = true
        #expect(model.card(widget).sample?.output?.value == "97", "opening catches up")
        model.panelShown = false
        model.windowShown = true
        model.apply(state("98", .error))
        #expect(model.card(widget).sample?.output?.value == "98", "the window counts as showing")
    }

    @Test func libraryCategoryAndSearchNarrowTogether() {
        let all = Preset.all
        let system = all.first { $0.id == "system" }!, server = all.first { $0.id == "model-server" }!
        #expect(LibraryView.filter(all, category: nil, search: "").count == all.count, "All is every widget")
        #expect(LibraryView.filter(all, category: system.category, search: "").allSatisfy { $0.category == system.category })
        #expect(LibraryView.filter(all, category: nil, search: "model").contains { $0.id == server.id })
        #expect(!LibraryView.filter(all, category: system.category, search: "model").contains { $0.id == server.id },
                "switching category keeps the search and both apply")
        #expect(LibraryView.filter(all, category: server.category, search: "model").contains { $0.id == server.id })
    }

    @Test func anAgentsStandingComesFromItsCommandConfigAndLastAnswer() {
        #expect(AgentStanding.from(installed: nil, configured: nil, problem: nil, seen: false) == .checking)
        #expect(AgentStanding.from(installed: false, configured: nil, problem: nil, seen: true) == .notInstalled)
        #expect(AgentStanding.from(installed: true, configured: false, problem: nil, seen: false) == .notSetUp)
        #expect(AgentStanding.from(installed: true, configured: true, problem: nil, seen: true) == .connected(seen: true))
        #expect(AgentStanding.from(installed: true, configured: nil, problem: "Bad config", seen: false) == .problem("Bad config"))
        #expect(AgentStanding.isClient("claude-code", of: .claude))
        #expect(AgentStanding.isClient("codex-mcp-client", of: .codex))
        #expect(!AgentStanding.isClient("claude-code", of: .codex))
    }

    @Test func sparklineHoverLabelStaysInside() {
        #expect(Sparkline.labelCenter(at: 195, labelWidth: 120, in: 200) == 140, "a wide label near the right edge moves in")
        #expect(Sparkline.labelCenter(at: 2, labelWidth: 120, in: 200) == 60)
        #expect(Sparkline.labelCenter(at: 100, labelWidth: 40, in: 200) == 100, "a label with room stays on its point")
        #expect(Sparkline.labelCenter(at: 10, labelWidth: 300, in: 200) == 100, "a label wider than the line is centred")
    }

    @Test func sparklineSpacesTimedPointsByTimeAndNamesTheTime() {
        #expect(Sparkline.positions([1, 2, 3]) == [0, 0.5, 1])
        let gap = Spark(values: [1, 2, 3], times: [0, 100, 400])
        #expect(Sparkline.positions(gap) == [0, 0.25, 1], "a gap in time shows as a gap")
        #expect(Sparkline.positions(Spark(values: [1, 2], times: [50, 50])) == [0, 1], "no time span falls back to even spacing")

        let now = Date(timeIntervalSince1970: 1_796_500_000)
        let today = Spark(values: [18.9], times: [now.timeIntervalSince1970 - 3600])
        let earlier = Spark(values: [18.9], times: [now.timeIntervalSince1970 - 3 * 86400])
        let value = Sparkline.format(18.9, unit: "°C")
        let hour = Date(timeIntervalSince1970: today.times![0]).formatted(.dateTime.hour().minute())
        #expect(Sparkline.label(today, at: 0, unit: "°C", now: now) == "\(value) · \(hour)", "today: time only")
        #expect(Sparkline.label(earlier, at: 0, unit: "°C", now: now).hasPrefix("\(value) · "))
        #expect(Sparkline.label(earlier, at: 0, unit: "°C", now: now) != Sparkline.label(today, at: 0, unit: "°C", now: now), "another day: with the date")
        #expect(Sparkline.label([18.9], at: 0, unit: "°C", now: now) == value, "no time, value only")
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
        #expect(CardAlert(.needsApproval(command: ["x"], changed: false))?.word == "Needs approval")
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

    @Test func refreshIntervalsReadNaturally() {
        #expect(TimeText.interval(5) == "5 s")
        #expect(TimeText.interval(120) == "2 min")
        #expect(TimeText.interval(90) == "\((1.5).formatted(.number.precision(.fractionLength(0...1)))) min")
        #expect(TimeText.interval(3600) == "1 h")
        #expect(TimeText.interval(0.12) == "120 ms")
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

    @Test func detailsOfferWhatCanBeDoneNextAndNoRetryWhenNothingRan() {
        #expect(RunReport.Outcome.needsApproval.next == .approve && !RunReport.Outcome.needsApproval.ran)
        #expect(RunReport.Outcome.waiting.next == .wait && !RunReport.Outcome.waiting.ran)
        #expect(RunReport.Outcome.success.next == .refresh && RunReport.Outcome.success.ran)
        for outcome in [RunReport.Outcome.failed, .timedOut, .cancelled, .invalidOutput] {
            #expect(outcome.next == .retry && outcome.ran)
        }
    }

    @Test func detailsShowTheProgramOnlyWhenItSaysMoreThanTheCommand() {
        #expect(RunReport.program("/tmp/script.sh", command: ["/tmp/script.sh"]) == nil)
        #expect(RunReport.program("/opt/homebrew/bin/gh", command: ["gh", "issue", "list"]) == "/opt/homebrew/bin/gh")
        #expect(RunReport.program(nil, command: ["gh"]) == nil)
    }

    @Test func approvalHeadlineNamesTheChangedFile() {
        #expect(ApprovalView.headline(changed: false, what: []) == "This widget runs a script")
        #expect(ApprovalView.headline(changed: true, what: []) == "This script changed since you approved it")
        #expect(ApprovalView.headline(changed: true, what: ["~/scripts/mrs.sh"]) == "mrs.sh changed since you approved it")
        #expect(ApprovalView.headline(changed: true, what: ["/a/x.sh", Approvals.commandPart]) == "x.sh and 1 more changed since you approved it")
        #expect(Summary.detail(.needsApproval(command: ["x"], changed: true), alert: CardAlert(.needsApproval(command: ["x"], changed: true))!) == "changed, needs approval")
    }
}
