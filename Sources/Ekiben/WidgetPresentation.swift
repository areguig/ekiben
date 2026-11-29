import EkibenCore

/// One precedence for every glance surface. Pausing suppresses attention, not historical detail.
/// Allowed warnings/errors remain actionable when stale. Quieted source statuses are never called fine.
struct WidgetPresentation {
    enum Kind: Equatable {
        case needsYou(CardAlert)
        case running, fine, quiet, outOfDate, paused, waiting
    }

    let kind: Kind

    nonisolated init(sample: Sample?, paused: Bool = false, stale: Bool = false, alerts: AlertLevel = .all) {
        if paused { kind = .paused }
        else if let alert = CardAlert(sample, alerts: alerts) { kind = .needsYou(alert) }
        else if stale { kind = .outOfDate }
        else if case let .output(out)? = sample {
            kind = out.status == .warn || out.status == .error ? .quiet : out.status == .busy ? .running : .fine
        }
        else { kind = .waiting }
    }

    nonisolated var alert: CardAlert? {
        if case let .needsYou(alert) = kind { alert } else { nil }
    }
}
