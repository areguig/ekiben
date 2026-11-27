import Foundation
import Testing
@testable import EkibenCore

@Suite struct WidgetTests {
    @Test func roundTripsEverySourceType() throws {
        let sources: [Source] = [.command(argv: ["/bin/echo", "x"], timeout: 3), .http(url: "http://127.0.0.1:1/x", map: ["value": "$.a"]),
                                 .push, .system(metric: "cpu"), .openai(url: "http://localhost:8080")]
        for source in sources {
            let widget = Widget(id: "w", title: "W", source: source)
            let back = try JSONDecoder().decode(Widget.self, from: JSONEncoder().encode(widget))
            #expect(back == widget)
        }
    }

    @Test func unknownSourceTypeIsExplained() {
        let json = #"{"id":"w","title":"W","source":{"type":"ftp"}}"#
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Widget.self, from: Data(json.utf8)) }
    }

    @Test func validatesFields() {
        let bad = Widget(id: "Bad Id", title: "", every: 1, source: .command(argv: [], timeout: 99),
                         actions: [Action(id: "a", label: "", command: []), Action(id: "a", label: "x", command: ["/bin/ls"])])
        let problems = bad.problems().joined(separator: "\n")
        for field in ["id:", "title:", "every:", "source.command:", "source.timeout:", "actions[0].label", "actions[0].command", "actions[1].id"] {
            #expect(problems.contains(field), "\(field) should be reported")
        }
    }

    @Test(arguments: ["http://127.0.0.1:8001", "http://localhost/x", "https://box.tail1234.ts.net/api", "http://100.101.2.3:9000",
                      "http://studio.local:80"])
    func allowsLocalAndTailnetURLs(_ url: String) {
        #expect(Widget.urlProblems(url, at: "u").isEmpty)
    }

    @Test(arguments: ["https://example.com", "http://100.200.1.1", "ftp://127.0.0.1", "not a url"])
    func refusesOtherURLs(_ url: String) {
        #expect(!Widget.urlProblems(url, at: "u").isEmpty)
    }

    @Test func intervalIsClamped() {
        #expect(Widget(id: "w", title: "W", source: .push).interval == 10)
        #expect(Widget(id: "w", title: "W", every: 0.1, source: .push).interval == 2)
    }
}
