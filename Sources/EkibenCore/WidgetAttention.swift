import Foundation

/// Only the owner decides which source-reported statuses ask for attention.
public enum AlertLevel: String, Codable, Sendable, CaseIterable {
    case all, errors, never
}

/// Shared by every attention surface, including notifications. Execution/approval problems are not source statuses.
public struct WidgetAttention: Equatable, Sendable {
    public enum Origin: Equatable, Sendable { case source, approval, execution, output }
    public let status: Status
    public let word: String
    public let origin: Origin

    public init?(_ sample: Sample?, alerts: AlertLevel = .all) {
        switch sample {
        case .needsApproval?: (status, word, origin) = (.warn, "Needs approval", .approval)
        case .failed?: (status, word, origin) = (.error, "Failed", .execution)
        case .schemaError?: (status, word, origin) = (.error, "Can't be read", .output)
        case let .output(out)? where out.status == .error && alerts != .never:
            (status, word, origin) = (.error, out.state?.nonBlank ?? "Error", .source)
        case let .output(out)? where out.status == .warn && alerts == .all:
            (status, word, origin) = (.warn, out.state?.nonBlank ?? "Warning", .source)
        default: return nil
        }
    }
}

public extension String {
    /// nil when there is nothing to read: schema v1 allows an empty state.
    var nonBlank: String? { allSatisfy(\.isWhitespace) ? nil : self }
}

public extension Widget {
    var alertLevel: AlertLevel { alerts ?? .all }
}
