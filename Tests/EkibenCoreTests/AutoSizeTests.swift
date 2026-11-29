import Foundation
import Testing
@testable import EkibenCore

@Suite struct AutoSizeTests {
    /// Every character 5 pt wide, so widths are easy to reason about.
    let measure: (String) -> Double = { Double($0.count) * 5 }
    /// A half cell with room for 100 pt of row: 100 + padding.
    let half = 100 + AutoSize.cardPadding

    func rows(_ rows: [Row]) -> Output {
        var out = Output()
        out.value = "1"
        out.rows = rows
        return out
    }

    func row(_ label: Int, _ value: Int) -> Output {
        rows([Row(label: String(repeating: "a", count: label), value: String(repeating: "b", count: value))])
    }

    /// label + value + gap must fit the half cell less its padding: 40 + 48 = 88 pt of text and a 12 pt gap fit 100 pt.
    @Test func aRowFitsWhenLabelValueAndGapFitTheHalfCell() {
        #expect(AutoSize.fitsHalf(row(8, 9), halfWidth: half - 3, measure: measure))
        #expect(!AutoSize.fitsHalf(row(8, 9), halfWidth: half - 4, measure: measure))
    }

    /// One side growing past the room takes the row, whichever side it is.
    @Test func aLongerLabelOrValueTakesTheRow() {
        #expect(AutoSize.fitsHalf(row(9, 8), halfWidth: half, measure: measure))   // 85 + 12
        #expect(!AutoSize.fitsHalf(row(10, 8), halfWidth: half, measure: measure)) // label 5 pt longer: 102
        #expect(AutoSize.fitsHalf(row(8, 9), halfWidth: half, measure: measure))   // 85 + 12
        #expect(!AutoSize.fitsHalf(row(8, 10), halfWidth: half, measure: measure)) // value 5 pt longer: 102
    }

    @Test func aStatusMarkCountsWithItsValue() {
        let plain = rows([Row(label: "aaaa", value: "bbbb")]) // 40 + 12
        #expect(AutoSize.fitsHalf(plain, halfWidth: 52 + AutoSize.cardPadding, measure: measure))
        let marked = rows([Row(label: "aaaa", value: "bbbb", status: .warn)])
        #expect(!AutoSize.fitsHalf(marked, halfWidth: 52 + AutoSize.cardPadding, measure: measure))
        #expect(AutoSize.fitsHalf(marked, halfWidth: 63 + AutoSize.cardPadding, measure: measure))
    }

    @Test func gaugeLabelsMustFitUnderTheirRing() {
        var out = Output()
        out.gauges = [Gauge(label: String(repeating: "a", count: 9), value: 0.5), Gauge(label: "b", value: 0.5)]
        // Two rings share 100 pt less 8 pt of spacing: 46 pt each.
        #expect(AutoSize.fitsHalf(out, halfWidth: half, measure: measure))
        out.gauges![0].label = String(repeating: "a", count: 10)
        #expect(!AutoSize.fitsHalf(out, halfWidth: half, measure: measure))
    }

    @Test func countsAndRichPartsTakeTheRow() {
        let short = Row(label: "a", value: "1")
        #expect(AutoSize.fitsHalf(rows(Array(repeating: short, count: 3)), halfWidth: half, measure: measure))
        #expect(!AutoSize.fitsHalf(rows(Array(repeating: short, count: 4)), halfWidth: half, measure: measure))
        var gauges = Output()
        gauges.gauges = Array(repeating: Gauge(label: "a", value: 0.1), count: 2)
        #expect(AutoSize.fitsHalf(gauges, halfWidth: half, measure: measure))
        gauges.gauges!.append(Gauge(label: "a", value: 0.1))
        #expect(!AutoSize.fitsHalf(gauges, halfWidth: half, measure: measure))
        for edit in [{ (o: inout Output) in o.tiles = [short] }, { $0.subtitle = "s" }, { $0.progress = 0.5 }] {
            var out = Output()
            edit(&out)
            #expect(!AutoSize.fitsHalf(out, halfWidth: half, measure: measure))
        }
        var single = Output()
        single.value = "17"; single.state = "Ready"; single.spark = [1, 2]
        #expect(AutoSize.fitsHalf(single, halfWidth: half, measure: measure))
    }

    /// Without a measurer the rule counts characters: label ≤ 12, value ≤ 18, both ≤ 28.
    @Test func withoutMeasuringItCountsCharacters() {
        func fits(_ label: Int, _ value: Int) -> Bool {
            AutoSize.fitsHalf(rows([Row(label: String(repeating: "a", count: label), value: String(repeating: "b", count: value))]),
                              halfWidth: nil, measure: nil)
        }
        #expect(fits(12, 16) && !fits(13, 10))
        #expect(fits(10, 18) && !fits(9, 19))
        #expect(fits(12, 16) && !fits(12, 17))
    }

    @Test func sizeIsStoredAndItsWordsAreChecked() throws {
        let widget = try JSONDecoder().decode(Widget.self, from: Data(#"{"id":"a","title":"A","size":"small","source":{"type":"push"}}"#.utf8))
        #expect(widget.size == .small)
        let plain = try JSONDecoder().decode(Widget.self, from: Data(#"{"id":"a","title":"A","source":{"type":"push"}}"#.utf8))
        #expect(plain.size == nil)
        #expect(!String(decoding: try JSONEncoder().encode(plain), as: UTF8.self).contains("size"))
        #expect(Choices.allowed("size") == ["auto", "small", "wide"])
        do {
            _ = try JSONDecoder().decode(Widget.self, from: Data(#"{"id":"a","title":"A","size":"big","source":{"type":"push"}}"#.utf8))
            Issue.record("big is not a size")
        } catch {
            #expect(WidgetStore.describe(error) == #"size: "big" is not allowed; one of auto, small, wide"#)
        }
        #expect(Guide.reference.contains("size (auto, small, wide"))
    }
}
