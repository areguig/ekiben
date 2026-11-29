import EkibenCore
import Foundation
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

    @Test func singleValuesAreHalfAndRichOrTroubledCardsAreFull() {
        #expect(CardWidth.of(widget, output { _ in }) == .half)
        #expect(CardWidth.of(widget, output { $0.spark = [1, 2, 3] }) == .half)
        #expect(CardWidth.of(widget, output { $0.state = "Ready"; $0.status = .ok }) == .half)
        #expect(CardWidth.of(widget, .waiting) == .half)
        #expect(CardWidth.of(widget, output { $0.progress = 0.5 }) == .full)
        #expect(CardWidth.of(widget, output { $0.gauges = [Gauge(label: "CPU", value: 0.2)] }) == .full)
        #expect(CardWidth.of(widget, output { $0.rows = [Row(label: "a", value: "b")] }) == .full)
        #expect(CardWidth.of(widget, output { $0.status = .busy }) == .full)
        #expect(CardWidth.of(widget, output { $0.status = .warn }) == .full)
        #expect(CardWidth.of(widget, .failed("x")) == .full)
        #expect(CardWidth.of(widget, .needsApproval(command: ["x"], changed: false)) == .full)
        var withActions = widget
        withActions.actions = [Action(id: "a", label: "Go", command: ["x"])]
        #expect(CardWidth.of(withActions, output { _ in }) == .full)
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

    @Test func compactCardsPutTheValueOnTheLineAndWordsFillTheValueSlotBeforeData() {
        #expect(HalfSlots(output { $0.value = "91" }, compact: true, paused: false).line == .compactValue)
        #expect(HalfSlots(.waiting, compact: false, paused: false) == HalfSlots(line: .age, value: .note("Waiting for its first update")))
        #expect(HalfSlots(nil, compact: false, paused: false).value == .note("Loading…"))
        #expect(HalfSlots(nil, compact: false, paused: true).value == .empty)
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
