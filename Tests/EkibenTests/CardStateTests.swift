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
        await model.engine.suspend()
    }

    @Test func aRemovedWidgetsCardIsDropped() async throws {
        let paths = Paths(root: FileManager.default.temporaryDirectory.appending(path: "ekiben-cards-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try paths.create()
        let a = Widget(id: "a", title: "A", source: .push)
        try WidgetStore(folder: paths.widgets).save(a)
        let model = AppModel(paths: paths, serve: false)
        for _ in 0..<200 where model.widgets.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        let card = model.card(a)
        var state = model.state
        state.widgets = []
        model.apply(state)
        #expect(model.widgets.isEmpty)
        #expect(model.card(a) !== card)
        await model.engine.suspend()
    }
}
