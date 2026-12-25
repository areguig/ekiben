import EkibenCore
import Foundation
import AppKit
import SwiftUI
import Testing
@testable import Ekiben

struct BentoTests {
    private let widget = Widget(id: "w", title: "W", source: .push)

    private func output(_ edit: (inout Output) -> Void) -> Sample {
        var out = Output()
        out.value = "17"
        edit(&out)
        return .output(out)
    }

    /// The half cells the app measures against: the panel's, and the window's at three columns.
    private let panelHalf = Bento.halfWidth(width: Metrics.panelWidth - 28, columns: 2)!
    private let windowHalf = Bento.halfWidth(width: 776, columns: 3, spacing: 14)!

    private func width(_ widget: Widget, _ sample: Sample?, half: CGFloat? = nil) -> CardWidth {
        CardWidth.of(widget, sample, halfWidth: half ?? panelHalf)
    }

    @Test func singleValuesAreHalfAndRichCardsAreFull() {
        #expect(width(widget, output { _ in }) == .half)
        #expect(width(widget, output { $0.spark = [1, 2, 3] }) == .half)
        #expect(width(widget, output { $0.state = "Ready"; $0.status = .ok }) == .half)
        #expect(width(widget, output { $0.status = .busy }) == .half)
        #expect(width(widget, .waiting) == .half)
        #expect(width(widget, output { $0.progress = 0.5 }) == .full)
        #expect(width(widget, output { $0.subtitle = "On main" }) == .full)
        #expect(width(widget, output { $0.tiles = [Row(label: "RAM", value: "4 GB")] }) == .full)
        #expect(width(widget, output { $0.gauges = [Gauge(label: "CPU", value: 0.2)] }) == .half)
        #expect(width(widget, output { $0.rows = [Row(label: "Open", value: "3")] }) == .half)
    }

    /// Approval, failure and error widen any card, Small too, until it recovers; a warning keeps its size.
    @Test func onlyACardThatNeedsYouWidens() {
        var small = widget
        small.size = .small
        for w in [widget, small] {
            #expect(width(w, .failed("x")) == .full)
            #expect(width(w, .schemaError(["x"])) == .full)
            #expect(width(w, .needsApproval(command: ["x"], changed: false)) == .full)
            #expect(width(w, output { $0.status = .error }) == .full)
            #expect(width(w, output { $0.status = .warn }) == .half)
            #expect(width(w, output { $0.status = .ok }) == .half)
        }
    }

    @Test func smallAndWideOverrideTheRule() {
        var small = widget, wide = widget
        small.size = .small
        wide.size = .wide
        #expect(width(small, .output(Fixture.myMRs)) == .half)
        #expect(width(small, .output(Fixture.aiUsage)) == .half)
        #expect(width(wide, output { _ in }) == .full)
        #expect(width(wide, .waiting) == .full)
    }

    @Test func buttonsAloneDontTakeTheRow() {
        var withActions = widget
        withActions.actions = [Action(id: "a", label: "Restart", command: ["x"]), Action(id: "b", label: "Stop", command: ["x"]),
                               Action(id: "c", label: "Open Log", command: ["x"])]
        #expect(width(withActions, output { _ in }) == .half)
    }

    /// Outputs shaped like the owner's real widgets, measured in the real row font.
    @Test func realWidgetsGetTheSizeTheyNeed() {
        for half in [panelHalf, windowHalf] {
            #expect(width(widget, .output(Fixture.myMRs), half: half) == .full)
            #expect(width(widget, .output(Fixture.aiUsage), half: half) == .full)
            #expect(width(widget, .output(Fixture.kuma), half: half) == .half)
            #expect(width(widget, .output(Fixture.ci), half: half) == .half)
            #expect(width(widget, .output(Fixture.ciFailing), half: half) == .full)
        }
        // Otto's rows need about 176 pt: they fit the window's half cell, not the panel's, where they'd be cut off.
        #expect(width(widget, .output(Fixture.otto), half: windowHalf) == .half)
        #expect(width(widget, .output(Fixture.otto), half: panelHalf) == .full)
    }

    @Test func halfCellsComeFromTheGridNotTheCard() {
        #expect(panelHalf == 167)
        #expect(Bento.halfWidth(width: 776, columns: 1, spacing: 14) == nil)
        #expect(Bento.column(width: 328, columns: 3, spacing: 14) == 100)
    }

    @Test func halvesPairInOrderAndALoneHalfWidensInsteadOfMoving() {
        let rows = Bento.rows([("a", .half), ("b", .half), ("c", .half), ("d", .full), ("e", .half)], columns: 2)
        #expect(rows.map { $0.map(\.id) } == [["a", "b"], ["c"], ["d"], ["e"]])
        #expect(rows[1][0].span == 2 && rows[3][0].span == 2)
        #expect(rows[0].map(\.span) == [1, 1])
    }

    @Test func threeColumnsLetAWideCardSitBesideAHalf() {
        let rows = Bento.rows([("a", .full), ("b", .half), ("c", .half), ("d", .full), ("e", .full)], columns: 3)
        #expect(rows.map { $0.map(\.id) } == [["a", "b"], ["c", "d"], ["e"]])
        #expect(rows[0].map(\.span) == [2, 1] && rows[1].map(\.column) == [0, 1] && rows[2][0].span == 3)
    }

    @Test func oneColumnStacksEverything() {
        let rows = Bento.rows([("a", .half), ("b", .full)], columns: 1)
        #expect(rows.map { $0.map(\.span) } == [[1], [1]])
    }

    @Test func onlyCardsSharingARowTakeTheHalfLayout() {
        let items: [(id: String, width: CardWidth)] = [("a", .half), ("b", .half), ("c", .half), ("d", .full)]
        let two = Bento.rows(items, columns: 2)
        #expect(["a", "b"].allSatisfy { Bento.isHalf($0, in: two, columns: 2) })
        #expect(!Bento.isHalf("c", in: two, columns: 2) && !Bento.isHalf("d", in: two, columns: 2))
        // One column, as with the details inspector open: every card spans one, and none may lose its content.
        let one = Bento.rows(items, columns: 1)
        #expect(items.allSatisfy { !Bento.isHalf($0.id, in: one, columns: 1) })
    }

    @Test func anEmptyLineKeepsItsRoomExceptAboveAList() {
        let line = HalfSlots(line: .age, value: .output)
        var output = Output()
        #expect(line.keepsLine(output, small: false, compact: false))
        output.rows = [Row(label: "a", value: "1")]
        #expect(!line.keepsLine(output, small: false, compact: false))
        #expect(line.keepsLine(output, small: true, compact: false), "a Small card shows no list")
        #expect(HalfSlots(line: .state, value: .output).keepsLine(output, small: false, compact: false))
    }

    @Test func aSparklineSitsBesideTheLineUnlessItIsTheValue() {
        var output = Output()
        output.spark = Spark(values: [1, 2, 3])
        #expect(HalfSlots.sparkBelow(output) == nil)
        output.value = "3"
        #expect(HalfSlots.sparkBelow(output) == output.spark)
    }

    /// The label sits inside its graph, which can be low and narrow: it drops the time, then shortens, and never sticks out.
    @Test @MainActor func aGraphsLabelFitsInsideTheGraph() {
        func size(_ full: String, in room: CGFloat) -> CGSize {
            NSHostingController(rootView: HoverLabel(full: full, value: "18.9 °C")).sizeThatFits(in: CGSize(width: room, height: HalfSlots.lineHeight))
        }
        let full = "18.9 °C · Dec 4, 14:00", value = size("18.9 °C", in: 300)
        #expect(size(full, in: 300).width > 100, "with room, the whole reading")
        #expect(size(full, in: 80).width == value.width, "without, the value alone")
        #expect(size(full, in: 40).width <= 40)
        #expect(value.height <= HalfSlots.lineHeight)
    }

    @Test func theRefreshSignShowsOnlyOnceARefreshHasLasted() async {
        var shown: [Bool] = []
        await CardIcon.follow(true, wait: { #expect(shown == [false], "nothing during the wait") }, show: { shown.append($0) })
        #expect(shown == [false, true])
        await CardIcon.follow(false, wait: { Issue.record("nothing to wait for") }, show: { shown.append($0) })
        #expect(shown == [false, true, false], "the end of the refresh brings the icon back")
    }

    /// A refresh that ends early cancels the wait, even when the wait is over by the time it is cancelled.
    @Test(arguments: [true, false]) func aRefreshThatEndsEarlyNeverShowsTheSign(waitThrows: Bool) async {
        let task = Task { @MainActor in
            var shown: [Bool] = []
            await CardIcon.follow(true, wait: {
                withUnsafeCurrentTask { $0?.cancel() }
                if waitThrows { try Task.checkCancellation() }
            }, show: { shown.append($0) })
            return shown
        }
        #expect(await task.value == [false])
    }

    @Test func iconsAreFoundByWordAndByExactName() {
        #expect(IconChoices.matching("").count == IconChoices.all.count)
        #expect(IconChoices.matching("money card") == ["creditcard"])
        #expect(IconChoices.matching("tortoise.fill") == ["tortoise.fill"], "any SF Symbol, by its name")
        #expect(IconChoices.matching("power").first == "power", "an exact name comes before the words it matches")
        #expect(IconChoices.matching("no-such-icon").isEmpty)
        #expect(Set(IconChoices.all.map(\.name)).count == IconChoices.all.count)
        #expect(IconChoices.all.allSatisfy { IconChoices.exists($0.name) })
    }

    @Test func anIconThisMacDoesNotHaveStillShowsSomethingToClick() {
        let widget = Widget(id: "w", title: "W", icon: "no-such-icon", source: .push)
        #expect(IconChoices.exists(IconChoices.drawable(widget.symbol)))
        #expect(IconChoices.drawable("cart") == "cart")
    }

    /// An empty value slot keeps its height beside a neighbour, half or not, and goes on a card alone on its row.
    @Test func anEmptyValueSlotStaysBesideANeighbourAndGoesAlone() {
        // Three columns: a Small card after another widens to two, out of the half layout but still beside it.
        let three = Bento.rows([("a", .half), ("b", .half), ("c", .full)], columns: 3)
        #expect(three.map { $0.map(\.span) } == [[1, 2], [3]])
        #expect(!Bento.isHalf("b", in: three, columns: 3) && Bento.sharesRow("b", in: three))
        #expect(!Bento.sharesRow("c", in: three))
        // Two columns: a lone Small card widens to the row with no one beside it.
        let two = Bento.rows([("a", .half), ("b", .full)], columns: 2)
        #expect(!Bento.sharesRow("a", in: two))

        let empty = HalfSlots(line: .age, value: .empty)
        #expect(empty.drawsValue(compact: false, beside: true) && !empty.drawsValue(compact: false, beside: false))
        #expect(HalfSlots(line: .age, value: .output).drawsValue(compact: false, beside: false))
        #expect(!HalfSlots(line: .compactValue, value: .output).drawsValue(compact: true, beside: true))
    }

    @Test func columnsFollowTheWidth() {
        #expect(Bento.columns(width: 344) == 1)
        #expect(Bento.columns(width: 344, minimum: 150) == 2)
        #expect(Bento.columns(width: 500) == 2)
        #expect(Bento.columns(width: 700) == 3)
        #expect(Bento.columns(width: 2000) == 3)
    }

    @Test func columnsCountTheGridsOwnSpacing() {
        // Three 220 pt columns with 14 pt gaps need 688 pt; with the panel's 10 pt gaps, 680.
        #expect(Bento.columns(width: 687, spacing: 14) == 2)
        #expect(Bento.columns(width: 688, spacing: 14) == 3)
        #expect(Bento.columns(width: 680, spacing: 10) == 3)
        #expect(Bento.columns(width: 453, spacing: 14) == 1)
        #expect(Bento.columns(width: 454, spacing: 14) == 2)
    }

    @Test func aRowSplitsTheWidthItIsOffered() {
        let row = BentoRow(spans: [2, 1], columns: 3, spacing: 14)
        #expect(row.widths(328) == [214, 100])
        #expect(BentoRow(spans: [1], columns: 1, spacing: 14).widths(500) == [500])
    }

    /// The window's minimum size comes from the content's: a grid that holds its width keeps the window from making
    /// room for the inspector, so it widens past the screen or, in Full Screen, pushes the inspector off it.
    @MainActor @Test func aGridHasNoMinimumWidth() {
        let rows = Bento.rows([("a", .full), ("b", .half), ("c", .half)], columns: 3)
        let host = NSHostingController(rootView: BentoGrid(rows: rows, columns: 3, spacing: 14) { _ in Color.red.frame(height: 40) })
        #expect(host.sizeThatFits(in: CGSize(width: 0, height: 1000)).width == 0)
        #expect(host.sizeThatFits(in: CGSize(width: 900, height: 1000)).width == 900)
    }

    @Test func arrowsMoveThroughTheBento() {
        // Rows (3 columns): [a a b] [c d d] [e e e]
        let rows = Bento.rows([("a", .full), ("b", .half), ("c", .half), ("d", .full), ("e", .full)], columns: 3)
        #expect(Bento.move(from: "a", .right, in: rows) == "b")
        #expect(Bento.move(from: "b", .right, in: rows) == "c")
        #expect(Bento.move(from: "a", .left, in: rows) == nil)
        #expect(Bento.move(from: "b", .down, in: rows) == "d")
        #expect(Bento.move(from: "a", .down, in: rows) == "c")
        #expect(Bento.move(from: "d", .up, in: rows) == "a")
        #expect(Bento.move(from: "d", .down, in: rows) == "e")
        #expect(Bento.move(from: "e", .down, in: rows) == nil)
        #expect(Bento.move(from: "e", .up, in: rows) == "c")
    }
}

/// Outputs shaped like the owner's widgets (their own content changed where it was private).
enum Fixture {
    static let myMRs: Output = {
        var out = Output()
        out.status = .warn; out.value = "15"; out.unit = "open"
        out.rows = (1...15).map { Row(label: "Fix the login redirect \($0)", value: "Ready to merge · web!\($0)", status: .ok) }
        return out
    }()
    static let aiUsage: Output = {
        var out = Output()
        out.status = .warn; out.state = "Peak 90%"
        out.gauges = [Gauge(label: "Claude", value: 0.73, status: .ok), Gauge(label: "Codex", value: 0.19, status: .ok),
                      Gauge(label: "Copilot", value: 0.897, status: .warn)]
        out.rows = [Row(label: "Claude session", value: "73% · resets in 2h 54m", status: .ok),
                    Row(label: "Claude weekly", value: "50% · resets in 4d 14h", status: .ok),
                    Row(label: "Codex session", value: "19% · resets in 2h 04m", status: .ok),
                    Row(label: "Codex weekly", value: "14% · resets in 6d 4h", status: .ok),
                    Row(label: "Copilot monthly", value: "90% · resets in 1d 13h", status: .warn)]
        return out
    }()
    static let otto: Output = {
        var out = Output()
        out.status = .warn; out.state = "Paused"
        out.rows = [Row(label: "GitLab to-dos", value: "Skipped · 4 d ago", status: .ok),
                    Row(label: "Teams replies", value: "Finished · 3 d ago", status: .ok)]
        return out
    }()
    static let kuma: Output = {
        var out = Output()
        out.status = .ok; out.state = "All up"; out.value = "21/21"; out.unit = "up"; out.rows = []
        return out
    }()
    static let ci: Output = {
        var out = Output()
        out.status = .ok; out.state = "Passing"
        out.rows = [Row(label: "Last run", value: "Fix the build"), Row(label: "Open issues", value: "0"),
                    Row(label: "Open pull requests", value: "0")]
        return out
    }()
    static let ciFailing: Output = {
        var out = ci
        out.status = .error; out.state = "Failing"
        return out
    }()
}

struct HalfSlotTests {
    private func output(_ edit: (inout Output) -> Void) -> Sample {
        var out = Output()
        edit(&out)
        return .output(out)
    }

    /// Every half cell has the same two slots, so the value sits at the same height in neighbours: a state goes on the
    /// line beside the age, never above the value.
    @Test func aStateSharesTheAgeLineSoTheValueKeepsItsSlot() {
        let both = HalfSlots(output { $0.value = "91"; $0.state = "Open" }, compact: false, paused: false)
        #expect(both == HalfSlots(line: .state, value: .output))
        let valueOnly = HalfSlots(output { $0.value = "91" }, compact: false, paused: false)
        #expect(valueOnly == HalfSlots(line: .age, value: .output))
        // Without a value the state is the main thing, so it takes the value slot.
        let stateOnly = HalfSlots(output { $0.state = "Running" }, compact: false, paused: false)
        #expect(stateOnly == HalfSlots(line: .age, value: .output))
    }

    /// A half cell's state wins over the age beside it: "All up" stays whole and the age shortens to "11 s", or leaves
    /// for the tooltip. Alone on the line, the age keeps its full form.
    @Test func theStateWinsTheLineAndTheAgeShortens() {
        #expect(HalfSlots(output { $0.value = "3"; $0.state = "All up" }, compact: false, paused: false).ageYields)
        #expect(HalfSlots(output { $0.value = "91" }, compact: true, paused: false).ageYields)
        #expect(!HalfSlots(output { $0.value = "91" }, compact: false, paused: false).ageYields)
        let now = Date()
        // A pushed card's age shows only once it is getting old.
        #expect(Freshness.stamp(paused: false, stale: false, pushed: true, last: now.addingTimeInterval(-11), now: now) == nil)
        let pushed = Freshness.stamp(paused: false, stale: false, pushed: true, last: now.addingTimeInterval(-360), now: now)
        #expect(pushed?.text == "6 min ago" && pushed?.short == "6 min")
        let stale = Freshness.stamp(paused: false, stale: true, pushed: false, last: now.addingTimeInterval(-720), now: now)
        #expect(stale?.text == "Stale · 12 min" && stale?.short == "Stale")
        #expect(Freshness.stamp(paused: true, stale: false, pushed: false, last: nil, now: now)?.short == nil)
        // A fresh polled card shows no age at all.
        #expect(Freshness.stamp(paused: false, stale: false, pushed: false, last: now, now: now) == nil)
    }

    @Test func compactCardsPutTheValueOnTheLineAndWordsFillTheValueSlotBeforeData() {
        #expect(HalfSlots(output { $0.value = "91" }, compact: true, paused: false).line == .compactValue)
        #expect(HalfSlots(.waiting, compact: false, paused: false) == HalfSlots(line: .age, value: .note("Waiting for its first update")))
        #expect(HalfSlots(nil, compact: false, paused: false).value == .note("Loading…"))
        #expect(HalfSlots(nil, compact: false, paused: true).value == .empty)
    }

    /// #37: a Small card keeps its two slots beside a neighbour; alone on its row it shows everything.
    @Test func aLoneSmallCardGetsTheFullLayout() {
        #expect(WidgetCard.halfLayout(half: false, small: true, shared: true, compact: false, needsYou: false))
        #expect(!WidgetCard.halfLayout(half: false, small: true, shared: false, compact: false, needsYou: false))
        #expect(!WidgetCard.halfLayout(half: false, small: true, shared: true, compact: false, needsYou: true))
        #expect(WidgetCard.halfLayout(half: true, small: false, shared: true, compact: false, needsYou: false))
        #expect(!WidgetCard.halfLayout(half: false, small: false, shared: false, compact: false, needsYou: false))
    }

    /// In Compact Widgets a card shows no full content, so a lone Small card keeps its slots, and a gauge- or
    /// row-only one still tells VoiceOver what it holds.
    @Test func aLoneCompactSmallCardKeepsItsSpokenSummary() {
        #expect(WidgetCard.halfLayout(half: false, small: true, shared: false, compact: true, needsYou: false))
        var gauges = Output()
        gauges.gauges = [Gauge(label: "5 h", value: 0.62), Gauge(label: "Week", value: 0.41)]
        #expect(!HalfSlots.spokenDetails(HalfSlots.shown(gauges, small: true, compact: true)).isEmpty)
        var rows = Output()
        rows.rows = [Row(label: "Used", value: "58 %"), Row(label: "Volume", value: "Macintosh HD")]
        #expect(!HalfSlots.spokenDetails(HalfSlots.shown(rows, small: true, compact: true)).isEmpty)
    }

    /// A first row's label shortens before the value, but leaves when only a letter or two of it would show.
    @Test func aFirstRowLabelLeavesRatherThanShrinkToALetter() {
        #expect(FirstRowLayout.labelWidth(80, room: 200, minimum: 34) == 80)
        #expect(FirstRowLayout.labelWidth(80, room: 50, minimum: 34) == 50)
        #expect(FirstRowLayout.labelWidth(80, room: 10, minimum: 34) == nil)
        #expect(FirstRowLayout.labelWidth(20, room: 20, minimum: 34) == 20, "a short label that fits stays whole")
        #expect(FirstRowLayout.labelWidth(20, room: 12, minimum: 34) == nil)
        #expect(FirstRowLayout.labelWidth(80, room: -5, minimum: 34) == nil)
    }

    /// A Small card's line: its state when it has a value, else its first row; a warning is said in words.
    @Test func aSmallCardPutsItsFirstRowOnTheLineWhenItHasNoStateThere() {
        let todos = output { $0.value = "83"; $0.rows = [Row(label: "Failed pipelines", value: "34")] }
        #expect(HalfSlots(todos, compact: false, paused: false, small: true).line == .firstRow)
        #expect(HalfSlots(todos, compact: false, paused: false).line == .age)
        let runner = output { $0.value = "2"; $0.state = "Running"; $0.rows = [Row(label: "a", value: "b")] }
        #expect(HalfSlots(runner, compact: false, paused: false, small: true).line == .state)
        let mrs = output { $0.value = "15"; $0.status = .warn }
        #expect(HalfSlots(mrs, compact: false, paused: false, small: true).line == .state)
        #expect(HalfSlots.word(Fixture.myMRs) == "Warning" && HalfSlots.word(Fixture.otto) == "Paused")
        #expect(HalfSlots.word(Fixture.kuma) == "All up")
    }

    /// A Small card with no value of its own leads with its first tile, gauge or row, so its number never disappears.
    @Test func aSmallCardWithoutAValueLeadsWithItsFirstTileGaugeOrRow() {
        var usage = Output()
        usage.status = .warn
        usage.tiles = [Row(label: "7 j · fin dim. 12:00", value: "25 %")]
        usage.rows = [Row(label: "Capture", value: "il y a 10 min")]
        let lead = HalfSlots.lead(usage)
        #expect(lead.valueText == "25 % 7 j · fin dim. 12:00" && lead.tiles == nil && lead.rows?.count == 1)
        #expect(HalfSlots(.output(lead), compact: false, paused: false, small: true) == HalfSlots(line: .state, value: .output))

        var system = Output()
        system.rows = [Row(label: "WindowServer 19", value: "CPU 8 %"), Row(label: "Docker 2,9", value: "RAM 68 %")]
        let rows = HalfSlots.lead(system)
        #expect(rows.valueText == "CPU 8 % WindowServer 19" && rows.rows == [Row(label: "Docker 2,9", value: "RAM 68 %")])
        #expect(HalfSlots(.output(rows), compact: false, paused: false, small: true).line == .firstRow)

        var gauges = Output()
        gauges.gauges = [Gauge(label: "CPU", value: 0.08), Gauge(label: "Memory", value: 0.68)]
        let ring = HalfSlots.lead(gauges)
        // A bare "8%" on a card titled System wouldn't say what it measures: the label stays with it.
        #expect(ring.valueText == "8% CPU" && ring.gauges?.map(\.label) == ["Memory"])

        // A sparkline is the lead: its points keep their unit, never a promoted label ("10% CPU" for latency).
        var latency = gauges
        latency.spark = Spark(values: [10, 12]); latency.unit = "ms"
        #expect(HalfSlots.lead(latency) == latency)
        // A value or a state of its own stays the lead.
        #expect(HalfSlots.lead(Fixture.kuma) == Fixture.kuma)
        var running = system
        running.state = "Running"
        #expect(HalfSlots.lead(running) == running)
    }

    /// A promoted item's warning or error stays on the card: its line says it, and VoiceOver reads it.
    @Test func aPromotedItemKeepsItsWarningOrError() {
        var backup = Output()
        backup.rows = [Row(label: "Backup", value: "Failed", status: .error), Row(label: "Disk", value: "40 %")]
        let lead = HalfSlots.lead(backup)
        #expect(lead.valueText == "Failed Backup" && lead.status == .error && HalfSlots.word(lead) != nil)
        #expect(HalfSlots(.output(lead), compact: false, paused: false, small: true).line == .state)

        var rings = Output()
        rings.gauges = [Gauge(label: "Disk", value: 0.92, status: .warn)]
        #expect(HalfSlots.lead(rings).status == .warn)
        var quota = Output()
        quota.tiles = [Row(label: "7 days", value: "95 %", status: .error)]
        #expect(HalfSlots.lead(quota).status == .error)
        // A card's own error isn't softened by its item's warning.
        rings.status = .error
        #expect(HalfSlots.lead(rings).status == .error)
        // An ok item changes nothing.
        var fine = Output()
        fine.rows = [Row(label: "Backup", value: "Done", status: .ok)]
        #expect(HalfSlots.lead(fine).status == nil)
    }

    /// A compact card shows its pin or state, never a value: nothing is promoted, so nothing leaves its details.
    @Test func aCompactSmallCardKeepsItsItems() {
        var system = Output()
        system.pin = "System"
        system.gauges = [Gauge(label: "CPU", value: 0.68)]
        let shown = HalfSlots.shown(system, small: true, compact: true)
        #expect(shown == system && HalfSlots.leftOut(shown) == "1 gauge in Details")
        #expect(HalfSlots.spokenDetails(shown).contains("CPU"))
        #expect(HalfSlots.shown(system, small: true, compact: false).gauges == nil)
        #expect(HalfSlots.shown(system, small: false, compact: false) == system)
    }

    /// With nothing to draw, the value slot is empty: a lone Small card no longer keeps a blank band.
    @Test func aValueSlotWithNothingToDrawIsEmpty() {
        var rowsOnly = Output()
        rowsOnly.rows = [Row(label: "a", value: "b")]
        #expect(HalfSlots(.output(rowsOnly), compact: false, paused: false).value == .empty)
        #expect(HalfSlots(.output(Output()), compact: false, paused: false).value == .empty)
    }

    @Test func voiceOverReadsWhatASmallCardLeavesOut() {
        let spoken = HalfSlots.spokenDetails(Fixture.aiUsage)
        #expect(spoken.hasPrefix("Claude session, 73% · resets in 2h 54m. "))
        #expect(spoken.contains("Copilot monthly, 90% · resets in 1d 13h, Warning"))
        #expect(spoken.contains("Copilot, 90 percent, Warning"))
    }

    @Test func aSmallCardSaysWhatItLeavesOut() {
        #expect(HalfSlots.leftOut(Fixture.aiUsage) == "5 rows and 3 gauges in Details")
        #expect(HalfSlots.leftOut(Fixture.otto) == "2 rows in Details")
        #expect(HalfSlots.leftOut(Fixture.kuma) == "")
        var mixed = Fixture.otto
        mixed.tiles = [Row(label: "a", value: "1")]
        #expect(HalfSlots.leftOut(mixed) == "2 rows and 1 tile in Details")
        mixed.gauges = [Gauge(label: "g", value: 0.5)]
        #expect(HalfSlots.leftOut(mixed) == "2 rows, 1 gauge and 1 tile in Details")
    }
}

struct PanelKeyTests {
    private let rows = Bento.rows([("a", .half), ("b", .half), ("c", .full)], columns: 2)

    @Test func theFirstArrowShowsFocusThenArrowsMoveLikeTheWindow() {
        #expect(PanelKeys.outcome(.downArrow, from: "a", showsFocus: false, rows: rows) == .showFocus)
        #expect(PanelKeys.outcome(.rightArrow, from: "a", showsFocus: true, rows: rows) == .move("b"))
        #expect(PanelKeys.outcome(.downArrow, from: "b", showsFocus: true, rows: rows) == .move("c"))
        #expect(PanelKeys.outcome(.upArrow, from: "c", showsFocus: true, rows: rows) == .move("a"))
        #expect(PanelKeys.outcome(.upArrow, from: "a", showsFocus: true, rows: rows) == .ignored)
    }

    @Test func returnOpensTheFocusedCardsDetailsOnlyOnceFocusShows() {
        #expect(PanelKeys.outcome(.return, from: "b", showsFocus: true, rows: rows) == .open("b"))
        #expect(PanelKeys.outcome(.return, from: "b", showsFocus: false, rows: rows) == .ignored)
        #expect(PanelKeys.outcome(.space, from: "b", showsFocus: true, rows: rows) == .ignored)
    }
}

/// #37: the first row as drawn. On a tight line it draws its value alone, whole; with room, label · value.
@MainActor @Suite(.serialized) struct FirstRowRenderTests {
    private let row = Row(label: "Claude", value: "Weekly 82 %")

    private func pixels(_ view: some View, width: CGFloat) async -> Data? {
        let image = await ViewSnapshot.image(view.frame(width: width, height: 22, alignment: .leading).background(.white),
                                             appearance: .aqua)
        return image.tiffRepresentation
    }

    private var valueAlone: some View {
        Text(row.value).foregroundStyle(OutputView.textStyle(nil, dimmed: false))
            .font(.callout).monospacedDigit().lineLimit(1)
    }

    private var labelDotValue: some View {
        HStack(spacing: 4) {
            Text(row.label).foregroundStyle(.secondary)
            Text(verbatim: "·").foregroundStyle(.tertiary)
            valueAlone
        }
        .font(.callout).monospacedDigit().lineLimit(1)
    }

    @Test func aTightRowDrawsItsValueAloneAndWhole() async {
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .regular)
        let valueWidth = ceil((row.value as NSString).size(withAttributes: [.font: font]).width) + 4
        let tight = await pixels(FirstRow(row: row), width: valueWidth + 12)
        #expect(tight == (await pixels(valueAlone, width: valueWidth + 12)), "the label or its dot was drawn, or the value cut")
    }

    @Test func aRoomyRowDrawsLabelDotAndValue() async {
        let roomy = await pixels(FirstRow(row: row), width: 260)
        #expect(roomy == (await pixels(labelDotValue, width: 260)))
        #expect(roomy != (await pixels(valueAlone, width: 260)))
    }
}
