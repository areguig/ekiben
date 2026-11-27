import AppKit
import EkibenCore
import SwiftUI

/// What the menu bar icon opens: every widget's card, and two ways to change them (presets, or ask an agent).
struct PanelView: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if model.widgets.isEmpty && model.state.broken.isEmpty {
                EmptyPanel { show(.presets(nil)) }
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(model.widgets) { widget in
                            WidgetCard(model: model, widget: widget, sample: model.state.sample(widget.id))
                        }
                        ForEach(model.state.broken, id: \.file) { broken in
                            ProblemView(title: "\(broken.file) can't be read", lines: [broken.problem],
                                        symbol: "doc.badge.ellipsis", color: .red).card()
                        }
                    }
                }
                .scrollIndicators(.never)
                .frame(maxHeight: 600)
                .fixedSize(horizontal: false, vertical: true)
            }
            AskBox(model: model)
        }
        .padding(14)
        .frame(width: Metrics.panelWidth)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Ekiben").font(.system(size: 15, weight: .bold))
            if !model.widgets.isEmpty {
                Text("\(model.widgets.count) widget\(model.widgets.count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button { show(.presets(nil)) } label: { Image(systemName: "plus") }
                .buttonStyle(IconButtonStyle(filled: true)).help("Add a widget")
            Button { show(.agents) } label: { Image(systemName: "gearshape") }
                .buttonStyle(IconButtonStyle(filled: true)).help("Settings")
        }
    }

    private func show(_ section: WindowSection) {
        model.section = section
        openWindow(id: "main")
        WindowFront.bring("main")
    }
}

/// "Change this panel": one line to an agent, its answer, and whether agents are connected.
struct AskBox: View {
    let model: AppModel
    @State private var request = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Change this panel").font(.caption).foregroundStyle(.secondary).padding(.leading, 2)
            HStack(spacing: 8) {
                TextField("Add my GitLab MRs with CI status", text: $request)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.separator))
                    .onSubmit(send)
                    .disabled(model.asker.busy)
                Button(action: send) {
                    Image(systemName: model.asker.busy ? "ellipsis" : "arrow.up")
                        .font(.system(size: 13, weight: .bold))
                        .frame(width: 32, height: 32)
                        .foregroundStyle(.white)
                        .background(Color.accentColor.opacity(request.isEmpty || model.asker.busy ? 0.4 : 1),
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(request.isEmpty || model.asker.busy)
                .help("Send to \(model.settings.currentAgent.name)")
            }
            answer
            HStack(spacing: 6) {
                StatusDot(status: model.serverProblem != nil ? .error : (model.connected.isEmpty ? .muted : .ok), size: 6)
                Text(model.mcpStatus).font(.caption).foregroundStyle(.secondary)
            }
            .padding(.leading, 2)
        }
        .padding(.top, 2)
    }

    @ViewBuilder private var answer: some View {
        switch model.asker.phase {
        case .idle:
            EmptyView()
        case let .asking(agent):
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("\(agent) is on it…").font(.caption).foregroundStyle(.secondary)
            }
        case let .answered(text), let .failed(text):
            HStack(alignment: .top, spacing: 6) {
                Text(text).font(.caption)
                    .foregroundStyle(model.asker.phase == .answered(text) ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.orange))
                    .textSelection(.enabled)
                Spacer(minLength: 0)
                Button { model.asker.dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle()).controlSize(.small).help("Dismiss")
            }
            .padding(8)
            .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func send() {
        model.ask(request)
        request = ""
    }
}

/// First run: what Ekiben is, in two lines, and where to start.
struct EmptyPanel: View {
    let add: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "takeoutbag.and.cup.and.straw")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.secondary)
            VStack(spacing: 4) {
                Text("Your menu bar, packed your way").font(.headline)
                Text("Add a ready-made widget, or describe one below and your agent builds it.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            Button("Add a Widget", action: add).buttonStyle(QuietButtonStyle(prominent: true))
        }
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity)
        .card()
    }
}

/// Ekiben has no Dock icon, so macOS opens its windows behind the active app: activate and raise them.
@MainActor
enum WindowFront {
    static func bring(_ id: String) {
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            for window in NSApp.windows where window.identifier?.rawValue.hasPrefix(id) == true {
                window.makeKeyAndOrderFront(nil)
                window.orderFrontRegardless()
            }
        }
    }
}
