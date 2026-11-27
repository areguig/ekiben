import EkibenCore
import SwiftUI

/// The coloured dot of a status.
struct StatusDot: View {
    let status: Status
    var size: CGFloat = 7

    var body: some View {
        Circle().fill(status.color).frame(width: size, height: size)
            .accessibilityLabel(Text(status.rawValue))
    }
}

/// Recent values as a line with a faint fill under it.
struct Sparkline: View {
    let values: [Double]
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            let points = Self.points(values, in: geometry.size)
            ZStack {
                Path { path in
                    guard let first = points.first, let last = points.last else { return }
                    path.move(to: CGPoint(x: first.x, y: geometry.size.height))
                    points.forEach { path.addLine(to: $0) }
                    path.addLine(to: CGPoint(x: last.x, y: geometry.size.height))
                    path.closeSubpath()
                }
                .fill(color.opacity(0.12))
                Path { path in
                    guard let first = points.first else { return }
                    path.move(to: first)
                    points.dropFirst().forEach { path.addLine(to: $0) }
                }
                .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }
        .accessibilityHidden(true)
    }

    static func points(_ values: [Double], in size: CGSize) -> [CGPoint] {
        guard values.count > 1, let low = values.min(), let high = values.max() else { return [] }
        let span = max(high - low, 1e-9)
        let step = size.width / CGFloat(values.count - 1)
        return values.enumerated().map { i, value in
            CGPoint(x: CGFloat(i) * step, y: 2 + (size.height - 4) * (1 - CGFloat((value - low) / span)))
        }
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
        .accessibilityValue(Text("\(Int(value * 100)) percent"))
    }
}

/// A ring with its percentage inside and the label below.
struct GaugeRing: View {
    let gauge: EkibenCore.Gauge

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                Circle().stroke(.fill.tertiary, lineWidth: 5)
                Circle().trim(from: 0, to: gauge.value)
                    .stroke((gauge.status ?? .ok).color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int((gauge.value * 100).rounded()))%")
                    .font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            .frame(width: 46, height: 46)
            Text(gauge.label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
