import EkibenCore
import SwiftUI

/// SwiftUI has a Widget too; in this app a widget is always an Ekiben widget.
typealias Widget = EkibenCore.Widget

/// The only place colours are chosen: widgets name a status or an accent, never a colour.
extension Status {
    var color: Color {
        switch self {
        case .ok: .green
        case .warn: .orange
        case .error: .red
        case .busy: .blue
        case .muted: .secondary
        }
    }
}

extension Accent {
    var color: Color {
        switch self {
        case .blue: .blue
        case .green: .green
        case .orange: .orange
        case .purple: .purple
        case .pink: .pink
        case .teal: .teal
        case .gray: .gray
        }
    }
}

extension Widget {
    var tint: Color { (accent ?? .blue).color }
}

enum Metrics {
    static let panelWidth: CGFloat = 360
    static let cardRadius: CGFloat = 12
    static let cardPadding: CGFloat = 12
}

/// The card surface: a quiet fill that works on the panel's material in light and dark mode.
struct CardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(Metrics.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.fill.quinary, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous).strokeBorder(.separator.opacity(0.5)))
    }
}

extension View {
    func card() -> some View { modifier(CardBackground()) }
}

/// A small quiet button that renders the same everywhere, including snapshots.
struct QuietButtonStyle: ButtonStyle {
    var prominent = false
    /// Share the row's width with the other buttons.
    var fill = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            .padding(.horizontal, 12)
            .frame(maxWidth: fill ? .infinity : nil, minHeight: 30)
            .foregroundStyle(prominent ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .background(prominent ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.fill.tertiary),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
    }
}

/// An icon-only button with a hover-free, compact hit area.
struct IconButtonStyle: ButtonStyle {
    /// A visible square behind the icon, for toolbar-like buttons.
    var filled = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .frame(width: filled ? 30 : 26, height: filled ? 30 : 26)
            .background(.fill.tertiary.opacity(filled || configuration.isPressed ? 1 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
    }
}
