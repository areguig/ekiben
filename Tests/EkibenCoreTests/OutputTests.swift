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

    /// Agents follow the guide literally: it must say what warn and error make Ekiben do, with the quota example,
    /// so a nearly full quota isn't reported as an outage (#36).
    @Test func guideSaysWhatEachStatusDoes() {
        let guide = Guide.reference.replacingOccurrences(of: "\n", with: " ")
        #expect(guide.contains("warn worth a look: the card keeps its size"))
        #expect(guide.contains("error blocked or broken, the user must act."))
        #expect(guide.contains("A nearly full quota (90% used, requests still succeed) is warn; an exhausted one (requests blocked) is error."))
        #expect(guide.contains("an actionable error (widget not paused, its alerts not set to never) takes the full row and is listed in the summary ahead of warnings."))
        #expect(guide.contains("a paused widget asks for none"))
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

    /// Only in fields of their own: a pin can point to a gauge by a label of one space.
    @Test func blankTextCountsAsNotSent() throws {
        let fields = ["state", "title", "subtitle", "unit", "icon", "pin", "progressLabel", "value"]
        for blank in ["", " \\t", String(repeating: " ", count: 200)] {
            let json = "{\"v\":1," + fields.map { "\"\($0)\":\"\(blank)\"" }.joined(separator: ",")
                + #","gauges":[{"label":" ","value":0.4}],"rows":[{"label":" ","value":" "}],"tiles":[{"label":"","value":"  "}]}"#
            let checked = try Output.check(Data(json.utf8)).get()
            let out = checked.output
            #expect(checked.shortened.isEmpty, "nothing was kept, so nothing was shortened")
            var expected = Output()
            expected.gauges = [Gauge(label: " ", value: 0.4)]
            expected.rows = [Row(label: " ", value: " ")]
            expected.tiles = [Row(label: "", value: "  ")]
            #expect(out == expected)
            #expect(PinValues.resolve(out, showing: " ")?.text == "  40%")
        }
    }

    @Test(arguments: ["…", " …"]) func anEllipsisIsTheSourcesOwnWord(text: String) throws {
        let out = try Output.parse(Data(#"{"v":1,"status":"error","state":"\#(text)","value":"\#(text)"}"#.utf8)).get()
        #expect(out.state == text && out.value == text)
        let home = try TempHome()
        StateStore(folder: home.paths.state).save("job", out)
        #expect(StateStore(folder: home.paths.state).load("job") == out)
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

    @Test func fitsOverLongTextAndListsAndSaysWhat() throws {
        let rows = (0..<15).map { #"{"label":"\#(String(repeating: "m", count: 50)) \#($0)","value":"x"}"# }.joined(separator: ",")
        let json = #"{"v":1,"title":"\#(String(repeating: "t", count: 70))","rows":[\#(rows)],"spark":[\#((0..<130).map(String.init).joined(separator: ","))]}"#
        let checked = try Output.check(Data(json.utf8)).get()
        #expect(checked.output.title?.count == 60 && checked.output.title?.hasSuffix("…") == true)
        #expect(checked.output.rows?.count == 12)
        #expect(checked.output.rows?.allSatisfy { $0.label.count == 40 } == true)
        #expect(checked.output.spark?.first == 10 && checked.output.spark?.count == 120, "spark keeps the newest")
        #expect(checked.shortened == ["Shortened the title to 60 characters; only the shortened text is kept", "Kept the last 120 of 130 spark values",
                                      "Kept the first 12 of 15 rows", "Shortened 12 row labels to 40 characters; only the shortened text is kept"])
    }

    @Test func sparkTakesTimedPointsAndWritesThemBackInTheSameShape() throws {
        let timed = try parse(#"{"v":1,"spark":[{"t":1796500000,"v":18.9},{"t":1796503600,"v":19.4}]}"#).get().spark
        #expect(timed?.values == [18.9, 19.4])
        #expect(timed?.times == [1_796_500_000, 1_796_503_600])
        #expect(timed?.time(at: 1) == Date(timeIntervalSince1970: 1_796_503_600))
        let plain = try parse(#"{"v":1,"spark":[1,2]}"#).get().spark
        #expect(plain?.times == nil && plain?.time(at: 0) == nil)
        for spark in [timed, plain] {
            let json = try JSONEncoder().encode(spark)
            #expect(try JSONDecoder().decode(Spark.self, from: json) == spark)
        }
        #expect(String(decoding: try JSONEncoder().encode(plain), as: UTF8.self) == "[1,2]", "plain lists stay plain")
    }

    @Test func timedSparkAcceptsUnixEpoch() throws {
        let spark = try #require(parse(#"{"v":1,"spark":[{"t":0,"v":18.9}]}"#).get().spark)
        #expect(spark.values == [18.9])
        #expect(spark.times == [0])
        #expect(spark.time(at: 0) == Date(timeIntervalSince1970: 0))
    }

    @Test func timedSparkKeepsTheNewestPointsWithTheirTimes() throws {
        let points = (0..<130).map { #"{"t":\#(1_796_500_000 + $0 * 60),"v":\#($0)}"# }.joined(separator: ",")
        let checked = try Output.check(Data(#"{"v":1,"spark":[\#(points)]}"#.utf8)).get()
        #expect(checked.output.spark?.count == 120)
        #expect(checked.output.spark?.first == 10)
        #expect(checked.output.spark?.times?.first == 1_796_500_600)
        #expect(checked.shortened == ["Kept the last 120 of 130 spark values"])
    }

    @Test func badSparkPointsSayWhatIsWrong() {
        let cases = [
            #"[1,{"t":1796500000,"v":2}]"#: "$.spark: must be a list of numbers, or of",
            #"[{"t":1796500000}]"#: "$.spark[0].v:",
            #"[{"v":1}]"#: "$.spark[0].t:",
            #"[{"t":-5,"v":1}]"#: "$.spark[0].t:",
            #"[{"t":"today","v":1}]"#: "$.spark[0].t:",
            #"[{"t":1796500000,"v":1,"unit":"C"}]"#: "$.spark[0].unit: unknown field",
            #"[{"t":1796503600,"v":1},{"t":1796500000,"v":2}]"#: "$.spark[1].t: times must not go back",
            #""x""#: "$.spark: must be a list",
        ]
        for (spark, expected) in cases {
            guard case let .failure(errors) = parse(#"{"v":1,"spark":\#(spark)}"#) else { Issue.record("\(spark) should fail"); continue }
            #expect(errors.problems.contains { $0.hasPrefix(expected) }, "\(spark): \(errors.problems)")
        }
    }

    @Test func structureIsStillAnError() {
        for bad in [#"{"v":1,"title":5}"#, #"{"title":"x"}"#, #"{"v":1,"status":"green"}"#, #"{"v":1,"rows":"x"}"#, "nope"] {
            guard case .failure = parse(bad) else { Issue.record("\(bad) should fail"); continue }
        }
    }

    /// The table is the reader's truth: every limit is applied exactly at its number, and the guide prints each one.
    @Test func everyLimitIsAppliedAndDocumented() throws {
        for limit in Limits.text {
            let long = String(repeating: "a", count: limit.max + 5)
            var object: [String: Any] = ["v": 1]
            let parts = limit.field.components(separatedBy: "[].")
            if parts.count == 2 {
                var item: [String: Any] = parts[0] == "gauges" ? ["label": "g", "value": 0.5] : ["label": "l", "value": "v"]
                item[parts[1]] = long
                object[parts[0]] = [item]
            } else { object[limit.field] = long }
            let checked = try Output.check(object).get()
            let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(checked.output)) as! [String: Any]
            let text = parts.count == 2 ? ((encoded[parts[0]] as! [[String: Any]])[0][parts[1]] as! String) : encoded[limit.field] as! String
            #expect(text.count == limit.max, "\(limit.field)")
            #expect(checked.shortened.count == 1, "\(limit.field)")
            #expect(Guide.reference.contains("\(limit.field) \(limit.max)"), "\(limit.field) missing from the guide")
        }
        for limit in Limits.lists where limit.field != "spark" {
            let item: [String: Any] = limit.field == "gauges" ? ["label": "g", "value": 0.5] : ["label": "l", "value": "v"]
            let checked = try Output.check(["v": 1, limit.field: Array(repeating: item, count: limit.max + 1)]).get()
            #expect(checked.shortened == ["Kept the first \(limit.max) of \(limit.max + 1) \(limit.field)"])
            #expect(Guide.reference.contains("\(limit.field) \(limit.max)"))
        }
        #expect(Guide.reference.contains("spark keeps its last \(Limits.list("spark"))"))
    }
}
