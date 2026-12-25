import AppKit
@testable import EkibenCore
import SnapshotTesting
import SwiftUI
import Testing
@testable import Ekiben

/// Renders a view the way the app shows it and, on CI, compares it with its reference image in __Snapshots__.
/// The references are CI's pictures: another macOS build draws text a pixel apart, in 2–3 % of the pixels,
/// more than a tolerance can absorb without missing a changed word. Elsewhere the views are only drawn,
/// which still runs their code. To update the references, take the images from a CI run's `snapshots`
/// artifact (`views/ViewSnapshots`). Window materials (the sidebar's) can't be captured this way and
/// come out blank: their code runs, their look isn't checked.
@MainActor
enum ViewSnapshot {
    static func image(_ view: some View, appearance: NSAppearance.Name) async -> NSImage {
        // The same words and times on every Mac, whatever its own language and time zone.
        let host = NSHostingView(rootView: view.environment(\.locale, Locale(identifier: "en_US"))
                                               .environment(\.timeZone, TimeZone(identifier: "UTC")!))
        host.frame.size = host.fittingSize
        // AppKit controls draw only in a window that is on screen.
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        // Grids and late-loading rows keep drawing for a moment: take the picture once two in a row agree.
        var rep = capture(host)
        for _ in 0..<20 {
            try? await Task.sleep(for: .milliseconds(150))
            let next = capture(host)
            if next.tiffRepresentation == rep.tiffRepresentation { break }
            rep = next
        }
        let size = host.bounds.size
        let image = NSImage(size: size)
        image.addRepresentation(rep)
        return image
    }

    /// The view drawn at 2×.
    private static func capture(_ host: NSView) -> NSBitmapImageRep {
        host.layoutSubtreeIfNeeded()
        let size = host.bounds.size
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep
    }

    /// The part of a view, in points, that differs between two pictures of it; null when they are the same.
    static func changed(from old: NSBitmapImageRep, to new: NSBitmapImageRep) throws -> CGRect {
        try #require(old.bytesPerRow == new.bytesPerRow && old.pixelsHigh == new.pixelsHigh)
        let before = try #require(old.bitmapData), after = try #require(new.bitmapData)
        let row = old.bytesPerRow, pixel = old.bitsPerPixel / 8
        var changed = CGRect.null
        for y in 0..<old.pixelsHigh where memcmp(before + y * row, after + y * row, old.pixelsWide * pixel) != 0 {
            for x in 0..<old.pixelsWide where memcmp(before + y * row + x * pixel, after + y * row + x * pixel, pixel) != 0 {
                changed = changed.union(CGRect(x: CGFloat(x) / 2, y: CGFloat(y) / 2, width: 0.5, height: 0.5)) // drawn at 2x
            }
        }
        return changed
    }

    /// Checks the view in light and dark against `name-light.png` and `name-dark.png`.
    /// On GitHub Actions, unless a workflow on another runner image than CI's, which drew the references, opts out.
    static let comparing = ProcessInfo.processInfo.environment["CI"] == "true"
        && ProcessInfo.processInfo.environment["EKIBEN_SKIP_SNAPSHOT_COMPARISON"] != "1"

    static func check(_ view: some View, named name: String,
                      fileID: StaticString = #fileID, file: StaticString = #filePath, testName: String = #function,
                      line: UInt = #line, column: UInt = #column) async {
        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let image = await image(view, appearance: appearance)
            guard comparing else { continue }
            assertSnapshot(of: image, as: .image, named: "\(name)-\(mode)",
                           fileID: fileID, file: file, testName: testName, line: line, column: column)
        }
    }
}

/// A model on a throwaway folder with one widget for each way a card can look, fed by hand: the engine is
/// stopped, nothing reads this Mac's own widgets, and no card shows a time, so every render is the same.
@MainActor
enum ViewFixture {
    static func model() async throws -> AppModel {
        // A fixed path on every Mac: the header and General show it. Tests in this suite run one at a time.
        let paths = Paths(root: URL(filePath: "/tmp/ekiben-snapshots"))
        try? FileManager.default.removeItem(at: paths.root)
        try paths.create()
        let widgets = cards.map(\.widget)
        for widget in widgets { try WidgetStore(folder: paths.widgets).save(widget) }
        // An agent no Mac has: cards offer Show File and Remove, never Ask Agent, whatever this Mac has installed.
        try Settings(agent: Agent(name: Agent.claude.name, command: ["ekiben-snapshots-no-agent"])).save(paths)
        // On the Agents page: Claude Code connected, Codex installed but not set up, the others not installed.
        let agents = try FakeAgents(paths: paths)
        try agents.connectClaude()
        // Keys from a Keychain service nothing writes to, so the Keys page shows its empty state on every Mac.
        let model = AppModel(paths: paths, serve: false, agentConnector: agents.connector { ["claude", "codex"].contains($0) },
                             credentials: CredentialStore(service: "app.ekiben.snapshots"), appVersion: "1.2.0")
        // The engine and the agent check resolve the login PATH first, which can take seconds on a cold machine.
        let deadline = ContinuousClock.now + .seconds(30)
        while model.widgets.count < widgets.count || model.agentAvailable == nil {
            guard ContinuousClock.now < deadline else { throw ModelNotReady() }
            try await Task.sleep(for: .milliseconds(10))
        }
        await model.engine.suspend()
        try await Task.sleep(for: .milliseconds(200))
        // Only what the fixture says: no run the engine made before it stopped, no real time.
        var state = model.state
        state.reports = [:]; state.updated = [:]; state.lastSuccess = [:]; state.nextRefresh = [:]; state.refreshing = []
        for card in cards {
            state.samples[card.widget.id] = card.sample
            state.reports[card.widget.id] = RunReport(widget: card.widget, startedAt: ranAt.addingTimeInterval(-1),
                                                      finishedAt: ranAt, sample: card.sample, approval: .notRequired)
            if case .output = card.sample { state.lastSuccess[card.widget.id] = ranAt }
        }
        state.lastGood["stale"] = cards.first { $0.widget.id == "stale" }.flatMap { if case let .output(o) = $0.sample { o } else { nil } }
        model.apply(state)
        return model
    }

    /// A first run: no widget, and Claude Code installed (it can be asked) or no agent at all.
    static func emptyModel(claude: Bool) async throws -> AppModel {
        let paths = Paths(root: URL(filePath: "/tmp/ekiben-snapshots"))
        try? FileManager.default.removeItem(at: paths.root)
        try paths.create()
        // A command every Mac has stands in for Claude Code's; nothing runs it.
        try Settings(agent: Agent(name: "Claude Code", command: [claude ? "/usr/bin/true" : "ekiben-snapshots-no-agent"])).save(paths)
        let agents = try FakeAgents(paths: paths)
        let model = AppModel(paths: paths, serve: false, agentConnector: agents.connector { claude && $0 == "claude" },
                             credentials: CredentialStore(service: "app.ekiben.snapshots"), appVersion: "1.2.0")
        let deadline = ContinuousClock.now + .seconds(30)
        while model.agentAvailable == nil {
            guard ContinuousClock.now < deadline else { throw ModelNotReady() }
            try await Task.sleep(for: .milliseconds(10))
        }
        await model.engine.suspend()
        try await Task.sleep(for: .milliseconds(200))
        return model
    }

    static var rings: Output {
        var out = Output()
        out.gauges = [Gauge(label: "CPU", value: 0.15), Gauge(label: "Memory", value: 0.49), Gauge(label: "Disk", value: 0.61)]
        return out
    }

    static var nextEvent: Output {
        var out = Output()
        out.status = .ok; out.state = "Design review at 14:00"; out.value = "3"; out.unit = "left today"
        return out
    }

    struct ModelNotReady: Error {}

    /// When every fixture card last ran: a fixed moment shown in UTC, over a week back, where a card's
    /// age turns into a date ("6 Nov") and stops following the clock.
    static let ranAt = Date(timeIntervalSince1970: 1_794_000_000)

    static var cards: [(widget: Widget, sample: Sample)] {
        func output(_ build: (inout Output) -> Void) -> Sample { var out = Output(); build(&out); return .output(out) }
        return [
            (Widget(id: "train", title: "RER B", icon: "tram.fill", accent: .orange, source: .push, order: 1),
             output { $0.status = .warn; $0.state = "Departs 9:06"; $0.value = "+12"; $0.unit = "min late" }),
            (Widget(id: "claude", title: "Claude", icon: "sparkles", accent: .purple, source: .push, order: 2),
             output { $0.status = .ok; $0.value = "27"; $0.unit = "%"; $0.progress = 0.27; $0.progressLabel = "5-hour window" }),
            (Widget(id: "parcel", title: "Parcel", icon: "shippingbox.fill", accent: .teal, source: .push, order: 3, size: .small),
             output { $0.status = .busy; $0.state = "Out for delivery" }),
            (Widget(id: "solar", title: "Solar", icon: "sun.max.fill", accent: .orange, source: .push, order: 4, size: .wide),
             output { $0.value = "3.4"; $0.unit = "kW"; $0.spark = Spark(values: [0.4, 1.2, 2.1, 2.9, 3.4, 3.1, 3.4]) }),
            (Widget(id: "deploys", title: "Deploys", icon: "arrow.up.circle", accent: .green, source: .push, order: 5),
             output { $0.rows = [Row(label: "api", value: "v2.4", status: .ok), Row(label: "web", value: "failed", status: .error)] }),
            (Widget(id: "rings", title: "Quota", icon: "gauge", accent: .blue, source: .push, order: 6),
             output { $0.gauges = [Gauge(label: "Day", value: 0.4), Gauge(label: "Week", value: 0.8, status: .warn)] }),
            (Widget(id: "broken", title: "Weather", icon: "cloud", accent: .gray, source: .push, order: 7),
             .failed("The server answered 503")),
            (Widget(id: "schema", title: "Script", icon: "terminal", accent: .gray, source: .push, order: 8),
             .schemaError(["$.v: missing; set \"v\": 1"])),
            (Widget(id: "approve", title: "Backup", icon: "externaldrive", accent: .blue,
                    source: .command(argv: ["/bin/sh", "backup.sh"], timeout: nil), order: 9),
             .needsApproval(command: ["/bin/sh", "backup.sh"], changed: false)),
            (Widget(id: "paused", title: "Paused", icon: "pause.circle", accent: .gray, source: .push, order: 10, paused: true),
             output { $0.value = "1" }),
        ]
    }
}

@MainActor @Suite(.serialized) struct ViewSnapshotTests {
    @Test func panel() async throws {
        let model = try await ViewFixture.model()
        await ViewSnapshot.check(PanelView(model: model).frame(width: 380).background(.background), named: "panel")
    }

    /// The main window on each page that shows only the fixture's data.
    @Test(arguments: [("widgets", Navigation.Destination.widgets), ("inbox", .inbox), ("add", .add(nil)), ("general", .general), ("keys", .keys)])
    func window(page: String, destination: Navigation.Destination) async throws {
        // With an agent to ask, Add Widget is complete at once; without, it looks for others after it opens, and the
        // picture could be taken before the answer.
        let model = page == "add" ? try await ViewFixture.emptyModel(claude: true) : try await ViewFixture.model()
        let nav = Navigation()
        nav.destination = destination
        await ViewSnapshot.check(MainView(model: model, nav: nav).frame(width: 1080, height: 700), named: page)
    }

    /// On a wide window the page stops at 1000 points, in the middle. Read off the summary's red box, which spans the page
    /// inside its 20-point margins. A Mac that always shows scroll bars gives the page what the bar leaves.
    @Test func widePage() async throws {
        let page = WidgetsPage(model: try await ViewFixture.model(), nav: Navigation()).frame(width: 1400, height: 600)
        let image = await ViewSnapshot.image(page, appearance: .aqua)
        let rep = try #require(image.representations.first as? NSBitmapImageRep)
        let red = (0..<rep.pixelsWide).filter { x in rep.colorAt(x: x, y: 120).map { $0.redComponent - $0.blueComponent > 0.02 } ?? false }
        let left = try #require(red.first) / 2, right = try #require(red.last) / 2 // drawn at 2x
        let bar = NSScroller.preferredScrollerStyle == .legacy ? Int(NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)) : 0
        #expect(abs(right - left - 960) <= 2 && abs(left + right - (1400 - bar)) <= 4, "drawn from \(left) to \(right) of \(rep.pixelsWide / 2) points")
    }

    /// Unsaved changes add one word to a card's header, wide or half, and move nothing else on the page.
    @Test(arguments: ["claude", "parcel"]) func editedIsOneWordInTheHeader(id: String) async throws {
        let model = try await ViewFixture.model(), nav = Navigation()
        func draw() async throws -> NSBitmapImageRep {
            let image = await ViewSnapshot.image(WidgetsPage(model: model, nav: nav).frame(width: 860, height: 560), appearance: .aqua)
            return try #require(image.representations.first as? NSBitmapImageRep)
        }
        let saved = try await draw()
        let widget = try #require(model.widgets.first { $0.id == id })
        nav.drafts[id] = EditorDraft(widget: widget, json: "")
        let changed = try ViewSnapshot.changed(from: saved, to: try await draw())
        #expect(!changed.isNull && changed.width <= 45 && changed.height <= 15, "changed \(changed)")
        #expect(WidgetCard.showsAge(edited: false, stale: false, paused: false) && !WidgetCard.showsAge(edited: true, stale: false, paused: false))
        #expect(WidgetCard.showsAge(edited: true, stale: true, paused: false) && WidgetCard.showsAge(edited: true, stale: false, paused: true))
    }

    /// Pointing at a graph changes nothing outside it, where a value or a title sits: under the value, and as the value.
    @Test(arguments: [true, false], [0, 2, 5]) func hoverStaysInsideTheGraph(underValue: Bool, point: Int) async throws {
        let height = underValue ? HalfSlots.lineHeight : HalfValue.height
        let spark = Spark(values: [3, 1, 4, 1, 5, 9], times: [0, 1, 2, 3, 4, 5].map { 1_794_000_000 + $0 * 3600 })
        func draw(_ hover: Int?) async throws -> NSBitmapImageRep {
            let graph = Sparkline(spark: spark, color: .orange, unit: "°C", hover: hover).frame(width: 90, height: height)
            let image = await ViewSnapshot.image(graph.padding(30).background(.background), appearance: .aqua)
            return try #require(image.representations.first as? NSBitmapImageRep)
        }
        let plain = try await draw(nil), hovered = try await draw(point)
        let changed = try ViewSnapshot.changed(from: plain, to: hovered)
        // The dot on the first or last point sticks out by its radius, 3 points.
        let inside = CGRect(x: 30, y: 30, width: 90, height: height).insetBy(dx: -3, dy: -1)
        #expect(inside.contains(changed), "changed \(changed), the graph is \(inside)")
        #expect(changed.width > 30, "the label is drawn")
    }

    /// The Claude Code card draws in every state. It shows ages, which follow the clock, so no reference image: a
    /// waiting session takes two lines, a working one takes one, and an empty list only the header.
    @Test func sessions() async throws {
        let model = try await ViewFixture.model()
        func height(_ phase: AgentSession.Phase?, asks: String? = nil, size: WidgetSize? = nil) async -> CGFloat {
            let list = phase.map { [AgentSession(id: "s", name: "Fix login", folder: "app", phase: $0, reason: "Has a question", question: asks, since: Date() - 300, pid: 1)] } ?? []
            let widget = Widget(id: "claude-code", title: "Claude Code", source: .claude, size: size)
            let card = WidgetCard(model: model, widget: widget, sample: .output(ClaudeSessions.card(list)), half: size == .small, shared: size == .small)
            return await ViewSnapshot.image(card.frame(width: size == .small ? 173 : 356), appearance: .aqua).size.height
        }
        let none = await height(nil), working = await height(.working), waiting = await height(.waiting)
        #expect(none < working && working < waiting)
        let asking = await height(.waiting, asks: "Should I push it?")
        let long = await height(.waiting, asks: String(repeating: "very long question ", count: 12)), longer = await height(.waiting, asks: String(repeating: "very long question ", count: 40))
        #expect(waiting < asking && asking < long && long == longer, "the question is on the card, three lines at most")
        for phase in [AgentSession.Phase.finished, .failed, .idle] {
            let other = await height(phase)
            #expect(other == working, "\(phase)")
        }
        let small = await height(.waiting, size: .small), smallNone = await height(nil, size: .small)
        #expect(small == smallNone, "a Small card keeps its height")
    }

    /// Past six cards the list folds to five and the way to open it; opened, a very long one scrolls in place.
    @Test func problemList() async {
        func height(_ count: Int, showsAll: Bool = false) async -> CGFloat {
            let summary = Summary.make((1...count).map { .init(id: "\($0)", title: "Card \($0)", sample: .failed("exit 1: no such file")) })
            return await ViewSnapshot.image(SummaryLine(summary: summary, jump: { _ in }, showsAll: showsAll).frame(width: 344), appearance: .aqua).size.height
        }
        let line = await height(2), six = await height(6), seven = await height(7), opened = await height(7, showsAll: true)
        #expect(line < six && six == seven && seven < opened)
        let ten = await height(10, showsAll: true), forty = await height(40, showsAll: true)
        #expect(ten == forty)
    }

    /// The list driven with the mouse: open it, go to a card it hid, fold it again.
    @Test func problemListControls() async throws {
        let summary = Summary.make((1...8).map { .init(id: "id-\($0)", title: "Card \($0)", sample: .failed("x")) })
        var jumps: [String] = []
        let host = NSHostingView(rootView: SummaryLine(summary: summary, jump: { jumps.append($0) }).frame(width: 344).fixedSize())
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        /// Clicks the middle of a line, counted from the top.
        func click(_ line: Int) async throws {
            window.setContentSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            let point = NSPoint(x: 60, y: host.bounds.height - (7 + SummaryLine.rowHeight * (CGFloat(line) + 0.5)))
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                window.sendEvent(try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        let folded = host.fittingSize.height
        try await click(1)
        #expect(jumps == ["id-2"])
        try await click(5)
        #expect(host.fittingSize.height == folded + 3 * SummaryLine.rowHeight, "\"and 3 more\" opens the list")
        try await click(6)
        #expect(jumps == ["id-2", "id-7"], "a card the folded list hid")
        try await click(8)
        #expect(host.fittingSize.height == folded, "\"Show fewer\" folds it")
        #expect(jumps.count == 2, "opening and folding go nowhere")
    }

    /// The first-run box: empty, then with This Mac and Calendar in their places. Claude Code has one only where
    /// it's installed.
    @Test(arguments: [true, false]) func firstBox(claude: Bool) async throws {
        let name = claude ? "claude" : "no-agent"
        let model = try await ViewFixture.emptyModel(claude: claude)
        await ViewSnapshot.check(PanelView(model: model).frame(width: 380).background(.background), named: name)
        #expect(model.packing)
        var state = model.state
        state.widgets = [Widget(id: "system", title: "This Mac", source: .push, order: 1, preset: "system"),
                         Widget(id: "calendar", title: "Calendar", icon: "calendar", source: .push, order: 2, preset: "calendar")]
        state.samples["system"] = .output(ViewFixture.rings)
        state.samples["calendar"] = .output(ViewFixture.nextEvent)
        var settings = model.settings; settings.packing = true; model.settings = settings
        model.apply(state)
        await ViewSnapshot.check(PanelView(model: model).frame(width: 380).background(.background), named: "\(name)-started")
        model.hidePlaces()
        #expect(!model.packing && Settings.load(model.engine.paths).packing == nil)
    }

    /// The Agents page, rendered on its own once every agent is checked, so no row is caught "Checking…".
    @Test func agents() async throws {
        let model = try await ViewFixture.model()
        let checks = AgentChecks(model: model)
        await checks.checkAll()
        #expect(checks.standing(.claude) == .connected(seen: false))
        #expect(checks.standing(.codex) == .notSetUp)
        #expect(checks.standing(.copilot) == .notInstalled)
        await ViewSnapshot.check(AgentsPage(model: model, nav: Navigation(), checks: checks).frame(width: 860, height: 700).background(.background),
                                 named: "agents")
    }

    /// A widget's edit and details panes, rendered on their own: in the window they sit on a material the
    /// snapshot can't capture. One card in trouble, one that is fine.
    @Test(arguments: ["broken", "deploys"], Navigation.Pane.allCases)
    func widgetPane(id: String, pane: Navigation.Pane) async throws {
        let model = try await ViewFixture.model()
        let nav = Navigation()
        nav.select(id, pane: pane)
        let view = Group {
            switch pane {
            case .edit: EditView(model: model, nav: nav, id: id)
            case .details: DetailsView(model: model, id: id)
            }
        }
        await ViewSnapshot.check(view.frame(width: 460, height: 700).background(.background), named: "\(id)-\(pane.rawValue)")
    }
}
