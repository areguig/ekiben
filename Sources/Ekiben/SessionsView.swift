import EkibenCore
import SwiftUI

/// The Claude Code card's list: who waits for you, longest first, then what works or just finished. A row opens its session.
struct SessionsView: View {
    let list: SessionList
    var dimmed = false
    /// Nil in previews, where nothing opens.
    var open: ((AgentSession) -> Void)?
    @Environment(\.onScreen) private var onScreen

    /// Only these show how long they have been so.
    private var timed: Bool { list.items.contains { $0.phase == .waiting || $0.phase == .finished || $0.phase == .failed } }

    var body: some View {
        if !list.items.isEmpty || list.more != nil {
            // The list is equal from one look to the next, so its times need a clock of their own.
            TimelineView(CardClock(ticksFrom: onScreen && timed ? .distantPast : nil, staleAt: nil)) { context in
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(list.items) { SessionRow(session: $0, now: context.date, dimmed: dimmed, open: open) }
                    if let more = list.more {
                        Text(more).font(.caption).foregroundStyle(.secondary).padding(.top, list.items.isEmpty ? 0 : 4)
                    }
                }
            }
        }
    }
}

struct SessionRow: View {
    let session: AgentSession
    let now: Date
    var dimmed = false
    var open: ((AgentSession) -> Void)?
    @State private var hovering = false

    var body: some View {
        if let open {
            Button { open(session) } label: { row }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .help(session.question ?? "Open \(session.name)")
                .accessibilityLabel(Self.spoken(session, now: now))
                .accessibilityHint("Opens the session")
        } else {
            row.accessibilityElement(children: .ignore).accessibilityLabel(Self.spoken(session, now: now))
        }
    }

    private var row: some View {
        content
            .padding(.vertical, session.phase == .waiting ? 5 : 3)
            .contentShape(Rectangle())
            .background {
                // Wider than the row, so its text stays on the card's edge.
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.fill.tertiary)
                    .padding(.horizontal, -7).opacity(hovering ? 1 : 0)
            }
    }

    @ViewBuilder private var content: some View {
        if session.phase == .waiting {
            VStack(alignment: .leading, spacing: 2) {
                line(Text(session.name).font(.callout.weight(.semibold)), trailing: Self.time(session, now: now))
                HStack(spacing: 4) {
                    StatusDot(status: .warn, size: 6, dimmed: dimmed).accessibilityHidden(true)
                    Text(session.reason ?? "Needs an answer").layoutPriority(1)
                    Text("· \(session.folder)").foregroundStyle(.secondary).truncationMode(.middle)
                    Spacer(minLength: 8)
                    if open != nil { Text("Open").fontWeight(.medium).foregroundStyle(hovering ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)) }
                }
                .font(.caption).lineLimit(1)
                if let question = session.question {
                    Text(question).font(.callout).foregroundStyle(dimmed ? .secondary : .primary)
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                }
            }
        } else {
            HStack(spacing: 6) {
                if session.phase == .failed { StatusMark(status: .error).accessibilityHidden(true) }
                Text(session.name).font(.callout).foregroundStyle(session.phase == .working && !dimmed ? .primary : .secondary)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                Text(Self.detail(session, now: now)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            .lineLimit(1)
        }
    }

    private func line(_ name: Text, trailing: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            name.lineLimit(1).foregroundStyle(dimmed ? .secondary : .primary)
            Spacer(minLength: 0)
            Text(trailing).font(.caption).foregroundStyle(.secondary).monospacedDigit().fixedSize()
        }
    }

    /// "now", "4 min", and "4+ min" when it was already waiting at the first look; nothing until that says something.
    nonisolated static func time(_ session: AgentSession, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(session.since))
        if seconds < 60 { return session.exact ? "now" : "" }
        let parts = TimeText.span(session.since, now: now).split(separator: " ")
        return parts[0] + (session.exact ? " " : "+ ") + parts[1]
    }

    /// The end of a one-line row: "Finished 5 min ago", "Running · website".
    nonisolated static func detail(_ session: AgentSession, now: Date) -> String {
        guard session.phase == .finished || session.phase == .failed else {
            return (session.phase == .working ? "Running" : "Idle") + " · \(session.folder)"
        }
        let time = time(session, now: now)
        return (session.phase == .failed ? "Failed " : "Finished ") + (time == "now" ? "just now" : "\(time) ago")
    }

    nonisolated static func spoken(_ session: AgentSession, now: Date) -> String {
        let time = time(session, now: now)
        return switch session.phase {
        case .waiting: [session.name, session.reason ?? "Needs an answer", session.question ?? "", session.folder, time].filter { !$0.isEmpty }.joined(separator: ", ")
        case .working: "\(session.name), running, \(session.folder)"
        case .idle: "\(session.name), idle, \(session.folder)"
        case .finished, .failed: "\(session.name), \(detail(session, now: now)), \(session.folder)"
        }
    }
}
