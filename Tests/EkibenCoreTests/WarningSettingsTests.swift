import Foundation
import Testing
@testable import EkibenCore

struct WarningSettingsTests {
    @Test func oldWidgetsStayQuietAndAgentsCanOptIntoWarnings() throws {
        let old = try JSONDecoder().decode(Widget.self, from: Data(#"{"id":"job","title":"Job","source":{"type":"push"}}"#.utf8))
        #expect(old.showWarnings != true)
        var widget = old
        widget.showWarnings = true
        #expect(try JSONDecoder().decode(Widget.self, from: JSONEncoder().encode(widget)).showWarnings == true)
        let sample = Sample.output(Output())
        let report = RunReport(widget: widget, startedAt: Date(), sample: sample, approval: .notRequired, shortened: ["Shortened the state"])
        widget.showWarnings = false
        #expect(report.copyText().contains("Warning: Shortened the state"))
    }
}
