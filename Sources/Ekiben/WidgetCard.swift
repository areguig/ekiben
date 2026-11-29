import EkibenCore
import SwiftUI

extension Widget {
    /// Its own icon, or one that says what kind of source it is.
    var symbol: String {
        if let icon, !icon.isEmpty { return icon }
        return switch source {
        case .command: "chevron.left.forwardslash.chevron.right"
        case .http: "network"
        case .push: "arrow.down.circle"
        case .system: "gauge.with.dots.needle.50percent"
        case .openai: "brain.head.profile"
        }
    }

    var isPaused: Bool { paused == true }
    var isPinned: Bool { pinned == true }
}

/// One widget: its header, then whatever its sample is (output, approval, errors), then its buttons.
/// `interactive` is false in previews: no menus, no buttons.
struct WidgetCard: View {
    let model: AppModel
    let widget: Widget
    let sample: Sample?
    var interactive = true
    var compact = false
    var highlighted = false
    /// In a half cell of the bento: the age or the compact value goes under the title, which keeps the room it needs.
    var half = false
    @State private var hovering = false
    @FocusState private var focused: Bool

    private var showControls: Bool { hovering || focused }

    var body: some View {
        // The card's one clock: data goes stale with no event, so the card looks again every 5 s. Parts that don't
        // depend on the time (OutputView, the sparkline) get equal inputs and aren't redrawn unless staleness flips.
        TimelineView(.periodic(from: .now, by: 5)) { context in
            let tick = Tick(now: context.date, stale: model.state.isStale(widget.id, at: context.date))
            VStack(alignment: .leading, spacing: compact ? 6 : 12) {
                header(tick)
                if half {
                    halfSlots(tick)
                } else if !compact || needsUser {
                    content(tick)
                }
                if let note = model.notes[widget.id] {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
                if interactive { footer }
            }
        }
        .card(highlighted: highlighted, edge: alert?.status.color)
        .opacity(widget.isPaused ? 0.65 : 1)
        .onHover { hovering = $0 }
        .contextMenu { if interactive { CardMenu(model: model, widget: widget) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(widget.title)
        .modifier(CardActions(model: model, widget: widget, enabled: interactive))
    }

    private var output: Output? { sample?.output }

    /// When the card needs you, its status overrides its own colour (icon, marks, edge) and is said in words.
    private var alert: CardAlert? { CardAlert(sample) }
    private var tint: Color { alert?.status.color ?? widget.tint }

    /// Approval and errors show even in compact mode: they need the user.
    private var needsUser: Bool {
        switch sample {
        case .needsApproval?, .schemaError?, .failed?: true
        default: false
        }
    }

    private var actions: [Action] {
        let status = output?.status
        return (widget.actions ?? []).filter { action in
            guard let when = action.when else { return true }
            return status.map(when.contains) ?? false
        }
    }

    /// The time of the card's last look and whether its data was stale then.
    struct Tick {
        let now: Date
        let stale: Bool
    }

    private func header(_ tick: Tick) -> some View {
        HStack(spacing: 8) {
            Image(systemName: output?.icon ?? widget.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 18)
                .accessibilityHidden(true)
            Text(output?.title ?? widget.title).font(.headline).lineLimit(1)
            if alert == nil, output?.state == nil, let status = output?.status, status != .ok {
                StatusDot(status: status, dimmed: tick.stale)
            }
            Spacer(minLength: 4)
            if let alert {
                // Said in words, with the dot: never colour alone.
                HStack(spacing: 5) {
                    StatusDot(status: alert.status)
                    Text(alert.word).font(.caption.weight(.semibold)).lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            }
            if !half {
                if compact, let output, !needsUser {
                    CompactValue(output: output, dimmed: tick.stale)
                }
                Freshness(model: model, widget: widget, tick: tick)
            }
            if interactive {
                if model.state.refreshing.contains(widget.id) {
                    ProgressView().controlSize(.mini).frame(width: 18, height: 26).accessibilityLabel("Refreshing")
                }
                // One trailing slot: the pin glyph at rest, the controls on hover or focus. The controls stay in the tree
                // (keyboard and VoiceOver reach them) inside a single stack, so their zero width adds no spacing.
                ZStack(alignment: .trailing) {
                    if widget.isPinned && !showControls {
                        Image(systemName: "pin.fill").font(.system(size: 11)).foregroundStyle(tint)
                            .frame(height: 26).help("Pinned to the menu bar").accessibilityHidden(true)
                    }
                    HStack(spacing: 8) {
                        IconButton(title: widget.isPinned ? "Unpin from the menu bar" : "Pin to the menu bar",
                                   symbol: widget.isPinned ? "pin.fill" : "pin") { model.togglePin(widget) }
                        Menu { CardMenu(model: model, widget: widget) } label: {
                            Image(systemName: "ellipsis").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                                .frame(width: 26, height: 26).contentShape(Rectangle())
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("More")
                        .accessibilityLabel("More for \(widget.title)")
                    }
                    .focused($focused)
                    .opacity(showControls ? 1 : 0)
                    .frame(width: showControls ? nil : 0, alignment: .trailing)
                    .clipped()
                }
            }
        }
    }

    /// A half cell's fixed slots under the header, each keeping its height when empty, so values in neighbouring half
    /// cells share a baseline whatever else a card says: a line for the state and the age, then the value.
    /// Compact cards have the line only, with the value at its start.
    private func halfSlots(_ tick: Tick) -> some View {
        let slots = HalfSlots(sample, compact: compact, paused: widget.isPaused)
        return VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .leading) {
                Text(verbatim: " ").font(.callout).hidden().accessibilityHidden(true)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if slots.line == .compactValue, let output { CompactValue(output: output, dimmed: tick.stale) }
                    if slots.line == .state, let output { StateLine(output: output, dimmed: tick.stale) }
                    Freshness(model: model, widget: widget, tick: tick)
                }
            }
            if !compact {
                Group {
                    switch slots.value {
                    case .output: if let output { HalfValue(output: output, tint: tint, dimmed: tick.stale).equatable() }
                    case let .note(text): Text(text).font(.callout).foregroundStyle(.secondary)
                    case .empty: Color.clear.frame(height: 0)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: HalfValue.height, maxHeight: HalfValue.height, alignment: .bottomLeading)
            }
        }
        .padding(.top, compact ? 0 : -6)
    }

    @ViewBuilder private func content(_ tick: Tick) -> some View {
        switch sample {
        case nil:
            Text(widget.isPaused ? "Paused" : "Loading…").font(.callout).foregroundStyle(.secondary)
        case let .output(out):
            // Stale data stays readable but steps back, so it's never taken for live.
            OutputView(output: out, tint: tint, dimmed: tick.stale, stateInHeader: alert != nil)
                .equatable()
        case let .needsApproval(command, changed):
            if interactive {
                ApprovalView(widget: widget, command: command, changed: changed, model: model)
            } else {
                Label { Text("Needs your approval to run") } icon: { Image(systemName: "lock.shield").foregroundStyle(.orange) }
                    .font(.callout)
            }
        case let .schemaError(problems):
            ProblemView(title: "The output doesn't match schema v1", lines: problems, symbol: "exclamationmark.triangle.fill", color: .red)
            lastGood(tick)
        case let .failed(problem):
            ProblemView(title: problem, lines: [], symbol: "exclamationmark.circle.fill", color: .red)
            lastGood(tick)
        case .waiting:
            Text("Waiting for its first update").font(.callout).foregroundStyle(.secondary)
        }
    }

    /// After a failure, the last data that came through, dimmed and labelled with its age so it's never taken for live.
    @ViewBuilder private func lastGood(_ tick: Tick) -> some View {
        if !compact, let out = model.state.lastGood[widget.id] {
            VStack(alignment: .leading, spacing: 6) {
                if let last = model.state.lastSuccess[widget.id] {
                    Label("Last good data, \(Freshness.age(last, now: tick.now))", systemImage: "clock.arrow.circlepath")
                        .font(.caption).foregroundStyle(.secondary)
                }
                OutputView(output: out, tint: tint, dimmed: true)
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var footer: some View {
        if let confirming = model.confirming, confirming.widget == widget.id {
            ActionConfirm(action: confirming.action,
                          allow: { model.allowAndRun(confirming.action, on: widget) },
                          cancel: { model.confirming = nil })
        } else if case let .schemaError(problems)? = sample {
            HStack {
                Button("Details…") { Windows.shared.show(.details(widget.id)) }
                Button("Edit…") { Windows.shared.show(.edit(widget.id)) }
                if model.canAskAgent {
                    Button("Ask Agent to Fix") {
                        model.ask("The Ekiben widget \"\(widget.id)\" prints invalid output: \(problems.joined(separator: "; ")). Fix it.")
                    }
                    .systemButton()
                } else {
                    Button("Show File") { model.reveal(widget) }
                    Button("Remove", role: .destructive) { model.remove(widget) }
                }
            }
            .controlSize(.small)
        } else if case .failed? = sample {
            HStack {
                Button("Try Again") { model.refresh(widget) }
                Button("Details…") { Windows.shared.show(.details(widget.id)) }
                Button("Edit…") { Windows.shared.show(.edit(widget.id)) }
            }
            .controlSize(.small)
        } else if !actions.isEmpty, !compact {
            HStack(spacing: 8) {
                ForEach(actions) { action in
                    Button(action.label) { model.tap(action, on: widget) }.frame(maxWidth: .infinity)
                }
            }
            .controlSize(.small)
        }
    }
}

/// A card that needs you: the status that takes over its colour, and the word that says why.
struct CardAlert: Equatable {
    let status: Status
    let word: String

    nonisolated init?(_ sample: Sample?) {
        switch sample {
        case .needsApproval?: (status, word) = (.warn, "Needs your OK")
        case .failed?: (status, word) = (.error, "Failed")
        case .schemaError?: (status, word) = (.error, "Unreadable output")
        // The source's own words when it gave some ("Almost full"); they then leave the state line, so one dot says it.
        case let .output(out)? where out.status == .error: (status, word) = (.error, out.state ?? Status.error.name)
        case let .output(out)? where out.status == .warn: (status, word) = (.warn, out.state ?? Status.warn.name)
        default: return nil
        }
    }
}

/// Everything you can do with a card: the same list in its "…" menu and its context menu.
struct CardMenu: View {
    let model: AppModel
    let widget: Widget

    var body: some View {
        Button("Refresh Now", systemImage: "arrow.clockwise") { model.refresh(widget) }
            .disabled(model.state.refreshing.contains(widget.id))
        if case .push = widget.source {} else {
            Button(widget.isPaused ? "Resume Updates" : "Pause Updates", systemImage: widget.isPaused ? "play" : "pause") {
                model.togglePause(widget)
            }
        }
        Button(widget.isPinned ? "Unpin from Menu Bar" : "Pin to Menu Bar", systemImage: widget.isPinned ? "pin.slash" : "pin") {
            model.togglePin(widget)
        }
        Divider()
        Button("Edit…", systemImage: "pencil") { Windows.shared.show(.edit(widget.id)) }
        Button("Details…", systemImage: "info.circle") { Windows.shared.show(.details(widget.id)) }
        Button("Duplicate", systemImage: "plus.square.on.square") { _ = model.duplicate(widget) }
        Button("Move Up", systemImage: "arrow.up") { model.move(widget, by: -1) }
            .disabled(model.widgets.first?.id == widget.id)
        Button("Move Down", systemImage: "arrow.down") { model.move(widget, by: 1) }
            .disabled(model.widgets.last?.id == widget.id)
        Button("Show File in Finder", systemImage: "folder") { model.reveal(widget) }
        Divider()
        Button("Remove", systemImage: "trash", role: .destructive) { model.remove(widget) }
    }
}

/// How old the card's data is, when that matters: paused, pushed, or stale.
struct Freshness: View {
    let model: AppModel
    let widget: Widget
    /// From the card's clock: Freshness has none of its own.
    let tick: WidgetCard.Tick

    /// Whether it says anything: paused, stale, or a pushed card's age.
    static func shows(model: AppModel, widget: Widget, tick: WidgetCard.Tick) -> Bool {
        guard !widget.isPaused else { return true }
        guard model.state.lastSuccess[widget.id] != nil else { return false }
        if tick.stale { return true }
        if case .push = widget.source { return true }
        return false
    }

    var body: some View {
        let last = model.state.lastSuccess[widget.id]
        if widget.isPaused {
            badge("Paused", symbol: "pause.fill", style: AnyShapeStyle(.secondary))
        } else if tick.stale, let last {
            Label { Text(Self.staleStamp(last, now: tick.now)) } icon: { Image(systemName: "clock.badge.exclamationmark").foregroundStyle(.orange) }
                .labelStyle(.titleAndIcon).font(.caption.weight(.semibold)).monospacedDigit()
                .help("No fresh data since \(last.formatted(date: .omitted, time: .shortened))")
        } else if case .push = widget.source, let last {
            Text(Self.age(last, now: tick.now)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                .help("Last pushed at \(last.formatted(date: .omitted, time: .standard))")
        }
    }

    private func badge(_ text: String, symbol: String, style: AnyShapeStyle) -> some View {
        Label(text, systemImage: symbol).labelStyle(.titleAndIcon).font(.caption).foregroundStyle(style).monospacedDigit()
    }

    /// "now", "40 s ago", "3 min ago", "2 h ago".
    static func age(_ date: Date, now: Date) -> String {
        let span = span(date, now: now)
        return span == "now" ? span : "\(span) ago"
    }

    /// "Stale · 12 min": the stamp on a card whose data is past its deadline.
    static func staleStamp(_ date: Date, now: Date) -> String {
        let span = span(date, now: now)
        return span == "now" ? "Stale" : "Stale · \(span)"
    }

    /// "now", "40 s", "3 min", "2 h", "1 d".
    static func span(_ date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 5 { return "now" }
        if seconds < 60 { return "\(Int(seconds)) s" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min" }
        if seconds < 86400 { return "\(Int(seconds / 3600)) h" }
        return "\(Int(seconds / 86400)) d"
    }
}

extension Output {
    /// The one-line form of an output, for compact cards and pins: its pin text, value, state or progress.
    nonisolated var compactText: String? {
        if let pin = pinText { return pin }
        if let state { return state }
        if let progress { return "\(Int((progress * 100).rounded()))%" }
        return nil
    }
}

/// What goes in a half cell's two slots. The line holds the age (or Paused, or Stale) after the compact value in compact
/// mode, or after the state when the value is the card's main slot; the value slot holds the value (or the state when
/// there is none) and its sparkline, or a word while there is no data yet.
struct HalfSlots: Equatable {
    enum Line: Equatable { case compactValue, state, age }
    enum Value: Equatable { case output, note(String), empty }

    let line: Line
    let value: Value

    nonisolated init(line: Line, value: Value) { (self.line, self.value) = (line, value) }

    nonisolated init(_ sample: Sample?, compact: Bool, paused: Bool) {
        switch sample {
        case let .output(out)?:
            line = compact ? .compactValue : out.value != nil && out.state != nil ? .state : .age
            value = .output
        case .waiting?:
            line = .age
            value = .note("Waiting for its first update")
        default:
            line = .age
            // Paused already says so on the line.
            value = paused ? .empty : .note("Loading…")
        }
    }
}

/// A state with its status dot: "● Running".
struct StateLine: View {
    let output: Output
    var dimmed = false

    var body: some View {
        if let state = output.state {
            HStack(spacing: 6) {
                if let status = output.status { StatusDot(status: status, size: 8, dimmed: dimmed) }
                Text(state).font(.callout.weight(.medium)).lineLimit(1)
                    .foregroundStyle(OutputView.textStyle(output.status, dimmed: dimmed))
            }
        }
    }
}

/// A half cell's value slot: the value and its unit (or the state when there is no value), with the sparkline at the
/// end. Its height is fixed and its text sits on the bottom, so neighbours' values share a baseline.
struct HalfValue: View, Equatable {
    static let height: CGFloat = 40

    let output: Output
    let tint: Color
    var dimmed = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            if let value = output.value {
                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    Text(value).font(.system(.title, design: .rounded, weight: .bold)).monospacedDigit().lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(dimmed ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                        .contentTransition(.numericText())
                    if let unit = output.unit { Text(unit).font(.callout.weight(.medium)).foregroundStyle(.secondary).lineLimit(1) }
                }
                .accessibilityElement(children: .combine)
                .layoutPriority(1)
            } else {
                StateLine(output: output, dimmed: dimmed)
            }
            if let spark = output.spark, spark.count > 1 {
                Spacer(minLength: 0)
                Sparkline(values: spark, color: dimmed ? .secondary : tint, unit: output.unit)
                    .frame(maxWidth: output.value == nil && output.state == nil ? .infinity : 160)
                    .frame(height: Self.height)
            }
        }
    }
}

/// The one-line summary of an output in compact mode: its pin text, state or value.
struct CompactValue: View {
    let output: Output
    var dimmed = false

    var body: some View {
        HStack(spacing: 5) {
            if let status = output.status, output.state != nil { StatusDot(status: status, size: 6, dimmed: dimmed) }
            Text(text).font(.callout.weight(.medium)).monospacedDigit().lineLimit(1)
                .foregroundStyle(OutputView.textStyle(output.status, dimmed: dimmed))
        }
    }

    private var text: String { output.compactText ?? "" }
}

/// The parts of an output, each shown only when present.
/// `dimmed` is for data that isn't live (stale, or the last good data after a failure): values and visuals step back to
/// secondary, while warnings and errors keep their colour so they stay legible.
/// Equatable, so the card's 5 s clock doesn't redraw it (and its sparkline) when nothing in it changed.
struct OutputView: View, Equatable {
    let output: Output
    let tint: Color
    var dimmed = false
    /// The state is already the header's status word (a card that needs you), so it isn't repeated here.
    var stateInHeader = false

    private var dataColor: Color { dimmed ? .secondary : tint }
    private var shownState: String? { stateInHeader ? nil : output.state }
    private var valueStyle: AnyShapeStyle { dimmed ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if shownState != nil || output.value != nil || output.spark != nil {
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        if let state = shownState {
                            HStack(spacing: 6) {
                                if let status = output.status { StatusDot(status: status, size: 8, dimmed: dimmed) }
                                Text(state).font(.callout.weight(.medium))
                                    .foregroundStyle(Self.textStyle(output.status, dimmed: dimmed))
                            }
                        }
                        if let value = output.value {
                            HStack(alignment: .lastTextBaseline, spacing: 4) {
                                Text(value).font(.system(.title, design: .rounded, weight: .bold)).monospacedDigit()
                                    .foregroundStyle(valueStyle)
                                    .contentTransition(.numericText())
                                if let unit = output.unit { Text(unit).font(.callout.weight(.medium)).foregroundStyle(.secondary) }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    if let spark = output.spark, spark.count > 1 {
                        Spacer(minLength: 0)
                        Sparkline(values: spark, color: dataColor, unit: output.unit)
                            .frame(maxWidth: output.value == nil && shownState == nil ? .infinity : 160)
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
                        Text("\(Int((progress * 100).rounded()))%").monospacedDigit().foregroundStyle(valueStyle)
                    }
                    .font(.caption)
                    ProgressBar(value: progress, color: dataColor)
                }
                .accessibilityElement(children: .combine)
            }
            if let tiles = output.tiles, !tiles.isEmpty {
                HStack(spacing: 8) {
                    ForEach(Array(tiles.enumerated()), id: \.offset) { _, tile in Tile(row: tile, dimmed: dimmed) }
                }
            }
            if let gauges = output.gauges, !gauges.isEmpty {
                HStack(spacing: 8) { ForEach(Array(gauges.enumerated()), id: \.offset) { GaugeRing(gauge: $0.element, neutral: dataColor, dimmed: dimmed) } }
            }
            if let rows = output.rows, !rows.isEmpty {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        GridRow {
                            Text(row.label).foregroundStyle(.secondary)
                            HStack(spacing: 4) {
                                if let status = row.status { StatusMark(status: status, dimmed: dimmed) }
                                Text(row.value).monospacedDigit().foregroundStyle(Self.textStyle(row.status, dimmed: dimmed))
                            }
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .font(.caption)
            }
        }
    }

    /// Status words and values are text, so they stay in `.primary` (status colours on a card fill fail contrast in light
    /// mode); their colour goes on the dot or symbol beside them. Idle and data that isn't live read as secondary.
    static func textStyle(_ status: Status?, dimmed: Bool) -> AnyShapeStyle {
        textIsSecondary(status, dimmed: dimmed) ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary)
    }

    nonisolated static func textIsSecondary(_ status: Status?, dimmed: Bool) -> Bool { dimmed || status == .muted }

    /// On data that isn't live only warnings and errors keep their colour.
    nonisolated static func keepsColour(_ status: Status, dimmed: Bool) -> Bool { !dimmed || status == .warn || status == .error }
}

/// A small labelled value on its own background.
struct Tile: View {
    let row: Row
    var dimmed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            HStack(spacing: 4) {
                if let status = row.status { StatusMark(status: status, dimmed: dimmed) }
                Text(row.value).font(.callout.weight(.semibold)).monospacedDigit().lineLimit(1)
                    .foregroundStyle(OutputView.textStyle(row.status, dimmed: dimmed))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .combine)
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
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(changed ? "This script changed since you approved it" : "This widget runs a script")
                        .font(.callout.weight(.semibold))
                    Text("Every \(RefreshPicker.text(widget.interval)), as you. Approve once; any change asks again.")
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
                Button("View Script") { model.reveal(command: command) }
                Spacer()
                Button("Remove", role: .destructive) { model.remove(widget) }
                Button("Approve") { model.approve(widget) }.systemButton(prominent: true)
            }
            .controlSize(.small)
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
                Button("Cancel", action: cancel)
                Button("Allow and Run", action: allow).systemButton(prominent: true)
            }
            .controlSize(.small)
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
            Label { Text(title) } icon: { Image(systemName: symbol).foregroundStyle(color) }.font(.callout.weight(.medium))
            ForEach(lines.prefix(4), id: \.self) { line in
                Text(line).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if lines.count > 4 { Text("and \(lines.count - 4) more").font(.caption).foregroundStyle(.tertiary) }
        }
    }
}

/// VoiceOver's actions on a card, only where the card is real (never on a preview).
struct CardActions: ViewModifier {
    let model: AppModel
    let widget: Widget
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content
                .accessibilityAction(named: "Refresh") { model.refresh(widget) }
                .accessibilityAction(named: "Edit") { Windows.shared.show(.edit(widget.id)) }
                .accessibilityAction(named: widget.isPinned ? "Unpin" : "Pin") { model.togglePin(widget) }
                .accessibilityAction(named: "Remove") { model.remove(widget) }
        } else {
            content
        }
    }
}
