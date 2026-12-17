import AppKit
import EkibenCore
import SwiftUI

/// What happened the last time a card fetched its data: what ran, whether it was approved, how it ended and what it
/// printed. The place to look when a card fails, and a report to copy without its output or credentials.
struct DetailsView: View {
    let model: AppModel
    let id: String

    private var widget: Widget? { model.widgets.first { $0.id == id } }

    var body: some View {
        VStack(spacing: 0) {
            if let widget {
                Form {
                    shown(widget)
                    if let report = model.report(for: widget) {
                        run(report, widget: widget)
                        source(report)
                        output(report)
                    } else {
                        Section {
                            Text(widget.isPaused ? "Paused: nothing has run yet." : "Not fetched yet. The report appears after the first update.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .formStyle(.grouped)
                bar(widget)
            } else {
                ContentUnavailableView("This widget was removed", systemImage: "questionmark.square.dashed")
            }
        }
        .frame(minWidth: 480, minHeight: 420)
    }

    /// A Small card shows only its value and one line: the rest of it, and its buttons, are here.
    @ViewBuilder private func shown(_ widget: Widget) -> some View {
        if widget.size == .small, case let .output(out)? = model.state.sample(widget.id) {
            Section("Everything It Shows") {
                OutputView(output: out, tint: widget.tint)
                let actions = widget.shownActions(out)
                if !actions.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(actions) { action in Button(action.label) { model.tap(action, on: widget) } }
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    @ViewBuilder private func run(_ report: RunReport, widget: Widget) -> some View {
        Section("Last Attempt") {
            LabeledContent("Result") {
                Label(report.outcome.text, systemImage: report.outcome.status.symbol)
                    .foregroundStyle(report.outcome.status.color)
            }
            // A card waiting for approval or a push ran nothing: no reason to repeat, no time taken, no retry.
            if report.outcome.ran, let message = report.message, !message.isEmpty {
                Text(message).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            // Fitted, not refused: the card shows, and the script's author learns what to trim.
            if widget.showWarnings == true {
                ForEach(report.shortened, id: \.self) { note in
                    Label(note, systemImage: "scissors").font(.callout).foregroundStyle(.orange)
                }
            }
            LabeledContent(report.outcome.ran ? "Finished" : "Checked") {
                Text(report.finishedAt, format: .dateTime.day().month(.abbreviated).year().hour().minute().second())
            }
            if report.outcome.ran {
                LabeledContent("Took") { Text(TimeText.interval(report.duration)) }
            }
            if let code = report.exitCode { LabeledContent("Exit code") { Text("\(code)").monospacedDigit() } }
            LabeledContent("Last good data") {
                if let last = model.state.lastSuccess[widget.id] {
                    Text(last, format: .dateTime.day().month(.abbreviated).year().hour().minute())
                } else {
                    Text("Never").foregroundStyle(.secondary)
                }
            }
            if let failures = model.state.failures[widget.id], failures > 1 {
                LabeledContent("Failed in a row") { Text("\(failures) times").monospacedDigit() }
            }
            if report.outcome.ran, let next = model.state.nextRefresh[widget.id] {
                LabeledContent(report.outcome == .success ? "Next update" : "Next try") {
                    TimelineView(.periodic(from: .now, by: 1)) { context in Text(TimeText.until(next, now: context.date)) }
                }
            }
        }
    }

    @ViewBuilder private func source(_ report: RunReport) -> some View {
        Section("Source") {
            LabeledContent("Kind") { Text(report.sourceType) }
            if let command = report.command {
                LabeledContent("Command") { mono(Argv.join(command)) }
            }
            if let executable = RunReport.program(report.executable, command: report.command) { LabeledContent("Program") { mono(executable) } }
            if let endpoint = report.endpoint { LabeledContent("Address") { mono(endpoint) } }
            LabeledContent("Approval") { Text(report.approval.text) }
            if report.approval == .changed, !report.changed.isEmpty {
                LabeledContent("What changed") { mono(report.changed.joined(separator: "\n")) }
            }
        }
    }

    @ViewBuilder private func output(_ report: RunReport) -> some View {
        if !report.stdout.isEmpty || !report.stderr.isEmpty {
            Section {
                if !report.stdout.isEmpty { OutputBox(title: "Output", text: report.stdout) }
                if !report.stderr.isEmpty { OutputBox(title: "Errors", text: report.stderr) }
            } header: {
                Text("What It Printed")
            } footer: {
                Text(report.truncated ? "Cut short: only the start is kept." : "Known credential patterns are hidden; other private text may remain.")
                    .settingsFooter()
            }
        }
    }

    private func bar(_ widget: Widget) -> some View {
        HStack {
            Button("Edit…") { Windows.shared.show(.edit(widget.id)) }
            Spacer()
            Menu("Copy Report") {
                Button("Copy Report") { model.copyReport(for: widget) }
                Button("Copy Report with Output") {
                    if let report = model.report(for: widget) { model.copy(report.copyText(includeOutput: true)) }
                }
            } primaryAction: {
                model.copyReport(for: widget)
            }
            .fixedSize()
            .disabled(model.report(for: widget) == nil)
            .help("Without what it printed, unless you choose to include it")
            switch model.report(for: widget)?.outcome.next ?? .refresh {
            case .approve:
                Button("Approve") { model.approve(widget) }.systemButton(prominent: true)
            case .allow:
                Button("Try Again") { model.refresh(widget) }
                    .disabled(model.state.refreshing.contains(widget.id))
                Button("Open System Settings") { NSWorkspace.shared.open(Self.privacySettings(for: widget)) }
                    .systemButton(prominent: true)
            case .wait:
                EmptyView()
            case let next:
                Button(next == .refresh ? "Refresh Now" : "Try Again") { model.refresh(widget) }
                    .systemButton(prominent: true)
                    .disabled(model.state.refreshing.contains(widget.id))
            }
        }
        .padding(12)
        .background(.bar)
    }

    /// Privacy & Security › Calendars or Reminders, where macOS lets Ekiben read them.
    nonisolated static func privacySettings(for widget: Widget) -> URL {
        let pane = if case .calendar(.reminders, _) = widget.source { "Privacy_Reminders" } else { "Privacy_Calendars" }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!
    }

    private func mono(_ text: String) -> some View {
        Text(text).monospaced().textSelection(.enabled).lineLimit(3).truncationMode(.middle)
    }
}

/// Captured text in a bounded, selectable box.
private struct OutputBox: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            ScrollView {
                Text(text).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
            .frame(maxHeight: 160)
            .background(.fill.quinary, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }
}

extension RunReport.Outcome {
    /// The details' main button: what can be done next about this outcome.
    enum Next: Equatable { case refresh, retry, approve, allow, wait }

    nonisolated var next: Next {
        switch self {
        case .success: .refresh
        case .needsApproval: .approve
        case .noAccess: .allow
        case .waiting: .wait
        case .failed, .timedOut, .cancelled, .invalidOutput: .retry
        }
    }

    var text: String {
        switch self {
        case .success: "Read successfully"
        case .noAccess: "No access: macOS hasn't allowed Ekiben to read it"
        case .failed: "Failed"
        case .timedOut: "Took too long and was stopped"
        case .cancelled: "Cancelled"
        case .invalidOutput: "Printed something Ekiben can't read"
        case .needsApproval: "Waiting for your approval"
        case .waiting: "Waiting for its first push"
        }
    }

    var status: Status {
        switch self {
        case .success: .ok
        case .failed, .timedOut, .invalidOutput: .error
        case .needsApproval, .noAccess: .warn
        case .cancelled, .waiting: .muted
        }
    }
}

extension RunReport {
    /// The program that ran, when it isn't already the command's first word as written (`gh` found at
    /// /opt/homebrew/bin/gh): the same path twice says nothing.
    nonisolated static func program(_ executable: String?, command: [String]?) -> String? {
        guard let executable, executable != command?.first else { return nil }
        return executable
    }
}

extension RunReport.Approval {
    var text: String {
        switch self {
        case .notRequired: "Not needed"
        case .approved: "Approved"
        case .required: "Needs your approval"
        case .changed: "Changed since you approved it"
        case .executableMissing: "Program not found"
        }
    }
}
