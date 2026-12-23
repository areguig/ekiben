import AppKit
import EkibenCore
import SwiftUI

/// What scripts, jobs and agents reported: newest first, unread in bold. Report text is shown as plain text and
/// never runs anything; a link opens only when clicked.
struct InboxView: View {
    let model: AppModel
    /// The item to bring into view, from a notification.
    var focus: UUID?
    /// Older pages, beyond the newest ones the app keeps live. Reloaded after every change so they never go stale.
    @State private var older: [InboxItem] = []
    @State private var olderPages = 0
    @State private var more = false
    @State private var loading = false
    @State private var missing: UUID?
    @State private var failure: String?
    @State private var loader: Task<Void, Never>?
    @State private var wanted = 0
    @State private var stale = false

    private var items: [InboxItem] {
        var seen = Set<UUID>()
        return (model.state.inbox + older).filter { seen.insert($0.id).inserted }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let missing, missing == focus {
                Label("That report was removed.", systemImage: "questionmark.circle")
                    .font(.callout).foregroundStyle(.secondary).padding(10)
            }
            if items.isEmpty {
                ContentUnavailableView {
                    Label("Nothing Reported Yet", systemImage: "tray")
                } description: {
                    Text("When a script, a scheduled job or an agent finishes something, it can leave a note here, like “Backup finished” or “Build failed”.")
                } actions: {
                    Link("How to Send a Report…", destination: URL(string: "https://github.com/areguig/ekiben/blob/main/docs/REFERENCE.md#inbox")!)
                }
            } else {
                ScrollViewReader { proxy in
                    List {
                        ForEach(items) { item in
                            InboxRow(model: model, item: item, highlighted: item.id == focus) { change in
                                Task { await apply(change, to: item) }
                            }
                            .id(item.id)
                        }
                        if more || (olderPages == 0 && model.state.inbox.count >= 50) {
                            Button(loading ? "Loading…" : "Show Older") { Task { await loadOlder(pages: olderPages + 1) } }
                                .buttonStyle(.link)
                                .disabled(loading)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .task(id: focus) {
                        guard let focus else { return }
                        await reveal(focus)
                        withAnimation { proxy.scrollTo(focus, anchor: .center) }
                    }
                }
            }
            if let problem = failure ?? model.state.inboxProblem { ProblemLine(text: problem).padding(10) }
        }
        .toolbar {
            Button("Mark All as Read", systemImage: "checkmark.circle") { Task { await apply(.markAllRead, to: nil) } }
                .disabled(model.state.unreadCount == 0)
        }
    }

    enum Change { case markRead, remove, markAllRead }

    /// Changes go straight to the engine and are awaited, so the older pages can be reloaded right after.
    private func apply(_ change: Change, to item: InboxItem?) async {
        failure = nil
        do {
            switch change {
            case .markRead: if let item { try await model.engine.markRead(item.id) }
            case .remove: if let item { try await model.engine.removeInboxItem(item.id) }
            case .markAllRead: try await model.engine.markAllRead()
            }
        } catch {
            failure = error.localizedDescription
        }
        await refreshOlder()
    }

    /// Loads the pages after the newest one, from the start, so changes and removals show. A request made while a
    /// load runs waits for it, then loads again with the larger page count, so no change is ever skipped.
    private func loadOlder(pages: Int) async {
        wanted = max(wanted, pages)
        if let running = loader {
            // The running load rereads `wanted` and `stale` before it ends, so it usually covers this request too;
            // if it had already finished its last check, load again.
            await running.value
            if loader == running { loader = nil; loading = false }
            if stale || (more && olderPages < wanted) { await loadOlder(pages: wanted) }
            return
        }
        let task = Task { @MainActor in
            repeat {
                stale = false
                let target = wanted
                var cursor = await model.loadInboxPage(cursor: nil)?.nextCursor
                var loaded: [InboxItem] = []
                var count = 0
                while count < target, let start = cursor, let page = await model.loadInboxPage(cursor: start) {
                    loaded += page.items
                    cursor = page.nextCursor
                    count += 1
                }
                older = loaded
                olderPages = count
                more = cursor != nil
            } while stale || (more && olderPages < wanted)
        }
        loader = task
        loading = true
        await task.value
        if loader == task { loader = nil; loading = false }
    }

    /// Asks for a fresh load even if one is running: its result may predate the change.
    private func refreshOlder() async {
        guard olderPages > 0 || loader != nil else { return }
        stale = true
        await loadOlder(pages: max(olderPages, wanted))
    }

    /// A notification can point at a report older than the newest page: load pages until it shows, or say it's gone.
    private func reveal(_ id: UUID) async {
        var pages = olderPages
        while !items.contains(where: { $0.id == id }), pages < 25 {
            let before = older.count
            pages += 1
            await loadOlder(pages: pages)
            if !more && older.count == before { break }
        }
        missing = items.contains { $0.id == id } ? nil : id
    }
}

/// One report: severity, title, who sent it and when, the text, and an optional link.
struct InboxRow: View {
    let model: AppModel
    let item: InboxItem
    var highlighted = false
    let change: (InboxView.Change) -> Void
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
                    TimelineView(.periodic(from: .now, by: 5)) { context in
                        Text(TimeText.ago(item.receivedAt, now: context.date))
                    }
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
        .listRowBackground(highlighted ? Color.accentColor.opacity(0.12) : nil)
        .contentShape(Rectangle())
        .onTapGesture { if unread { change(.markRead) } }
        .contextMenu {
            if unread { Button("Mark as Read", systemImage: "checkmark") { change(.markRead) } }
            Button("Copy", systemImage: "doc.on.doc") {
                model.copy([report.title, report.body, report.link].compactMap { $0 }.joined(separator: "\n"))
            }
            Divider()
            Button("Remove", systemImage: "trash", role: .destructive) { change(.remove) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Mark as Read") { change(.markRead) }
        .accessibilityAction(named: "Remove") { change(.remove) }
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
