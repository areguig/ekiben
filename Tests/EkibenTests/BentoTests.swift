import EkibenCore
import Foundation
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

    @Test func columnsFollowTheWidth() {
        #expect(Bento.columns(width: 344) == 1)
        #expect(Bento.columns(width: 344, minimum: 150) == 2)
        #expect(Bento.columns(width: 500) == 2)
        #expect(Bento.columns(width: 700) == 3)
        #expect(Bento.columns(width: 2000) == 3)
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
