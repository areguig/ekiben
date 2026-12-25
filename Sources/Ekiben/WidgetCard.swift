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
        case .claude: "sparkles.rectangle.stack"
        case .system: "gauge.with.dots.needle.50percent"
        case .openai: "brain.head.profile"
        case let .calendar(show, _): show == .events ? "calendar" : "checklist"
        }
    }

    var isPaused: Bool { paused == true }
    var isPinned: Bool { pinned == true }

    /// Its buttons that show for this output: those without `when`, and those whose statuses include the card's.
    func shownActions(_ output: Output?) -> [Action] {
        (actions ?? []).filter { action in
            guard let when = action.when else { return true }
            return output?.status.map(when.contains) ?? false
        }
    }
}

/// One widget: its header, then whatever its sample is (output, approval, errors), then its buttons.
/// `interactive` is false in previews: no menus, no buttons.
struct WidgetCard: View {
    let model: AppModel
    /// The card's own state: its body reads nothing else that changes per sample, so other cards' updates skip it.
    let card: CardState
    var interactive = true
    var compact = false
    var highlighted = false
    /// In a half cell of the bento: the age or the compact value goes under the title, which keeps the room it needs.
    var half = false
    /// Beside another card on its row: an empty value slot keeps its height, so the neighbours' values line up.
    var shared = false
    /// Has changes in the editor that aren't saved: said in the header, as a window's title does.
    var edited = false
    @Environment(\.onScreen) private var onScreen
    @State private var hovering = false
    @FocusState private var focused: Bool

    private var showControls: Bool { hovering || focused }
    private var widget: Widget { card.widget }
    private var sample: Sample? { card.sample }

    var body: some View {
        // The card's one clock: data goes stale with no event, so the card looks again when it does, and every 5 s
        // while it shows an age. Parts that don't depend on the time (OutputView, the sparkline) get equal inputs and
        // aren't redrawn unless staleness flips.
        TimelineView(CardClock(ticksFrom: onScreen ? ageShowsFrom : nil,
                               staleAt: onScreen ? Engine.State.staleDate(widget, lastSuccess: card.lastSuccess) : nil)) { context in
            let tick = Tick(now: context.date, stale: card.isStale(at: context.date))
            VStack(alignment: .leading, spacing: compact ? 6 : 12) {
                header(tick)
                if halfLayout {
                    halfContent(tick)
                    // An Automatic half card shows its few rows and gauges under the slots; a Small one leaves them to
                    // Details and VoiceOver.
                    if !small && !compact, case let .output(out)? = sample {
                        OutputView(output: out, tint: tint, dimmed: tick.stale, half: true).equatable()
                    }
                } else if !compact || requiresExpandedContent {
                    content(tick)
                }
                if let note = card.note {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
                if interactive { footer }
            }
        }
        .card(highlighted: highlighted, edge: alert?.status.color)
        .opacity(widget.isPaused ? 0.65 : 1)
        .onHover { hovering = $0 }
        .contextMenu { if interactive { CardMenu(model: model, card: card, actions: menuActions) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(widget.title)
        .modifier(CardActions(model: model, widget: widget, enabled: interactive))
    }

    private var output: Output? { sample?.output }
    /// When the card starts showing an age that changes as time passes: a pushed card's once it is getting old, the
    /// last good data's after a failure right away. (A stale card's age starts its ticks when it goes stale.)
    private var ageShowsFrom: Date? {
        guard !widget.isPaused, let last = card.lastSuccess else { return nil }
        if case .push = widget.source { return last.addingTimeInterval(Freshness.quietAge) }
        // A Small card of sessions says how long the first has waited; the full list has its own clock.
        if halfLayout, small, output?.sessions?.items.first?.phase == .waiting { return .distantPast }
        switch sample {
        case .failed?, .schemaError?: return !compact && card.lastGood != nil ? .distantPast : nil
        default: return nil
        }
    }
    private var small: Bool { widget.size == .small }
    private var halfLayout: Bool {
        Self.halfLayout(half: half, small: small, shared: shared, compact: compact, needsYou: CardWidth.needsYou(sample, widget: widget))
    }

    /// The two-slot layout is for a half cell. A Small card keeps it beside a neighbour, so their values line up, but
    /// alone on its row (its neighbour is Wide, it's last in its group, or one column) it has the room for everything
    /// and shows it, as it does when it needs you (#37). Compact cards show no full content, so a compact Small card
    /// keeps its slots: their one line, and VoiceOver's summary of what it leaves out.
    nonisolated static func halfLayout(half: Bool, small: Bool, shared: Bool, compact: Bool, needsYou: Bool) -> Bool {
        half || (small && (shared || compact) && !needsYou)
    }

    /// "Edited" takes the place of a plain age, never of "Stale" or "Paused".
    nonisolated static func showsAge(edited: Bool, stale: Bool, paused: Bool) -> Bool { !edited || stale || paused }

    /// Buttons go in the card's footer, except on a Small card, in compact mode, or when more than two would crowd a
    /// half cell: then they're in its menus.
    private var buttonsInMenu: Bool { compact || (halfLayout && (small || actions.count > 2)) }
    private var menuActions: [Action] { buttonsInMenu ? actions : [] }

    /// When the card needs you, its status overrides its own colour (icon, marks, edge) and is said in words.
    private var alert: CardAlert? { WidgetPresentation(sample: sample, paused: widget.isPaused, alerts: widget.alertLevel).alert }
    private var reportedAlert: CardAlert? { widget.isPaused ? nil : CardAlert(sample) }
    private var tint: Color { alert?.status.color ?? widget.tint }

    /// Approval and errors show even in compact mode: they need the user.
    private var requiresExpandedContent: Bool {
        switch sample {
        case .needsApproval?, .schemaError?, .failed?: true
        default: false
        }
    }

    private var actions: [Action] { widget.shownActions(output) }

    /// The time of the card's last look and whether its data was stale then.
    struct Tick {
        let now: Date
        let stale: Bool
    }

    private func header(_ tick: Tick) -> some View {
        HStack(spacing: 8) {
            CardIcon(card: card, symbol: output?.icon ?? widget.symbol, tint: tint)
            Text(output?.title ?? widget.title).font(.headline).lineLimit(1)
            if !widget.isPaused, reportedAlert == nil, output?.state == nil, let status = output?.status, status != .ok {
                StatusDot(status: status, dimmed: tick.stale)
            }
            Spacer(minLength: 4)
            if edited {
                Text("Edited").font(.caption.weight(.semibold)).foregroundStyle(.secondary).fixedSize().help("Unsaved changes")
            }
            // A half cell says it in its slots instead, where the state goes.
            if let alert = reportedAlert, !halfLayout || compact {
                // Said in words, with the dot: never colour alone.
                HStack(spacing: 5) {
                    StatusDot(status: alert.status)
                    Text(alert.word).font(.caption.weight(.semibold)).lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            } else if output?.sessions != nil, let output, let state = output.state, !halfLayout, !compact {
                // Its sessions are the content: the state sits up here in every state, so it never moves.
                HStack(spacing: 5) {
                    StatusDot(status: output.status ?? .muted, dimmed: tick.stale)
                    Text(state).font(.caption.weight(.semibold)).lineLimit(1)
                        .foregroundStyle(OutputView.textStyle(output.status, dimmed: tick.stale))
                }
                .accessibilityElement(children: .combine)
            }
            if !halfLayout {
                if compact, let output, !requiresExpandedContent, output.sessions == nil || reportedAlert == nil {
                    CompactValue(output: output, dimmed: tick.stale)
                }
                if Self.showsAge(edited: edited, stale: tick.stale, paused: widget.isPaused) { Freshness(card: card, tick: tick) }
            }
            if interactive {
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
                        Menu { CardMenu(model: model, card: card, actions: menuActions) } label: {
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
    /// cells share a baseline whatever else a card says: the value, then a line for the state, the age and the sparkline.
    /// Compact cards have the line only, with the value at its start.
    private func halfSlots(_ tick: Tick) -> some View {
        // A Small card's main value may come from its first tile, gauge or row (HalfSlots.lead).
        let output = self.output.map { HalfSlots.shown($0, small: small, compact: compact, now: tick.now) }
        let slots = HalfSlots(output.map(Sample.output) ?? sample, compact: compact, paused: widget.isPaused, small: small)
        return VStack(alignment: .leading, spacing: 4) {
            if slots.drawsValue(compact: compact, beside: half || shared) {
                Group {
                    switch slots.value {
                    case .output: if let output { HalfValue(output: output, tint: tint, dimmed: tick.stale).equatable() }
                    case let .note(text): Text(text).font(.callout).foregroundStyle(.secondary)
                    case .empty: Color.clear.frame(height: 0)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: HalfValue.height, maxHeight: HalfValue.height, alignment: .bottomLeading)
            }
            // The line's lead wins its room; the age shortens or leaves for the tooltip (HalfSlots.ageYields).
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Group {
                    if slots.line == .compactValue, let output { CompactValue(output: output, dimmed: tick.stale) }
                    if slots.line == .state, let output { StateLine(output: output, word: HalfSlots.word(output), dimmed: tick.stale) }
                    if slots.line == .firstRow, let row = output?.rows?.first { FirstRow(row: row, dimmed: tick.stale) }
                }
                .layoutPriority(slots.ageYields ? 1 : 0)
                Freshness(card: card, tick: tick, tight: slots.ageYields)
                if !compact, let output, let spark = HalfSlots.sparkBelow(output) {
                    Sparkline(spark: spark, color: tick.stale ? .secondary : tint, unit: output.unit)
                        .frame(minWidth: 0, maxWidth: .infinity).frame(height: HalfSlots.lineHeight)
                }
            }
            // Keeps its height when empty, so a card doesn't grow and shrink as its state comes and goes.
            .frame(minHeight: slots.keepsLine(output, small: small, compact: compact) ? HalfSlots.lineHeight : nil)
        }
        .padding(.top, compact ? 0 : -6)
        // What a Small card leaves out is still read out.
        .accessibilityElement(children: .combine)
        .accessibilityValue(small ? output.map(HalfSlots.spokenDetails) ?? "" : "")
        .modifier(Tooltip(text: small ? output.map(HalfSlots.leftOut) : nil))
    }

    /// Only the built-in source's own sessions can be opened, never data that reached another widget.
    nonisolated static func opensSessions(_ widget: Widget, interactive: Bool) -> Bool { interactive && widget.source == .claude }

    /// A Small card lists no sessions, so the card's slots open the one that has waited longest.
    @ViewBuilder private func halfContent(_ tick: Tick) -> some View {
        if Self.opensSessions(widget, interactive: interactive), let first = output?.sessions?.items.first, first.phase == .waiting {
            Button { model.open(first, on: widget) } label: { halfSlots(tick).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .help(first.question ?? "Open \(first.name)")
        } else {
            halfSlots(tick)
        }
    }

    @ViewBuilder private func content(_ tick: Tick) -> some View {
        switch sample {
        case nil:
            Text(widget.isPaused ? "Paused" : "Loading…").font(.callout).foregroundStyle(.secondary)
        case let .output(out) where out.sessions != nil:
            SessionsView(list: out.sessions!, dimmed: tick.stale, open: Self.opensSessions(widget, interactive: interactive) ? { model.open($0, on: widget) } : nil)
        case let .output(out):
            // Stale data stays readable but steps back, so it's never taken for live.
            OutputView(output: out, tint: tint, dimmed: tick.stale, stateInHeader: reportedAlert != nil)
                .equatable()
        case let .needsApproval(command, changed, what):
            if interactive {
                ApprovalView(widget: widget, command: command, changed: changed, what: what, model: model)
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
        if !compact, let out = card.lastGood {
            VStack(alignment: .leading, spacing: 6) {
                if let last = card.lastSuccess {
                    Label("Last good data, \(TimeText.ago(last, now: tick.now))", systemImage: "clock.arrow.circlepath")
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
        } else if !actions.isEmpty, !buttonsInMenu {
            HStack(spacing: 8) {
                ForEach(actions) { action in
                    Button(action.label) { model.tap(action, on: widget) }.frame(maxWidth: .infinity)
                }
            }
            .controlSize(.small)
        }
    }
}

extension WidgetCard {
    /// A preview of a widget that may not exist yet (the library, the editor): its own sample, the model's times.
    init(model: AppModel, widget: Widget, sample: Sample?, interactive: Bool = true, compact: Bool = false,
         highlighted: Bool = false, half: Bool = false, shared: Bool = false) {
        self.init(model: model, card: CardState(widget, sample: sample, times: model.state), interactive: interactive,
                  compact: compact, highlighted: highlighted, half: half, shared: shared)
    }
}

extension EnvironmentValues {
    /// False in the panel while it is hidden: its clocks stop, since each tick lays the whole panel out.
    @Entry var onScreen = true
}

/// When a card's look changes with time alone: every 5 s once it shows an age, or once its data goes stale (its stamp
/// counts the time), whichever comes first. A card that does neither never wakes on its own.
struct CardClock: TimelineSchedule {
    let ticksFrom: Date?
    let staleAt: Date?
    static let step: TimeInterval = 5

    func entries(from start: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        var next: Date? = start
        // Just past the deadline: stale means strictly after it.
        let candidates = [ticksFrom, staleAt.map { $0.addingTimeInterval(1) }].compactMap { $0 }
        let firstTick = candidates.min().map { max($0, start) }
        return AnyIterator {
            guard let date = next else { return nil }
            if let firstTick {
                next = date < firstTick ? firstTick : date.addingTimeInterval(Self.step)
            } else {
                next = nil
            }
            return date
        }
    }
}

/// A tooltip only when there is something to say: an empty `.help("")` still tracks the pointer, on every card.
struct Tooltip: ViewModifier {
    let text: String?

    func body(content: Content) -> some View {
        if let text, !text.isEmpty { content.help(text) } else { content }
    }
}

/// A card that needs you: the status that takes over its colour, and the word that says why.
typealias CardAlert = WidgetAttention

/// Everything you can do with a card: the same list in its "…" menu and its context menu.
struct CardMenu: View {
    let model: AppModel
    let card: CardState
    /// The card's buttons when it has no room to show them.
    var actions: [Action] = []

    private var widget: Widget { card.widget }

    var body: some View {
        if !actions.isEmpty {
            ForEach(actions) { action in Button(action.label) { model.tap(action, on: widget) } }
            Divider()
        }
        Button("Refresh Now", systemImage: "arrow.clockwise") { model.refresh(widget) }
            .disabled(card.refreshing)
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
    let card: CardState
    /// From the card's clock: Freshness has none of its own.
    let tick: WidgetCard.Tick
    /// Beside a half cell's state: the short form when the full one doesn't fit, else nothing but the tooltip.
    var tight = false

    private var widget: Widget { card.widget }
    private var isPushed: Bool { if case .push = widget.source { true } else { false } }

    var body: some View {
        if let stamp = Self.stamp(paused: widget.isPaused, stale: tick.stale, pushed: isPushed,
                                  last: card.lastSuccess, now: tick.now) {
            if tight {
                ViewThatFits(in: .horizontal) {
                    label(stamp, text: stamp.text)
                    label(stamp, text: stamp.short)
                    Color.clear.frame(width: 0, height: 0)
                }
                .modifier(Tooltip(text: stamp.help ?? stamp.text))
            } else {
                label(stamp, text: stamp.text).modifier(Tooltip(text: stamp.help))
            }
        }
    }

    @ViewBuilder private func label(_ stamp: Stamp, text: String?) -> some View {
        switch stamp.kind {
        case .paused:
            Label { if let text { Text(text) } } icon: { Image(systemName: "pause.fill") }
                .labelStyle(.titleAndIcon).font(.caption).foregroundStyle(.secondary).fixedSize()
        case .stale:
            Label { if let text { Text(text) } } icon: { Image(systemName: "clock.badge.exclamationmark").foregroundStyle(.orange) }
                .labelStyle(.titleAndIcon).font(.caption.weight(.semibold)).monospacedDigit().fixedSize()
        case .pushed:
            Text(text ?? "").font(.caption).foregroundStyle(.secondary).monospacedDigit().fixedSize()
        }
    }

    /// What the stamp says, in full and short: "11 s ago" / "11 s", "Stale · 12 min" / "Stale", "Paused" / its icon.
    struct Stamp: Equatable {
        enum Kind: Equatable { case paused, stale, pushed }
        let kind: Kind
        let text: String
        let short: String?
        let help: String?
    }

    /// A pushed card says nothing about its age until it is this old: fresh data needs no label.
    nonisolated static let quietAge: TimeInterval = 120

    nonisolated static func stamp(paused: Bool, stale: Bool, pushed: Bool, last: Date?, now: Date) -> Stamp? {
        if paused { return Stamp(kind: .paused, text: "Paused", short: nil, help: nil) }
        guard let last else { return nil }
        if stale {
            return Stamp(kind: .stale, text: staleStamp(last, now: now), short: "Stale",
                         help: "No fresh data since \(last.formatted(date: .omitted, time: .shortened))")
        }
        guard pushed, now.timeIntervalSince(last) >= quietAge else { return nil }
        let ago = TimeText.ago(last, now: now)
        return Stamp(kind: .pushed, text: ago, short: ago.hasSuffix(" ago") ? String(ago.dropLast(4)) : ago,
                     help: "Last pushed at \(last.formatted(date: .omitted, time: .standard))")
    }

    /// "Stale · 12 min": the stamp on a card whose data is past its deadline.
    nonisolated static func staleStamp(_ date: Date, now: Date) -> String {
        let span = TimeText.span(date, now: now)
        return span == "now" ? "Stale" : "Stale · \(span)"
    }
}

extension Output {
    /// The one-line form of an output, for compact cards and pins: its pin text, value, state or progress.
    nonisolated var compactText: String? {
        if let pin = pinText { return pin }
        if let state { return state }
        if let progress { return "\(ValueText.percent(progress))%" }
        return nil
    }
}

/// A card's icon, which turns while a refresh takes a moment. Most take far less, and show nothing: a sign at every one
/// would flash all day. It alone looks at whether the card is refreshing, so a refresh redraws nothing else.
struct CardIcon: View {
    let card: CardState
    let symbol: String
    let tint: Color
    @State private var slow = false

    var body: some View {
        Group {
            if slow {
                ProgressView().controlSize(.mini).accessibilityLabel("Refreshing")
            } else {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint).accessibilityHidden(true)
            }
        }
        .frame(width: 18)
        .task(id: card.refreshing) { await Self.follow(card.refreshing) { slow = $0 } }
    }

    /// Shows the sign once a refresh has lasted, and hides it when the next change starts. A refresh that ends cancels its wait.
    static func follow(_ refreshing: Bool, wait: () async throws -> Void = { try await Task.sleep(for: .milliseconds(700)) },
                       show: (Bool) -> Void) async {
        show(false)
        guard refreshing, (try? await wait()) != nil, !Task.isCancelled else { return }
        show(true)
    }
}

/// What goes in a half cell's two slots. The line holds the age (or Paused, or Stale) after the compact value in compact
/// mode, or after the state when the value is the card's main slot; the value slot holds the value (or the state when
/// there is none, or the sparkline when there is neither), or a word while there is no data yet.
struct HalfSlots: Equatable {
    enum Line: Equatable { case compactValue, state, firstRow, age }
    enum Value: Equatable { case output, note(String), empty }

    let line: Line
    let value: Value
    /// Whether the value slot is drawn: beside another card it keeps its height, so neighbours' values line up; alone,
    /// an empty one goes. Compact cards have the line only.
    nonisolated func drawsValue(compact: Bool, beside: Bool) -> Bool { !compact && (beside || value != .empty) }

    static let lineHeight: CGFloat = 22

    /// An empty line keeps its room at the foot of a card, where it isn't seen; not above a list, where it would be a hole.
    nonisolated func keepsLine(_ output: Output?, small: Bool, compact: Bool) -> Bool {
        guard line == .age, !small, !compact, let output else { return true }
        return (output.rows ?? []).isEmpty && (output.gauges ?? []).isEmpty && (output.tiles ?? []).isEmpty
            && output.progress == nil && output.subtitle == nil
    }

    /// The age gives way to what leads the line: it shortens, then drops to the tooltip, so "All up" never becomes "All…".
    nonisolated var ageYields: Bool { line != .age }

    nonisolated init(line: Line, value: Value) { (self.line, self.value) = (line, value) }

    /// A Small card puts its first row on the line when there is no state for it.
    nonisolated init(_ sample: Sample?, compact: Bool, paused: Bool, small: Bool = false) {
        switch sample {
        case let .output(out)?:
            if compact { line = .compactValue }
            else if small, out.sessions != nil, !(out.rows ?? []).isEmpty { line = .firstRow }
            else if out.value != nil && Self.word(out) != nil { line = .state }
            else if small, !(out.rows ?? []).isEmpty { line = .firstRow }
            else { line = .age }
            // Nothing for the value slot to draw: no value, no words, no sparkline.
            let shows = out.value != nil || Self.word(out) != nil || (out.spark?.count ?? 0) > 1
            value = shows ? .output : .empty
        case .waiting?:
            line = .age
            value = .note("Waiting for its first update")
        default:
            line = .age
            // Paused already says so on the line.
            value = paused ? .empty : .note("Loading…")
        }
    }

    /// The output a half cell draws: a Small card's lead (below); compact cards show their pin or state, never a
    /// value, so they keep every item in its list.
    nonisolated static func shown(_ output: Output, small: Bool, compact: Bool, now: Date = Date()) -> Output {
        small && !compact ? lead(output, now: now) : output
    }

    /// The sparkline beside the line, where it has room; with neither a value nor words it is the value itself.
    nonisolated static func sparkBelow(_ output: Output) -> Spark? {
        guard let spark = output.spark, spark.count > 1, output.value != nil || word(output) != nil else { return nil }
        return spark
    }

    /// What a Small card shows as its main value. A source with no value and no state of its own gives its first tile,
    /// gauge or row instead (in that order), which then leaves its list; anything else is shown as it is. The item's
    /// label takes the unit's place, so the number keeps its meaning on screen and for VoiceOver ("8% CPU"). Without
    /// this, a Small card of tiles or rows showed only a word, or nothing. A sparkline is already a main value, and
    /// its points are read in the output's unit, so a card with one is left as it is. A warning or error on the item
    /// becomes the card's, so its line still says so ("Error") and VoiceOver reads it.
    nonisolated static func lead(_ output: Output, now: Date = Date()) -> Output {
        if let sessions = output.sessions { return lead(output, sessions, now: now) }
        guard output.value == nil, output.state == nil, (output.spark?.count ?? 0) < 2 else { return output }
        var out = output
        func rest<T>(_ list: [T]) -> [T]? { list.count > 1 ? Array(list.dropFirst()) : nil }
        func alarm(_ status: Status?) -> Bool { status == .warn || status == .error }
        func carry(_ status: Status?) { if alarm(status), out.status != .error { out.status = status } }
        if let tiles = out.tiles, let tile = tiles.first {
            out.value = tile.value; out.unit = tile.label
            out.tiles = rest(tiles)
            carry(tile.status)
        } else if let gauges = out.gauges, let gauge = gauges.first {
            out.value = String(ValueText.percent(gauge.value)); out.unit = "% \(gauge.label)"
            out.gauges = rest(gauges)
            carry(gauge.status)
        } else if let rows = out.rows, let row = rows.first {
            out.value = row.value; out.unit = row.label
            out.rows = rest(rows)
            carry(row.status)
        } else {
            return output
        }
        return out
    }

    /// "2 waiting", with who has waited longest and since when on the line above. With nobody waiting or working its state is the answer.
    private nonisolated static func lead(_ output: Output, _ sessions: SessionList, now: Date) -> Output {
        guard output.status == .warn || output.status == .busy, let state = output.state,
              let count = state.split(separator: " ").first else { return output }
        var out = output
        out.value = String(count)
        out.unit = output.status == .warn ? "waiting" : "running"
        out.state = nil
        out.rows = sessions.items.map { session in
            let time = session.phase == .waiting ? SessionRow.time(session, now: now) : ""
            return Row(label: session.name, value: time.isEmpty ? session.reason ?? session.folder : time)
        }
        return out
    }

    /// The state a half cell shows: the source's own words, else the word for a warning or error, so a card that
    /// keeps its half cell while warning still says so in words.
    nonisolated static func word(_ output: Output) -> String? {
        CardAlert(.output(output))?.word ?? output.state
    }

    /// A Small card's tooltip: what it leaves out and where it is. Empty when nothing is left out.
    nonisolated static func leftOut(_ output: Output) -> String {
        guard output.sessions == nil else { return "" }
        func count(_ n: Int, _ word: String) -> String? { n > 0 ? "\(n) \(word)\(n == 1 ? "" : "s")" : nil }
        let parts = [count((output.rows ?? []).count, "row"), count((output.gauges ?? []).count, "gauge"),
                     count((output.tiles ?? []).count, "tile")].compactMap { $0 }
        guard !parts.isEmpty else { return "" }
        return (parts.count > 1 ? parts.dropLast().joined(separator: ", ") + " and " + parts.last! : parts[0]) + " in Details"
    }

    /// What a Small card doesn't show, for VoiceOver: "Mentions, 24. Claude, 73 percent."
    nonisolated static func spokenDetails(_ output: Output) -> String {
        let rows = (output.rows ?? []).map { "\($0.label), \($0.value)" + ($0.status.map { $0 == .ok ? "" : ", \($0.name)" } ?? "") }
        let gauges = (output.gauges ?? []).map { "\($0.label), \(GaugeRing.spoken($0))" }
        let tiles = (output.tiles ?? []).map { "\($0.label), \($0.value)" }
        return (rows + gauges + tiles + [output.subtitle].compactMap { $0 }).joined(separator: ". ")
    }
}

/// A Small card's first row on one line: "Failed pipelines · 34".
struct FirstRow: View {
    let row: Row
    var dimmed = false

    var body: some View {
        // The value is the answer: the label shortens first ("Docker… · RAM 68 %"), and leaves with its dot when
        // too little of it would remain to read (FirstRowLayout).
        FirstRowLayout {
            Text(row.label).foregroundStyle(.secondary)
            Text(verbatim: "·").foregroundStyle(.tertiary)
            HStack(spacing: 4) {
                if let status = row.status { StatusMark(status: status, dimmed: dimmed) }
                Text(row.value).foregroundStyle(OutputView.textStyle(row.status, dimmed: dimmed))
            }
        }
        .font(.callout).monospacedDigit().lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// Label, dot, value on one line. The value keeps its width; the label gets the rest, but never less than
/// `minimumLabel` (a few letters): with less room it's left out, so "Claude" never shows as "(".
struct FirstRowLayout: Layout {
    var spacing: CGFloat = 4
    var minimumLabel: CGFloat = 34

    struct Widths { let label, dot, value, height: CGFloat }

    func widths(_ subviews: Subviews) -> Widths {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        return Widths(label: sizes[0].width, dot: sizes[1].width, value: sizes[2].width, height: sizes.map(\.height).max() ?? 0)
    }

    /// The label's width in `width`, or nil when it's left out.
    nonisolated static func labelWidth(_ ideal: CGFloat, room: CGFloat, minimum: CGFloat) -> CGFloat? {
        let width = min(ideal, room)
        return width >= min(ideal, minimum) && width > 0 ? width : nil
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = widths(subviews)
        let full = w.label + w.dot + w.value + 2 * spacing
        return CGSize(width: proposal.width.map { min($0, full) } ?? full, height: w.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let w = widths(subviews)
        let value = min(w.value, bounds.width)
        let room = bounds.width - value - w.dot - 2 * spacing
        var x = bounds.minX
        let place = { (view: LayoutSubview, width: CGFloat) in
            view.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: width, height: w.height))
            x += width
        }
        if let label = Self.labelWidth(w.label, room: room, minimum: minimumLabel) {
            place(subviews[0], label); x += spacing
            place(subviews[1], w.dot); x += spacing
        } else {
            // Out of sight: zero size, still read by VoiceOver through the combined element.
            subviews[0].place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: .zero)
            subviews[1].place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: .zero)
        }
        place(subviews[2], value)
    }
}

/// A state with its status dot: "● Running".
struct StateLine: View {
    let output: Output
    /// What to say instead of the output's own state (a half cell's warning word).
    var word: String? = nil
    var dimmed = false
    var lineLimit: Int? = 1
    /// In the value slot of a card that reports no value: the word is the card's answer, at value size.
    var prominent = false

    var body: some View {
        if let state = word ?? output.state {
            HStack(spacing: prominent ? 8 : 6) {
                if let status = output.status { StatusDot(status: status, size: prominent ? 10 : 8, dimmed: dimmed) }
                Text(state)
                    .font(prominent ? .system(.title2, design: .rounded, weight: .semibold) : .callout.weight(.medium))
                    .lineLimit(lineLimit).minimumScaleFactor(prominent ? 0.7 : 1)
                    .foregroundStyle(OutputView.textStyle(output.status, dimmed: dimmed))
            }
        }
    }
}

/// The same value and unit in half and full widgets; only wrapping and scaling differ.
struct ValueLine: View {
    let output: Output
    var dimmed = false
    var singleLine = false

    var body: some View {
        if let value = output.value {
            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text(value).font(.system(.title, design: .rounded, weight: .bold)).monospacedDigit()
                    .lineLimit(singleLine ? 1 : nil)
                    .minimumScaleFactor(singleLine ? 0.6 : 1)
                    .foregroundStyle(dimmed ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                    .contentTransition(.numericText())
                if let unit = output.unit {
                    Text(unit).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                        .lineLimit(singleLine ? 1 : nil)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(output.valueText ?? value)
        }
    }
}

/// A half cell's value slot: the value and its unit (or the state when there is no value, or the sparkline when there
/// is neither). Its height is fixed and its text sits on the bottom, so neighbours' values share a baseline.
struct HalfValue: View, Equatable {
    static let height: CGFloat = 30

    let output: Output
    let tint: Color
    var dimmed = false

    var body: some View {
        if output.value != nil {
            ValueLine(output: output, dimmed: dimmed, singleLine: true)
        } else if let word = HalfSlots.word(output) {
            StateLine(output: output, word: word, dimmed: dimmed, prominent: true)
        } else if let spark = output.spark, spark.count > 1 {
            Sparkline(spark: spark, color: dimmed ? .secondary : tint, unit: output.unit).frame(height: Self.height)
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
    /// In a half cell, whose slots already show the state and value: only the parts under them.
    var half = false

    /// A Wide card at least this wide puts its summary beside its rows (padding excluded).
    static let splitWidth: CGFloat = 416

    private var dataColor: Color { dimmed ? .secondary : tint }

    private func gaugeRow(_ gauges: [EkibenCore.Gauge]) -> some View {
        HStack(spacing: 8) { ForEach(Array(gauges.enumerated()), id: \.offset) { GaugeRing(gauge: $0.element, neutral: dataColor, dimmed: dimmed) } }
    }
    private var shownState: String? { stateInHeader ? nil : output.state }
    private var valueStyle: AnyShapeStyle { dimmed ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary) }
    private var hasRows: Bool { !(output.rows ?? []).isEmpty }
    private var hasSummary: Bool {
        shownState != nil || output.value != nil || output.spark != nil || output.subtitle != nil || output.progress != nil
            || !(output.tiles ?? []).isEmpty || !(output.gauges ?? []).isEmpty
    }

    var body: some View {
        if half {
            VStack(alignment: .leading, spacing: 12) { parts; rows }
        } else if hasRows && hasSummary {
            // On a wide card the summary sits beside the rows, so they don't stretch across the window; narrower, the
            // rows go under it. Chosen by the room the card is given, never by where it is.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 12) { head; parts }
                        .frame(minWidth: 150, maxWidth: 240, alignment: .topLeading)
                    rows.frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .frame(minWidth: Self.splitWidth, idealWidth: Self.splitWidth, maxWidth: .infinity, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 12) { head; parts; rows }
            }
        } else {
            VStack(alignment: .leading, spacing: 12) { head; parts; rows }
        }
    }

    /// The state, value and sparkline.
    @ViewBuilder private var head: some View {
        if shownState != nil || output.value != nil || output.spark != nil {
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    // With no value, the state is the card's answer: at value size, as in a half cell.
                    if shownState != nil { StateLine(output: output, dimmed: dimmed, lineLimit: nil, prominent: output.value == nil) }
                    ValueLine(output: output, dimmed: dimmed)
                }
                if let spark = output.spark, spark.count > 1 {
                    Spacer(minLength: 0)
                    Sparkline(spark: spark, color: dataColor, unit: output.unit)
                        .frame(maxWidth: output.value == nil && shownState == nil ? .infinity : 160)
                        .frame(height: 40)
                }
            }
        }
    }

    /// Subtitle, progress, tiles and gauges.
    @ViewBuilder private var parts: some View {
        if let subtitle = output.subtitle {
            Text(subtitle).font(.callout).foregroundStyle(.secondary)
        }
        if let progress = output.progress {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(output.progressLabel ?? "Progress").foregroundStyle(.secondary)
                    Spacer()
                    Text("\(ValueText.percent(progress))%").monospacedDigit().foregroundStyle(valueStyle)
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
            // Rings have a fixed size: on a narrow card they go two to a row instead of running past its edge.
            ViewThatFits(in: .horizontal) {
                gaugeRow(gauges)
                VStack(spacing: 8) {
                    ForEach(Array(stride(from: 0, to: gauges.count, by: 2)), id: \.self) { gaugeRow(Array(gauges[$0..<min($0 + 2, gauges.count)])) }
                }
            }
        }
    }

    @ViewBuilder private var rows: some View {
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
    let what: [String]
    let model: AppModel

    /// "custom.sh changed since you approved it": the file by name, so the user knows what to look at.
    nonisolated static func headline(changed: Bool, what: [String]) -> String {
        guard changed else { return "This widget runs a script" }
        guard let first = what.first else { return "This script changed since you approved it" }
        let name = first.hasPrefix("/") || first.hasPrefix("~") ? (first as NSString).lastPathComponent : first
        return "\(name)\(what.count > 1 ? " and \(what.count - 1) more" : "") changed since you approved it"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(.orange)
                    .frame(width: 30, height: 30)
                    .background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Self.headline(changed: changed, what: what))
                        .font(.callout.weight(.semibold))
                    Text("Every \(TimeText.interval(widget.interval)), as you. Approve once; any change asks again.")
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
