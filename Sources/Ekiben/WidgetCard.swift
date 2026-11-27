import EkibenCore
import SwiftUI

/// One widget: its header, then whatever its sample is (output, approval, errors), then its buttons.
struct WidgetCard: View {
    let model: AppModel
    let widget: Widget
    let sample: Sample?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            content
            if let note = model.notes[widget.id] {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            footer
        }
        .card()
        .contextMenu {
            Button(widget.pinned == true ? "Unpin from Menu Bar" : "Pin to Menu Bar") { model.togglePin(widget) }
            Button("Show Widget File") { model.reveal(widget) }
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
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(widget.tint)
                .frame(width: 18)
            Text(output?.title ?? widget.title).font(.headline).lineLimit(1)
            if output?.state == nil, let status = output?.status, status != .ok { StatusDot(status: status) }
            Spacer(minLength: 4)
            if case .push = widget.source, let updated = model.state.updated[widget.id] {
                Text("pushed \(updated, format: .relative(presentation: .numeric, unitsStyle: .abbreviated))")
                    .font(.caption).foregroundStyle(.secondary)
            }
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
            ApprovalView(widget: widget, command: command, changed: changed, model: model)
        case let .schemaError(problems):
            ProblemView(title: "The output doesn't match schema v1", lines: problems, symbol: "exclamationmark.triangle.fill", color: .red)
        case let .failed(problem):
            ProblemView(title: problem, lines: [], symbol: "exclamationmark.circle.fill", color: .orange)
        case .waiting:
            Text("Waiting for its first update").font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var footer: some View {
        if let confirming = model.confirming, confirming.widget == widget.id {
            ActionConfirm(action: confirming.action,
                          allow: { model.allowAndRun(confirming.action, on: widget) },
                          cancel: { model.confirming = nil })
        } else if case let .schemaError(problems)? = sample {
            Button("Ask Agent to Fix") {
                model.ask("The Ekiben widget \"\(widget.id)\" prints invalid output: \(problems.joined(separator: "; ")). Fix it.")
            }
            .buttonStyle(QuietButtonStyle(fill: true))
        } else if !actions.isEmpty {
            HStack(spacing: 8) {
                ForEach(actions) { action in
                    Button(action.label) { model.tap(action, on: widget) }.buttonStyle(QuietButtonStyle(fill: true))
                }
            }
        }
    }
}

/// The parts of an output, each shown only when present.
struct OutputView: View {
    let output: Output
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if output.state != nil || output.value != nil || output.spark != nil {
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        if let state = output.state {
                            HStack(spacing: 6) {
                                if let status = output.status { StatusDot(status: status, size: 8) }
                                Text(state).font(.callout.weight(.medium)).foregroundStyle(Self.style(output.status))
                            }
                        }
                        if let value = output.value {
                            HStack(alignment: .lastTextBaseline, spacing: 4) {
                                Text(value).font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()
                                if let unit = output.unit { Text(unit).font(.callout.weight(.medium)).foregroundStyle(.secondary) }
                            }
                        }
                    }
                    if let spark = output.spark, spark.count > 1 {
                        Spacer(minLength: 0)
                        Sparkline(values: spark, color: tint)
                            .frame(maxWidth: output.value == nil && output.state == nil ? .infinity : 150)
                            .frame(height: 40)
                    }
                }
            }
            if let subtitle = output.subtitle {
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
            if let progress = output.progress {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(output.progressLabel ?? "Progress").foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int((progress * 100).rounded()))%").monospacedDigit()
                    }
                    .font(.caption)
                    ProgressBar(value: progress, color: tint)
                }
            }
            if let tiles = output.tiles, !tiles.isEmpty {
                HStack(spacing: 8) {
                    ForEach(Array(tiles.enumerated()), id: \.offset) { _, tile in Tile(row: tile) }
                }
            }
            if let gauges = output.gauges, !gauges.isEmpty {
                HStack(spacing: 8) { ForEach(Array(gauges.enumerated()), id: \.offset) { GaugeRing(gauge: $0.element) } }
            }
            if let rows = output.rows, !rows.isEmpty {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        GridRow {
                            Text(row.label).foregroundStyle(.secondary)
                            Text(row.value)
                                .foregroundStyle(row.status.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.primary))
                                .monospacedDigit()
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                }
                .font(.caption)
            }
        }
    }

    /// Neutral and muted states read as secondary text; the others take their status colour.
    static func style(_ status: Status?) -> AnyShapeStyle {
        guard let status, status != .muted else { return AnyShapeStyle(.secondary) }
        return AnyShapeStyle(status.color)
    }
}

/// A small labelled value on its own background.
struct Tile: View {
    let row: Row

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            Text(row.value).font(.callout.weight(.semibold)).monospacedDigit().lineLimit(1)
                .foregroundStyle(row.status.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.primary))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// A command the user hasn't approved: what it is, what it runs, and the choice.
struct ApprovalView: View {
    let widget: Widget
    let command: [String]
    let changed: Bool
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(.orange)
                    .frame(width: 30, height: 30)
                    .background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(changed ? "This script changed since you approved it" : "This widget runs a script")
                        .font(.callout.weight(.semibold))
                    Text("Every \(Output.format(widget.interval)) s, as you. Approve once; any change asks again.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Text(command.joined(separator: " "))
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(3)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            HStack(spacing: 8) {
                Button("View Script") { model.reveal(command: command) }.buttonStyle(QuietButtonStyle())
                Spacer()
                Button("Remove") { model.remove(widget) }.buttonStyle(QuietButtonStyle())
                Button("Approve") { model.approve(widget) }.buttonStyle(QuietButtonStyle(prominent: true))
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
            HStack(spacing: 8) {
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
