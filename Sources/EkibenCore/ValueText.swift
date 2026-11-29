import Foundation

/// Value/unit text shared by widgets, pins, charts and spoken descriptions.
public enum ValueText {
    public static func joined(_ value: String, unit: String?) -> String {
        guard let unit, !unit.isEmpty else { return value }
        return unit.hasPrefix("%") ? value + unit : "\(value) \(unit)"
    }

    /// A normalized 0…1 value, rounded once for both visual and spoken percentages.
    public static func percent(_ fraction: Double) -> Int { Int((fraction * 100).rounded()) }
}
