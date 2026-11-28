import EkibenCore
import SwiftUI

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

    /// Said aloud and shown next to the colour, so status never depends on colour alone.
    var name: String {
        switch self {
        case .ok: "OK"
        case .warn: "Warning"
        case .error: "Error"
        case .busy: "Busy"
        case .muted: "Idle"
        }
    }

    /// A shape per status, for the menu bar and for anyone who can't tell the colours apart.
    var symbol: String {
        switch self {
        case .ok: "checkmark.circle.fill"
        case .warn: "exclamationmark.triangle.fill"
        case .error: "xmark.octagon.fill"
        case .busy: "circle.dotted.circle"
        case .muted: "circle"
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
    static let panelWidth: CGFloat = 372
    static let panelRadius: CGFloat = 16
    static let cardRadius: CGFloat = 12
    static let cardPadding: CGFloat = 12
    /// The panel scrolls past this height.
    static let panelMaxHeight: CGFloat = 640
}

/// The card surface: content, not chrome, so a quiet fill rather than glass. Works on the panel's material in light and dark.
struct CardBackground: ViewModifier {
    var highlighted = false
    /// The status colour of a card that needs you: a full tinted border (never a one-sided bar).
    var edge: Color?
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.cardFillsHeight) private var fillsHeight

    private var border: AnyShapeStyle {
        if highlighted { return AnyShapeStyle(Color.accentColor) }
        if let edge { return AnyShapeStyle(edge.opacity(0.6)) }
        return AnyShapeStyle(.separator.opacity(0.6))
    }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
        content
            .padding(Metrics.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
            .background(opaque ? AnyShapeStyle(.background) : AnyShapeStyle(.fill.quinary), in: shape)
            .overlay(shape.strokeBorder(border, lineWidth: highlighted ? 2 : edge == nil ? 1 : 1.5))
    }
}

extension View {
    func card(highlighted: Bool = false, edge: Color? = nil) -> some View { modifier(CardBackground(highlighted: highlighted, edge: edge)) }

    /// System buttons. On macOS 26 the bordered styles already take the Liquid Glass look, and stay legible on the
    /// panel's material where explicit glass would sit on glass. `prominent` for the one main action of a group.
    @ViewBuilder func systemButton(prominent: Bool = false) -> some View {
        if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
    }
}

/// An icon-only button for card and panel chrome: borderless, with a hover highlight and a real accessibility label.
struct IconButton: View {
    let title: String
    let symbol: String
    var tint: AnyShapeStyle = AnyShapeStyle(.secondary)
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(.fill.tertiary.opacity(hovering ? 1 : 0), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(title)
        .accessibilityLabel(title)
    }
}
