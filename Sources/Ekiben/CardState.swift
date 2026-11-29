import EkibenCore
import Foundation
import Observation

/// One card's share of the engine state. Cards read only their own, and `update` sets only what changed, so a sample
/// for one widget redraws that card, not every card on the page.
@MainActor @Observable
final class CardState {
    let id: String
    private(set) var widget: Widget
    private(set) var sample: Sample?
    private(set) var refreshing = false
    /// The last valid sample's time, for staleness and the card's age.
    private(set) var lastSuccess: Date?
    /// The last data that came through, shown dimmed after a failure.
    private(set) var lastGood: Output?
    /// A short note after an action ("Stop failed …").
    var note: String?

    init(_ widget: Widget) {
        id = widget.id
        self.widget = widget
    }

    /// A preview's card: the given sample, with the times the engine has for the widget's id.
    init(_ widget: Widget, sample: Sample?, times state: Engine.State) {
        id = widget.id
        self.widget = widget
        self.sample = sample
        lastSuccess = state.lastSuccess[widget.id]
        lastGood = state.lastGood[widget.id]
    }

    func update(_ widget: Widget, from state: Engine.State) {
        if self.widget != widget { self.widget = widget }
        let sample = state.samples[id]
        if self.sample != sample { self.sample = sample }
        let refreshing = state.refreshing.contains(id)
        if self.refreshing != refreshing { self.refreshing = refreshing }
        let lastSuccess = state.lastSuccess[id]
        if self.lastSuccess != lastSuccess { self.lastSuccess = lastSuccess }
        let lastGood = state.lastGood[id]
        if self.lastGood != lastGood { self.lastGood = lastGood }
    }

    func isStale(at date: Date) -> Bool { Engine.State.isStale(widget, lastSuccess: lastSuccess, at: date) }
}
