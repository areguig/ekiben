import EkibenCore
import SwiftUI

/// The coloured dot of a status.
/// `dimmed`: on data that isn't live, only warnings and errors keep their colour.
struct StatusDot: View {
    let status: Status
    var size: CGFloat = 7
    var dimmed = false

    var body: some View {
        Circle().fill(OutputView.keepsColour(status, dimmed: dimmed) ? status.color : Color.secondary).frame(width: size, height: size)
            .accessibilityLabel(Text(status.name))
    }
}

/// The mark before a row's value: a symbol for warnings and errors, a dot while busy, nothing when fine or idle.
struct StatusMark: View {
    let status: Status
    var dimmed = false

    var body: some View {
        switch status {
        case .warn, .error:
            Image(systemName: status.symbol).imageScale(.small).foregroundStyle(status.color).accessibilityLabel(status.name)
        case .busy:
            StatusDot(status: status, size: 6, dimmed: dimmed)
        case .ok, .muted:
            EmptyView()
        }
    }
}

/// Recent values as a line with a faint fill under it. Hovering shows the value under the pointer.
struct Sparkline: View {
    let values: [Double]
    let color: Color
    var unit: String?
    @State private var hover: Int?

    var body: some View {
        GeometryReader { geometry in
            let points = Self.points(values, in: geometry.size)
            ZStack(alignment: .topLeading) {
                Path { path in
                    guard let first = points.first, let last = points.last else { return }
                    path.move(to: CGPoint(x: first.x, y: geometry.size.height))
                    points.forEach { path.addLine(to: $0) }
                    path.addLine(to: CGPoint(x: last.x, y: geometry.size.height))
                    path.closeSubpath()
                }
                .fill(LinearGradient(colors: [color.opacity(0.22), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                Path { path in
                    guard let first = points.first else { return }
                    path.move(to: first)
                    points.dropFirst().forEach { path.addLine(to: $0) }
                }
                .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                if let hover, points.indices.contains(hover) {
                    let point = points[hover]
                    Path { $0.move(to: CGPoint(x: point.x, y: 0)); $0.addLine(to: CGPoint(x: point.x, y: geometry.size.height)) }
                        .stroke(.secondary.opacity(0.5), lineWidth: 1)
                    Circle().fill(color).frame(width: 6, height: 6).position(point)
                    Text(Self.format(values[hover], unit: unit))
                        .font(.caption2.weight(.semibold)).monospacedDigit()
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(.regularMaterial, in: Capsule())
                        .fixedSize()
                        .position(x: min(max(point.x, 24), geometry.size.width - 24), y: -8)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case let .active(location):
                    let step = geometry.size.width / CGFloat(max(values.count - 1, 1))
                    hover = min(max(Int((location.x / step).rounded()), 0), values.count - 1)
                case .ended:
                    hover = nil
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Trend")
        .accessibilityValue(Text(Self.summary(values, unit: unit)))
    }

    static func points(_ values: [Double], in size: CGSize) -> [CGPoint] {
        guard values.count > 1, let low = values.min(), let high = values.max() else { return [] }
        let span = max(high - low, 1e-9)
        let step = size.width / CGFloat(values.count - 1)
        return values.enumerated().map { i, value in
            CGPoint(x: CGFloat(i) * step, y: 2 + (size.height - 4) * (1 - CGFloat((value - low) / span)))
        }
    }

    static func format(_ value: Double, unit: String?) -> String {
        let text = value.formatted(.number.precision(.fractionLength(0...1)))
        return unit.map { "\(text) \($0)" } ?? text
    }

    /// "from 38 to 42, low 38, high 44".
    static func summary(_ values: [Double], unit: String?) -> String {
        guard let first = values.first, let last = values.last, let low = values.min(), let high = values.max() else { return "" }
        return "from \(format(first, unit: unit)) to \(format(last, unit: unit)), low \(format(low, unit: unit)), high \(format(high, unit: unit))"
    }
}

/// A thin bar from 0 to 1.
struct ProgressBar: View {
    let value: Double
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.fill.tertiary)
                Capsule().fill(color).frame(width: max(4, geometry.size.width * value))
            }
        }
        .frame(height: 5)
        .accessibilityElement().accessibilityLabel("Progress").accessibilityValue(Text("\(Int(value * 100)) percent"))
    }
}

/// A ring with its percentage inside and the label below.
/// A gauge without a status is plain data: drawn in `neutral`, never as if the source had said OK.
struct GaugeRing: View {
    let gauge: EkibenCore.Gauge
    var neutral: Color = .accentColor
    var dimmed = false

    private var color: Color {
        guard let status = gauge.status, OutputView.keepsColour(status, dimmed: dimmed) else { return neutral }
        return status.color
    }

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                Circle().stroke(.fill.tertiary, lineWidth: 5)
                Circle().trim(from: 0, to: gauge.value)
                    .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int((gauge.value * 100).rounded()))%")
                    .font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            .frame(width: 46, height: 46)
            Text(gauge.label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(gauge.label))
        .accessibilityValue(Text(Self.spoken(gauge)))
    }

    /// "62 percent, Warning": the ring's colour said in words; nothing added when the source gave no status.
    nonisolated static func spoken(_ gauge: EkibenCore.Gauge) -> String {
        let percent = "\(Int((gauge.value * 100).rounded())) percent"
        return gauge.status.map { "\(percent), \($0.name)" } ?? percent
    }
}

/// Every time Ekiben shows in words, in one style: "now", "40 s", "3 min", "2 h", "1 d". Ages on cards, pins, the inbox
/// and details, refresh intervals and how long a run took all read the same.
enum TimeText {
    /// How long ago, whole units: "now", "40 s", "3 min", "2 h", "1 d".
    nonisolated static func span(_ date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 5 { return "now" }
        if seconds < 60 { return "\(Int(seconds)) s" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min" }
        if seconds < 86400 { return "\(Int(seconds / 3600)) h" }
        return "\(Int(seconds / 86400)) d"
    }

    /// "now", "40 s ago", "3 min ago", "2 h ago"; past a week, the date: "12 Nov".
    nonisolated static func ago(_ date: Date, now: Date) -> String {
        if now.timeIntervalSince(date) >= 7 * 86400 { return date.formatted(.dateTime.day().month(.abbreviated)) }
        let span = span(date, now: now)
        return span == "now" ? span : "\(span) ago"
    }

    /// Time to come: "now", "in 40 s", "in 3 min".
    nonisolated static func until(_ date: Date, now: Date) -> String {
        let span = span(now, now: date)
        return span == "now" ? span : "in \(span)"
    }

    /// A length of time, with a decimal where it helps: "5 s", "1.5 min", "4 h"; under a second, "120 ms".
    nonisolated static func interval(_ seconds: Double) -> String {
        func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...1))) }
        if seconds < 1 { return "\(Int((seconds * 1000).rounded())) ms" }
        if seconds < 60 { return "\(number(seconds)) s" }
        if seconds < 3600 { return "\(number(seconds / 60)) min" }
        if seconds < 86400 { return "\(number(seconds / 3600)) h" }
        return "\(number(seconds / 86400)) d"
    }
}
