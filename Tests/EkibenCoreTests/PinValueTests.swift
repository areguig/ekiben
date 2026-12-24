import Foundation
import Testing
@testable import EkibenCore

struct PinValueTests {
    private var output: Output {
        var out = Output()
        out.value = "12"; out.unit = "% used"; out.state = "Ready"
        out.gauges = [Gauge(label: "CPU", value: 0.125), Gauge(label: "Copilot", value: 0.9, status: .warn)]
        out.rows = [Row(label: "Pipeline", value: "Failed", status: .error), Row(label: "Last run", value: "Yesterday")]
        out.tiles = [Row(label: "RAM", value: "4 GB")]
        return out
    }

    @Test func choicesUseTheMainValueAndEveryReportedLabel() {
        #expect(PinValues.labels(output) == ["Main value", "CPU", "Copilot", "Pipeline", "Last run", "RAM"])
        #expect(PinValues.resolve(output, showing: "Main value")?.text == "12% used")
        #expect(PinValues.resolve(output, showing: "CPU")?.text == "CPU 13%")
        #expect(PinValues.resolve(output, showing: "Last run")?.text == "Last run Yesterday")
        #expect(PinValues.resolve(output, showing: "RAM")?.text == "RAM 4 GB")
    }

    /// A choice the pin couldn't show isn't offered, and one made earlier falls back to Automatic.
    @Test(arguments: ["", "  ", String(repeating: " ", count: 25)])
    func aBlankValueIsNoChoice(blank: String) throws {
        let out = try Output.parse(Data(#"{"v":1,"value":"\#(blank)","unit":"%","state":"Down","pin":"\#(blank)","tiles":[{"label":"RAM","value":"4 GB"}]}"#.utf8)).get()
        #expect(PinValues.labels(out) == ["RAM"])
        #expect(PinValues.resolve(out, showing: "Main value")?.text == "Down" && PinValues.resolve(out)?.text == "Down")
    }

    @Test func automaticOrderIsScriptThenWorstNamedStatusThenValueThenState() {
        var out = output
        out.pin = "My script pin"
        #expect(PinValues.resolve(out)?.text == "My script pin")
        // Explicit choice wins even over the script's own text.
        #expect(PinValues.resolve(out, showing: "CPU")?.text == "CPU 13%")
        out.pin = nil
        #expect(PinValues.resolve(out)?.text == "Pipeline Failed")
        #expect(PinValues.resolve(out)?.status == .error)
        out.rows = nil
        #expect(PinValues.resolve(out)?.text == "Copilot 90%")
        out.gauges = nil
        #expect(PinValues.resolve(out)?.text == "12% used")
        out.value = nil
        #expect(PinValues.resolve(out)?.text == "Ready")
        out.state = nil
        #expect(PinValues.resolve(out) == nil)
    }

    @Test func absentLabelsFallbackAndEqualSeverityKeepsReportOrder() {
        var out = output
        #expect(PinValues.resolve(out, showing: "Removed") == PinValues.resolve(out))
        out.gauges?.append(Gauge(label: "Disk", value: 1, status: .error))
        #expect(PinValues.resolve(out)?.text == "Disk 100%") // Gauges precede rows at equal severity.
        out.rows = [Row(label: "CPU", value: "duplicate"), Row(label: "", value: "unlabelled")]
        #expect(PinValues.labels(out).filter { $0 == "CPU" }.count == 1)
        #expect(!PinValues.labels(out).contains(""))
        #expect(PinValues.resolve(out, showing: "CPU")?.text == "CPU 13%")
        out.gauges = nil; out.rows = nil
        out.tiles = [Row(label: "Build", value: "Failed", status: .error)]
        #expect(PinValues.resolve(out)?.text == "Build Failed")
    }

    @Test func pinsKeepTwentyFourCharactersWithoutDiscardingTheSelectedValue() {
        var out = output
        out.pin = String(repeating: "界", count: 30)
        let pin = PinValues.resolve(out)!.text
        #expect(pin.count == 24 && pin.hasSuffix("…"))
        out.rows = [Row(label: String(repeating: "Long", count: 10), value: "90%")]
        let label = out.rows![0].label
        let chosen = PinValues.resolve(out, showing: label)!.text
        #expect(chosen.count == 24 && chosen.hasSuffix(" 90%"))
        out.rows![0].value = String(repeating: "x", count: 50)
        #expect(PinValues.resolve(out, showing: label)?.text.count == 24)
    }

    @Test func widgetChoicePersistsAndOldDefinitionsUseAutomatic() throws {
        let old = try JSONDecoder().decode(Widget.self, from: Data(#"{"id":"job","title":"Job","source":{"type":"push"}}"#.utf8))
        #expect(old.pinShows == nil)
        var chosen = old
        chosen.pinShows = "Copilot"
        #expect(try JSONDecoder().decode(Widget.self, from: JSONEncoder().encode(chosen)) == chosen)
        chosen.pinShows = ""
        #expect(chosen.problems().contains { $0.hasPrefix("pinShows:") })
    }
}
