import EkibenCore
import SwiftUI

/// Widgets in sections by their `group`: ungrouped cards first, then each group in the order its first card comes.
struct WidgetSection: Identifiable {
    /// nil for cards without a group.
    let name: String?
    let widgets: [Widget]
    var id: String { name ?? "" }

    static func make(_ widgets: [Widget], hiding hidden: Set<String> = []) -> [WidgetSection] {
        var order: [String?] = []
        var members: [String: [Widget]] = [:]
        for widget in widgets {
            let name = widget.group?.trimmingCharacters(in: .whitespaces).nilIfEmpty
            if let name, hidden.contains(name) { continue }
            let key = name ?? ""
            if members[key] == nil { order.append(name) }
            members[key, default: []].append(widget)
        }
        return order.sorted { ($0 == nil ? 0 : 1) < ($1 == nil ? 0 : 1) }
            .map { WidgetSection(name: $0, widgets: members[$0 ?? ""] ?? []) }
    }

    static func names(_ widgets: [Widget]) -> [String] {
        make(widgets).compactMap(\.name)
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// Which groups are collapsed and which are hidden, remembered across launches. Display choices only: widget files
/// keep their group, and nothing here changes what runs.
@MainActor @Observable
final class GroupPrefs {
    static let shared = GroupPrefs()
    private let defaults = UserDefaults.standard

    var collapsed: Set<String> { didSet { defaults.set(Array(collapsed), forKey: "collapsedGroups") } }
    var hidden: Set<String> { didSet { defaults.set(Array(hidden), forKey: "hiddenGroups") } }

    private init() {
        collapsed = Set(defaults.stringArray(forKey: "collapsedGroups") ?? [])
        hidden = Set(defaults.stringArray(forKey: "hiddenGroups") ?? [])
    }

    func toggle(_ name: String) {
        if collapsed.contains(name) { collapsed.remove(name) } else { collapsed.insert(name) }
    }
}

/// A group's title row: collapses it on click and, while collapsed, shows a dot in the worst status of the cards that
/// need the user.
struct GroupHeader: View {
    let model: AppModel
    let section: WidgetSection
    let collapsed: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .rotationEffect(.degrees(collapsed ? 0 : 90))
                    .foregroundStyle(.secondary)
                Text(section.name ?? "").font(.subheadline.weight(.semibold))
                Text("\(section.widgets.count)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                if collapsed, let worst = Self.worst(section.widgets.compactMap(model.alert)) {
                    StatusDot(status: worst, size: 6).accessibilityLabel(worst == .error ? "A widget has a problem" : "A widget needs you")
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
        .padding(.top, 4)
        .accessibilityLabel("\(section.name ?? ""), \(section.widgets.count) widgets")
        .accessibilityValue(collapsed ? "Collapsed" : "Expanded")
        .accessibilityHint(collapsed ? "Shows its widgets" : "Hides its widgets")
    }

    nonisolated static func worst(_ alerts: [CardAlert]) -> Status? {
        alerts.contains { $0.status == .error } ? .error : alerts.first?.status
    }
}

/// Picks which groups the panel shows: all, or some of them (work only, home only…).
struct GroupFilterMenu: View {
    let model: AppModel
    @Bindable var prefs = GroupPrefs.shared

    var body: some View {
        let names = WidgetSection.names(model.widgets)
        if !names.isEmpty {
            Menu("Show Groups") {
                Button("All Groups") { prefs.hidden = [] }.disabled(prefs.hidden.isEmpty)
                Divider()
                ForEach(names, id: \.self) { name in
                    Toggle(name, isOn: Binding(
                        get: { !prefs.hidden.contains(name) },
                        set: { show in if show { prefs.hidden.remove(name) } else { prefs.hidden.insert(name) } }))
                }
            }
        }
    }
}
