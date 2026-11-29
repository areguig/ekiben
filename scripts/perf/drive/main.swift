// Usage: drive <pid> list | open | scroll <seconds> | close
import AppKit
import CoreGraphics

let args = CommandLine.arguments
let pid = Int32(args[1])!
func windows() -> [(layer: Int, bounds: CGRect, name: String)] {
    let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
    return info.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == pid }.map {
        let b = $0[kCGWindowBounds as String] as! [String: CGFloat]
        return ($0[kCGWindowLayer as String] as! Int, CGRect(x: b["X"]!, y: b["Y"]!, width: b["Width"]!, height: b["Height"]!),
                $0[kCGWindowName as String] as? String ?? "")
    }
}
func click(_ p: CGPoint) {
    for t in [CGEventType.leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!.post(tap: .cghidEventTap)
        usleep(30_000)
    }
}
func panel() -> CGRect? { windows().filter { $0.bounds.height > 100 && $0.layer > 0 }.map(\.bounds).first }
/// The main window: the biggest normal-level window.
func mainWindow() -> CGRect? { windows().filter { $0.layer == 0 && $0.bounds.height > 300 }.map(\.bounds).max { $0.width < $1.width } }
func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? { var v: CFTypeRef?; AXUIElementCopyAttributeValue(e, name as CFString, &v); return v }
func find(_ e: AXUIElement, depth: Int = 0, _ match: (AXUIElement) -> Bool) -> AXUIElement? {
    if match(e) { return e }
    guard depth < 40, let kids = attr(e, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
    for k in kids { if let f = find(k, depth: depth + 1, match) { return f } }
    return nil
}
func label(_ e: AXUIElement) -> String { [kAXTitleAttribute, kAXDescriptionAttribute].compactMap { attr(e, $0) as? String }.joined(separator: "|") }
func scroll(_ dy: Int32, phase: Int64) {
    let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0)!
    e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
    e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
    e.post(tap: .cghidEventTap)
}
switch args[2] {
case "list": for w in windows() { print(w) }
case "open":
    print("trusted", AXIsProcessTrusted())
    let app = AXUIElementCreateApplication(pid)
    var bar: CFTypeRef?
    for _ in 0..<40 where bar == nil {
        if AXUIElementCopyAttributeValue(app, "AXExtrasMenuBar" as CFString, &bar) != .success { usleep(500_000) }
    }
    var kids: CFTypeRef?
    if let bar { AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &kids) }
    let items = (kids as? [AXUIElement]) ?? []
    print("items", items.count)
    // The panel's item is the first (pins come after it).
    if panel() == nil, let first = items.first { print("press", AXUIElementPerformAction(first, kAXPressAction as CFString).rawValue) }
    usleep(500_000); print(panel().map { "panel \($0)" } ?? "no panel")
case "window":
    let app = AXUIElementCreateApplication(pid)
    if mainWindow() == nil {
        guard let p = panel() else { print("no panel"); exit(1) }
        let saved = CGEvent(source: nil)!.location
        click(CGPoint(x: p.maxX - 27, y: p.minY + 27))   // the header's "…" button
        CGWarpMouseCursorPosition(saved)
        usleep(500_000)
        // An open menu selects by typing: "Open E" then Return.
        func key(_ code: CGKeyCode, _ text: String? = nil) {
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
                if let text { let u = Array(text.utf16); e.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u) }
                e.post(tap: .cghidEventTap); usleep(20_000)
            }
        }
        for ch in "Open E" { key(0, String(ch)) }
        key(36)
        usleep(1_200_000)
    }
    print(mainWindow().map { "window \($0)" } ?? "no window")
case "click":
    // click <dx> <dy>: a click at that offset from the main window's top-left corner.
    guard let w = mainWindow() else { print("no window"); exit(1) }
    let saved = CGEvent(source: nil)!.location
    click(CGPoint(x: w.minX + Double(args[3])!, y: w.minY + Double(args[4])!))
    CGWarpMouseCursorPosition(saved)
    usleep(600_000); print("window \(mainWindow()!)")
case "scroll", "wscroll":
    guard let p = args[2] == "scroll" ? panel() : mainWindow() else { print("no target"); exit(1) }
    let saved = CGEvent(source: nil)!.location
    let seconds = Double(args.count > 3 ? args[3] : "10")!
    // In the window, the dashboard is right of the sidebar (and left of an inspector).
    let center = args[2] == "scroll" ? CGPoint(x: p.midX, y: p.midY) : CGPoint(x: p.minX + 260 + (p.width - 260) * 0.35, y: p.midY)
    CGWarpMouseCursorPosition(center)
    let start = Date()
    var down = true
    while Date().timeIntervalSince(start) < seconds {
        // One trackpad gesture: ~0.6 s of 120 Hz deltas, then the other way.
        scroll(0, phase: 1)
        for i in 0..<72 {
            let mag = Int32(4 + (i < 36 ? i / 3 : (71 - i) / 3))
            scroll(down ? -mag : mag, phase: 2)
            usleep(8_333)
        }
        scroll(0, phase: 4)
        usleep(150_000)
        down.toggle()
    }
    CGWarpMouseCursorPosition(saved)
case "close":
    let src = CGEventSource(stateID: .hidSystemState)
    for d in [true, false] { CGEvent(keyboardEventSource: src, virtualKey: 53, keyDown: d)!.postToPid(pid) }
default: break
}
