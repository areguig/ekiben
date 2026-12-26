import AppKit
import Testing
import EkibenCore
@testable import Ekiben

@MainActor
@Suite struct MenuBarIconTests {
    private func summary(_ samples: [Sample], alerts: AlertLevel = .all) -> Summary {
        Summary.make(samples.enumerated().map { .init(id: "\($0)", title: "Card", sample: $1, alerts: alerts) })
    }

    private func out(_ status: Status) -> Sample {
        var output = Output()
        output.status = status
        return .output(output)
    }

    @Test func theMostPressingThingDecidesTheIcon() {
        func icon(_ samples: [Sample], broken: Int = 0, unread: Int = 0) -> IconState { .of(summary(samples), broken: broken, unread: unread) }
        #expect(icon([]) == .calm)
        #expect(icon([out(.ok)]) == .calm)
        #expect(icon([out(.ok), out(.busy)]) == .busy)
        #expect(icon([out(.busy)], unread: 1) == .report)
        #expect(icon([out(.warn)], unread: 1) == .needsYou)
        #expect(icon([.needsApproval(command: ["x"], changed: false)]) == .needsYou)
        #expect(icon([out(.ok)], broken: 1) == .needsYou)
        #expect(icon([out(.warn), .failed("timed out")], broken: 1, unread: 1) == .failed)
    }

    @Test func quietedAndHiddenCardsFollowTheSummary() {
        #expect(IconState.of(summary([out(.warn)], alerts: .never), broken: 0, unread: 0) == .calm)
        let hidden = Summary.make([.init(id: "a", title: "A", sample: out(.warn), hidden: true)])
        #expect(IconState.of(hidden, broken: 0, unread: 0) == .needsYou)
    }

    @Test func movesOnlyWhenWelcomeAndVisible() {
        #expect(IconAnimator.allowed(setting: true, reduceMotion: false, lowPower: false, visible: true))
        #expect(!IconAnimator.allowed(setting: false, reduceMotion: false, lowPower: false, visible: true))
        #expect(!IconAnimator.allowed(setting: true, reduceMotion: true, lowPower: false, visible: true))
        #expect(!IconAnimator.allowed(setting: true, reduceMotion: false, lowPower: true, visible: true))
        #expect(!IconAnimator.allowed(setting: true, reduceMotion: false, lowPower: false, visible: false))
    }

    private func still(_ words: String) -> NSImage {
        let image = TileGlyph.image(.busy)
        image.accessibilityDescription = words
        return image
    }

    /// Turned off mid-movement with the state unchanged, by the setting or with new words arriving: it stops at once on
    /// the latest still image.
    @Test func movementStopsWhenItIsNoLongerWelcome() {
        let button = NSButton(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
        // From macOS 27 a button draws its image in a view of its own, which must stay.
        let own = NSView()
        button.addSubview(own)
        func moving() -> NSView? { button.subviews.first { $0 is IconAnimator.Stage } }
        let animator = IconAnimator(), first = still("1 working"), second = still("2 working"), third = still("3 working")
        animator.update(to: .busy, from: .calm, image: first, on: button, allowed: true)
        #expect(animator.isPlaying && moving() != nil && button.image !== first)
        animator.update(to: .busy, from: .busy, image: second, on: button, allowed: true)
        #expect(animator.isPlaying, "new words don't cut it short")
        animator.settle()
        #expect(!animator.isPlaying && moving() == nil && button.image === second)

        animator.update(to: .calm, from: .busy, image: first, on: button, allowed: true)
        #expect(animator.isPlaying)
        animator.update(to: .calm, from: .calm, image: third, on: button, allowed: false)
        #expect(!animator.isPlaying && moving() == nil && button.image === third)
        animator.settle()
        #expect(button.image === third && own.superview === button, "nothing to settle")
    }

    /// Only the switch changes: the presenter notices by itself and stops, with the same state and words.
    @Test func switchingTheAnimationOffStopsTheOneInProgress() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = Paths(root: root)
        try paths.create()
        let model = AppModel(paths: paths, serve: false)
        // Nothing else may publish: another change would make the presenter look again.
        await model.engine.suspend()
        try await Task.sleep(for: .milliseconds(200))
        let presenter = Presenter(model: model, surroundings: { true })
        defer { NSStatusBar.system.removeStatusItem(presenter.item) }
        // Turns of the main actor, not time: the movement can't have ended by itself.
        func settle(until done: () -> Bool) async { for _ in 0..<1000 where !done() { await Task.yield() } }

        var state = model.state
        state.widgets = [Widget(id: "job", title: "Job", source: .push)]
        state.samples = ["job": out(.busy)]
        model.apply(state)
        await settle { presenter.animator.isPlaying }
        let button = try #require(presenter.item.button), before = model.glance
        #expect(presenter.animator.isPlaying && before.icon == .busy)
        let subviews = button.subviews.count, blank = button.image

        var settings = model.settings
        settings.animateIcon = false
        model.settings = settings
        await settle { !presenter.animator.isPlaying }
        #expect(!presenter.animator.isPlaying)
        #expect(model.glance == before)
        #expect(button.subviews.count == subviews - 1 && button.image !== blank)
        #expect(button.image?.tiffRepresentation == TileGlyph.image(.busy).tiffRepresentation)
        #expect(button.image?.accessibilityDescription?.hasSuffix("1 running") == true)
    }

    /// A window can be visible with its item hidden, off the screen or behind the notch. Going busy there shows the still
    /// image and leaves the long movement for the next time it can be seen.
    @Test func anUnseenIconKeepsItsLongMovement() {
        let screen = NSRect(x: 0, y: 0, width: 1500, height: 1000)
        func seen(_ x: CGFloat, item: Bool = true, window: Bool = true) -> Bool {
            Presenter.isSeen(NSRect(x: x, y: 976, width: 24, height: 24), on: screen, notch: 650...850, itemVisible: item, windowVisible: window)
        }
        #expect(seen(1200) && seen(600))
        #expect(!seen(1200, item: false) && !seen(1200, window: false) && !seen(740) && !seen(-60) && !seen(1600))

        let button = NSButton(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
        let animator = IconAnimator(), image = still("Working")
        animator.update(to: .busy, from: .calm, image: image, on: button, allowed: seen(740))
        #expect(!animator.isPlaying && animator.lastRound == nil && button.image === image)
        animator.update(to: .busy, from: .calm, image: image, on: button, allowed: seen(1200))
        #expect(animator.isPlaying && animator.lastRound != nil)
    }

    /// Tiles slide one at a time into free space: they never overlap, and the round trip ends where it began.
    @Test func tilesNeverOverlapOnTheWay() {
        #expect(TileGlyph.turns.count == 17 && TileGlyph.turns.first == TileGlyph.turns.last)
        for (index, step) in TileGlyph.turns.enumerated() {
            let next = TileGlyph.turns[min(index + 1, 16)]
            #expect(index == 16 || zip(step, next).filter { $0 != $1 }.count == 1)
            for i in 0..<3 {
                // The room a tile sweeps through on its way to the next step.
                let swept = step[i].rect.union(next[i].rect)
                for j in 0..<3 where j != i { #expect(!swept.intersects(step[j].rect)) }
            }
            if index % 4 == 0 { #expect(step.map(\.rect).reduce(CGRect.null) { $0.union($1) } == CGRect(x: 2.5, y: 3, width: 15.5, height: 13.5)) }
        }
    }

    @Test func everyMovementStartsAndEndsOnTheStillPictures() {
        let states: [IconState] = [.calm, .busy, .report, .needsYou, .failed]
        for old in states { for new in states where new != old {
            for round in [true, false] {
                let path = TileGlyph.path(from: old, to: new, round: round)
                #expect(path.count >= 2 && path.first == TileGlyph.tiles(old) && path.last == TileGlyph.tiles(new))
            }
        } }
    }

    @Test func aWidgetThatKeepsGoingBusyTakesTheShortTurn() {
        let start = ContinuousClock.now
        #expect(IconAnimator.goesRound(since: nil, now: start))
        #expect(!IconAnimator.goesRound(since: start, now: start + .seconds(299)))
        #expect(IconAnimator.goesRound(since: start, now: start + .seconds(300)))
        #expect(TileGlyph.path(from: .calm, to: .busy, round: false).count == 5)
    }

    /// The still picture tells every state apart by shape alone, for other displays and anyone who can't see the colours.
    @Test func everyStateHasItsOwnShape() throws {
        let states: [IconState] = [.calm, .busy, .report, .needsYou, .failed]
        let shapes = try states.map { state -> [Bool] in
            let image = TileGlyph.image(state)
            #expect(image.isTemplate == (state.color == nil))
            #expect(image.size == TileGlyph.size)
            let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 40, bitsPerSample: 8, samplesPerPixel: 4,
                                                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            image.draw(in: NSRect(x: 0, y: 0, width: 40, height: 40))
            NSGraphicsContext.restoreGraphicsState()
            // Nothing is cut off at the edges.
            for i in 0..<40 {
                for (x, y) in [(0, i), (39, i), (i, 0), (i, 39)] { #expect((rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) < 0.5) }
            }
            return (0..<40).flatMap { y in (0..<40).map { x in (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 } }
        }
        for (i, a) in shapes.enumerated() {
            #expect(a.contains(true))
            for b in shapes[(i + 1)...] { #expect(zip(a, b).filter { $0 != $1 }.count > 20) }
        }
    }
}
