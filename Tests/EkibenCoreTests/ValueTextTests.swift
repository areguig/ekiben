import Testing
@testable import EkibenCore

struct ValueTextTests {
    @Test func valuesAndUnitsUseOneJoiningRule() {
        #expect(ValueText.joined("63", unit: "% used") == "63% used")
        #expect(ValueText.joined("28", unit: "tok/s") == "28 tok/s")
        #expect(ValueText.joined("28", unit: "") == "28")
        #expect(ValueText.joined("28", unit: nil) == "28")
    }

    @Test func normalizedPercentagesRoundAtTheSameBoundary() {
        #expect(ValueText.percent(0.294) == 29)
        #expect(ValueText.percent(0.299) == 30)
        #expect(ValueText.percent(0) == 0)
        #expect(ValueText.percent(1) == 100)
    }
}
