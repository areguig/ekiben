import EkibenCore
import SwiftUI

/// One widget: its header, then whatever its sample is (output, approval, errors), then its buttons.
struct WidgetCard: View {
    let model: AppModel
    let widget: Widget
    let sample: Sample?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            content
            if let note = model.notes[widget.id] {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            if let confirming = model.confirming, confirming.widget == widget.id {
                ActionConfirm(action: confirming.action,
                              allow: { model.allowAndRun(confirming.action, on: widget) },
                              cancel: { model.confirming = nil })
            } else if !actions.isEmpty {
                HStack(spacing: 6) {
                    ForEach(actions) { action in
                        Button(action.label) { model.tap(action, on: widget) }.buttonStyle(QuietButtonStyle())
                    }
                }
            }
        }
        .card()
        .contextMenu {
            Button(widget.pinned == true ? "Unpin from Menu Bar" : "Pin to Menu Bar") { model.togglePin(widget) }
            Divider()
            Button("Remove Widget", role: .destructive) { model.remove(widget) }
        }
    }

    private var output: Output? { sample?.output }

    private var actions: [Action] {
        let status = output?.status
        return (widget.actions ?? []).filter { action in
            guard let when = action.when else { return true }
            return status.map(when.contains) ?? false
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: output?.icon ?? widget.icon ?? "square.grid.2x2")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(widget.tint)
                .frame(width: 18)
            Text(output?.title ?? widget.title).font(.headline).lineLimit(1)
            if output?.state == nil, let status = output?.status, status != .ok { StatusDot(status: status) }
            Spacer(minLength: 4)
            Button { model.togglePin(widget) } label: {
                Image(systemName: widget.pinned == true ? "pin.fill" : "pin")
                    .foregroundStyle(widget.pinned == true ? AnyShapeStyle(widget.tint) : AnyShapeStyle(.tertiary))
            }
            .buttonStyle(IconButtonStyle())
            .help(widget.pinned == true ? "Unpin from the menu bar" : "Pin to the menu bar")
        }
    }

    @ViewBuilder private var content: some View {
        switch sample {
        case nil:
            Text("Loading…").font(.callout).foregroundStyle(.secondary)
        case let .output(out):
            OutputView(output: out, tint: widget.tint)
        case let .needsApproval(command, changed):
            ApprovalView(command: command, changed: changed) { model.approve(widget) }
        case let .schemaError(problems):
            ProblemView(title: "The output doesn't match schema v1", lines: problems, symbol: "exclamationmark.triangle.fill", color: .red)
        case let .failed(problem):
            ProblemView(title: problem, lines: [], symbol: "exclamationmark.circle.fill", color: .orange)
        case .waiting:
            Text("Waiting for its first update").font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// The parts of an output, each shown only when present.
struct OutputView: View {
    let output: Output
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let state = output.state {
                HStack(spacing: 6) {
                    if let status = output.status { StatusDot(status: status) }
                    Text(state)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(Self.style(output.status))
                }
            }
            if output.value != nil || output.spark != nil {
                HStack(alignment: .lastTextBaseline, spacing: 12) {
                    if let value = output.value {
                        HStack(alignment: .lastTextBaseline, spacing: 4) {
                            Text(value).font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit()
                            if let unit = output.unit { Text(unit).font(.callout).foregroundStyle(.secondary) }
                        }
                    }
                    if let spark = output.spark, spark.count > 1 {
                        Spacer(minLength: 0)
                        Sparkline(values: spark, color: tint)
                            .frame(maxWidth: output.value == nil ? .infinity : 120)
                            .frame(height: 30)
                    }
                }
            }
            if let subtitle = output.subtitle {
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
            if let progress = output.progress {
                VStack(alignment: .leading, spacing: 5) {
                    if let label = output.progressLabel {
                        Text(label).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    ProgressBar(value: progress, color: tint)
                }
            }
            if let gauges = output.gauges, !gauges.isEmpty {
                HStack(spacing: 8) { ForEach(Array(gauges.enumerated()), id: \.offset) { GaugeRing(gauge: $0.element) } }
                    .padding(.top, 2)
            }
            if let rows = output.rows, !rows.isEmpty {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        GridRow {
                            Text(row.label).foregroundStyle(.secondary)
                            Text(row.value)
                                .foregroundStyle(row.status.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.primary))
                                .monospacedDigit()
                                .gridColumnAlignment(.trailing)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                }
                .font(.callout)
            }
        }
    }
}

extension OutputView {
    /// Neutral and muted states read as secondary text; the others take their status colour.
    static func style(_ status: Status?) -> AnyShapeStyle {
        guard let status, status != .muted else { return AnyShapeStyle(.secondary) }
        return AnyShapeStyle(status.color)
    }
}

/// A command the user hasn't approved: what it runs, and one button.
struct ApprovalView: View {
    let command: [String]
    let changed: Bool
    let approve: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(changed ? "This command changed since you approved it" : "This widget runs a command on your Mac",
                  systemImage: "lock.shield")
                .font(.callout.weight(.medium))
                .foregroundStyle(.orange)
            Text(command.joined(separator: " "))
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            HStack {
                Text("It runs every few seconds, as you.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Approve", action: approve).buttonStyle(QuietButtonStyle(prominent: true))
            }
        }
    }
}

/// Inline "are you sure" for a button whose command was never approved.
struct ActionConfirm: View {
    let action: Action
    let allow: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Allow “\(action.label)” to run this?").font(.callout.weight(.medium))
            Text(action.command.joined(separator: " ")).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                .textSelection(.enabled)
            HStack(spacing: 6) {
                Spacer()
                Button("Cancel", action: cancel).buttonStyle(QuietButtonStyle())
                Button("Allow and Run", action: allow).buttonStyle(QuietButtonStyle(prominent: true))
            }
        }
    }
}

struct ProblemView: View {
    let title: String
    let lines: [String]
    let symbol: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol).font(.callout.weight(.medium)).foregroundStyle(color)
            ForEach(lines.prefix(4), id: \.self) { line in
                Text(line).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if lines.count > 4 { Text("and \(lines.count - 4) more").font(.caption).foregroundStyle(.tertiary) }
        }
    }
}
