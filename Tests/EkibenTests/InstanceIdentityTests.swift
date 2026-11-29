import Foundation
import Testing
@testable import Ekiben

struct InstanceIdentityTests {
    private let standard = URL(fileURLWithPath: "/private/tmp/owner-ekiben")

    @Test func productionDefaultIsUnmarkedButDebugAndOtherHomesAreNamed() {
        #expect(InstanceIdentity(root: standard, defaultRoot: standard, debug: false).marker == nil)
        let debug = InstanceIdentity(root: standard, defaultRoot: standard, debug: true)
        #expect(debug.marker == "DEV")
        #expect(debug.description.contains(standard.path))
        let custom = InstanceIdentity(root: standard.appending(path: "eval"), defaultRoot: standard, debug: false)
        #expect(custom.marker == "eval")
        #expect(custom.description.contains(custom.folder.path))
        let test = InstanceIdentity(root: custom.folder, defaultRoot: standard, debug: true)
        #expect(test.marker == "DEV eval")
    }

    @Test func snapshotsCarryNoInstanceLabel() {
        let snapshot = InstanceIdentity(root: standard.appending(path: "demo"), defaultRoot: standard, debug: true, labelled: false)
        #expect(snapshot.marker == nil)
        #expect(snapshot.panelLabel == nil)
    }
}
