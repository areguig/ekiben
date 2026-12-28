import Foundation
import Testing
@testable import EkibenCLI

@Suite struct NamedOptionsTests {
    @Test func parsesSeparateAndEqualsValues() throws {
        #expect(try EkibenCLI.namedOptions([]) == [:])
        #expect(try EkibenCLI.namedOptions(["--home", "/tmp/my data", "--port=7651"])
            == ["home": "/tmp/my data", "port": "7651"])
    }

    @Test func rejectsMalformedOptionsAndMissingValues() {
        for arguments in [["home"], ["--"], ["--=value"], ["--home"]] {
            #expect(throws: (any Error).self) { try EkibenCLI.namedOptions(arguments) }
        }
    }

    @Test func rejectsDuplicateOptions() {
        #expect(throws: (any Error).self) {
            try EkibenCLI.namedOptions(["--home", "/tmp/a", "--home=/tmp/b"])
        }
    }
}
