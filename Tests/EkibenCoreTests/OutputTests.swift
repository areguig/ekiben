import Foundation
import Testing
@testable import EkibenCore

@Suite struct OutputTests {
    func parse(_ text: String) -> Result<Output, SchemaErrors> { Output.parse(Data(text.utf8)) }

    @Test func readsAFullOutput() throws {
        let out = try parse("""
            {"v":1,"status":"busy","state":"Generating","value":28.364,"unit":"tok/s","spark":[1,2,3],"progress":0.5,
             "rows":[{"label":"Context","value":50836}],"tiles":[{"label":"RAM","value":"23.8 GB"}],"gauges":[{"label":"CPU","value":0.34,"status":"ok"}],"pin":"28 tok/s"}
            """).get()
        #expect(out.status == .busy)
        #expect(out.value == "28.4")
        #expect(out.rows == [Row(label: "Context", value: "50836")])
        #expect(out.tiles == [Row(label: "RAM", value: "23.8 GB")])
        #expect(out.gauges?.first?.value == 0.34)
        #expect(out.pinText == "28 tok/s")
    }

    @Test func listsEveryProblemWithItsPath() {
        guard case let .failure(errors) = parse(#"{"v":2,"status":"green","colour":"red","progress":3,"rows":[{"value":1}]}"#) else {
            Issue.record("expected errors"); return
        }
        #expect(errors.problems.contains { $0.hasPrefix("$.v:") })
        #expect(errors.problems.contains { $0.hasPrefix("$.status:") })
        #expect(errors.problems.contains { $0.hasPrefix("$.colour: unknown field") })
        #expect(errors.problems.contains { $0.hasPrefix("$.progress:") })
        #expect(errors.problems.contains { $0.hasPrefix("$.rows[0].label") })
    }

    @Test func rejectsTextAndEmptyOutput() {
        guard case let .failure(text) = parse("Temperature: 61C") else { Issue.record("expected an error"); return }
        #expect(text.problems.first?.contains("not JSON") == true)
        guard case let .failure(empty) = parse("  \n") else { Issue.record("expected an error"); return }
        #expect(empty.problems.first?.contains("empty") == true)
    }

    @Test func rejectsBooleansAsNumbers() {
        guard case .failure = parse(#"{"v":1,"value":true}"#) else { Issue.record("a bool is not a value"); return }
    }

    @Test func formatsNumbers() {
        #expect(Output.format(3) == "3")
        #expect(Output.format(28.364) == "28.4")
        #expect(Output.format(123.6) == "124")
    }

    @Test func pinTextFallsBackToValueAndUnit() {
        var out = Output()
        #expect(out.pinText == nil)
        out.value = "61"; out.unit = "°C"
        #expect(out.pinText == "61 °C")
        out.unit = "%"
        #expect(out.pinText == "61%")
        out.unit = "% used"
        #expect(out.pinText == "61% used")
    }
}
