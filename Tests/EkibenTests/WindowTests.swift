import AppKit
@testable import Ekiben
import Testing

@Suite struct WindowTests {
    let screen = NSRect(x: 0, y: 0, width: 1500, height: 900)

    @Test func aWindowOnScreenStaysPut() {
        let frame = NSRect(x: 100, y: 100, width: 900, height: 600)
        #expect(Windows.onScreen(frame, in: screen) == frame)
    }

    @Test func aWindowWidenedPastTheEdgeSlidesBack() {
        let frame = NSRect(x: 700, y: 100, width: 1300, height: 600)
        #expect(Windows.onScreen(frame, in: screen) == NSRect(x: 200, y: 100, width: 1300, height: 600))
    }

    @Test func aWindowWiderThanTheScreenNarrowsToIt() {
        let frame = NSRect(x: 300, y: -50, width: 1800, height: 1000)
        #expect(Windows.onScreen(frame, in: screen) == screen)
    }
}
