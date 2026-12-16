import EkibenCore
import Foundation
import Observation
import Testing
@testable import Ekiben

/// A sample for one widget must redraw that card only: each card observes its own `CardState`, and the page observes
/// the widget list, which samples don't touch.
@MainActor struct CardStateTests {
    /// Calls `changed` when anything a card's body reads from `card` changes.
    private func watch(_ card: CardState, _ changed: @escaping @Sendable () -> Void) {
        withObservationTracking {
            _ = (card.widget, card.sample, card.refreshing, card.lastSuccess, card.lastGood, card.note)
        } onChange: { changed() }
    }

    private final class Flag: @unchecked Sendable { var on = false }

    @Test func aSampleForOneWidgetLeavesTheOtherCardsAndThePageAlone() async throws {
        let paths = Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-cards-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try paths.create()
        let a = Widget(id: "a", title: "A", source: .push), b = Widget(id: "b", title: "B", source: .push)
        try WidgetStore(folder: paths.widgets).save(a)
        try WidgetStore(folder: paths.widgets).save(b)
        let model = AppModel(paths: paths, serve: false)
        for _ in 0..<200 where model.widgets.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.widgets.map(\.id) == ["a", "b"])
        // The test feeds states by hand: stop the engine and let a publish already on its way land first,
        // or it can arrive after `apply` below and change card B.
        await model.engine.suspend()
        try await Task.sleep(for: .milliseconds(200))

        var state = model.state
        var out = Output(); out.value = "1"
        state.samples["a"] = .output(out); state.samples["b"] = .output(out)
        model.apply(state)
        let cardA = model.card(a), cardB = model.card(b)
        #expect(cardA.sample == .output(out) && cardB.sample == .output(out))

        let aChanged = Flag(), bChanged = Flag(), pageChanged = Flag()
        watch(cardA) { aChanged.on = true }
        watch(cardB) { bChanged.on = true }
        withObservationTracking { _ = (model.widgets, model.broken, model.unreadCount) } onChange: { pageChanged.on = true }

        out.value = "2"
        state.samples["a"] = .output(out)
        state.refreshing = ["a"]
        state.lastSuccess["a"] = Date()
        model.apply(state)
        #expect(aChanged.on)
        #expect(!bChanged.on)
        #expect(!pageChanged.on)
        #expect(cardA.sample == .output(out) && cardA.refreshing)
        // The same card object for as long as the widget exists, so a page redraw keeps every card's identity.
        #expect(model.card(a) === cardA)

        // An unchanged state changes nothing at all.
        aChanged.on = false
        watch(cardA) { aChanged.on = true }
        model.apply(state)
        #expect(!aChanged.on && !pageChanged.on)
    }

    @Test func aRemovedWidgetsCardIsDropped() async throws {
        let paths = Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-cards-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try paths.create()
        let a = Widget(id: "a", title: "A", source: .push)
        try WidgetStore(folder: paths.widgets).save(a)
        let model = AppModel(paths: paths, serve: false)
        for _ in 0..<200 where model.widgets.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        await model.engine.suspend()
        try await Task.sleep(for: .milliseconds(200))
        let card = model.card(a)
        var state = model.state
        state.widgets = []
        model.apply(state)
        #expect(model.widgets.isEmpty)
        #expect(model.card(a) !== card)
    }

    @Test func aCardWakesOnItsOwnOnlyWhenItsLookChangesWithTime() {
        let start = Date(timeIntervalSinceReferenceDate: 1000)
        func dates(_ clock: CardClock, _ count: Int = 4) -> [TimeInterval] {
            Array(clock.entries(from: start, mode: .normal).prefix(count)).map { $0.timeIntervalSince(start) }
        }
        // Fresh data with no age on show: once now, then once just after it goes stale, then every 5 s for its stamp.
        #expect(dates(CardClock(ticksFrom: nil, staleAt: start.addingTimeInterval(90))) == [0, 91, 96, 101])
        // No deadline (paused, pushed, no data yet): never again on its own.
        #expect(dates(CardClock(ticksFrom: nil, staleAt: nil)) == [0])
        // An age on show: every 5 s.
        #expect(dates(CardClock(ticksFrom: .distantPast, staleAt: nil)) == [0, 5, 10, 15])
        // A pushed card's age appears after a while: once now, then from then on.
        #expect(dates(CardClock(ticksFrom: start.addingTimeInterval(120), staleAt: nil)) == [0, 120, 125, 130])
        // Whichever comes first wakes it.
        #expect(dates(CardClock(ticksFrom: start.addingTimeInterval(120), staleAt: start.addingTimeInterval(30))) == [0, 31, 36, 41])
        // Already stale: every 5 s from now.
        #expect(dates(CardClock(ticksFrom: nil, staleAt: start.addingTimeInterval(-60))) == [0, 5, 10, 15])
        let widget = Widget(id: "w", title: "W", every: 60, source: .push)
        #expect(Engine.State.staleDate(widget, lastSuccess: start) == nil)
        var polled = widget; polled.source = .system(metric: "cpu")
        #expect(Engine.State.staleDate(polled, lastSuccess: start) == start.addingTimeInterval(180))
    }
}
