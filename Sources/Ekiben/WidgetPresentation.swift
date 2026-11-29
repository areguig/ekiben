import EkibenCore

/// One precedence for every glance surface. Pausing suppresses attention, not historical detail.
/// Warnings and errors remain actionable when their data is stale; other stale data is not called fine or running.
struct WidgetPresentation {
    enum Kind: Equatable {
        case needsYou(CardAlert)
        case running, fine, outOfDate, paused, waiting
    }

    let kind: Kind

    nonisolated init(sample: Sample?, paused: Bool = false, stale: Bool = false) {
        if paused { kind = .paused }
        else if let alert = CardAlert(sample) { kind = .needsYou(alert) }
        else if stale { kind = .outOfDate }
        else if case let .output(out)? = sample { kind = out.status == .busy ? .running : .fine }
        else { kind = .waiting }
    }

    nonisolated var alert: CardAlert? {
        if case let .needsYou(alert) = kind { alert } else { nil }
    }
}
