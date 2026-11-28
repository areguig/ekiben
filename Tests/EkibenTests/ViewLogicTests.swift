import Foundation
import Testing
@testable import Ekiben

struct ViewLogicTests {
    @Test func argvSplitsQuotesWithoutAShell() throws {
        #expect(try Argv.split(#"agent --opt "two words" {prompt}"#) == ["agent", "--opt", "two words", "{prompt}"])
        #expect(try Argv.split(#"a 'it''s' b\ c "" $HOME"#) == ["a", "its", "b c", "", "$HOME"])
        #expect(throws: Argv.Problem.self) { try Argv.split(#"agent "open"#) }
    }

    @Test func argvJoinRoundTrips() throws {
        for argv in [["codex", "exec", "{prompt}"], ["agent", "two words", "it's", "", #"back\slash"#]] {
            #expect(try Argv.split(Argv.join(argv)) == argv)
        }
    }

    @Test func ageReadsNaturally() {
        let now = Date()
        #expect(Freshness.age(now, now: now) == "now")
        #expect(Freshness.age(now.addingTimeInterval(-42), now: now) == "42 s ago")
        #expect(Freshness.age(now.addingTimeInterval(-180), now: now) == "3 min ago")
        #expect(Freshness.age(now.addingTimeInterval(-7200), now: now) == "2 h ago")
    }

    @Test func refreshIntervalsReadNaturally() {
        #expect(RefreshPicker.text(5) == "5 s")
        #expect(RefreshPicker.text(120) == "2 min")
        #expect(RefreshPicker.text(3600) == "1 h")
    }
}
