import EkibenCore
import Testing
@testable import Ekiben

struct PinSelectionTests {
    @Test func selectedValuesDriveTheRealPinAndPreserveStaleAndPauseMarks() {
        var widget = Widget(id: "usage", title: "Usage", source: .push)
        var output = Output()
        output.value = "12"; output.unit = "%"; output.state = "Ready"; output.status = .ok
        output.gauges = [Gauge(label: "Copilot", value: 0.9, status: .warn)]
        let automatic = Pins.look(widget, .output(output))
        #expect(automatic.text == "Copilot 90%" && automatic.mark == Status.warn.symbol)
        #expect(automatic.said == "Warning", "A nested warning must not borrow the overall Ready state")
        widget.pinShows = PinValues.main
        #expect(Pins.look(widget, .output(output)).text == "12%")
        widget.pinShows = "Copilot"
        let stale = Pins.look(widget, .output(output), stale: true)
        #expect(stale.text == "Copilot 90%" && stale.dimmed && stale.mark == Status.warn.symbol)
        #expect(stale.said == "Warning, Stale")
        widget.paused = true
        let paused = Pins.look(widget, .output(output))
        #expect(paused.text == "Copilot 90%" && paused.dimmed && paused.mark == nil && paused.said == "Paused")
        widget.paused = false
        widget.pinShows = "No longer reported"
        #expect(Pins.look(widget, .output(output)) == automatic)
        output.pin = "Custom pin"
        #expect(Pins.look(widget, .output(output)).text == "Custom pin")
        widget.pinShows = "Copilot"
        #expect(Pins.look(widget, .output(output)).text == "Copilot 90%")
        #expect(output.compactText == "Custom pin", "The preference changes pins, not compact widget content")
    }
}
