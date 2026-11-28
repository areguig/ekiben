import AppKit
import EkibenCore
import SwiftUI

/// What scripts, jobs and agents reported: newest first, unread in bold. Report text is shown as plain text and
/// never runs anything; a link opens only when clicked.
struct InboxView: View {
    let model: AppModel
    /// The item to bring into view, from a notification.
    var focus: UUID?
    @State private var older: [InboxItem] = []
    @State private var cursor: String?
    @State private var loadedOlder = false

    private var items: [InboxItem] {
        let recent = model.state.inbox
        let seen = Set(recent.map(\.id))
        return recent + older.filter { !seen.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if items.isEmpty {
                ContentUnavailableView {
                    Label("Nothing Reported Yet", systemImage: "tray")
                } description: {
                    Text("Scripts and agents can report here when a job finishes or fails:\n`ekiben-cli report --json -` or the MCP tool `report`.")
                }
            } else {
                ScrollViewReader { proxy in
                    List {
                        ForEach(items) { item in
                            InboxRow(model: model, item: item).id(item.id)
                        }
                        if cursor != nil || (!loadedOlder && model.state.inbox.count >= 50) {
                            Button("Show Older") { Task { await loadOlder() } }
                                .buttonStyle(.link)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .onAppear { if let focus { proxy.scrollTo(focus, anchor: .center) } }
                    .onChange(of: focus) { _, id in if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } } }
                }
            }
            if let problem = model.state.inboxProblem { ProblemLine(text: problem).padding(10) }
        }
        .toolbar {
            Button("Mark All as Read", systemImage: "checkmark.circle") { model.markAllRead() }
                .disabled(model.state.unreadCount == 0)
        }
    }

    /// The panel state holds the newest page; older pages load on request.
    private func loadOlder() async {
        var start = cursor
        if !loadedOlder {
            loadedOlder = true
            start = await model.loadInboxPage(cursor: nil)?.nextCursor
        }
        guard let start, let page = await model.loadInboxPage(cursor: start) else { cursor = nil; return }
        older += page.items
        cursor = page.nextCursor
    }
}

/// One report: severity, title, who sent it and when, the text, and an optional link.
struct InboxRow: View {
    let model: AppModel
    let item: InboxItem
    @State private var expanded = false

    private var unread: Bool { item.readAt == nil }
    private var report: InboxReport { item.report }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: report.severity.symbol)
                .foregroundStyle(report.severity.color)
                .font(.title3)
                .frame(width: 22)
                .accessibilityLabel(report.severity.name)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(report.title).fontWeight(unread ? .semibold : .regular).lineLimit(2)
                    Spacer(minLength: 8)
                    Text(item.receivedAt, format: .relative(presentation: .named))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        .help(item.receivedAt.formatted(date: .abbreviated, time: .standard))
                }
                if let source = report.source ?? report.widgetID.flatMap({ id in model.widgets.first { $0.id == id }?.title }) {
                    Text(source).font(.caption).foregroundStyle(.secondary)
                }
                if let body = report.body, !body.isEmpty {
                    Text(body).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                        .lineLimit(expanded ? nil : 3)
                        .onTapGesture { expanded.toggle() }
                }
                if let link = report.link, let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased()) {
                    Button("Open \(url.host() ?? "Link")", systemImage: "arrow.up.right.square") { NSWorkspace.shared.open(url) }
                        .buttonStyle(.link).font(.callout)
                        .help(link)
                }
            }
            if unread {
                Circle().fill(Color.accentColor).frame(width: 7, height: 7).padding(.top, 6)
                    .accessibilityLabel("Unread")
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture { if unread { model.markRead(item) } }
        .contextMenu {
            if unread { Button("Mark as Read", systemImage: "checkmark") { model.markRead(item) } }
            Button("Copy", systemImage: "doc.on.doc") {
                model.copy([report.title, report.body, report.link].compactMap { $0 }.joined(separator: "\n"))
            }
            Divider()
            Button("Remove", systemImage: "trash", role: .destructive) { model.removeInboxItem(item) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Mark as Read") { model.markRead(item) }
        .accessibilityAction(named: "Remove") { model.removeInboxItem(item) }
    }
}

extension InboxSeverity {
    var symbol: String {
        switch self {
        case .info: "info.circle.fill"
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "xmark.octagon.fill"
        }
    }

    var color: Color {
        switch self {
        case .info: .blue
        case .success: .green
        case .warning: .orange
        case .error: .red
        }
    }

    var name: String {
        switch self {
        case .info: "Info"
        case .success: "Done"
        case .warning: "Warning"
        case .error: "Failed"
        }
    }
}
